import AppKit
import UniformTypeIdentifiers

final class MainController: NSObject, NSMenuItemValidation {
    private var window: NSWindow!
    private let statusLabel = NSTextField(wrappingLabelWithString: "Glissez-déposez un export Excel (.xlsx) dans cette fenêtre, ou cliquez sur « Ouvrir… ».")
    private let banner = WarningBanner()
    private let conformLabel = NSTextField(labelWithString: "")
    private let errorLabel = NSTextField(wrappingLabelWithString: "")
    private var columnsView: NSStackView!
    private let totalLabel = NSTextField(labelWithString: "")
    private let errorsTitle = NSTextField(labelWithString: "Erreurs de ligne (exclues du calcul)")
    private let openButton = NSButton(title: "Ouvrir…", target: nil, action: nil)
    private let exportButton = NSButton(title: "Exporter en CSV…", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Annuler", target: nil, action: nil)
    private let spinner = NSProgressIndicator()
    private let sdaTable = NSTableView()
    private let errorTable = NSTableView()
    private let sdaSource = TableSource(numericColumns: [2, 3, 4])
    private let errorSource = TableSource(numericColumns: [0])

    private var token: CancellationToken?
    /// Appelé sur le fil principal à la fin de chaque analyse (succès, erreur ou annulation).
    var onAnalysisFinished: (() -> Void)?
    var isAnalyzing: Bool { token != nil }
    private var result: AnalysisResult?
    private var generation = 0

    func showWindow() {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1240, height: 700),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
        window.title = "Journal d’appels — appels par SDA"
        // Auto-test seulement : apparence imposée dès la création (light ou dark).
        switch ProcessInfo.processInfo.environment["JOURNAL_APPELS_SELFTEST_APPEARANCE"] {
        case "light": window.appearance = NSAppearance(named: .aqua)
        case "dark": window.appearance = NSAppearance(named: .darkAqua)
        default: break
        }
        window.minSize = NSSize(width: 700, height: 420)
        window.isReleasedWhenClosed = false

        let root = DropView(frame: window.contentRect(forFrameRect: window.frame))
        root.onDrop = { [weak self] url in self?.load(url) }
        root.onRejected = { [weak self] in self?.showError("Seuls les fichiers peuvent être déposés ici.") }
        window.contentView = root

        openButton.target = self; openButton.action = #selector(openDocument(_:))
        openButton.keyEquivalent = "o"; openButton.keyEquivalentModifierMask = .command
        exportButton.target = self; exportButton.action = #selector(exportCSV(_:))
        exportButton.isEnabled = false
        cancelButton.target = self; cancelButton.action = #selector(cancel(_:))
        cancelButton.isHidden = true
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false

        let buttons = NSStackView(views: [openButton, exportButton, cancelButton, spinner])
        buttons.orientation = .horizontal
        buttons.spacing = 8

        statusLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        statusLabel.isSelectable = true
        banner.isHidden = true
        conformLabel.font = NSFont.systemFont(ofSize: 11.5)
        conformLabel.textColor = .secondaryLabelColor
        conformLabel.isHidden = true
        errorLabel.font = NSFont.systemFont(ofSize: 14, weight: .medium)
        errorLabel.textColor = .systemRed
        errorLabel.isSelectable = true
        errorLabel.isHidden = true
        totalLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)

        // Colonne SDA élargie : elle porte aussi les libellés « SDA vide - <Description> ».
        // Colonnes SDA et Nom assez larges pour un nom d'environ 30 caractères ; le texte passe à la ligne.
        configure(sdaTable, source: sdaSource, columns: [("SDA", 130), ("Nom", 215), ("Entrants", 68), ("Sortants", 68), ("Total", 56)],
                  resizing: .uniformColumnAutoresizingStyle)
        for i in 2...4 {
            sdaTable.tableColumns[i].maxWidth = 90
            sdaTable.tableColumns[i].headerCell.alignment = .right
        }
        configure(errorTable, source: errorSource, columns: [("Ligne", 50), ("SDA", 130), ("Nom", 170), ("Tag", 100), ("Note", 120)],
                  resizing: .uniformColumnAutoresizingStyle)
        errorTable.tableColumns[0].maxWidth = 60

        let sdaTitle = NSTextField(labelWithString: "Appels par SDA")
        sdaTitle.font = NSFont.boldSystemFont(ofSize: 13)
        errorsTitle.font = NSFont.boldSystemFont(ofSize: 13)

        let left = NSStackView(views: [sdaTitle, scroll(sdaTable), totalLabel])
        left.orientation = .vertical; left.alignment = .leading; left.spacing = 6
        let right = NSStackView(views: [errorsTitle, scroll(errorTable)])
        right.orientation = .vertical; right.alignment = .leading; right.spacing = 6

