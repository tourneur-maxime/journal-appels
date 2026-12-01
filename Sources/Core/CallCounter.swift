import Foundation

// Colonnes lues par lettre (règle 1).
public enum Col {
    public static let type = 3   // C
    public static let name = 9   // I (« Nom Appelé » : libellé du praticien, sauf sur les sortants)
    public static let sda = 10   // J
    public static let description = 11  // K
    public static let tag = 24   // X
    public static let note = 25  // Y
    public static let callId = 28  // AB (« Call Id » : contrôle des doublons)
    public static let all: Set<Int> = [type, name, sda, description, tag, note, callId]
}

public struct ErrorLine: Equatable {
    public var row: Int
    public var sda: String              // libellé affiché (« SDA vide - … » si J est vide)
    public var tag: String
    public var note: String
    public var emptyDescription: String? = nil   // non nil si J est vide : contenu de K (trim)
    public var name: String? = nil               // nom retenu pour la SDA de la ligne (nil : aucun)
}

public struct SDACount: Equatable {
    public var sda: String              // libellé affiché (« SDA vide - … » si J est vide)
    public var count: Int
    public var emptyDescription: String? = nil   // non nil si J est vide : contenu de K (trim)
    public var name: String? = nil               // nom retenu (colonne I) ; nil : aucun ou SDA vide
    public var incoming = 0                      // lignes comptées de Type « entrant »
    public var outgoing = 0                      // lignes comptées de Type « sortant »
}

public struct AnalysisResult {
    public var fileName = ""
    public var sheetName = ""
    public var dataRows = 0                 // lignes de rang ≥ 2 non vides
    public var blankRowsSkipped = 0         // lignes de rang ≥ 2 entièrement vides
    public var counts: [SDACount] = []
    public var total = 0
    public var totalIncoming = 0
    public var totalOutgoing = 0
    public var errorLines: [ErrorLine] = []
    public var excludedByType: [String: Int] = [:]
    public var excludedByTag = 0
    public var warnings: [String] = []
    public var structureIssues = 0          // avertissements de structure (A1 à A8) ; 0 = conforme
    public var headerColumnCount = 0        // nombre de colonnes de l'en-tête (dernière colonne remplie)
    // Marges de contrôle (toutes lignes de données, avant règles).
    public var typeTally: [String: Int] = [:]
    public var tagNPF = 0
    public var tagNFP = 0
    public var tagErreur = 0
    public var distinctSDA = 0
}

public enum Rules {
    public static let emptySDA = "SDA vide"
    static let excludedTypes: Set<String> = ["abandon", "manqué", "répondeur"]
    static let countedKnownTypes: Set<String> = ["entrant", "sortant"]
    static let knownTypes: Set<String> = ["entrant", "sortant", "répondeur", "manqué", "abandon"]
    /// Valeurs de Tag attendues telles quelles (trim, sans casse) ; toute autre valeur non vide déclenche A4.
    static let exactTags: Set<String> = ["npf", "nfp", "erreur de ligne", "erreur ligne"]

    /// SDA attendue : 10 chiffres commençant par 0.
    public static func isWellFormedSDA(_ s: String) -> Bool { s.hasPrefix("0") && isDigits(s, count: 10) }

    /// Comparaison : trim, normalisation Unicode (NFC), casse ignorée.
    public static func norm(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.lowercased()
    }

    public static func isLineError(tag: String) -> Bool {
        let t = norm(tag)
        return t.contains("erreur de ligne") || t.contains("erreur ligne")
    }

