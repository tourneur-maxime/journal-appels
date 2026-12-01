import Foundation

/// Contrôle de structure de l'export : en-tête de référence (30 colonnes, A à AD),
/// colonnes nécessaires au calcul (bloquant) et colonnes annexes (avertissement).
public enum Structure {
    /// Intitulés de la ligne 1 de l'export de référence (relevés le 2026-11-30), dans l'ordre A → AD.
    public static let reference: [String] = [
        "Date", "Heure", "Type", "Numéro Appelant", "Identifiant", "Nom", "Numéro Appelé", "Identifiant Appelé",
        "Nom Appelé", "SDA", "Description", "Durée Totale", "Annonce", "File", "Sonnerie", "Composition", "Appel",
        "Comm", "Commn Externe", "Attente", "Nb Attente", "Après Transfert", "Facturable", "Tag", "Note",
        "Raison du rejet", "Debug", "Call Id", "Priorité", "Code Affaire",
    ]

    /// Colonnes nécessaires au calcul : un en-tête différent bloque l'analyse (B1).
    public static let required: [(col: Int, name: String)] = [
        (Col.type, "Type"), (Col.name, "Nom Appelé"), (Col.sda, "SDA"),
        (Col.description, "Description"), (Col.tag, "Tag"), (Col.note, "Note"),
    ]

    /// Colonne AB « Call Id » : contrôle des doublons (A6).
    public static let callIdColumn = 28

    /// 1 -> A, 28 -> AB.
    public static func letter(_ col: Int) -> String {
        var n = col, s = ""
        while n > 0 {
            let r = (n - 1) % 26
            s = String(UnicodeScalar(65 + r)!) + s
            n = (n - 1) / 26
        }
        return s
    }

    /// En-tête lu : colonne -> intitulé (trim), cellules non vides seulement.
    public static func headerMap(_ sheet: SheetData) -> [Int: String]? {
        guard let row = sheet.rows.first(where: { $0.number == 1 }) else { return nil }
        var h: [Int: String] = [:]
        for (col, cell) in row.cells {
            let t = cell.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { h[col] = t }
        }
        return h
    }

    static func find(_ name: String, in header: [Int: String], except col: Int? = nil) -> Int? {
        header.filter { $0.key != col && Rules.norm($0.value) == Rules.norm(name) }.map { $0.key }.min()
    }

    static func quoted(_ s: String?) -> String { s.map { "« \($0) »" } ?? "(vide)" }

    /// B1 : message bloquant si une colonne nécessaire n'a pas l'intitulé attendu à sa place.
    /// On ne relit jamais les données à un autre emplacement : on bloque.
    public static func blockingProblem(_ header: [Int: String]?, sheet: SheetData) -> String? {
        let intro = "Structure du fichier non reconnue : aucun chiffre n’est calculé, pour ne pas produire un tableau faux."
        let outro = "Vérifiez l’export (mêmes colonnes que d’habitude) ou signalez le changement de format."
        guard let header = header, !header.isEmpty else {
            var detail: String
            if !sheet.rows.contains(where: { $0.hasAnyValue }) {
                detail = "• La première feuille, « \(sheet.name) », est vide."
                if !sheet.otherSheetsWithData.isEmpty {
                    detail += " Une autre feuille contient des données : " + sheet.otherSheetsWithData.map { "« \($0) »" }.joined(separator: ", ")
                        + ". Seule la première feuille est lue : placez le journal d’appels en première feuille ou refaites l’export."
                }
            } else {
                detail = "• La ligne 1 (en-têtes) est absente ou vide : impossible de vérifier que C, I, J, K, X, Y sont "
                    + "Type, Nom Appelé, SDA, Description, Tag, Note."
                if let n = headerRowCandidate(sheet) {
                    detail += "\n• Les en-têtes semblent se trouver en ligne \(n) : ils doivent être en ligne 1 (ligne ajoutée au-dessus ?)."
                }
            }
            return intro + "\n" + detail + "\n" + outro
        }
        var lines: [String] = []
        for (col, name) in required where Rules.norm(header[col] ?? "") != Rules.norm(name) {
            let here = header[col] == nil ? "\(letter(col)) est vide" : "\(letter(col)) contient \(quoted(header[col]))"
            if let other = find(name, in: header, except: col) {
                lines.append("• La colonne « \(name) » est attendue en \(letter(col)), trouvée en \(letter(other)) (\(here)).")
            } else {
                lines.append("• La colonne « \(name) » est attendue en \(letter(col)), introuvable dans la ligne 1 (\(here)).")
            }
        }
        return lines.isEmpty ? nil : intro + "\n" + lines.joined(separator: "\n") + "\n" + outro
    }

