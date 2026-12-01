import Foundation

// Jeu de tests automatisés sur des classeurs synthétiques (Tests/make-fixtures.sh).
// Usage : tests-runner <dossier-fixtures> <binaire-de-l-application> [<version-attendue>]

var failures = 0
var passes = 0

func check(_ cond: Bool, _ name: String, _ detail: @autoclosure () -> String = "") {
    if cond { passes += 1; print("ok   - \(name)") }
    else { failures += 1; print("ÉCHEC - \(name) \(detail())") }
}

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage : tests-runner <fixtures> <app-binary> [<version>]"); exit(2) }
let dir = URL(fileURLWithPath: args[1])
let appBinary = args[2]
func fx(_ name: String) -> URL { dir.appendingPathComponent(name) }

// Dossier temporaire propre à cette passe : les copies temporaires du lecteur (et du binaire
// lancé en mode CLI, qui hérite de TMPDIR) y atterrissent ; d'autres lanceurs n'y touchent pas.
let passTmp = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("journal-appels-tests-pass-" + UUID().uuidString, isDirectory: true)
try? FileManager.default.createDirectory(at: passTmp, withIntermediateDirectories: true)
setenv("TMPDIR", passTmp.path + "/", 1)
let tmpIsolated = XLSXReader.tempRoot.standardizedFileURL.path == passTmp.standardizedFileURL.path

func analyze(_ name: String, reader: XLSXReader = XLSXReader(), token: CancellationToken = CancellationToken())
    -> Result<AnalysisResult, AnalysisError> {
    Analyzer.analyze(url: fx(name), reader: reader, token: token)
}

func expectError(_ name: String, _ expected: AnalysisError, reader: XLSXReader = XLSXReader(), label: String? = nil) {
    let r = analyze(name, reader: reader)
    switch r {
    case .success: check(false, label ?? "\(name) -> \(expected)", "succès inattendu")
    case .failure(let e):
        check(e == expected, label ?? "\(name) -> \(expected)", "obtenu \(e)")
        check(!e.description.isEmpty && !e.description.hasPrefix("Error"), "\(label ?? name) : message français non vide")
    }
}

// MARK: Règles sur main.xlsx

