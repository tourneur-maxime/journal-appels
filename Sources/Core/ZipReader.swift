import Foundation

// CARTE DES POINTS DE DÉFAILLANCE (écrite avant le code ; chaque point a un message).
// Appel externe : /usr/bin/unzip -p <fichier> <entrée>, lancé par Process.
//
// | Point                                   | Détection                                   | Message (AnalysisError)       |
// |-----------------------------------------|---------------------------------------------|-------------------------------|
// | Fichier absent / illisible / sans droit | ouverture FileHandle en échec, EACCES/EPERM | .fileUnreadable / .permission |
// | Fichier vide                            | 0 octet lu                                  | .notXLSX                      |
// | Pas un zip (texte, PDF…)                | 4 premiers octets ≠ "PK\3\4"                | .notXLSX                      |
// | Ancien .xls ou xlsx protégé (OLE2)      | 4 premiers octets = D0 CF 11 E0             | .legacyOrEncrypted            |
// | unzip absent / non exécutable           | Process.run() lève                          | .unzipUnavailable             |
// | unzip en échec (zip corrompu, tronqué)  | code de sortie ≠ 0 (≠ 11)                   | .corruptArchive               |
// | Entrée absente du zip                   | code de sortie 11                           | .missingPart                  |
// | unzip muet (code 0, aucune sortie)      | sortie vide                                 | .emptyPart                    |
// | unzip bloqué                            | chien de garde (délai) -> terminate()       | .unzipTimeout                 |
// | Sortie démesurée (bombe zip)            | plafond d'octets -> terminate()             | .partTooLarge                 |
// | Annulation par l'utilisateur            | jeton annulé -> terminate(), abortParsing() | .cancelled                    |
// | XML mal formé                           | XMLParser.parse() == false                  | .malformedXML                 |
// | Classeur sans feuille                   | aucun <sheet> / cible introuvable            | .noSheet                      |
// | Feuille sans données (ligne 1 seule)    | aucune ligne de rang ≥ 2                    | .noData                       |
// | Nom d'entrée suspect (jokers, "..")     | contrôle avant l'appel                      | .malformedXML                 |
// Copie temporaire du classeur laissée par un arrêt en cours d'analyse : voir Sources/Core/TempCleanup.swift.
// stdin du processus = /dev/null ; stderr redirigé vers /dev/null (jamais de tube non vidé) ;
// stdout lu jusqu'à EOF AVANT waitUntilExit (pas d'interblocage sur un tube plein).

public final class CancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _cancelled = false
    private var process: Process?

    public init() {}

    public var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }

    public func cancel() {
        lock.lock()
        _cancelled = true
        let p = process
        lock.unlock()
        if let p = p, p.isRunning { p.terminate() }
    }

    func attach(_ p: Process?) {
        lock.lock(); process = p; lock.unlock()
    }
}

public struct ZipReader {
    public var unzipPath: String
    public var timeout: TimeInterval
    public var maxBytes: Int

    public init(unzipPath: String = "/usr/bin/unzip", timeout: TimeInterval = 60, maxBytes: Int = 512 * 1024 * 1024) {
        self.unzipPath = unzipPath
        self.timeout = timeout
        self.maxBytes = maxBytes
    }

    /// Contrôle en interne des premiers octets : fichier lisible et bien une archive zip.
    public static func checkSignature(of url: URL) throws {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            let ns = error as NSError
            let underlying = ns.userInfo[NSUnderlyingErrorKey] as? NSError
            let posix = underlying?.domain == NSPOSIXErrorDomain ? underlying?.code : nil
            if posix == Int(EACCES) || posix == Int(EPERM) || ns.code == NSFileReadNoPermissionError {
                throw AnalysisError.permission(url.lastPathComponent)
            }
            throw AnalysisError.fileUnreadable(url.lastPathComponent)
        }
        defer { try? handle.close() }
        let head: Data
        do {
            head = try handle.read(upToCount: 4) ?? Data()
        } catch {
            throw AnalysisError.fileUnreadable(url.lastPathComponent)
        }
        let bytes = [UInt8](head)
        if bytes == [0x50, 0x4B, 0x03, 0x04] { return }
        if bytes == [0xD0, 0xCF, 0x11, 0xE0] { throw AnalysisError.legacyOrEncrypted }
        throw AnalysisError.notXLSX
    }

    /// Extrait une entrée obligatoire.
    public func readRequired(entry: String, from url: URL, token: CancellationToken) throws -> Data {
        guard let d = try read(entry: entry, from: url, token: token, optional: false) else {
            throw AnalysisError.missingPart(entry)
        }
        return d
    }

    /// Extrait une entrée de l'archive. Renvoie nil si l'entrée est absente et `optional` vaut true.
    public func read(entry: String, from url: URL, token: CancellationToken, optional: Bool = false) throws -> Data? {
        // Les noms d'entrée viennent en partie du fichier (rels) : on refuse jokers et remontées.
        let forbidden = CharacterSet(charactersIn: "*?[]\\")
        if entry.isEmpty || entry.rangeOfCharacter(from: forbidden) != nil
            || entry.hasPrefix("-") || entry.split(separator: "/").contains("..") {
            throw AnalysisError.malformedXML("nom de partie invalide")
        }
        if token.isCancelled { throw AnalysisError.cancelled }

        let p = Process()
        p.executableURL = URL(fileURLWithPath: unzipPath)
        p.arguments = ["-p", "-qq", url.path, entry]
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        p.standardInput = FileHandle.nullDevice

        do {
            try p.run()
        } catch {
            throw AnalysisError.unzipUnavailable
        }
        token.attach(p)
        defer { token.attach(nil) }
        if token.isCancelled { p.terminate() }   // annulation arrivée juste avant attach

        let state = WatchdogState()
        let watchdog = DispatchWorkItem {
            if p.isRunning { state.set(.timedOut); p.terminate() }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)

        var data = Data()
        let reader = out.fileHandleForReading
        while true {
            let chunk = reader.availableData   // bloque jusqu'à des données ou EOF
            if chunk.isEmpty { break }
            data.append(chunk)
            if data.count > maxBytes {
                state.set(.tooLarge)
                p.terminate()
                break
            }
        }
        try? reader.close()
        p.waitUntilExit()
        watchdog.cancel()

        if token.isCancelled { throw AnalysisError.cancelled }
        switch state.get() {
        case .timedOut: throw AnalysisError.unzipTimeout
        case .tooLarge: throw AnalysisError.partTooLarge(entry)
        case .none: break
        }
        if p.terminationReason == .uncaughtSignal { throw AnalysisError.corruptArchive }
        let code = p.terminationStatus
        if code == 11 {
            if optional { return nil }
            throw AnalysisError.missingPart(entry)
        }
        if code != 0 { throw AnalysisError.corruptArchive }
        if data.isEmpty {
            if optional { return nil }
            throw AnalysisError.emptyPart(entry)
        }
        return data
    }
}

private final class WatchdogState: @unchecked Sendable {
    enum Kind { case none, timedOut, tooLarge }
    private let lock = NSLock()
    private var kind: Kind = .none
    func set(_ k: Kind) { lock.lock(); if kind == .none { kind = k }; lock.unlock() }
    func get() -> Kind { lock.lock(); defer { lock.unlock() }; return kind }
}
