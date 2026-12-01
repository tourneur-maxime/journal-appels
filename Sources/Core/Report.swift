import Foundation

public enum TextReport {
    public static func render(_ r: AnalysisResult) -> String {
        var out: [String] = []
        out.append("Fichier : \(r.fileName) — feuille « \(r.sheetName) »")
        out.append("Lignes de données lues : \(r.dataRows) (lignes vides ignorées : \(r.blankRowsSkipped))")
        let types = r.typeTally.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "\($0.key.isEmpty ? "(vide)" : $0.key) \($0.value)" }.joined(separator: ", ")
        out.append("Types (toutes lignes) : \(types)")
        out.append("Tags (toutes lignes) : contient NPF \(r.tagNPF), contient NFP \(r.tagNFP), erreur de ligne \(r.tagErreur)")
        out.append("SDA distinctes (toutes lignes) : \(r.distinctSDA)")
        let byType = r.excludedByType.sorted { $0.key < $1.key }.map { "\($0.key) \($0.value)" }.joined(separator: ", ")
        out.append("Retirées : \(byType.isEmpty ? "aucune par type" : byType) ; tag NPF/NFP \(r.excludedByTag)")
        out.append("Mises à part (erreurs de ligne) : \(r.errorLines.count)")
        out.append("")
        let w = max(12, r.counts.map { $0.sda.count }.max() ?? 0)
        let names = r.counts.map { Rules.displayName($0.name, emptySDA: $0.emptyDescription != nil) }
        let wn = max(3, names.map { $0.count }.max() ?? 0)
        // Chiffres alignés à droite : Entrants | Sortants | Total.
        func nums(_ a: Int, _ b: Int, _ c: Int) -> String {
            lpad(String(a), 8) + "  " + lpad(String(b), 8) + "  " + lpad(String(c), 6)
        }
        out.append(pad("SDA", w) + "  " + pad("Nom", wn) + "  " + lpad("Entrants", 8) + "  " + lpad("Sortants", 8) + "  " + lpad("Total", 6))
        for (c, n) in zip(r.counts, names) {
            out.append(pad(c.sda, w) + "  " + pad(n, wn) + "  " + nums(c.incoming, c.outgoing, c.count))
        }
        out.append(pad("TOTAL", w) + "  " + pad("", wn) + "  " + nums(r.totalIncoming, r.totalOutgoing, r.total))
        let sum = r.counts.reduce(0) { $0 + $1.count }
        out.append("(somme des comptes par SDA : \(sum))")
        out.append("")
        out.append("Erreurs de ligne (exclues du calcul) : \(r.errorLines.count)")
        if !r.errorLines.isEmpty {
            out.append("Ligne\tSDA\tNom\tTag\tNote")
            for e in r.errorLines {
                let n = Rules.displayName(e.name, emptySDA: e.emptyDescription != nil)
                out.append("\(e.row)\t\(e.sda)\t\(n)\t\(e.tag)\t\(e.note)")
            }
        }
        out.append("")
        out.append(Rules.structureLine(r))
        out.append("Avertissements : \(r.warnings.isEmpty ? "aucun" : String(r.warnings.count))")
        for warn in r.warnings { out.append("- " + warn) }
        return out.joined(separator: "\n") + "\n"
    }

    static func lpad(_ s: String, _ w: Int) -> String {
        s.count >= w ? s : String(repeating: " ", count: w - s.count) + s
    }

    static func pad(_ s: String, _ w: Int) -> String {
        s.count >= w ? s : s + String(repeating: " ", count: w - s.count)
    }
}

/// CSV pour Excel : séparateur « ; », UTF-8 avec BOM, fins de ligne CRLF.
/// - SDA tout en chiffres écrite ="0123456789" pour qu'Excel garde le zéro initial.
/// - Texte venant du fichier qui commence par = + - @ (formule) préfixé d'une apostrophe.
/// - SDA vide : libellé texte « SDA vide - <Description> » (jamais ="…"), Description neutralisée.
/// - Nom (colonne I) : texte neutralisé ; cellule vide si aucun nom.
public enum CSVExport {
    public static func make(_ r: AnalysisResult) -> Data {
        var lines: [String] = []
        lines.append(row(["SDA", "Nom", "Entrants", "Sortants", "Total"]))
        for c in r.counts {
            lines.append(row([sdaField(c.sda, emptyDescription: c.emptyDescription), safe(c.name ?? ""),
                              String(c.incoming), String(c.outgoing), String(c.count)], raw: [0]))
        }
        lines.append(row(["Total", "", String(r.totalIncoming), String(r.totalOutgoing), String(r.total)]))
        lines.append("")
        lines.append(row(["Erreurs de ligne (exclues du calcul)"]))
        lines.append(row(["Ligne Excel", "SDA", "Nom", "Tag", "Note"]))
        for e in r.errorLines {
            lines.append(row([String(e.row), sdaField(e.sda, emptyDescription: e.emptyDescription), safe(e.name ?? ""),
                              safe(e.tag), safe(e.note)], raw: [1]))
        }
        // Un CSV transmis seul doit montrer les doutes : tous les avertissements, dans l'ordre de gravité
        // de la fenêtre et de --cli, précédés de la ligne « Structure du fichier conforme » s'il n'y a rien à signaler.
        lines.append("")
        lines.append(row(["Avertissements"]))
        if r.structureIssues == 0 { lines.append(row([Rules.structureLine(r)])) }
        if r.warnings.isEmpty { lines.append(row(["Aucun"])) }
        for w in r.warnings { lines.append(row([safe(w)])) }
        let text = lines.joined(separator: "\r\n") + "\r\n"
        var data = Data([0xEF, 0xBB, 0xBF])
        data.append(Data(text.utf8))
        return data
    }

    static func sdaField(_ sda: String, emptyDescription: String? = nil) -> String {
        if let d = emptyDescription { return Rules.emptyLabel(description: safe(d)) }
        if !sda.isEmpty && sda.unicodeScalars.allSatisfy({ $0.value >= 48 && $0.value <= 57 }) {
            return "=\"\(sda)\""
        }
        return safe(sda)
    }

    static func safe(_ s: String) -> String {
        guard let f = s.unicodeScalars.first else { return s }
        if "=+-@\t\r".unicodeScalars.contains(f) { return "'" + s }
        return s
    }

    /// `raw` : indices de champs déjà formés (="…") à ne pas citer.
    static func row(_ fields: [String], raw: Set<Int> = []) -> String {
        fields.enumerated().map { i, f in
            if raw.contains(i) && f.hasPrefix("=\"") { return f }
            if f.contains(";") || f.contains("\"") || f.contains("\n") || f.contains("\r") {
                return "\"" + f.replacingOccurrences(of: "\"", with: "\"\"") + "\""
            }
            return f
        }.joined(separator: ";")
    }
}