switch analyze("main.xlsx") {
case .failure(let e):
    check(false, "main.xlsx lisible", "\(e)")
case .success(let r):
    check(r.sheetName == "Appels synthétiques", "première feuille via workbook.xml + rels (pas sheet1.xml)", r.sheetName)
    check(!r.counts.contains { $0.sda.contains("0999999999") }, "feuille leurre et colonne L jamais lues")
    let expected: [SDACount] = [
        // incoming / outgoing : entrants et sortants comptés ; « transfert » et Type vide : Total seulement.
        SDACount(sda: "0100000001", count: 4, incoming: 2, outgoing: 1),          // les deux + transfert ; « ENTRANT » casse/espaces
        SDACount(sda: "SDA vide - Accueil", count: 3, emptyDescription: "Accueil", incoming: 2, outgoing: 1),
        SDACount(sda: "0100000002", count: 2, incoming: 2, outgoing: 0),          // entrants seuls
        SDACount(sda: "0100000003", count: 2, incoming: 1, outgoing: 1),          // « Entrant » avec espaces
        SDACount(sda: "100000009", count: 1, incoming: 0, outgoing: 1),           // sortants seuls
        SDACount(sda: "SDA vide", count: 1, emptyDescription: "", incoming: 0, outgoing: 0),  // Type vide : Total seulement
        SDACount(sda: "SDA vide - =CMD()", count: 1, emptyDescription: "=CMD()", incoming: 0, outgoing: 1),
        SDACount(sda: "SDA vide - Standard", count: 1, emptyDescription: "Standard", incoming: 0, outgoing: 1),
    ]
    check(r.counts == expected, "comptes par SDA, SDA vide groupée par Description (K), tri", "\(r.counts)")
    check(r.total == 15, "total = 15 (entrant et sortant comptés)", "\(r.total)")
    check(r.counts.reduce(0) { $0 + $1.count } == r.total, "somme des comptes = total")
    check(r.totalIncoming == 7 && r.totalOutgoing == 6 && r.counts.reduce(0) { $0 + $1.incoming } == 7
          && r.counts.reduce(0) { $0 + $1.outgoing } == 6, "sommes Entrants (7) et Sortants (6) de la ligne Total",
          "\(r.totalIncoming) \(r.totalOutgoing)")
    check(r.warnings.contains { $0.contains("transfert") && $0.contains("Entrants + Sortants ne fait donc pas le Total") },
          "avertissement Type inattendu : Entrants + Sortants ≠ Total", "\(r.warnings)")
    check(Rules.totalLabel(r) == "Total : 15 appels comptés (7 entrants, 6 sortants)", "libellé du total (pluriels)", Rules.totalLabel(r))
    check(r.excludedByType == ["manqué": 2, "abandon": 1, "répondeur": 1], "Types retirés (casse, accents, forme NFD)", "\(r.excludedByType)")
    check(r.excludedByTag == 2, "Tags NPF / NFP retirés par « contient » (casse, espaces)", "\(r.excludedByTag)")
    let errs = r.errorLines
    check(errs.map { $0.row } == [10, 11, 12, 26], "erreurs de ligne : lignes 10, 11, 12, 26", "\(errs.map { $0.row })")
    if errs.count == 4 {
        check(errs[3] == ErrorLine(row: 26, sda: "SDA vide - Ligne coupée", tag: "Erreur ligne", note: "", emptyDescription: "Ligne coupée"),
              "erreur de ligne à SDA vide : libellé « SDA vide - Description »", "\(errs[3])")
        check(errs[0] == ErrorLine(row: 10, sda: "0100000003", tag: "Erreur de ligne", note: "Note enrichie"),
              "« Erreur de ligne » sur un Type manqué mis à part, Note en texte enrichi (rPh ignoré)", "\(errs[0])")
        check(errs[1].tag == "ERREUR LIGNE" && errs[1].note == "=SOMME(A1)", "« ERREUR LIGNE » en majuscules mis à part", "\(errs[1])")
        check(errs[2].tag == "NPF erreur ligne", "erreur de ligne prioritaire sur NPF", "\(errs[2])")
    }
    check(r.blankRowsSkipped == 2 && r.dataRows == 25, "lignes vides ignorées (2), lignes de données (25)", "\(r.blankRowsSkipped) / \(r.dataRows)")
    check(!r.warnings.contains { $0.hasPrefix("En-têtes") }, "en-têtes conformes : pas d'avertissement")
    check(r.warnings.contains { $0.contains("2 SDA lue(s) en nombre à 9 chiffres") }, "avertissement zéro initial remis (2)", "\(r.warnings)")
    check(r.warnings.contains { $0.contains("transfert") && $0.contains("(vide)") }, "avertissement Type inattendu", "\(r.warnings)")
    check(r.warnings.contains { $0.hasPrefix("SDA de forme inattendue") && $0.contains("« 100000009 » × 1") }, "A5 : SDA texte à 9 chiffres signalée")
    check(r.warnings.contains("Le classeur contient 2 feuilles (« Appels synthétiques », « Leurre ») : seule la première, « Appels synthétiques », a été lue."),
          "A7 : deux feuilles, la première lue", "\(r.warnings)")
    check(r.warnings.contains { $0.contains("ligne(s) 23") && $0.hasPrefix("1 ligne(s) sans Type (C) ni SDA (J)") }, "A8 : ligne sans Type ni SDA (23)")

    let csv = CSVExport.make(r)
    check(csv.prefix(3) == Data([0xEF, 0xBB, 0xBF]), "CSV : BOM UTF-8")
    let text = String(decoding: csv.dropFirst(3), as: UTF8.self)
    let lines = text.components(separatedBy: "\r\n")
    check(lines.first == "SDA;Nom;Entrants;Sortants;Total", "CSV : en-tête et séparateur point-virgule", lines.first ?? "")
    check(lines.contains("=\"0100000001\";;2;1;4"), "CSV : SDA protégée, Entrants / Sortants / Total")
    check(lines.contains("Total;;7;6;15"), "CSV : ligne total avec les trois sommes")
    check(lines.contains("11;=\"0100000001\";;ERREUR LIGNE;'=SOMME(A1)"), "CSV : formule neutralisée dans la Note", text)
    check(lines.contains("SDA vide - Accueil;;2;1;3"), "CSV : SDA vide en texte, sans =\"…\", trois chiffres")
    check(lines.contains("SDA vide;;0;0;1"), "CSV : SDA vide sans Description")
    check(lines.contains("SDA vide - '=CMD();;0;1;1"), "CSV : formule neutralisée dans la Description", text)
    check(lines.contains("26;SDA vide - Ligne coupée;;Erreur ligne;"), "CSV : erreur de ligne à SDA vide", text)
}

