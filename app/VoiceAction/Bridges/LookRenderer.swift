//
//  LookRenderer.swift
//  VoiceAction
//
//  La porte « regarder » (étape 1 du plan, banc des yeux du 06/12, docs/capacites-ana.md) : les yeux d'Ana choisissent le
//  bon contrôle 91 fois sur 93 quand chaque contrôle porte un NUMÉRO sur l'image, contre 74 sur 93 quand ils donnent un
//  point ; une image Retina coûte près de 4 fois plus pour rien. Donc : la capture de la fenêtre est RÉDUITE à sa taille
//  en points, chaque contrôle de la scène y est encadré et numéroté en rouge avec SON numéro de scène, et l'IA répond par
//  ce numéro (puis `act` avec target « #N »). Jamais de clic à un point. La capture n'est pas gardée.
//

import AppKit
import Foundation

enum LookRenderer {
    struct Result { let jpeg: Data; let width: Int; let height: Int }

    /// Réduit la capture à la taille de la fenêtre en points et pose les numéros. `marks` : numéro de scène et cadre du
    /// contrôle en coordonnées d'écran (celles de l'accessibilité, origine en haut à gauche), comme `windowFrame`.
    static func annotate(png: Data, windowFrame: CGRect, marks: [(n: Int, frame: CGRect)], quality: Double = 0.8,
                         maxBytes: Int = 2_500_000) -> Result? {
        guard let source = NSBitmapImageRep(data: png)?.cgImage, windowFrame.width >= 1, windowFrame.height >= 1 else { return nil }
        let width = Int(windowFrame.width.rounded()), height = Int(windowFrame.height.rounded())
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        rep.size = NSSize(width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        context.cgContext.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
        let font = NSFont.boldSystemFont(ofSize: 11)
        for mark in marks {
            // écran (haut à gauche) → image (bas à gauche)
            let x = mark.frame.minX - windowFrame.minX, top = mark.frame.minY - windowFrame.minY
            let box = CGRect(x: x, y: CGFloat(height) - top - mark.frame.height, width: mark.frame.width, height: mark.frame.height)
            guard box.intersects(CGRect(x: 0, y: 0, width: width, height: height)), box.width >= 2, box.height >= 2 else { continue }
            NSColor.systemRed.setStroke()
            let path = NSBezierPath(rect: box.insetBy(dx: -1, dy: -1)); path.lineWidth = 1.5; path.stroke()
            let label = NSAttributedString(string: " \(mark.n) ", attributes: [.font: font, .foregroundColor: NSColor.white])
            let size = label.size()
            let tag = CGRect(x: max(0, box.minX - 1), y: min(CGFloat(height) - size.height, box.maxY - size.height + 1), width: size.width, height: size.height)
            NSColor.systemRed.setFill(); tag.fill()
            label.draw(at: tag.origin)
        }
        // la porte d'Ana lit au plus 4 Mo par réponse (base64 compris) : la qualité baisse plutôt que de couper l'image
        for q in [quality, 0.6, 0.45, 0.3] {
            if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: q]), jpeg.count <= maxBytes {
                return Result(jpeg: jpeg, width: width, height: height)
            }
        }
        return nil
    }
}
