import Foundation

/// Valeur d'une cellule telle que lue dans le XML.
public struct CellValue: Equatable {
    public var text: String
    /// true si la cellule est un nombre (pas de type, ou t="n").
    public var isNumeric: Bool
    public init(text: String, isNumeric: Bool) { self.text = text; self.isNumeric = isNumeric }
}

public struct SheetRow {
    public var number: Int            // numéro de ligne Excel (attribut r)
    public var cells: [Int: CellValue] // colonnes demandées seulement (1 = A)
    public var hasAnyValue: Bool       // au moins une cellule non vide, toutes colonnes confondues
}

public struct SheetData {
    public var name: String
    public var rows: [SheetRow]
    public var allSheetNames: [String] = []   // toutes les feuilles du classeur, dans l'ordre
    public var otherSheetsWithData: [String] = []  // renseigné seulement si la première feuille est vide
}

/// Lecture d'un .xlsx sans dépendance : unzip -p + XMLParser.
public struct XLSXReader {
    public var zip: ZipReader
    public init(zip: ZipReader = ZipReader()) { self.zip = zip }

    /// Dossier des copies temporaires : $TMPDIR lu à chaque appel (getenv), sinon le dossier système.
    public static var tempRoot: URL {
        if let c = getenv("TMPDIR"), let s = String(validatingCString: c), !s.isEmpty {
            return URL(fileURLWithPath: s, isDirectory: true)
        }
        return FileManager.default.temporaryDirectory
    }

    public func readFirstSheet(url original: URL, columns: Set<Int>, token: CancellationToken) throws -> SheetData {
        try ZipReader.checkSignature(of: original)

        // Copie privée et temporaire : unzip lit cette copie (fichier figé pendant la lecture,
        // pas de droit d'accès à demander pour le processus fils), supprimée à la fin.
        let fm = FileManager.default
        // Nom avec le pid : une copie laissée par un processus arrêté en cours d'analyse est purgée
        // au lancement suivant (TempCleanup).
        let tmpDir = XLSXReader.tempRoot.appendingPathComponent(TempCleanup.directoryName(), isDirectory: true)
        do {
            try fm.createDirectory(at: tmpDir, withIntermediateDirectories: false,
                                   attributes: [.posixPermissions: 0o700])
        } catch {
            throw AnalysisError.fileUnreadable(original.lastPathComponent)
        }
        defer { try? fm.removeItem(at: tmpDir) }
        let url = tmpDir.appendingPathComponent("classeur.xlsx")
        do {
            try fm.copyItem(at: original, to: url)
        } catch {
            let code = (error as NSError).code
            if code == NSFileReadNoPermissionError { throw AnalysisError.permission(original.lastPathComponent) }
            throw AnalysisError.fileUnreadable(original.lastPathComponent)
        }

        // 1. Partie principale via _rels/.rels (repli : xl/workbook.xml).
        var workbookPath = "xl/workbook.xml"
        if let rootRels = try zip.read(entry: "_rels/.rels", from: url, token: token, optional: true) {
            let rels = try RelsParser.parse(rootRels, token: token)
            if let office = rels.first(where: { $0.type.hasSuffix("/officeDocument") }),
               let resolved = PartPath.resolve(office.target, relativeTo: "") {
                workbookPath = resolved
            }
        }
        let workbookData = try zip.readRequired(entry: workbookPath, from: url, token: token)
        let (firstSheet, allSheetNames, allSheets) = try WorkbookParser.parse(workbookData, token: token)
        guard let sheet = firstSheet else { throw AnalysisError.noSheet }

        // 2. Relations du classeur : cible de la première feuille et sharedStrings.
        let baseDir = PartPath.directory(of: workbookPath)
        let fileName = String(workbookPath.split(separator: "/").last ?? "workbook.xml")
        let relsPath = (baseDir.isEmpty ? "" : baseDir + "/") + "_rels/" + fileName + ".rels"
        let relsData = try zip.readRequired(entry: relsPath, from: url, token: token)
        let rels = try RelsParser.parse(relsData, token: token)
        guard let sheetRel = rels.first(where: { $0.id == sheet.relId }),
              sheetRel.type.hasSuffix("/worksheet"),
              let sheetPath = PartPath.resolve(sheetRel.target, relativeTo: baseDir) else {
            throw AnalysisError.noSheet
        }

        var shared: [String] = []
        if let ssRel = rels.first(where: { $0.type.hasSuffix("/sharedStrings") }),
           let ssPath = PartPath.resolve(ssRel.target, relativeTo: baseDir),
           let ssData = try zip.read(entry: ssPath, from: url, token: token, optional: true) {
            shared = try SharedStringsParser.parse(ssData, token: token)
        }

        // 3. Feuille.
        let sheetData = try zip.readRequired(entry: sheetPath, from: url, token: token)
        let rows = try SheetParser.parse(sheetData, sharedStrings: shared, columns: columns, token: token)
        // Première feuille vide : les autres feuilles ont-elles des données ? (message de blocage seulement)
        var others: [String] = []
        if !rows.contains(where: { $0.hasAnyValue }) {
            for other in allSheets.dropFirst() {
                guard let rel = rels.first(where: { $0.id == other.relId }), rel.type.hasSuffix("/worksheet"),
                      let path = PartPath.resolve(rel.target, relativeTo: baseDir),
                      let data = try zip.read(entry: path, from: url, token: token, optional: true),
                      let otherRows = try? SheetParser.parse(data, sharedStrings: shared, columns: [], token: token) else { continue }
                if otherRows.contains(where: { $0.hasAnyValue }) { others.append(other.name) }
            }
        }
        return SheetData(name: sheet.name, rows: rows, allSheetNames: allSheetNames, otherSheetsWithData: others)
    }
}