// Règle 6 et SDA vide isolées
func label(_ sda: CellValue?, _ desc: CellValue?) -> String { Rules.sdaLabel(sda, description: desc).label }
check(label(CellValue(text: "123456789", isNumeric: true), nil) == "0123456789", "règle 6 : nombre 9 chiffres -> zéro initial")
check(label(CellValue(text: "  ", isNumeric: false), CellValue(text: " Accueil ", isNumeric: false)) == "SDA vide - Accueil",
      "SDA faite d'espaces -> « SDA vide - Description » (trim)")
check(label(nil, nil) == "SDA vide", "SDA et Description absentes -> « SDA vide »")
check(label(nil, CellValue(text: "   ", isNumeric: false)) == "SDA vide", "Description faite d'espaces -> « SDA vide »")
check(Rules.sdaLabel(CellValue(text: "0123456789", isNumeric: false), description: CellValue(text: "x", isNumeric: false)) == ("0123456789", nil),
      "SDA renseignée : Description ignorée")
check(SheetParser.formatNumber("1.23456789E8") == "123456789", "nombre en notation scientifique")
check(columnIndex(fromRef: "Y25") == 25 && columnIndex(fromRef: "XFD1") == 16384 && columnIndex(fromRef: "ABCD1") == nil,
      "références de colonne (Y, XFD, refus au-delà de 3 lettres)")

// MARK: En-têtes et lignes

// B1 : ligne 1 qui ressemble à une donnée -> blocage, chaque colonne nécessaire nommée.
if case .failure(.structure(let m)) = analyze("bad-headers.xlsx") {
    check(m.contains("« Type » est attendue en C, introuvable dans la ligne 1 (C contient « entrant »)")
          && m.contains("« Nom Appelé » est attendue en I, introuvable dans la ligne 1 (I est vide)")
          && m.contains("« SDA » est attendue en J") && m.contains("« Description » est attendue en K")
          && m.contains("« Tag » est attendue en X") && m.contains("« Note » est attendue en Y"), "B1 : en-têtes faux -> blocage, 6 colonnes nommées", m)
} else { check(false, "B1 : bad-headers.xlsx bloqué") }

// MARK: Contrôles de structure

