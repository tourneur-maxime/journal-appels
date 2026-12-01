import Foundation

// Tests de la mise à jour réalisables sans réseau : politique d'activation, détection d'un emplacement
// non modifiable, cohérence version / Info.plist, présence et signature de Sparkle dans le paquet.
// Aucune dépendance à l'horloge ni à l'ordre : chaque cas crée et supprime ses propres dossiers.

private func tool(_ path: String, _ arguments: [String]) -> (Int32, String) {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = arguments
    let out = Pipe()
    p.standardOutput = out
    p.standardError = out
    p.standardInput = FileHandle.nullDevice
    do { try p.run() } catch { return (-1, "lancement impossible : \(path)") }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    return (p.terminationStatus, String(decoding: data, as: UTF8.self))
}

func runUpdateTests(appBinary: String, expectedVersion: String?, scratch: URL) {
    // MARK: Politique : ni Sparkle ni réseau en --cli et en auto-test
    check(UpdatePolicy.updatesAllowed(arguments: ["JournalAppels"], environment: ["HOME": "/x"]),
          "mises à jour : permises en lancement normal")
    check(!UpdatePolicy.updatesAllowed(arguments: ["JournalAppels", "--cli", "a.xlsx"], environment: [:]),
          "mises à jour : jamais en --cli")
    check(!UpdatePolicy.updatesAllowed(arguments: ["JournalAppels"], environment: ["JOURNAL_APPELS_SELFTEST": "/tmp/s.txt"]),
          "mises à jour : jamais avec JOURNAL_APPELS_SELFTEST")
    check(!UpdatePolicy.updatesAllowed(arguments: ["JournalAppels"], environment: ["JOURNAL_APPELS_SELFTEST_APPEARANCE": "dark"]),
          "mises à jour : jamais avec une autre variable JOURNAL_APPELS_SELFTEST*")

    // MARK: Emplacement (sondes injectées)
    let always: (String) -> Bool = { _ in true }
    let never: (String) -> Bool = { _ in false }
    check(UpdateLocation.problem(bundlePath: "/private/var/folders/ab/T/AppTranslocation/1234-ABCD/d/JournalAppels.app",
                                 isReadOnlyVolume: always, isWritable: always) == .translocated,
          "emplacement : translocation Gatekeeper détectée (prioritaire)")
    check(UpdateLocation.problem(bundlePath: "/Volumes/Image/JournalAppels.app", isReadOnlyVolume: always, isWritable: always)
          == .readOnlyVolume, "emplacement : volume en lecture seule (sonde)")
    check(UpdateLocation.problem(bundlePath: "/Applications/JournalAppels.app", isReadOnlyVolume: never,
                                 isWritable: { $0 != "/Applications" }) == .notWritable(folder: "/Applications"),
          "emplacement : dossier parent non modifiable (sonde)")
    check(UpdateLocation.problem(bundlePath: "/Users/x/Applications/JournalAppels.app", isReadOnlyVolume: never,
                                 isWritable: always) == nil, "emplacement : dossier modifiable -> aucun problème")

    // MARK: Emplacement (système de fichiers réel)
    check(UpdateLocation.volumeIsReadOnly("/System/Library/CoreServices"), "emplacement : volume système réel en lecture seule")
    check(UpdateLocation.problem(bundlePath: "/System/Library/CoreServices/Finder.app") == .readOnlyVolume,
          "emplacement : application sur le volume système -> lecture seule")
    let root = scratch.appendingPathComponent("maj-" + UUID().uuidString, isDirectory: true)
    let parent = root.appendingPathComponent("dossier", isDirectory: true)
    let app = parent.appendingPathComponent("Essai.app", isDirectory: true)
    let fm = FileManager.default
    do {
        try fm.createDirectory(at: app, withIntermediateDirectories: true)
        check(UpdateLocation.problem(bundlePath: app.path) == nil, "emplacement : dossier temporaire modifiable -> aucun problème")
        let folder = ((app.path as NSString).standardizingPath as NSString).deletingLastPathComponent
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parent.path)
        check(UpdateLocation.problem(bundlePath: app.path) == .notWritable(folder: folder),
              "emplacement : dossier parent en 0555 -> non modifiable", "\(String(describing: UpdateLocation.problem(bundlePath: app.path)))")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
        try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: app.path)
        check(UpdateLocation.problem(bundlePath: app.path) == .notWritable(folder: folder),
              "emplacement : paquet en 0555 -> non modifiable")
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
    } catch {
        check(false, "emplacement : préparation des dossiers d'essai", "\(error)")
    }
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parent.path)
    try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: app.path)
    try? fm.removeItem(at: root)
    check(!fm.fileExists(atPath: root.path), "emplacement : dossiers d'essai supprimés")

    for problem in [UpdateLocationProblem.translocated, .readOnlyVolume, .notWritable(folder: "/Applications")] {
        let m = UpdateLocation.message(for: problem)
        check(!m.title.isEmpty && m.detail.contains("déplacez l’application") && m.detail.contains("Applications"),
              "emplacement : message français qui dit de déplacer l’application (\(problem))", m.detail)
    }

    // MARK: Paquet construit : version, clés Sparkle, framework, signature
    let bundle = URL(fileURLWithPath: appBinary).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let contents = bundle.appendingPathComponent("Contents")
    let plistData = (try? Data(contentsOf: contents.appendingPathComponent("Info.plist"))) ?? Data()
    let plist = (try? PropertyListSerialization.propertyList(from: plistData, format: nil)) as? [String: Any] ?? [:]
    let short = plist["CFBundleShortVersionString"] as? String ?? ""
    let build = plist["CFBundleVersion"] as? String ?? ""
    check(!short.isEmpty && short == build, "version : CFBundleShortVersionString = CFBundleVersion", "\(short) / \(build)")
    if let expected = expectedVersion {
        check(short == expected, "version : Info.plist = source unique (VERSION)", "\(short) ≠ \(expected)")
    } else {
        check(false, "version : version attendue transmise par build.sh")
    }
    check(short.range(of: #"^[0-9]+(\.[0-9]+){0,3}$"#, options: .regularExpression) != nil, "version : format numérique", short)
    check(plist["CFBundleIdentifier"] as? String == "fr.mtourneur.journal-appels", "identifiant de paquet inchangé")
    check(plist["LSMinimumSystemVersion"] as? String == "13.0", "macOS 13 minimum")
    check(plist["SUFeedURL"] as? String == "https://raw.githubusercontent.com/tourneur-maxime/journal-appels/main/appcast.xml",
          "Sparkle : SUFeedURL du dépôt public", "\(plist["SUFeedURL"] ?? "absent")")
    let key = plist["SUPublicEDKey"] as? String ?? ""
    check(Data(base64Encoded: key)?.count == 32, "Sparkle : SUPublicEDKey = clé ed25519 (32 octets en base64)", key)
    check(plist["SUEnableAutomaticChecks"] as? Bool == true, "Sparkle : vérification automatique activée")
    check(plist["SUVerifyUpdateBeforeExtraction"] as? Bool == true, "Sparkle : signature vérifiée avant extraction")

    let fw = contents.appendingPathComponent("Frameworks/Sparkle.framework")
    let components = ["Versions/B/Sparkle", "Versions/B/Autoupdate", "Versions/B/Updater.app",
                      "Versions/B/XPCServices/Installer.xpc", "Versions/B/XPCServices/Downloader.xpc"]
    for c in components {
        check(fm.fileExists(atPath: fw.appendingPathComponent(c).path), "Sparkle : \(c) présent dans le paquet")
    }
    let currentLink = try? fm.destinationOfSymbolicLink(atPath: fw.appendingPathComponent("Versions/Current").path)
    check(currentLink == "B", "Sparkle : liens symboliques du framework conservés", "\(currentLink ?? "absent")")
    let licence = (try? String(contentsOf: contents.appendingPathComponent("Resources/LICENSES/Sparkle.txt"), encoding: .utf8)) ?? ""
    check(licence.contains("Andy Matuschak") && licence.contains("Permission is hereby granted"), "licence de Sparkle incluse dans le paquet")

    let (verify, verifyOut) = tool("/usr/bin/codesign", ["--verify", "--deep", "--strict", bundle.path])
    check(verify == 0, "signature : codesign --verify --deep --strict", verifyOut)
    for c in ["", "Versions/B/Autoupdate", "Versions/B/Updater.app", "Versions/B/XPCServices/Installer.xpc",
              "Versions/B/XPCServices/Downloader.xpc"] {
        let target = c.isEmpty ? fw.path : fw.appendingPathComponent(c).path
        let (_, info) = tool("/usr/bin/codesign", ["-dv", target])
        check(info.contains("flags=0x2(adhoc)"), "signature : \(c.isEmpty ? "Sparkle.framework" : c) ad hoc, sans runtime", info)
    }
    let (_, appInfo) = tool("/usr/bin/codesign", ["-dv", bundle.path])
    check(appInfo.contains("flags=0x2(adhoc)") && appInfo.contains("Identifier=fr.mtourneur.journal-appels"),
          "signature : application ad hoc, sans runtime", appInfo)

    let (_, libs) = tool("/usr/bin/otool", ["-L", appBinary])
    check(libs.contains("@rpath/Sparkle.framework/Versions/B/Sparkle"), "liaison : Sparkle via @rpath", libs)
    let (_, loads) = tool("/usr/bin/otool", ["-l", appBinary])
    check(loads.contains("path @executable_path/../Frameworks "), "liaison : rpath @executable_path/../Frameworks")
    let (_, archs) = tool("/usr/bin/lipo", ["-archs", appBinary])
    check(archs.trimmingCharacters(in: .whitespacesAndNewlines) == "arm64", "architecture arm64 seule", archs)
}