    /// Ligne 2 à 20 qui porte au moins 3 des intitulés nécessaires à leur place (en-têtes décalés vers le bas).
    static func headerRowCandidate(_ sheet: SheetData) -> Int? {
        sheet.rows.filter { $0.number >= 2 && $0.number <= 20 }.first { row in
            required.filter { Rules.norm(row.cells[$0.col]?.text ?? "") == Rules.norm($0.name) }.count >= 3
        }?.number
    }

    /// A1 (nombre de colonnes) et A2 (colonnes annexes renommées ou déplacées).
    public static func headerWarnings(_ header: [Int: String]) -> (columnCount: Int, warnings: [String]) {
        var out: [String] = []
        let count = header.keys.max() ?? 0
        if count != reference.count {
            // Comparaison par intitulé : un intitulé de la référence présent plus de fois qu'attendu
            // est nommé avec toutes ses lettres (« « Date » × 2 (A, AE) au lieu de 1 »).
            var refCount: [String: Int] = [:]
            for name in reference { refCount[Rules.norm(name), default: 0] += 1 }
            var seen: [String: [Int]] = [:]
            var display: [String: String] = [:]
            for (col, name) in header.sorted(by: { $0.key < $1.key }) {
                seen[Rules.norm(name), default: []].append(col)
                if display[Rules.norm(name)] == nil { display[Rules.norm(name)] = name }
            }
            var extra: [(Int, String)] = []
            for (key, cols) in seen {
                let expected = refCount[key] ?? 0
                guard cols.count > expected, let first = cols.first, let name = display[key] else { continue }
                let letters = cols.map { letter($0) }.joined(separator: ", ")
                let item = expected == 0
                    ? (cols.count == 1 ? "« \(name) » (\(letters))" : "« \(name) » × \(cols.count) (\(letters))")
                    : "« \(name) » × \(cols.count) (\(letters)) au lieu de \(expected)"
                extra.append((first, item))
            }
            let missing = reference.enumerated().filter { (seen[Rules.norm($0.element)]?.count ?? 0) < (refCount[Rules.norm($0.element)] ?? 0) }
                .map { "« \($0.element) » (attendu en \(letter($0.offset + 1)))" }
            var msg = "L’en-tête compte \(count) colonne(s) au lieu de \(reference.count) (A à \(letter(reference.count)))."
            if !extra.isEmpty { msg += " En plus : " + extra.sorted { $0.0 < $1.0 }.map { $0.1 }.joined(separator: ", ") + "." }
            if !missing.isEmpty { msg += " En moins : " + missing.joined(separator: ", ") + "." }
            out.append(msg)
        }
        let requiredCols = Set(required.map { $0.col })
        var changed: [String] = []
        var callIdChanged = false
        for (i, name) in reference.enumerated() where !requiredCols.contains(i + 1) {
            let col = i + 1
            guard Rules.norm(header[col] ?? "") != Rules.norm(name) else { continue }
            if col == callIdColumn { callIdChanged = true }
            var item = "\(letter(col)) : « \(name) » attendu, \(quoted(header[col])) trouvé"
            if let other = find(name, in: header, except: col) { item += " (« \(name) » est maintenant en \(letter(other)))" }
            changed.append(item)
        }
        if !changed.isEmpty {
            out.append("Colonnes non utilisées pour le calcul différentes de l’export de référence : " + changed.joined(separator: " ; ") + ". "
                + (callIdChanged
                    ? "Le format de l’export a changé ; la colonne AB (Call Id) sert au contrôle des doublons, voir l’avertissement correspondant."
                    : "Sans effet sur les chiffres, mais le format de l’export a changé."))
        }
        return (count, out)
    }

    /// A6 impossible : colonne AB sans l'intitulé « Call Id ».
    public static func callIdMissingWarning(_ header: [Int: String]) -> String? {
        guard Rules.norm(header[callIdColumn] ?? "") != Rules.norm("Call Id") else { return nil }
        var msg = "Doublons non contrôlés : colonne « Call Id » introuvable en AB ("
            + (header[callIdColumn] == nil ? "AB est vide" : "AB contient \(quoted(header[callIdColumn]))") + ")."
        if let other = find("Call Id", in: header, except: callIdColumn) {
            msg += " Une colonne « Call Id » existe en \(letter(other)) mais n’est pas lue, faute de certitude sur son contenu."
        }
        return msg + " Un même appel présent deux fois ne serait pas détecté."
    }
}

extension Rules {
    /// « Structure du fichier conforme (30 colonnes). » ou le nombre d'avertissements de structure.
    public static func structureLine(_ r: AnalysisResult) -> String {
        r.structureIssues == 0
            ? "Structure du fichier conforme (\(r.headerColumnCount) colonnes)."
            : "Structure du fichier : \(r.structureIssues) avertissement(s), voir ci-dessous."
    }
}