switch analyze("conform.xlsx") {
case .success(let r):
    check(r.warnings.isEmpty && r.structureIssues == 0 && r.headerColumnCount == 30, "fichier conforme : aucun avertissement, 30 colonnes", "\(r.warnings)")
    check(Rules.structureLine(r) == "Structure du fichier conforme (30 colonnes).", "fichier conforme : ligne « Structure du fichier conforme »")
    let csv = String(decoding: CSVExport.make(r).dropFirst(3), as: UTF8.self)
    check(csv.hasSuffix("\r\nAvertissements\r\nStructure du fichier conforme (30 colonnes).\r\nAucun\r\n"),
          "CSV : ligne « Structure du fichier conforme » quand rien n’est signalé", csv)
    check(r.total == 3 && r.totalIncoming == 1 && r.totalOutgoing == 2, "fichier conforme : comptes", "\(r.counts)")
case .failure(let e): check(false, "conform.xlsx lisible", "\(e)")
}
if case .failure(.structure(let m)) = analyze("shifted-sda.xlsx") {
    check(m.contains("• La colonne « SDA » est attendue en J, trouvée en K (J contient « Nouvelle colonne »).")
          && m.contains("« Description » est attendue en K, trouvée en L") && m.contains("« Tag » est attendue en X, trouvée en Y")
          && m.contains("« Note » est attendue en Y, trouvée en Z") && !m.contains("« Type »") && !m.contains("« Nom Appelé »"),
          "B1 : colonne insérée avant J -> blocage, nouvelles lettres indiquées", m)
} else { check(false, "B1 : shifted-sda.xlsx bloqué") }
if case .failure(.structure(let m)) = analyze("missing-sda.xlsx") {
    check(m.contains("• La colonne « SDA » est attendue en J, introuvable dans la ligne 1 (J contient « Description »)."),
          "B1 : colonne SDA supprimée -> blocage, « introuvable »", m)
} else { check(false, "B1 : missing-sda.xlsx bloqué") }
if case .success(let r) = analyze("extra-col.xlsx") {
    check(r.structureIssues == 1 && r.warnings == ["L’en-tête compte 31 colonne(s) au lieu de 30 (A à AD). En plus : « Nouvelle colonne » (AE)."],
          "A1 : colonne ajoutée en fin", "\(r.warnings)")
    check(r.total == 1, "A1 : le tableau reste calculé")
} else { check(false, "extra-col.xlsx lisible") }
if case .success(let r) = analyze("renamed-col.xlsx") {
    check(r.structureIssues == 1 && r.warnings.first?.contains("L : « Durée Totale » attendu, « Durée » trouvé") == true,
          "A2 : colonne non utilisée renommée", "\(r.warnings)")
} else { check(false, "renamed-col.xlsx lisible") }
// Point 1 : A4 sur valeur exacte, traitement réel indiqué.
if case .success(let r) = analyze("tags.xlsx") {
    check(r.warnings == ["Tag inattendu dans la colonne X (attendu exactement : NPF, NFP, Erreur de ligne, Erreur ligne, ou vide) : "
        + "« Confirmé (pas NPF) » × 2 (1 retirée(s) du comptage car contient NPF/NFP, 1 retirée(s) par leur Type (abandon, manqué, répondeur)), "
        + "« Erreur ligne corrigée » × 1 (1 mise(s) à part car contient « Erreur (de) ligne »), « Suivi » × 1 (1 comptée(s) normalement)."],
          "A4 : Tags qui contiennent NPF / Erreur ligne signalés, valeurs exactes non signalées", "\(r.warnings)")
    check(r.total == 1 && r.excludedByTag == 2 && r.errorLines.count == 2, "A4 : traitement « contient » inchangé", "\(r.total) \(r.excludedByTag)")
} else { check(false, "tags.xlsx lisible") }
// Point 3 : colonne Call Id introuvable.
if case .success(let r) = analyze("no-callid.xlsx") {
    check(r.warnings.first == "Doublons non contrôlés : colonne « Call Id » introuvable en AB (AB contient « Identifiant appel »). Un même appel présent deux fois ne serait pas détecté.",
          "A6 : Call Id introuvable signalé en premier", "\(r.warnings)")
    check(r.warnings.count == 2 && r.warnings[1].contains("AB : « Call Id » attendu") && !r.warnings[1].contains("Sans effet sur les chiffres"),
          "A2 : pas de « Sans effet sur les chiffres » pour la colonne Call Id", "\(r.warnings)")
} else { check(false, "no-callid.xlsx lisible") }
// Point 5 : colonne en plus reprenant un intitulé de la référence.
if case .success(let r) = analyze("dup-col.xlsx") {
    check(r.warnings == ["L’en-tête compte 31 colonne(s) au lieu de 30 (A à AD). En plus : « Date » × 2 (A, AE) au lieu de 1."],
          "A1 : colonne en plus nommée même si son intitulé existe déjà", "\(r.warnings)")
} else { check(false, "dup-col.xlsx lisible") }
// Point 4 : ordre (libellés concurrents avant A7).
if case .success(let r) = analyze("names.xlsx") {
    let iAmb = r.warnings.firstIndex { $0.contains("libellés différents") } ?? -1
    let iA7 = r.warnings.firstIndex { $0.hasPrefix("Le classeur contient") } ?? -1
    check(iAmb >= 0 && iA7 > iAmb, "ordre : libellés concurrents avant A7", "\(r.warnings)")
} else { check(false, "names.xlsx lisible (ordre)") }
// Point 7 : messages de blocage plus précis.
if case .failure(.structure(let m)) = analyze("header-row2.xlsx") {
    check(m.contains("Les en-têtes semblent se trouver en ligne 2"), "B1 : en-têtes en ligne 2 signalés", m)
} else { check(false, "B1 : header-row2.xlsx bloqué") }
if case .failure(.structure(let m)) = analyze("empty-first-sheet.xlsx") {
    check(m.contains("La première feuille, « Appels synthétiques », est vide.") && m.contains("« Leurre »"),
          "B1 : première feuille vide, feuille avec données nommée", m)
} else { check(false, "B1 : empty-first-sheet.xlsx bloqué") }

