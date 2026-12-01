import AppKit

/// Bandeau d'avertissement : fond et bordure orange, icône, nombre d'avertissements,
/// texte complet sélectionnable, défilant au-delà de ~9 lignes (pas besoin d'agrandir la fenêtre).
/// Quand le texte dépasse, l'ascenseur reste affiché et le titre invite à faire défiler : rien n'est masqué sans indice.
final class WarningBanner: NSView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")
    private let scroll = NSTextView.scrollableTextView()
    private var textView: NSTextView { scroll.documentView as! NSTextView }
    private var textHeight: NSLayoutConstraint!
    private let maxTextHeight: CGFloat = 150

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.borderWidth = 1.5

        if let img = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: "Avertissement") {
            icon.image = img
        }
        icon.contentTintColor = .systemOrange
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 20, weight: .semibold)
        title.font = NSFont.boldSystemFont(ofSize: 13)
        title.isSelectable = true

        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true          // affiché dès que le texte dépasse…
        scroll.scrollerStyle = .legacy             // … et en permanence (pas d'ascenseur fantôme qui disparaît)
        scroll.borderType = .noBorder
        textView.isEditable = false
        textView.isSelectable = true
        textView.drawsBackground = false
        textView.font = NSFont.systemFont(ofSize: 12.5)
        textView.textContainerInset = NSSize(width: 0, height: 2)
        textView.textContainer?.lineFragmentPadding = 0

        for v in [icon, title, scroll] as [NSView] {
            v.translatesAutoresizingMaskIntoConstraints = false
            addSubview(v)
        }
        textHeight = scroll.heightAnchor.constraint(equalToConstant: 40)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            icon.widthAnchor.constraint(equalToConstant: 24),
            icon.heightAnchor.constraint(equalToConstant: 22),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            title.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            scroll.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            scroll.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 4),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            textHeight,
        ])
    }
    required init?(coder: NSCoder) { fatalError("non utilisé") }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() {
        layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(0.14).cgColor
        layer?.borderColor = NSColor.systemOrange.cgColor
    }

    var text: String { textView.string }
    var heading: String { title.stringValue }
    private(set) var isOverflowing = false
    var scrollerVisible: Bool { !(scroll.verticalScroller?.isHidden ?? true) && scroll.hasVerticalScroller }
    /// Description de l'ascenseur pour l'auto-test (cadre dans la fenêtre, style, proportion du curseur).
    var scrollerInfo: String {
        guard let v = scroll.verticalScroller else { return "aucun" }
        let f = v.convert(v.bounds, to: nil)
        return "cadre=\(Int(f.minX)),\(Int(f.minY)) \(Int(f.width))x\(Int(f.height)) style=\(v.scrollerStyle == .legacy ? "permanent" : "superposé") "
            + "curseur=\(String(format: "%.2f", v.knobProportion)) alpha=\(v.alphaValue)"
    }
    private var count = 0

    private func updateTitle() {
        title.stringValue = "\(count) avertissement\(count > 1 ? "s" : "") : à vérifier avant de facturer"
            + (isOverflowing ? " — faites défiler pour tout lire" : "")
    }

    func show(_ warnings: [String]) {
        count = warnings.count
        isOverflowing = false
        updateTitle()
        textView.string = warnings.map { "• " + $0 }.joined(separator: "\n")
        textView.textColor = .labelColor
        needsLayout = true
    }

    // Hauteur du texte recalculée selon la largeur disponible, plafonnée (défilement au-delà).
    override func layout() {
        super.layout()
        // Mesure sur la largeur que prendra le texte (bandeau moins marges, icône et ascenseur),
        // indépendante de l'ordre de mise en page des sous-vues.
        let width = max(50, bounds.width - 52 - 10 - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy))
        let measured = (textView.string as NSString).boundingRect(
            with: NSSize(width: width, height: 100_000), options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: textView.font ?? NSFont.systemFont(ofSize: 12.5)])
        let full = ceil(measured.height) + 8
        let h = min(maxTextHeight, full)
        if (full > maxTextHeight) != isOverflowing {
            isOverflowing = full > maxTextHeight
            updateTitle()
        }
        if abs(textHeight.constant - h) > 1 {
            textHeight.constant = h
            needsLayout = true
        }
    }
}