        let columns = NSStackView(views: [left, right])
        columns.orientation = .horizontal
        columns.alignment = .top
        columns.spacing = 16
        columns.distribution = .fill
        columnsView = columns

        // Zone d'accueil : logo à gauche, boutons et message « glissez-déposez » à droite.
        let logoView = NSImageView(image: Logo.image(points: 56))
        logoView.imageScaling = .scaleProportionallyUpOrDown
        logoView.setAccessibilityLabel("Logo Journal d’appels")
        logoView.translatesAutoresizingMaskIntoConstraints = false
        let welcome = NSStackView(views: [buttons, statusLabel])
        welcome.orientation = .vertical
        welcome.alignment = .leading
        welcome.spacing = 8
        let header = NSStackView(views: [logoView, welcome])
        header.orientation = .horizontal
        header.alignment = .centerY
        header.spacing = 12

        // Bandeau d'avertissements, ligne « structure conforme », erreur bloquante (à la place des tableaux).
        let stack = NSStackView(views: [header, banner, conformLabel, errorLabel, columns])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        root.addSubview(stack)

        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: -14),
            columns.widthAnchor.constraint(equalTo: stack.widthAnchor),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor),
            logoView.widthAnchor.constraint(equalToConstant: 56),
            logoView.heightAnchor.constraint(equalToConstant: 56),
            statusLabel.widthAnchor.constraint(equalTo: welcome.widthAnchor),
            banner.widthAnchor.constraint(equalTo: stack.widthAnchor),
            errorLabel.widthAnchor.constraint(equalTo: stack.widthAnchor),
            left.widthAnchor.constraint(equalTo: columns.widthAnchor, multiplier: 0.54),
            totalLabel.widthAnchor.constraint(equalTo: left.widthAnchor),
            welcome.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            left.heightAnchor.constraint(equalTo: columns.heightAnchor),
            right.heightAnchor.constraint(equalTo: columns.heightAnchor),
        ])
        for v in [left, right] { v.arrangedSubviews[1].setContentHuggingPriority(.defaultLow, for: .vertical) }

        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    private func configure(_ table: NSTableView, source: TableSource, columns: [(String, CGFloat)],
                           resizing: NSTableView.ColumnAutoresizingStyle) {
        for (i, (title, width)) in columns.enumerated() {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("col\(i)"))
            c.title = title
            c.width = width
            c.minWidth = 40
            table.addTableColumn(c)
        }
        table.dataSource = source
        table.delegate = source
        table.usesAlternatingRowBackgroundColors = true
        NotificationCenter.default.addObserver(source, selector: #selector(TableSource.columnsResized(_:)),
                                               name: NSTableView.columnDidResizeNotification, object: table)
        table.allowsMultipleSelection = true
        table.columnAutoresizingStyle = resizing
    }

    private func scroll(_ table: NSTableView) -> NSScrollView {
        let s = NSScrollView()
        s.documentView = table
        s.hasVerticalScroller = true
        s.hasHorizontalScroller = true
        s.borderType = .bezelBorder
        s.translatesAutoresizingMaskIntoConstraints = false
        s.widthAnchor.constraint(greaterThanOrEqualToConstant: 200).isActive = true
        return s
    }

    // MARK: Actions

    @objc func openDocument(_ sender: Any?) {
        let panel = NSOpenPanel()
        panel.title = "Choisir un export Excel"
        panel.prompt = "Analyser"
        panel.message = "Choisissez le journal d’appels au format .xlsx"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if let t = UTType(filenameExtension: "xlsx") { panel.allowedContentTypes = [t] }
        panel.beginSheetModal(for: window) { [weak self] resp in
            if resp == .OK, let url = panel.url { self?.load(url) }
        }
    }

    @objc func exportCSV(_ sender: Any?) {
        guard let r = result else { NSSound.beep(); return }
        let panel = NSSavePanel()
        panel.title = "Exporter le résultat"
        panel.prompt = "Exporter"
        if let t = UTType(filenameExtension: "csv") { panel.allowedContentTypes = [t] }
        let base = (r.fileName as NSString).deletingPathExtension
        panel.nameFieldStringValue = (base.isEmpty ? "journal" : base) + " - appels par SDA.csv"
        panel.beginSheetModal(for: window) { [weak self] resp in
            guard resp == .OK, let url = panel.url else { return }
            do {
                try CSVExport.make(r).write(to: url, options: .atomic)
                if let s = self {
                    s.statusLabel.stringValue = s.summary(r) + "\nExport CSV enregistré : \(url.lastPathComponent)"
                }
            } catch {
                self?.showAlert("Export impossible",
                                "Le fichier CSV n’a pas pu être écrit à cet emplacement. Choisissez un autre dossier.")
            }
        }
    }

    @objc func cancel(_ sender: Any?) {
        token?.cancel()
    }

    func cancelForTermination() {
        token?.cancel()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(exportCSV(_:)) { return result != nil && token == nil }
        return true
    }

    // MARK: Analyse

    func load(_ url: URL) {
        token?.cancel()
        let t = CancellationToken()
        token = t
        generation += 1
        let gen = generation
        result = nil
        exportButton.isEnabled = false
        cancelButton.isHidden = false
        spinner.startAnimation(nil)
        statusLabel.textColor = .labelColor
        statusLabel.stringValue = "Analyse de « \(url.lastPathComponent) »…"
        banner.isHidden = true
        conformLabel.isHidden = true
        errorLabel.isHidden = true
        columnsView.isHidden = false
        setRows(sda: [], errors: [], total: "")

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let outcome = Analyzer.analyze(url: url, token: t)
            DispatchQueue.main.async { [weak self] in
                guard let self = self, gen == self.generation else { return }
                self.token = nil
                self.cancelButton.isHidden = true
                self.spinner.stopAnimation(nil)
                switch outcome {
                case .success(let r): self.display(r)
                case .failure(let e): self.showError(e.description)
                }
                SelfTest.dump(self)
                self.onAnalysisFinished?()
            }
        }
    }

    private func display(_ r: AnalysisResult) {
        result = r
        exportButton.isEnabled = true
        statusLabel.textColor = .labelColor
        statusLabel.stringValue = summary(r)
        setRows(sda: r.counts.map { [$0.sda, Rules.displayName($0.name, emptySDA: $0.emptyDescription != nil),
                                     String($0.incoming), String($0.outgoing), String($0.count)] },
                errors: r.errorLines.map { [String($0.row), $0.sda, Rules.displayName($0.name, emptySDA: $0.emptyDescription != nil),
                                            $0.tag, $0.note] },
                total: Rules.totalLabel(r))
        errorsTitle.stringValue = "Erreurs de ligne (exclues du calcul) : \(r.errorLines.count)"
        errorLabel.isHidden = true
        columnsView.isHidden = false
        if r.warnings.isEmpty {
            banner.isHidden = true
        } else {
            banner.show(r.warnings)
            banner.isHidden = false
        }
        conformLabel.stringValue = Rules.structureLine(r)
        conformLabel.isHidden = r.structureIssues != 0
    }

    fileprivate func summary(_ r: AnalysisResult) -> String {
        let excluded = r.excludedByType.values.reduce(0, +) + r.excludedByTag
        return "« \(r.fileName) », feuille « \(r.sheetName) » : \(r.dataRows) lignes lues, \(r.total) comptées, "
            + "\(excluded) retirées (abandon, manqué, répondeur, NPF/NFP), \(r.errorLines.count) erreur(s) de ligne à part."
    }

    private func showError(_ message: String) {
        result = nil
        exportButton.isEnabled = false
        statusLabel.textColor = .systemRed
        statusLabel.stringValue = "Analyse impossible : aucun tableau n’est affiché et l’export CSV est désactivé."
        errorLabel.stringValue = message
        errorLabel.isHidden = false
        columnsView.isHidden = true
        banner.isHidden = true
        conformLabel.isHidden = true
        errorsTitle.stringValue = "Erreurs de ligne (exclues du calcul)"
        setRows(sda: [], errors: [], total: "")
    }

    private func showAlert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        a.alertStyle = .warning
        a.beginSheetModal(for: window, completionHandler: nil)
    }

    private func setRows(sda: [[String]], errors: [[String]], total: String) {
        sdaSource.rows = sda
        errorSource.rows = errors
        sdaTable.reloadData()
        errorTable.reloadData()
        totalLabel.stringValue = total
    }

    // Rendu du contenu de la fenêtre en PNG (auto-test uniquement, sans capture d'écran).
    fileprivate func renderWindow(to path: String) {
        guard let view = window.contentView else { return }
        // Rendu dans l'apparence réelle de la fenêtre. (Changer l'apparence juste avant le rendu
        // laissait les titres de colonnes dans l'ancienne apparence : texte blanc sur fond clair.)
        view.layoutSubtreeIfNeeded()
        view.display()
        guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        // Fond de fenêtre sous le rendu (sinon le texte clair du mode sombre est illisible).
        let image = NSImage(size: view.bounds.size)
        image.lockFocus()
        let dark = window.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        NSColor(white: dark ? 0.16 : 0.93, alpha: 1).setFill()
        NSRect(origin: .zero, size: view.bounds.size).fill()
        // .sourceOver : les zones transparentes du rendu laissent voir le fond (draw(in:) copierait la transparence).
        rep.draw(in: NSRect(origin: .zero, size: view.bounds.size), from: .zero, operation: .sourceOver,
                 fraction: 1, respectFlipped: true, hints: nil)
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let out = NSBitmapImageRep(data: tiff) {
            try? out.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }

    // Lecture de l'état affiché (auto-test uniquement).
    fileprivate var snapshot: String {
        window.contentView?.layoutSubtreeIfNeeded()   // état après mise en page (débordement du bandeau, cadres)
        window.contentView?.layoutSubtreeIfNeeded()
        var lines = ["STATUT: " + statusLabel.stringValue]
        if !banner.isHidden {
            lines.append("BANDEAU: " + banner.heading + "\n" + banner.text)
            lines.append("BANDEAU_DEBORDE: \(banner.isOverflowing) ASCENSEUR_VISIBLE: \(banner.scrollerVisible)"
                         + (banner.scrollerVisible ? " ASCENSEUR: \(banner.scrollerInfo)" : ""))
        }
        if !conformLabel.isHidden { lines.append("CONFORME: " + conformLabel.stringValue) }
        if !errorLabel.isHidden { lines.append("ERREUR: " + errorLabel.stringValue) }
        lines.append("TABLEAUX_VISIBLES: \(!columnsView.isHidden)")
        lines.append("FENETRE_VISIBLE: \(window.isVisible)")
        lines.append("LOCALISATIONS: \(Bundle.main.preferredLocalizations)")
        if let file = NSApp.mainMenu?.items.first(where: { $0.submenu?.title == "Fichier" })?.submenu {
            for item in file.items where item.action != nil && item.action != #selector(NSWindow.performClose(_:)) {
                let target = NSApp.target(forAction: item.action!, to: item.target, from: item)
                lines.append("MENU « \(item.title) » : cible contrôleur = \((target as AnyObject?) === self), actif = \(validateMenuItem(item))")
            }
        }
        lines.append("EXPORT_ACTIF: \(exportButton.isEnabled)")
        func f(_ v: NSView) -> String {
            let r = v.convert(v.bounds, to: nil)
            return "x=\(Int(r.minX)) y=\(Int(r.minY)) l=\(Int(r.width)) h=\(Int(r.height))\(v.isHidden ? " masqué" : "")"
        }
        lines.append("CADRES: bouton Ouvrir \(f(openButton)) ; statut \(f(statusLabel)) ; total \(f(totalLabel)) ; apparence \(window.effectiveAppearance.name.rawValue)")
        for (label, table) in [("SDA", sdaTable), ("ERREURS", errorTable)] {
            let h = table.headerView
            let frame = h.map { $0.convert($0.bounds, to: nil) } ?? .zero
            lines.append("EN_TETES_\(label): [" + table.tableColumns.map { $0.headerCell.stringValue }.joined(separator: " | ")
                         + "] vue=\(h != nil) masquée=\(h?.isHidden ?? true) dans_fenêtre=\(h?.window != nil) "
                         + "cadre=\(Int(frame.minX)),\(Int(frame.minY)) \(Int(frame.width))x\(Int(frame.height))")
        }
        lines.append("TABLE_SDA_LIGNES: \(sdaTable.numberOfRows)")
        for r in sdaSource.rows { lines.append("  " + r.joined(separator: " | ")) }
        lines.append(totalLabel.stringValue)
        lines.append("TABLE_ERREURS_LIGNES: \(errorTable.numberOfRows)")
        for r in errorSource.rows { lines.append("  " + r.joined(separator: " | ")) }
        return lines.joined(separator: "\n") + "\n"
    }
}

/// Auto-test de l'interface : si JOURNAL_APPELS_SELFTEST=<fichier> est défini, l'état affiché
/// est écrit dans ce fichier après chaque analyse ; JOURNAL_APPELS_SELFTEST_QUIT=1 quitte ensuite.
enum SelfTest {
    static func dump(_ c: MainController) {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["JOURNAL_APPELS_SELFTEST"], !path.isEmpty else { return }
        try? Data(c.snapshot.utf8).write(to: URL(fileURLWithPath: path))
        if let png = env["JOURNAL_APPELS_SELFTEST_PNG"], !png.isEmpty { c.renderWindow(to: png) }
        if env["JOURNAL_APPELS_SELFTEST_QUIT"] == "1" {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { NSApp.terminate(nil) }
        }
    }
}
