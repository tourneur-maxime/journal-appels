import Foundation

// Génère l'iconset macOS du logo (Sources/Logo/Logo.swift) dans le dossier donné.
// Usage : make-icon <dossier.iconset>
let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write(Data("usage : make-icon <dossier.iconset>\n".utf8)); exit(2)
}
let out = URL(fileURLWithPath: args[1], isDirectory: true)
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let entries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]
for (name, px) in entries {
    guard let data = Logo.pngData(pixels: px) else {
        FileHandle.standardError.write(Data("échec du rendu \(name)\n".utf8)); exit(1)
    }
    do { try data.write(to: out.appendingPathComponent(name)) } catch {
        FileHandle.standardError.write(Data("écriture impossible : \(name)\n".utf8)); exit(1)
    }
}
print("iconset : \(entries.count) images")