if case .success(let r) = analyze("anomalies.xlsx") {
    let w = r.warnings
    check(r.structureIssues == 5, "anomalies : 5 avertissements de structure", "\(w)")
    check(w.contains { $0.contains("« transfert » × 2 (1 comptée(s) dans Total seulement, 1 retirée(s) par tag NPF/NFP)")
                       && $0.contains("« (vide) » × 1 (1 comptée(s) dans Total seulement)") }, "A3 : Type nouveau et Type vide, traitement indiqué", "\(w)")
    check(w.contains { $0.contains("« Rappel client » × 1 (1 comptée(s) normalement)") }, "A4 : Tag nouveau", "\(w)")
    let order = ["Identifiant d’appel", "Type inconnu", "Tag inattendu", "SDA de forme", "1 ligne(s) sans Type"]
    check(w.count == 5 && zip(w, order).allSatisfy { $0.hasPrefix($1) }, "ordre : A6, A3, A4, A5, A8", "\(w)")
    check(w.contains { $0.contains("« 01234567890 » × 1, « 123456789 » × 1") }, "A5 : SDA à 11 et 9 chiffres en texte", "\(w)")
    check(w.contains { $0.contains("1 ligne(s) en trop pour 1 identifiant(s)") && $0.contains("Ligne(s) : 7.") }, "A6 : Call Id en double", "\(w)")
    check(w.contains { $0.contains("ligne(s) 8.") }, "A8 : ligne de total glissée (8)", "\(w)")
    check(r.total == 6, "anomalies : comptage inchangé (pas de dédoublonnage)", "\(r.total)")
    let csv = String(decoding: CSVExport.make(r).dropFirst(3), as: UTF8.self)
    let csvLines = csv.components(separatedBy: "\r\n")
    if let i = csvLines.firstIndex(of: "Avertissements") {
        let listed = Array(csvLines[(i + 1)...].filter { !$0.isEmpty })
        check(listed.count == 5 && zip(listed, order).allSatisfy { $0.hasPrefix($1) || $0.hasPrefix("\"" + $1) },
              "CSV : avertissements de structure présents, même ordre", "\(listed)")
    } else { check(false, "CSV : section Avertissements présente", csv) }
} else { check(false, "anomalies.xlsx lisible") }

// MARK: Nom du praticien (colonne I)