// MARK: - Chemins de parties

enum PartPath {
    static func directory(of path: String) -> String {
        var parts = path.split(separator: "/").map(String.init)
        if !parts.isEmpty { parts.removeLast() }
        return parts.joined(separator: "/")
    }

    /// Résout une cible de relation (relative ou absolue) en chemin d'entrée zip.
    static func resolve(_ target: String, relativeTo base: String) -> String? {
        let t = target.trimmingCharacters(in: .whitespaces)
        if t.isEmpty || t.contains("://") { return nil }
        var stack: [String] = []
        let combined: String
        if t.hasPrefix("/") {
            combined = String(t.dropFirst())
        } else {
            combined = base.isEmpty ? t : base + "/" + t
        }
        for comp in combined.split(separator: "/") {
            if comp == "." || comp.isEmpty { continue }
            if comp == ".." {
                if stack.isEmpty { return nil }
                stack.removeLast()
            } else {
                stack.append(String(comp))
            }
        }
        return stack.isEmpty ? nil : stack.joined(separator: "/")
    }
}

// MARK: - Outils XML communs

@inline(__always) func localName(_ name: String) -> String {
    if let i = name.lastIndex(of: ":") { return String(name[name.index(after: i)...]) }
    return name
}

class BaseParser: NSObject, XMLParserDelegate {
    let token: CancellationToken
    var cancelled = false
    var failure: AnalysisError?

    init(token: CancellationToken) { self.token = token }

    func run(_ data: Data, what: String) throws {
        let p = XMLParser(data: data)
        p.shouldProcessNamespaces = false
        p.shouldResolveExternalEntities = false
        p.delegate = self
        let ok = p.parse()
        if cancelled || token.isCancelled { throw AnalysisError.cancelled }
        if let f = failure { throw f }
        if !ok {
            let line = p.lineNumber
            throw AnalysisError.malformedXML("\(what), ligne \(line)")
        }
    }

    func checkCancel(_ parser: XMLParser) -> Bool {
        if token.isCancelled { cancelled = true; parser.abortParsing(); return true }
        return false
    }

    func fail(_ parser: XMLParser, _ e: AnalysisError) {
        if failure == nil { failure = e }
        parser.abortParsing()
    }
}

