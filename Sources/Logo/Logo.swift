import CoreGraphics
import Foundation
import ImageIO

/// Logo original de l'application : un combiné téléphonique et trois barres de comptage
/// sur un carré arrondi au format des icônes macOS. Dessiné par code (CoreGraphics),
/// partagé par le générateur d'icône (Tools/make-icon.swift) et par la fenêtre.
public enum Logo {
    static func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: a)
    }

    /// Dessine le logo dans un carré `side` × `side` (origine en bas à gauche).
    /// `small` : variante simplifiée et plus épaisse pour les tailles ≤ 32 px.
    public static func draw(in ctx: CGContext, side: CGFloat, small: Bool = false) {
        ctx.saveGState()
        // Les ombres CoreGraphics ignorent l'échelle courante : on les met à l'échelle à la main.
        let k = side / 1024
        ctx.scaleBy(x: k, y: k)
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)

        // Carré arrondi (grille macOS : 824 px de contenu sur 1024), ombre douce.
        let inset: CGFloat = small ? 40 : 100
        let tile = CGRect(x: inset, y: inset, width: 1024 - 2 * inset, height: 1024 - 2 * inset)
        let radius = tile.width * 0.225
        let tilePath = CGPath(roundedRect: tile, cornerWidth: radius, cornerHeight: radius, transform: nil)
        if !small {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -14 * k), blur: 28 * k, color: rgb(0x000000, 0.35))
            ctx.addPath(tilePath); ctx.setFillColor(rgb(0x3B6CF6)); ctx.fillPath()
            ctx.restoreGState()
        }
        ctx.saveGState()
        ctx.addPath(tilePath); ctx.clip()
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        if let g = CGGradient(colorsSpace: space, colors: [rgb(0x22C3EE), rgb(0x3B6CF6), rgb(0x7C3AED)] as CFArray,
                              locations: [0, 0.5, 1]) {
            ctx.drawLinearGradient(g, start: CGPoint(x: tile.minX, y: tile.maxY),
                                   end: CGPoint(x: tile.maxX, y: tile.minY), options: [])
        }
        // Reflet clair en haut.
        ctx.addEllipse(in: CGRect(x: tile.minX - 120, y: tile.midY + 60, width: tile.width + 240, height: tile.height))
        ctx.setFillColor(rgb(0xFFFFFF, 0.10)); ctx.fillPath()

        // Carte « tableau » blanche en bas à droite, avec trois barres de comptage.
        let card = small ? CGRect(x: 470, y: 120, width: 430, height: 420) : CGRect(x: 500, y: 180, width: 360, height: 360)
        let cardPath = CGPath(roundedRect: card, cornerWidth: 56, cornerHeight: 56, transform: nil)
        ctx.saveGState()
        if !small { ctx.setShadow(offset: CGSize(width: 0, height: -8 * k), blur: 18 * k, color: rgb(0x1E1B4B, 0.35)) }
        ctx.addPath(cardPath); ctx.setFillColor(rgb(0xFFFFFF)); ctx.fillPath()
        ctx.restoreGState()
        let barColors: [UInt32] = [0xFFB020, 0x22C55E, 0xFF4F8B]
        let heights: [CGFloat] = [0.36, 0.60, 0.84]
        let pad: CGFloat = small ? 52 : 50
        let gap: CGFloat = small ? 26 : 26
        let barW = (card.width - 2 * pad - 2 * gap) / 3
        let baseY = card.minY + pad
        let maxH = card.height - 2 * pad
        for i in 0..<3 {
            let r = CGRect(x: card.minX + pad + CGFloat(i) * (barW + gap), y: baseY, width: barW, height: maxH * heights[i])
            ctx.addPath(CGPath(roundedRect: r, cornerWidth: barW * 0.28, cornerHeight: barW * 0.28, transform: nil))
            ctx.setFillColor(rgb(barColors[i])); ctx.fillPath()
        }

        // Combiné téléphonique blanc en haut à gauche (chaque forme remplie à part : pas de trou).
        ctx.saveGState()
        ctx.translateBy(x: small ? 360 : 405, y: small ? 575 : 585)
        ctx.rotate(by: 0.62)
        ctx.scaleBy(x: small ? 1.2 : 1.12, y: small ? 1.2 : 1.12)
        if !small { ctx.setShadow(offset: CGSize(width: 0, height: -10 * k), blur: 20 * k, color: rgb(0x1E1B4B, 0.40)) }
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        ctx.setFillColor(rgb(0xFFFFFF))
        for part in handsetParts() { ctx.addPath(part); ctx.fillPath() }
        ctx.endTransparencyLayer()
        ctx.restoreGState()

        ctx.restoreGState() // clip
        ctx.restoreGState()
    }

    /// Combiné centré sur l'origine : poignée en arc + écouteur et micro arrondis.
    static func handsetParts() -> [CGPath] {
        let r: CGFloat = 185
        let a0: CGFloat = .pi * 0.16, a1: CGFloat = .pi * 0.84
        let handle = CGMutablePath()
        handle.addArc(center: .zero, radius: r, startAngle: a0, endAngle: a1, clockwise: false)
        var parts: [CGPath] = [handle.copy(strokingWithWidth: 84, lineCap: .round, lineJoin: .round, miterLimit: 10)]
        // Écouteur et micro : coussinets alignés sur le rayon, tournés vers l'intérieur de l'arc.
        for a in [a0, a1] {
            let inward: CGFloat = 38
            let c = CGPoint(x: (r - inward) * cos(a), y: (r - inward) * sin(a))
            var t = CGAffineTransform(translationX: c.x, y: c.y).rotated(by: a - .pi / 2)
            parts.append(CGPath(roundedRect: CGRect(x: -92, y: -66, width: 184, height: 132),
                                cornerWidth: 56, cornerHeight: 56, transform: &t))
        }
        return parts
    }

    /// PNG du logo à la taille demandée (en pixels).
    public static func pngData(pixels: Int) -> Data? {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        draw(in: ctx, side: CGFloat(pixels), small: pixels <= 32)
        guard let image = ctx.makeImage() else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
