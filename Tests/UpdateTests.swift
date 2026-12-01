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

func runUpdateTests(appBinary: String, expectedVersion: String?, scratch: URL, fixtureForCLI: String?) {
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
    check(loads.range(of: #"cmd LC_LOAD_WEAK_DYLIB\n[^\n]*\n\s*name @rpath/Sparkle\.framework"#, options: .regularExpression) != nil,
          "liaison : Sparkle lié faiblement (LC_LOAD_WEAK_DYLIB)")

    // MARK: Sans Sparkle (absent ou abîmé) : --cli compte quand même
    if let fixture = fixtureForCLI {
        for variant in ["absent", "abîmé"] {
            let copyRoot = scratch.appendingPathComponent("sans-sparkle-" + UUID().uuidString, isDirectory: true)
            let copy = copyRoot.appendingPathComponent("JournalAppels.app")
            try? fm.createDirectory(at: copyRoot, withIntermediateDirectories: true)
            let (dittoCode, _) = tool("/usr/bin/ditto", [bundle.path, copy.path])
            let copiedFW = copy.appendingPathComponent("Contents/Frameworks/Sparkle.framework")
            if variant == "absent" {
                try? fm.removeItem(at: copiedFW)
            } else {
                try? Data("pas un binaire".utf8).write(to: copiedFW.appendingPathComponent("Versions/B/Sparkle"))
            }
            let (code, out) = tool(copy.appendingPathComponent("Contents/MacOS/JournalAppels").path, ["--cli", fixture])
            check(dittoCode == 0 && code == 0 && out.range(of: #"\nTOTAL\s+7\s+6\s+15\n"#, options: .regularExpression) != nil,
                  "sans Sparkle (\(variant)) : --cli compte (7, 6, 15)", "code \(code) \(out.prefix(300))")
            try? fm.removeItem(at: copyRoot)
        }
    } else {
        check(false, "sans Sparkle : classeur synthétique fourni")
    }
}

// MARK: Purge des copies temporaires de classeurs (TempCleanup)

func runTempCleanupTests(scratch: URL, appBinary: String) {
    let fm = FileManager.default
    let root = scratch.appendingPathComponent("purge-" + UUID().uuidString, isDirectory: true)
    let outside = scratch.appendingPathComponent("hors-purge-" + UUID().uuidString, isDirectory: true)
    try? fm.createDirectory(at: root, withIntermediateDirectories: true)
    try? fm.createDirectory(at: outside, withIntermediateDirectories: true)
    try? Data("témoin".utf8).write(to: outside.appendingPathComponent("garder.txt"))

    // pid fictifs, vie injectée : aucune dépendance aux processus réels de la machine.
    let me: Int32 = 4242, alive: Int32 = 5151, dead: Int32 = 6161
    let isAlive: (Int32) -> Bool = { $0 == me || $0 == alive }
    let deadDir = TempCleanup.directoryName(pid: dead)
    let aliveDir = TempCleanup.directoryName(pid: alive)
    let ownDir = TempCleanup.directoryName(pid: me)
    let legacyDir = "journal-appels-" + UUID().uuidString          // ancien format, modifié il y a 2 h
    let legacyRecent = "journal-appels-" + UUID().uuidString       // ancien format, modifié il y a 10 min
    // Horloge injectée : date fixe, dates de modification posées relativement à elle.
    let fixedNow = Date(timeIntervalSince1970: 2_000_000_000)
    let testsDir = "journal-appels-tests-pass-" + UUID().uuidString
    let oddDir = "journal-appels-12x-" + UUID().uuidString
    let deadFile = TempCleanup.directoryName(pid: dead)          // fichier, pas dossier
    let deadLink = TempCleanup.directoryName(pid: dead)          // lien symbolique vers un dossier extérieur
    for d in [deadDir, aliveDir, ownDir, legacyDir, legacyRecent, testsDir, oddDir] {
        try? fm.createDirectory(at: root.appendingPathComponent(d), withIntermediateDirectories: true)
        try? Data("classeur".utf8).write(to: root.appendingPathComponent(d).appendingPathComponent("classeur.xlsx"))
    }
    try? fm.setAttributes([.modificationDate: fixedNow.addingTimeInterval(-7200)], ofItemAtPath: root.appendingPathComponent(legacyDir).path)
    try? fm.setAttributes([.modificationDate: fixedNow.addingTimeInterval(-600)], ofItemAtPath: root.appendingPathComponent(legacyRecent).path)
    try? Data("x".utf8).write(to: root.appendingPathComponent(deadFile))
    try? fm.createSymbolicLink(at: root.appendingPathComponent(deadLink), withDestinationURL: outside)

    check(TempCleanup.directoryName(pid: 77).range(of: #"^journal-appels-77-[0-9A-F-]{36}$"#, options: .regularExpression) != nil,
          "purge : nom des copies = journal-appels-<pid>-<UUID>")
    let removed = Set(TempCleanup.purge(root: root, ownPID: me, includeOwn: false, isAlive: isAlive, now: fixedNow))
    func exists(_ n: String) -> Bool { fm.fileExists(atPath: root.appendingPathComponent(n).path) }
    check(removed == [deadDir, legacyDir], "purge au lancement : processus disparu et ancien format de plus d’une heure", "\(removed)")
    check(exists(legacyRecent), "purge : ancien format modifié il y a moins d’une heure gardé (instance ancienne en cours)")
    check(exists(aliveDir) && exists(ownDir), "purge au lancement : copies d’un processus vivant et du processus courant gardées")
    check(exists(testsDir) && exists(oddDir), "purge : noms non conformes jamais touchés (dossiers des tests compris)")
    check(exists(deadFile) && exists(deadLink), "purge : fichier et lien symbolique au nom conforme non supprimés")
    check(fm.fileExists(atPath: outside.appendingPathComponent("garder.txt").path), "purge : cible d’un lien symbolique intacte")
    let removedAtQuit = TempCleanup.purge(root: root, ownPID: me, includeOwn: true, isAlive: isAlive, now: fixedNow)
    check(removedAtQuit == [ownDir] && exists(aliveDir), "purge à la fermeture : copies du processus courant supprimées, autres gardées",
          "\(removedAtQuit)")
    check(TempCleanup.processIsAlive(getpid()), "purge : le processus courant est vu vivant (kill 0)")
    try? fm.removeItem(at: root)
    try? fm.removeItem(at: outside)
    check(!fm.fileExists(atPath: root.path) && !fm.fileExists(atPath: outside.path), "purge : dossiers d’essai supprimés")

    // Branchement réel : le binaire, lancé en --cli avec TMPDIR = dossier de la passe, purge au démarrage
    // une copie orpheline (ancien format, sans pid : déterministe) et ne touche pas au reste.
    let orphan = scratch.appendingPathComponent("journal-appels-" + UUID().uuidString, isDirectory: true)
    let keep = scratch.appendingPathComponent("journal-appels-garder-" + UUID().uuidString, isDirectory: true)
    try? fm.createDirectory(at: orphan, withIntermediateDirectories: true)
    try? fm.createDirectory(at: keep, withIntermediateDirectories: true)
    try? Data("classeur".utf8).write(to: orphan.appendingPathComponent("classeur.xlsx"))
    try? fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 946_684_800)], ofItemAtPath: orphan.path)  // an 2000
    let (code, _) = tool(appBinary, ["--cli"])
    check(code == 2 && !fm.fileExists(atPath: orphan.path) && fm.fileExists(atPath: keep.path),
          "purge : branchée au lancement du binaire (--cli)", "code \(code)")
    try? fm.removeItem(at: orphan)
    try? fm.removeItem(at: keep)
}