if case .success(let r) = analyze("names.xlsx") {
    let expected: [SDACount] = [
        SDACount(sda: "0200000002", count: 2, name: nil, incoming: 0, outgoing: 2),
        SDACount(sda: "0200000003", count: 2, name: "Bruno DURAND-Pédiatrie", incoming: 2, outgoing: 0),
        SDACount(sda: "0200000004", count: 2, name: "Claire PETIT-Dermatologie", incoming: 2, outgoing: 0),
        SDACount(sda: "0200000005", count: 2, name: "Albert NOIR-ORL", incoming: 2, outgoing: 0),
        SDACount(sda: "0200000001", count: 1, name: "Alice MARTIN-Cardiologie", incoming: 1, outgoing: 0),
        SDACount(sda: "0200000006", count: 1, name: "Hugo LEROY-Kiné", incoming: 0, outgoing: 1),
        SDACount(sda: "0200000007", count: 1, name: "=Faux Nom", incoming: 1, outgoing: 0),
        SDACount(sda: "SDA vide - Accueil", count: 1, emptyDescription: "Accueil", name: nil, incoming: 1, outgoing: 0),
    ]
    check(r.counts == expected, "noms : libellé unique, sortants ignorés, numéros ignorés, lignes retirées lues, égalité alphabétique, SDA vide sans nom", "\(r.counts)")
    check(r.total == 12, "noms : filtrage et total inchangés", "\(r.total)")
    check(r.errorLines.map { $0.row } == [15, 18] && r.errorLines.first?.name == "Hugo LEROY-Kiné" && r.errorLines.last?.name == nil,
          "noms : erreurs de ligne (nom de la SDA, pas de nom pour SDA vide)", "\(r.errorLines)")
    let amb = r.warnings.filter { $0.contains("libellés différents en colonne I") }
    check(amb.count == 2 && amb.contains { $0.hasPrefix("SDA 0200000004 : 2 libellés") && $0.contains("« Claire PETIT-Dermatologie » retenu (2 ligne(s) sur 3)") }
          && amb.contains { $0.hasPrefix("SDA 0200000005 : 2 libellés") && $0.contains("« Albert NOIR-ORL »") },
          "noms : avertissement pour libellés concurrents (et seulement eux)", "\(r.warnings)")
    check(!r.warnings.contains { $0.hasPrefix("En-têtes") }, "noms : en-tête I « Nom Appelé » reconnu")
    let text = String(decoding: CSVExport.make(r).dropFirst(3), as: UTF8.self)
    let lines = text.components(separatedBy: "\r\n")
    check(lines.first == "SDA;Nom;Entrants;Sortants;Total", "CSV : colonnes SDA;Nom;Entrants;Sortants;Total", lines.first ?? "")
    check(lines.contains("=\"0200000003\";Bruno DURAND-Pédiatrie;2;0;2"), "CSV : nom affiché", text)
    check(lines.contains("=\"0200000002\";;0;2;2"), "CSV : nom inconnu -> cellule vide (sortants seuls)", text)
    check(lines.contains("=\"0200000007\";'=Faux Nom;1;0;1"), "CSV : formule neutralisée dans le nom", text)
    check(lines.contains("SDA vide - Accueil;;1;0;1") && lines.contains("Total;;9;3;12"), "CSV : SDA vide sans nom, total", text)
    check(lines.contains("15;=\"0200000006\";Hugo LEROY-Kiné;Erreur ligne;") && lines.contains("18;SDA vide - Accueil;;Erreur ligne;"),
          "CSV : nom dans les erreurs de ligne", text)
    let cli = TextReport.render(r)
    check(cli.range(of: #"\n0200000002\s+\(nom inconnu\)\s+0\s+2\s+2\n"#, options: .regularExpression) != nil
          && cli.contains("15\t0200000006\tHugo LEROY-Kiné\tErreur ligne\t"), "--cli : colonne Nom et « (nom inconnu) »", cli)
} else { check(false, "names.xlsx lisible") }
do {
    var one = AnalysisResult(); one.total = 1; one.totalIncoming = 1; one.totalOutgoing = 0
    var zero = AnalysisResult(); zero.total = 0
    check(Rules.totalLabel(one) == "Total : 1 appel compté (1 entrant, 0 sortant)"
          && Rules.totalLabel(zero) == "Total : 0 appel compté (0 entrant, 0 sortant)", "libellé du total (singuliers)",
          Rules.totalLabel(one) + " / " + Rules.totalLabel(zero))
}
check(Rules.looksLikePhoneNumber("+33 (0)6 12.34-56-78") && !Rules.looksLikePhoneNumber("Dr X - Y")
      && !Rules.looksLikePhoneNumber("  ") && !Rules.looksLikePhoneNumber("-"), "reconnaissance d'un numéro en colonne I")

if case .success(let r) = analyze("long-description.xlsx") {
    let label = "SDA vide - Description synthétique assez longue pour tester l'affichage complet (environ 70)"
    check(r.counts.contains(SDACount(sda: label, count: 1, emptyDescription: String(label.dropFirst(11)), incoming: 1))
          && r.errorLines.first?.sda == label && r.total == 2, "Description longue conservée en entier", "\(r.counts) \(r.errorLines)")
} else { check(false, "long-description.xlsx lisible") }

if case .failure(.structure(let m)) = analyze("no-header-row.xlsx") {
    check(m.contains("La ligne 1 (en-têtes) est absente"), "B1 : ligne 1 absente -> blocage", m)
} else { check(false, "B1 : no-header-row.xlsx bloqué") }

if case .success(let r) = analyze("weird-values.xlsx") {
    check(r.total == 4, "valeurs hostiles (1e400, NaN, 20 chiffres) sans plantage, sans sharedStrings", "\(r.total) \(r.counts)")
    check(r.headerColumnCount == 25, "en-têtes nécessaires reconnus malgré casse et espaces (pas de blocage)")
    check(r.counts.contains(SDACount(sda: "SDA vide", count: 1, emptyDescription: "", outgoing: 1)), "cellules sans attribut r : position déduite")
} else { check(false, "weird-values.xlsx lisible") }

// MARK: Carte des points de défaillance

expectError("only-header.xlsx", .noData, label: "feuille sans données")
expectError("not-zip.xlsx", .notXLSX, label: "fichier texte renommé .xlsx")
expectError("empty.xlsx", .notXLSX, label: "fichier vide")
expectError("ole.xlsx", .legacyOrEncrypted, label: "ancien .xls / classeur protégé")
expectError("truncated.xlsx", .corruptArchive, label: "zip tronqué (unzip en échec)")
expectError("no-workbook.xlsx", .missingPart("xl/workbook.xml"), label: "zip sans classeur")
if case .failure(.malformedXML(let d)) = analyze("malformed-sheet.xlsx") {
    check(d.hasPrefix("feuille, ligne "), "XML de feuille tronqué -> malformedXML(feuille, ligne N)", d)
} else { check(false, "XML de feuille tronqué -> malformedXML") }
expectError("bad-ss-index.xlsx", .malformedXML("référence de texte partagé hors limites"), label: "index sharedStrings hors limites")
expectError("bad-cellref.xlsx", .malformedXML("référence de cellule invalide"), label: "référence de cellule démesurée")
expectError("no-permission.xlsx", .permission("no-permission.xlsx"), label: "fichier sans droit de lecture")
expectError("inexistant.xlsx", .fileUnreadable("inexistant.xlsx"), label: "fichier absent")

let stub = { (name: String, timeout: TimeInterval) in
    XLSXReader(zip: ZipReader(unzipPath: fx(name).path, timeout: timeout))
}
let t0 = Date()
expectError("main.xlsx", .unzipTimeout, reader: stub("unzip-hang.sh", 1), label: "unzip bloqué -> délai dépassé")
check(Date().timeIntervalSince(t0) < 5, "délai respecté (< 5 s)")
expectError("main.xlsx", .emptyPart("xl/workbook.xml"), reader: stub("unzip-silent.sh", 5), label: "unzip muet (code 0, aucune sortie)")
expectError("main.xlsx", .corruptArchive, reader: stub("unzip-fail.sh", 5), label: "unzip en échec (code 3)")
expectError("main.xlsx", .unzipUnavailable, reader: XLSXReader(zip: ZipReader(unzipPath: "/chemin/inexistant/unzip")), label: "unzip introuvable")
expectError("main.xlsx", .partTooLarge("_rels/.rels"), reader: XLSXReader(zip: ZipReader(maxBytes: 100)), label: "plafond de taille (bombe zip)")

// Annulation pendant un unzip bloqué.
do {
    let token = CancellationToken()
    let start = Date()
    DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) { token.cancel() }
    let r = analyze("main.xlsx", reader: stub("unzip-hang.sh", 30), token: token)
    let elapsed = Date().timeIntervalSince(start)
    if case .failure(let e) = r { check(e == .cancelled, "annulation -> .cancelled", "\(e)") } else { check(false, "annulation") }
    check(elapsed < 3, "annulation rapide (< 3 s)", "\(elapsed)")
}
// Annulation avant démarrage.
do {
    let token = CancellationToken(); token.cancel()
    if case .failure(let e) = analyze("main.xlsx", token: token) { check(e == .cancelled, "annulation préalable") }
    else { check(false, "annulation préalable") }
}

