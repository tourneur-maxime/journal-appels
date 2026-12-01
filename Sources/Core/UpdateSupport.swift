import Foundation

// Règles de la mise à jour qui ne dépendent ni de Sparkle ni du réseau (testées par Tests/UpdateTests.swift).
// Le module qui appelle Sparkle est Sources/App/Updater.swift (carte des points de défaillance en tête).

/// Les mises à jour sont-elles permises pour ce lancement ?
/// Jamais en mode texte (--cli) ni pendant un auto-test (JOURNAL_APPELS_SELFTEST*) : ni Sparkle, ni réseau.
public enum UpdatePolicy {
    public static func updatesAllowed(arguments: [String], environment: [String: String]) -> Bool {
        if arguments.contains("--cli") { return false }
        if environment.keys.contains(where: { $0.hasPrefix("JOURNAL_APPELS_SELFTEST") }) { return false }
        return true
    }
}

/// Raison pour laquelle l'application ne peut pas se remplacer elle-même là où elle se trouve.
public enum UpdateLocationProblem: Equatable {
    /// Ouverte par Gatekeeper depuis une copie temporaire (« translocation »).
    case translocated
    /// Volume en lecture seule (image disque, partage…).
    case readOnlyVolume
    /// Le dossier qui contient l'application (ou l'application elle-même) n'est pas modifiable par ce compte.
    case notWritable(folder: String)
}

public enum UpdateLocation {
    /// nil si l'application peut être remplacée sur place. Les deux sondes sont injectables pour les tests.
    public static func problem(bundlePath: String,
                               isReadOnlyVolume: (String) -> Bool = UpdateLocation.volumeIsReadOnly,
                               isWritable: (String) -> Bool = { FileManager.default.isWritableFile(atPath: $0) })
        -> UpdateLocationProblem? {
        let path = (bundlePath as NSString).standardizingPath
        // Même critère que Sparkle (SUHost isRunningTranslocated).
        if path.contains("/AppTranslocation/") { return .translocated }
        if isReadOnlyVolume(path) { return .readOnlyVolume }
        let folder = (path as NSString).deletingLastPathComponent
        // Sparkle remplace le paquet en le déplaçant : il faut pouvoir écrire dans le dossier parent et dans le paquet.
        if !isWritable(folder) || !isWritable(path) { return .notWritable(folder: folder) }
        return nil
    }

    /// Volume monté en lecture seule (statfs, drapeau MNT_RDONLY) ; faux si le chemin est illisible.
    public static func volumeIsReadOnly(_ path: String) -> Bool {
        var info = statfs()
        guard statfs(path, &info) == 0 else { return false }
        return (info.f_flags & UInt32(MNT_RDONLY)) != 0
    }

    /// Message affiché à l'utilisateur (titre, explication et marche à suivre), en français.
    public static func message(for problem: UpdateLocationProblem, appName: String = "Journal d’appels")
        -> (title: String, detail: String) {
        let title = "\(appName) ne peut pas se mettre à jour depuis cet emplacement"
        let move = "Quittez \(appName), déplacez l’application avec le Finder dans le dossier Applications "
            + "de votre compte (« Applications » dans votre dossier personnel, qui ne demande pas de droits "
            + "administrateur) ou dans le dossier Applications du Mac, puis rouvrez-la depuis ce dossier."
        switch problem {
        case .translocated:
            return (title, "macOS l’a ouverte depuis une copie temporaire (protection Gatekeeper d’une "
                    + "application téléchargée), qu’elle ne peut pas remplacer.\n\n" + move)
        case .readOnlyVolume:
            return (title, "Elle est ouverte depuis un volume en lecture seule (image disque, partage ou clé "
                    + "protégée), qu’elle ne peut pas modifier.\n\n" + move)
        case .notWritable(let folder):
            return (title, "Votre compte n’a pas le droit de modifier le dossier « \(folder) », où elle se "
                    + "trouve ; la nouvelle version ne pourrait pas remplacer l’ancienne.\n\n" + move)
        }
    }
}