// MARK: - Relations

struct Relationship { var id: String; var type: String; var target: String }

final class RelsParser: BaseParser {
    var rels: [Relationship] = []

    static func parse(_ data: Data, token: CancellationToken) throws -> [Relationship] {
        let p = RelsParser(token: token)
        try p.run(data, what: "relations")
        return p.rels
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        guard localName(elementName) == "Relationship" else { return }
        if attributeDict["TargetMode"] == "External" { return }
        rels.append(Relationship(id: attributeDict["Id"] ?? "",
                                 type: attributeDict["Type"] ?? "",
                                 target: attributeDict["Target"] ?? ""))
    }
}

// MARK: - Classeur : première feuille de <sheets>

struct SheetRef { var name: String; var relId: String }

final class WorkbookParser: BaseParser {
    var first: SheetRef?
    var names: [String] = []
    var sheets: [SheetRef] = []
    var inSheets = false

    /// Première feuille de <sheets> et noms de toutes les feuilles.
    static func parse(_ data: Data, token: CancellationToken) throws -> (SheetRef?, [String], [SheetRef]) {
        let p = WorkbookParser(token: token)
        try p.run(data, what: "classeur")
        return (p.first, p.names, p.sheets)
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let n = localName(elementName)
        if n == "sheets" { inSheets = true; return }
        guard n == "sheet", inSheets else { return }
        names.append(attributeDict["name"] ?? "")
        // r:id : attribut « id » préfixé (le préfixe peut varier).
        let rid = attributeDict.first(where: { $0.key.contains(":") && localName($0.key) == "id" })?.value
        if let rid = rid {
            let ref = SheetRef(name: attributeDict["name"] ?? "", relId: rid)
            sheets.append(ref)
            if first == nil { first = ref }
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if localName(elementName) == "sheets" { inSheets = false }
    }

    override func run(_ data: Data, what: String) throws {
        let p = XMLParser(data: data)
        p.shouldResolveExternalEntities = false
        p.delegate = self
        let ok = p.parse()
        if token.isCancelled { throw AnalysisError.cancelled }
        if !ok { throw AnalysisError.malformedXML("\(what), ligne \(p.lineNumber)") }
    }
}

// MARK: - Textes partagés (<si> : <t> simple ou <r><t> enrichi ; <rPh> ignoré)

final class SharedStringsParser: BaseParser {
    var strings: [String] = []
    var current = ""
    var inSI = false
    var inT = false
    var rPhDepth = 0
    var count = 0