    /// Valeur de SDA après trim ; nombre à 9 chiffres -> zéro initial remis (règle 6) ; "" si vide.
    public static func sdaValue(_ cell: CellValue?) -> String {
        guard let cell = cell else { return "" }
        let t = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return "" }
        if cell.isNumeric && isDigits(t, count: 9) { return "0" + t }
        return t
    }

    /// Libellé d'une SDA vide (règle du propriétaire) : « SDA vide - <Description K> », ou « SDA vide ».
    public static func emptyLabel(description: String) -> String {
        description.isEmpty ? emptySDA : emptySDA + " - " + description
    }

    /// Libellé de groupe et Description (non nil seulement si la SDA est vide).
    public static func sdaLabel(_ cell: CellValue?, description: CellValue?) -> (label: String, emptyDescription: String?) {
        let v = sdaValue(cell)
        if !v.isEmpty { return (v, nil) }
        let d = (description?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return (emptyLabel(description: d), d)
    }

    /// Valeur de la colonne I qui ressemble à un numéro : chiffres, espaces, + . - ( ) uniquement.
    public static func looksLikePhoneNumber(_ s: String) -> Bool {
        let allowed = CharacterSet(charactersIn: "0123456789+.-()").union(.whitespaces)
        let hasDigit = s.unicodeScalars.contains { $0.value >= 48 && $0.value <= 57 }
        return hasDigit && s.unicodeScalars.allSatisfy { allowed.contains($0) }
    }

    /// Nom retenu : libellé le plus fréquent, égalité départagée par l'ordre alphabétique.
    public static func pickName(_ tally: [String: Int]) -> String? {
        tally.min { a, b in a.value != b.value ? a.value > b.value : a.key < b.key }?.key
    }

    /// « 1 appel compté », « 0 appel compté », « 3 appels comptés »… (accord du nom).
    public static func plural(_ n: Int, _ singular: String, _ pluralForm: String) -> String {
        "\(n) " + (n > 1 ? pluralForm : singular)
    }

    /// Libellé du total général : « Total : 1364 appels comptés (730 entrants, 634 sortants) ».
    public static func totalLabel(_ r: AnalysisResult) -> String {
        "Total : " + plural(r.total, "appel compté", "appels comptés")
            + " (" + plural(r.totalIncoming, "entrant", "entrants") + ", " + plural(r.totalOutgoing, "sortant", "sortants") + ")"
    }

    /// Libellé affiché pour le nom (fenêtre et --cli).
    public static func displayName(_ name: String?, emptySDA: Bool) -> String {
        if let n = name { return n }
        return emptySDA ? "" : "(nom inconnu)"
    }

    static func isDigits(_ s: String, count: Int) -> Bool {
        s.unicodeScalars.count == count && s.unicodeScalars.allSatisfy { $0.value >= 48 && $0.value <= 57 }
    }

    public static func apply(to sheet: SheetData, fileName: String) throws -> AnalysisResult {
        var r = AnalysisResult()
        r.fileName = fileName
        r.sheetName = sheet.name

        // Règle 1 et contrôle B1 : colonnes nécessaires à leur place, sinon blocage.
        let header = Structure.headerMap(sheet)
        if let problem = Structure.blockingProblem(header, sheet: sheet) { throw AnalysisError.structure(problem) }
        var a7: [String] = []
        if sheet.allSheetNames.count > 1 {   // A7
            a7.append("Le classeur contient \(sheet.allSheetNames.count) feuilles ("
                + sheet.allSheetNames.map { "« \($0) »" }.joined(separator: ", ") + ") : seule la première, « \(sheet.name) », a été lue.")
        }
        let (columnCount, a1a2) = Structure.headerWarnings(header ?? [:])   // A1, A2
        r.headerColumnCount = columnCount
        let callIdMissing = Structure.callIdMissingWarning(header ?? [:])   // A6 impossible
        let checkCallId = callIdMissing == nil

        // Compteurs des contrôles A3 à A8 ; traitement réel de chaque ligne (outcome) pour A3 et A4.
        enum Outcome { case asError, byType, byTag, counted }
        struct Use {
            var display: String; var total = 0; var counted = 0; var byTag = 0; var byType = 0; var asError = 0
            mutating func add(_ o: Outcome) {
                total += 1
                switch o { case .asError: asError += 1; case .byType: byType += 1; case .byTag: byTag += 1; case .counted: counted += 1 }
            }
        }
        var unknownTypes: [String: Use] = [:]
        var unknownTags: [String: Use] = [:]
        var oddSDA: [String: Int] = [:]
        var callIds: [String: Int] = [:]
        var duplicateRows: [Int] = []
        var strayRows: [Int] = []

        var tally: [String: Int] = [:]
        var allSDA = Set<String>()
        var paddedSDA = 0
        var countMap: [String: Int] = [:]
        var descMap: [String: String] = [:]
        var inMap: [String: Int] = [:]
        var outMap: [String: Int] = [:]
        var nameTally: [String: [String: Int]] = [:]   // SDA -> libellé (colonne I) -> nombre de lignes

        for row in sheet.rows where row.number >= 2 {
            if !row.hasAnyValue { r.blankRowsSkipped += 1; continue }
            r.dataRows += 1

            let typeRaw = row.cells[Col.type]?.text ?? ""
            let type = norm(typeRaw)
            let tagRaw = row.cells[Col.tag]?.text ?? ""
            let tag = norm(tagRaw)
            let sdaCell = row.cells[Col.sda]
            let (sda, emptyDesc) = sdaLabel(sdaCell, description: row.cells[Col.description])

            tally[type, default: 0] += 1
            let typeTrim = typeRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let tagTrim = tagRaw.trimmingCharacters(in: .whitespacesAndNewlines)
            let outcome: Outcome = isLineError(tag: tagRaw) ? .asError
                : excludedTypes.contains(type) ? .byType
                : (tag.contains("npf") || tag.contains("nfp")) ? .byTag : .counted
            if !knownTypes.contains(type) { unknownTypes[type, default: Use(display: typeTrim)].add(outcome) }   // A3
            if !tag.isEmpty && !exactTags.contains(tag) { unknownTags[tag, default: Use(display: tagTrim)].add(outcome) }   // A4
            let sdaTrimmed = sdaValue(sdaCell)
            if !sdaTrimmed.isEmpty && !isWellFormedSDA(sdaTrimmed) { oddSDA[sdaTrimmed, default: 0] += 1 }   // A5
            if checkCallId {   // A6
                let id = (row.cells[Col.callId]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !id.isEmpty {
                    callIds[id, default: 0] += 1
                    if callIds[id]! > 1 { duplicateRows.append(row.number) }
                }
            }
            if typeTrim.isEmpty && sdaTrimmed.isEmpty { strayRows.append(row.number) }   // A8
            allSDA.insert(sdaValue(sdaCell))   // marge : toutes les SDA vides comptent pour une

            // Nom : lu sur toutes les lignes non sortantes (retirées et en erreur comprises).
            let sdaV = sdaValue(sdaCell)
            if type != "sortant" && !sdaV.isEmpty {
                let label = (row.cells[Col.name]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                if !label.isEmpty && !looksLikePhoneNumber(label) {
                    nameTally[sdaV, default: [:]][label, default: 0] += 1
                }
            }
            if tag.contains("npf") { r.tagNPF += 1 }
            if tag.contains("nfp") { r.tagNFP += 1 }

            // Règle 3 : erreur de ligne d'abord, quel que soit le Type.
            if isLineError(tag: tagRaw) {
                r.tagErreur += 1
                r.errorLines.append(ErrorLine(row: row.number, sda: sda,
                                              tag: tagRaw.trimmingCharacters(in: .whitespacesAndNewlines),
                                              note: (row.cells[Col.note]?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
                                              emptyDescription: emptyDesc))
                continue
            }
            // Règle 4.
            if excludedTypes.contains(type) { r.excludedByType[type, default: 0] += 1; continue }
            if tag.contains("npf") || tag.contains("nfp") {
                r.excludedByTag += 1; continue
            }

            // Règle 5 : comptée.
            if let c = sdaCell, c.isNumeric, isDigits(c.text.trimmingCharacters(in: .whitespacesAndNewlines), count: 9) {
                paddedSDA += 1
            }
            countMap[sda, default: 0] += 1
            if type == "entrant" { inMap[sda, default: 0] += 1; r.totalIncoming += 1 }
            if type == "sortant" { outMap[sda, default: 0] += 1; r.totalOutgoing += 1 }
            if let d = emptyDesc { descMap[sda] = d }
            r.total += 1
        }

        if r.dataRows == 0 { throw AnalysisError.noData }

        var names: [String: String] = [:]
        var ambiguous: [String] = []
        for (sda, tally) in nameTally.sorted(by: { $0.key < $1.key }) {
            guard let n = pickName(tally) else { continue }
            names[sda] = n
            if tally.count > 1 {
                let total = tally.values.reduce(0, +)
                ambiguous.append("SDA \(sda) : \(tally.count) libellés différents en colonne I, « \(n) » retenu (\(tally[n] ?? 0) ligne(s) sur \(total)).")
            }
        }
        r.counts = countMap.map { key, count -> SDACount in
            let d = descMap[key]
            return SDACount(sda: key, count: count, emptyDescription: d, name: d == nil ? names[key] : nil,
                            incoming: inMap[key] ?? 0, outgoing: outMap[key] ?? 0)
        }
        for i in r.errorLines.indices where r.errorLines[i].emptyDescription == nil {
            r.errorLines[i].name = names[r.errorLines[i].sda]
        }
        // Avertissements, du plus grave au moins grave pour les chiffres :
        // A6 (doublons), A3 (types), A4 (tags), A5 (SDA), A8 (lignes orphelines), libellés concurrents, A1, A2, A7, puis le reste.
        var a6: [String] = []
        if let m = callIdMissing { a6.append(m) }
        if !duplicateRows.isEmpty {
            let ids = callIds.values.filter { $0 > 1 }.count
            a6.append("Identifiant d’appel (Call Id, colonne AB) en double : \(duplicateRows.count) ligne(s) en trop pour \(ids) identifiant(s) ; "
                + "un même appel peut donc être compté deux fois (aucun dédoublonnage n’est fait). Ligne(s) : "
                + duplicateRows.prefix(10).map(String.init).joined(separator: ", ") + (duplicateRows.count > 10 ? "…" : "") + ".")
        }
        var a3: [String] = []
        if !unknownTypes.isEmpty {
            let items = unknownTypes.sorted { $0.key < $1.key }.map { _, u -> String in
                var how: [String] = []
                if u.counted > 0 { how.append("\(u.counted) comptée(s) dans Total seulement") }
                if u.byTag > 0 { how.append("\(u.byTag) retirée(s) par tag NPF/NFP") }
                if u.asError > 0 { how.append("\(u.asError) mise(s) à part en erreur de ligne") }
                return "« \(u.display.isEmpty ? "(vide)" : u.display) » × \(u.total) (" + how.joined(separator: ", ") + ")"
            }
            var msg = "Type inconnu dans la colonne C (attendu : entrant, sortant, répondeur, manqué, abandon) : "
                + items.joined(separator: ", ") + "."
            if unknownTypes.values.contains(where: { $0.counted > 0 }) {
                msg += " Ces lignes comptées n’entrent ni dans Entrants ni dans Sortants : Entrants + Sortants ne fait donc pas le Total."
            }
            a3.append(msg)
        }
        var a4: [String] = []
        if !unknownTags.isEmpty {
            let items = unknownTags.sorted { $0.key < $1.key }.map { _, u -> String in
                var how: [String] = []
                if u.asError > 0 { how.append("\(u.asError) mise(s) à part car contient « Erreur (de) ligne »") }
                if u.byTag > 0 { how.append("\(u.byTag) retirée(s) du comptage car contient NPF/NFP") }
                if u.byType > 0 { how.append("\(u.byType) retirée(s) par leur Type (abandon, manqué, répondeur)") }
                if u.counted > 0 { how.append("\(u.counted) comptée(s) normalement") }
                return "« \(u.display) » × \(u.total) (" + how.joined(separator: ", ") + ")"
            }
            a4.append("Tag inattendu dans la colonne X (attendu exactement : NPF, NFP, Erreur de ligne, Erreur ligne, ou vide) : "
                + items.joined(separator: ", ") + ".")
        }
        var a5: [String] = []
        if !oddSDA.isEmpty {
            a5.append("SDA de forme inattendue dans la colonne J (attendu : 10 chiffres commençant par 0) : "
                + oddSDA.sorted { $0.key < $1.key }.map { "« \($0.key) » × \($0.value)" }.joined(separator: ", ")
                + ". Ces lignes sont traitées sous cette valeur telle quelle.")
        }
        var a8: [String] = []
        if !strayRows.isEmpty {
            a8.append("\(strayRows.count) ligne(s) sans Type (C) ni SDA (J) mais avec d’autres cellules remplies "
                + "(ligne de total ou de commentaire ?) : ligne(s) " + strayRows.prefix(10).map(String.init).joined(separator: ", ")
                + (strayRows.count > 10 ? "…" : "") + ". Elles ont été traitées comme des appels de Type vide.")
        }
        let structureCount = a6.count + a3.count + a4.count + a5.count + a8.count + a1a2.count + a7.count
        r.structureIssues = structureCount
        r.warnings = a6 + a3 + a4 + a5 + a8 + ambiguous + a1a2 + a7
        r.counts.sort { $0.count != $1.count ? $0.count > $1.count : $0.sda < $1.sda }
        r.errorLines.sort { $0.row < $1.row }
        r.typeTally = tally
        r.distinctSDA = allSDA.count

        if paddedSDA > 0 {
            r.warnings.append("\(paddedSDA) SDA lue(s) en nombre à 9 chiffres : zéro initial remis.")
        }
        if r.blankRowsSkipped > 0 {
            r.warnings.append("\(r.blankRowsSkipped) ligne(s) entièrement vide(s) ignorée(s).")
        }
        return r
    }
}

/// Point d'entrée du cœur : fichier -> résultat.
public enum Analyzer {
    public static func analyze(url: URL, reader: XLSXReader = XLSXReader(),
                               token: CancellationToken = CancellationToken()) -> Result<AnalysisResult, AnalysisError> {
        do {
            let sheet = try reader.readFirstSheet(url: url, columns: Col.all, token: token)
            if token.isCancelled { return .failure(.cancelled) }
            return .success(try Rules.apply(to: sheet, fileName: url.lastPathComponent))
        } catch let e as AnalysisError {
            return .failure(e)
        } catch {
            return .failure(.fileUnreadable(url.lastPathComponent))
        }
    }
}
