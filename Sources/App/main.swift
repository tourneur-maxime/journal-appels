import AppKit
import Foundation

// Mode texte : JournalAppels --cli <fichier.xlsx> [--csv <sortie.csv>]
// Aucune fenêtre n'est créée ; résultat sur stdout, erreur sur stderr.
func runCLI(_ args: [String]) -> Int32 {
    guard let i = args.firstIndex(of: "--cli"), i + 1 < args.count else {
        FileHandle.standardError.write(Data("Usage : JournalAppels --cli <fichier.xlsx> [--csv <sortie.csv>]\n".utf8))
        return 2
    }
    let url = URL(fileURLWithPath: args[i + 1]).standardizedFileURL
    switch Analyzer.analyze(url: url) {
    case .success(let r):
        FileHandle.standardOutput.write(Data(TextReport.render(r).utf8))
        if let j = args.firstIndex(of: "--csv"), j + 1 < args.count {
            do {
                try CSVExport.make(r).write(to: URL(fileURLWithPath: args[j + 1]), options: .atomic)
            } catch {
                FileHandle.standardError.write(Data("Erreur : écriture du CSV impossible.\n".utf8))
                return 1
            }
        }
        return 0
    case .failure(let e):
        FileHandle.standardError.write(Data("Erreur : \(e.description)\n".utf8))
        return 1
    }
}

let arguments = CommandLine.arguments
// Copies temporaires de classeurs laissées par un processus arrêté en pleine analyse : supprimées.
TempCleanup.purge()
if arguments.contains("--cli") {
    exit(runCLI(arguments))
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