    static func parse(_ data: Data, token: CancellationToken) throws -> [String] {
        let p = SharedStringsParser(token: token)
        try p.run(data, what: "textes partagés")
        return p.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch localName(elementName) {
        case "si": inSI = true; current = ""
            count += 1
            if count % 2000 == 0, checkCancel(parser) { return }
        case "rPh": rPhDepth += 1
        case "t": if inSI && rPhDepth == 0 { inT = true }
        default: break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inT { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch localName(elementName) {
        case "si": strings.append(current); inSI = false
        case "rPh": rPhDepth = max(0, rPhDepth - 1)
        case "t": inT = false
        default: break
        }
    }
}

// MARK: - Feuille

/// "AB12" -> 28 ; nil si invalide. Limité à 3 lettres (XFD = 16384), sans débordement.
func columnIndex(fromRef ref: String) -> Int? {
    var col = 0
    var letters = 0
    for u in ref.unicodeScalars {
        let v = u.value
        if v >= 65 && v <= 90 { col = col * 26 + Int(v - 64) }
        else if v >= 97 && v <= 122 { col = col * 26 + Int(v - 96) }
        else if v >= 48 && v <= 57 { break }
        else { return nil }
        letters += 1
        if letters > 3 { return nil }
    }
    return letters == 0 ? nil : col
}

final class SheetParser: BaseParser {
    let shared: [String]
    let columns: Set<Int>
    var rows: [SheetRow] = []

    var inSheetData = false
    var rowNumber = 0
    var rowCells: [Int: CellValue] = [:]
    var rowHasValue = false
    var inRow = false

    var cellCol = 0
    var cellType = ""
    var inCell = false
    var vText = ""
    var inV = false
    var isText = ""
    var inIS = false
    var inT = false
    var rPhDepth = 0
    var lastCol = 0

    init(shared: [String], columns: Set<Int>, token: CancellationToken) {
        self.shared = shared
        self.columns = columns
        super.init(token: token)
    }

    static func parse(_ data: Data, sharedStrings: [String], columns: Set<Int>, token: CancellationToken) throws -> [SheetRow] {
        let p = SheetParser(shared: sharedStrings, columns: columns, token: token)
        try p.run(data, what: "feuille")
        return p.rows
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
                qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch localName(elementName) {
        case "sheetData":
            inSheetData = true
        case "row" where inSheetData:
            if rows.count % 500 == 0, checkCancel(parser) { return }
            if let r = attributeDict["r"] {
                guard let n = Int(r.trimmingCharacters(in: .whitespaces)), n >= 1, n <= 1_048_576 else {
                    fail(parser, .malformedXML("numéro de ligne invalide")); return
                }
                rowNumber = n
            } else {
                rowNumber += 1
            }
            inRow = true
            rowCells = [:]
            rowHasValue = false
            lastCol = 0
        case "c" where inRow:
            inCell = true
            cellType = attributeDict["t"] ?? "n"
            vText = ""; isText = ""
            if let ref = attributeDict["r"] {
                guard let c = columnIndex(fromRef: ref) else {
                    fail(parser, .malformedXML("référence de cellule invalide")); return
                }
                cellCol = c
            } else {
                cellCol = lastCol + 1
            }
            lastCol = cellCol
        case "v" where inCell:
            inV = true
        case "is" where inCell:
            inIS = true
        case "rPh" where inCell:
            rPhDepth += 1
        case "t" where inIS && rPhDepth == 0:
            inT = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inV { vText += string } else if inT { isText += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch localName(elementName) {
        case "v": inV = false
        case "t": inT = false
        case "is": inIS = false
        case "rPh": rPhDepth = max(0, rPhDepth - 1)
        case "c" where inCell:
            inCell = false
            guard let value = resolveCell(parser) else { return }
            if !value.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { rowHasValue = true }
            // Ligne 1 (en-têtes) : toutes les colonnes, pour le contrôle de structure.
            if columns.contains(cellCol) || rowNumber == 1 { rowCells[cellCol] = value }
        case "row" where inRow:
            inRow = false
            rows.append(SheetRow(number: rowNumber, cells: rowCells, hasAnyValue: rowHasValue))
        case "sheetData":
            inSheetData = false
        default:
            break
        }
    }

    private func resolveCell(_ parser: XMLParser) -> CellValue? {
        switch cellType {
        case "s":
            let raw = vText.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return CellValue(text: "", isNumeric: false) }
            guard let i = Int(raw), i >= 0, i < shared.count else {
                fail(parser, .malformedXML("référence de texte partagé hors limites"))
                return nil
            }
            return CellValue(text: shared[i], isNumeric: false)
        case "inlineStr":
            return CellValue(text: isText, isNumeric: false)
        case "n":
            let raw = vText.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.isEmpty { return CellValue(text: "", isNumeric: false) }
            return CellValue(text: SheetParser.formatNumber(raw), isNumeric: true)
        default: // str, b, e, d
            return CellValue(text: vText, isNumeric: false)
        }
    }

    /// "123456789" -> "123456789" ; "1.23456789E8" -> "123456789" ; sinon texte brut.
    static func formatNumber(_ raw: String) -> String {
        if let i = Int(raw) { return String(i) }
        if let d = Double(raw), d.isFinite, d == d.rounded(), abs(d) < 1e15, let i = Int(exactly: d) {
            return String(i)
        }
        return raw
    }
}
