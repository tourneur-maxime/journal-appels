import Foundation

/// Copies temporaires des classeurs (données personnelles) : nommage et purge.
///
/// Chaque analyse copie le classeur dans `<TMPDIR>/journal-appels-<pid>-<UUID>/`, supprimé par un `defer`
/// en fin d'analyse. Si le processus s'arrête pendant l'analyse (fermeture, « Installer et relancer »,
/// arrêt forcé), ce `defer` ne s'exécute pas : la copie resterait. D'où deux purges :
/// - à la fermeture normale (applicationWillTerminate) : les dossiers de CE processus ;
/// - au lancement (fenêtre et --cli) : les dossiers des processus qui n'existent plus, et ceux de
///   l'ancien format sans pid (`journal-appels-<UUID>`, versions antérieures à 1.1.0) modifiés il y a
///   plus d'une heure (une instance ancienne en pleine analyse garde sa copie).
/// Seuls les noms exactement conformes sont touchés (pas « journal-appels-tests-pass-… » des tests),
/// les liens symboliques ne sont jamais suivis, et un pid vivant n'est jamais purgé par un autre processus.
public enum TempCleanup {
    public static let prefix = "journal-appels-"

    /// Nom du dossier temporaire d'une analyse lancée par le processus `pid`.
    public static func directoryName(pid: Int32 = getpid(), id: UUID = UUID()) -> String {
        "\(prefix)\(pid)-\(id.uuidString)"
    }

    enum Owner: Equatable { case process(Int32), legacy }

    /// Propriétaire d'après le nom ; nil si le nom n'est pas celui d'une copie temporaire de l'application.
    static func owner(ofName name: String) -> Owner? {
        guard name.hasPrefix(prefix) else { return nil }
        let rest = name.dropFirst(prefix.count)
        if rest.count == 36, UUID(uuidString: String(rest)) != nil { return .legacy }
        guard let dash = rest.firstIndex(of: "-") else { return nil }
        let pidPart = rest[..<dash]
        let uuidPart = rest[rest.index(after: dash)...]
        guard !pidPart.isEmpty, pidPart.allSatisfy({ $0.isASCII && $0.isNumber }), let pid = Int32(pidPart), pid > 0,
              uuidPart.count == 36, UUID(uuidString: String(uuidPart)) != nil else { return nil }
        return .process(pid)
    }

    /// Le processus existe-t-il ? (kill 0 : EPERM = existe mais appartient à un autre compte)
    public static func processIsAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    /// Supprime les copies orphelines dans `root`. Avec `includeOwn`, supprime aussi celles de `ownPID`
    /// (à n'utiliser qu'à la fermeture). Renvoie les noms supprimés.
    @discardableResult
    public static func purge(root: URL = XLSXReader.tempRoot, ownPID: Int32 = getpid(), includeOwn: Bool = false,
                             isAlive: (Int32) -> Bool = TempCleanup.processIsAlive,
                             now: Date = Date(), legacyMinimumAge: TimeInterval = 3600) -> [String] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return [] }
        var removed: [String] = []
        for name in names.sorted() {
            guard let owner = owner(ofName: name) else { continue }
            let path = root.appendingPathComponent(name).path
            // Ni lien symbolique ni fichier : seulement un vrai dossier (lstat, sans suivre les liens).
            guard let attrs = try? fm.attributesOfItem(atPath: path),
                  attrs[.type] as? FileAttributeType == .typeDirectory else { continue }
            let shouldRemove: Bool
            switch owner {
            case .legacy:
                // Sans pid, on ne sait pas si son processus vit encore : seulement s'il est ancien.
                let modified = attrs[.modificationDate] as? Date ?? now
                shouldRemove = now.timeIntervalSince(modified) > legacyMinimumAge
            case .process(let pid):
                shouldRemove = pid == ownPID ? includeOwn : !isAlive(pid)
            }
            guard shouldRemove else { continue }
            if (try? fm.removeItem(atPath: path)) != nil { removed.append(name) }
        }
        return removed
    }
}