// MARK: Mode CLI du binaire de l'application

func run(_ arguments: [String]) -> (Int32, String, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: appBinary)
    p.arguments = arguments
    let out = Pipe(), err = Pipe()
    p.standardOutput = out; p.standardError = err
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "", "lancement impossible") }
    let o = out.fileHandleForReading.readDataToEndOfFile()
    let e = err.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: o, as: UTF8.self), String(decoding: e, as: UTF8.self))
}

do {
    let csvOut = passTmp.appendingPathComponent("sortie.csv")
    try? FileManager.default.removeItem(at: csvOut)
    let (code, out, _) = run(["--cli", fx("main.xlsx").path, "--csv", csvOut.path])
    check(code == 0, "CLI : code 0", "\(code)")
    check(out.range(of: #"\nSDA\s+Nom\s+Entrants\s+Sortants\s+Total\n"#, options: .regularExpression) != nil
          && out.range(of: #"\nTOTAL\s+7\s+6\s+15\n"#, options: .regularExpression) != nil, "CLI : colonnes et ligne TOTAL (7, 6, 15)", out)
    check(out.contains("10\t0100000003\t(nom inconnu)\tErreur de ligne\tNote enrichie"), "CLI : liste à part affichée")
    check(out.contains("26\tSDA vide - Ligne coupée\t\tErreur ligne\t"), "CLI : erreur de ligne à SDA vide")
    check(out.range(of: #"\nSDA vide - Accueil\s+2\s+1\s+3\n"#, options: .regularExpression) != nil, "CLI : SDA vide - Description dans le tableau")
    let csvData = (try? Data(contentsOf: csvOut)) ?? Data()
    let csvText = String(decoding: csvData.dropFirst(3), as: UTF8.self)
    check(csvData.prefix(3) == Data([0xEF, 0xBB, 0xBF]) && csvText.hasPrefix("SDA;Nom;Entrants;Sortants;Total\r\n")
          && csvText.contains("\r\nTotal;;7;6;15\r\n") && csvText.contains("\r\nSDA vide - Accueil;;2;1;3\r\n"),
          "CLI : export CSV écrit par cette passe, contenu vérifié", csvText)
    try? FileManager.default.removeItem(at: csvOut)
    let (code2, out2, err2) = run(["--cli", fx("not-zip.xlsx").path])
    check(code2 == 1 && out2.isEmpty && err2.contains("pas un classeur Excel"), "CLI : erreur claire en français, code 1", err2)
    let (code4, out4, err4) = run(["--cli", fx("shifted-sda.xlsx").path])
    check(code4 == 1 && out4.isEmpty && err4.contains("« SDA » est attendue en J, trouvée en K"), "CLI : structure bloquante -> code 1, aucun tableau", err4)
    let (code5, out5, _) = run(["--cli", fx("conform.xlsx").path])
    check(code5 == 0 && out5.contains("Structure du fichier conforme (30 colonnes).\nAvertissements : aucun"), "CLI : fichier conforme", out5)
    let (_, out6, _) = run(["--cli", fx("anomalies.xlsx").path])
    check(out6.contains("Structure du fichier : 5 avertissement(s)") && out6.contains("Avertissements : 5\n- "), "CLI : section Avertissements", out6)
    let (code3, _, err3) = run(["--cli"])
    check(code3 == 2 && err3.contains("Usage"), "CLI : usage sans fichier, code 2")
}

// MARK: Mise à jour (sans réseau) : Tests/UpdateTests.swift

runUpdateTests(appBinary: appBinary, expectedVersion: args.count >= 4 ? args[3] : nil, scratch: passTmp,
               fixtureForCLI: fx("main.xlsx").path)
runTempCleanupTests(scratch: passTmp, appBinary: appBinary)

// Pas de copie temporaire laissée (lecteur et binaire CLI), dans le dossier propre à la passe.
check(tmpIsolated, "dossier temporaire isolé pour la passe", XLSXReader.tempRoot.path)
let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: passTmp.path)) ?? ["(illisible)"]
check(leftovers.isEmpty, "copies temporaires supprimées", "\(leftovers)")
try? FileManager.default.removeItem(at: passTmp)

print("\n\(passes) réussis, \(failures) échoué(s)")
exit(failures == 0 ? 0 : 1)
