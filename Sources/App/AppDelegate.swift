import AppKit
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate {
    var controller: MainController!
    private var updates: UpdateManager!
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        controller = MainController()
        // Ni Sparkle ni réseau en auto-test (UpdatePolicy) ; jamais de fenêtre modale au lancement.
        updates = UpdateManager()
        updates.isBusy = { [weak self] in self?.controller.isAnalyzing ?? false }
        controller.onAnalysisFinished = { [weak self] in self?.updates.analysisFinished() }
        buildMenu()
        controller.showWindow()
        NSApp.activate(ignoringOtherApps: true)
        if let url = pendingURLs.last { controller.load(url) }
        pendingURLs = []
    }

    // Fichier déposé sur l'icône du Dock ou « Ouvrir avec ».
    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.first(where: { $0.isFileURL }) else { return }
        if let c = controller { c.load(url) } else { pendingURLs.append(url) }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Fermeture pendant une analyse (y compris « Installer et relancer ») : le defer qui supprime la copie
    // temporaire du classeur ne s'exécuterait pas ; analyse annulée et copies de ce processus supprimées.
    func applicationWillTerminate(_ notification: Notification) {
        controller?.cancelForTermination()
        TempCleanup.purge(includeOwn: true)
    }

    private func buildMenu() {
        let main = NSMenu()

        let appItem = NSMenuItem()
        let appMenu = NSMenu()
        let aboutItem = appMenu.addItem(withTitle: "À propos de Journal d’appels", action: #selector(showAbout(_:)), keyEquivalent: "")
        aboutItem.target = self
        let updateItem = appMenu.addItem(withTitle: "Rechercher les mises à jour…", action: #selector(UpdateManager.checkForUpdates(_:)), keyEquivalent: "")
        updateItem.target = updates
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Masquer Journal d’appels", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h")
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle: "Quitter Journal d’appels", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)

        let fileItem = NSMenuItem()
        let fileMenu = NSMenu(title: "Fichier")
        let openItem = fileMenu.addItem(withTitle: "Ouvrir…", action: #selector(MainController.openDocument(_:)), keyEquivalent: "o")
        openItem.target = controller
        let exportItem = fileMenu.addItem(withTitle: "Exporter en CSV…", action: #selector(MainController.exportCSV(_:)), keyEquivalent: "e")
        exportItem.target = controller
        fileMenu.addItem(.separator())
        fileMenu.addItem(withTitle: "Fermer", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        fileItem.submenu = fileMenu
        main.addItem(fileItem)

        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Édition")
        editMenu.addItem(withTitle: "Copier", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Tout sélectionner", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editItem.submenu = editMenu
        main.addItem(editItem)

        NSApp.mainMenu = main
    }

    // Fenêtre « À propos » : version de l'application (fichier VERSION) et mention de Sparkle.
    @objc func showAbout(_ sender: Any?) {
        let credits = NSAttributedString(
            string: "Mises à jour automatiques : Sparkle \(UpdateManager.sparkleVersion), licence MIT "
                + "(texte complet dans l’application : Contents/Resources/LICENSES/Sparkle.txt).",
            attributes: [.font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
                         .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationVersion: UpdateManager.appVersion,
            .version: "",
            .credits: credits,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Zone de dépôt (toute la fenêtre accepte le glisser-déposer)

final class DropView: NSView {
    var onDrop: ((URL) -> Void)?
    var onRejected: (() -> Void)?
    private var highlighted = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }
    required init?(coder: NSCoder) { fatalError("non utilisé") }

    static func fileURL(from pb: NSPasteboard) -> URL? {
        let opts: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        return (pb.readObjects(forClasses: [NSURL.self], options: opts) as? [URL])?.first
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard DropView.fileURL(from: sender.draggingPasteboard) != nil else { return [] }
        highlighted = true
        return .copy
    }
    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { highlighted = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlighted = false
        guard let url = DropView.fileURL(from: sender.draggingPasteboard) else { onRejected?(); return false }
        onDrop?(url)
        return true
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard highlighted else { return }
        NSColor.controlAccentColor.withAlphaComponent(0.12).setFill()
        bounds.fill()
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 4, dy: 4), xRadius: 8, yRadius: 8)
        path.lineWidth = 3
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }
}

// MARK: - Tableaux

final class TableSource: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    var rows: [[String]] = []
    let numericColumns: Set<Int>
    init(numericColumns: Set<Int>) { self.numericColumns = numericColumns }

    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }

    func font(for idx: Int) -> NSFont {
        numericColumns.contains(idx) || idx == 0
            ? NSFont.monospacedDigitSystemFont(ofSize: NSFont.systemFontSize, weight: .regular)
            : NSFont.systemFont(ofSize: NSFont.systemFontSize)
    }

    // Hauteur de ligne calculée sur le texte renvoyé à la ligne dans chaque colonne.
    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard row < rows.count else { return 20 }
        var h: CGFloat = 20
        for (i, col) in tableView.tableColumns.enumerated() where i < rows[row].count {
            let width = max(20, col.width - 6)
            let r = (rows[row][i] as NSString).boundingRect(
                with: NSSize(width: width, height: 10_000),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font(for: i)])
            h = max(h, ceil(r.height) + 4)
        }
        return h
    }

    // Largeur de colonne changée (fenêtre redimensionnée) : hauteurs recalculées.
    @objc func columnsResized(_ note: Notification) {
        guard let table = note.object as? NSTableView, table.numberOfRows > 0 else { return }
        table.noteHeightOfRows(withIndexesChanged: IndexSet(integersIn: 0..<table.numberOfRows))
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let col = tableColumn, let idx = tableView.tableColumns.firstIndex(of: col),
              row < rows.count, idx < rows[row].count else { return nil }
        let id = NSUserInterfaceItemIdentifier("cell\(idx)")
        let field: NSTextField
        if let reused = tableView.makeView(withIdentifier: id, owner: nil) as? NSTextField {
            field = reused
        } else {
            // Texte renvoyé à la ligne (hauteur de ligne automatique) : un libellé long,
            // comme « SDA vide - <Description> », reste lisible en entier.
            field = NSTextField(wrappingLabelWithString: "")
            field.identifier = id
            field.isSelectable = true
        }
        field.stringValue = rows[row][idx]
        field.toolTip = rows[row][idx]   // texte complet au survol si la colonne le tronque
        field.alignment = numericColumns.contains(idx) ? .right : .left
        field.font = font(for: idx)
        return field
    }
}

// MARK: - Logo dans la fenêtre (même dessin que l'icône)

extension Logo {
    static func image(points: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: points, height: points), flipped: false) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            Logo.draw(in: ctx, side: rect.width, small: false)
            return true
        }
    }
}
