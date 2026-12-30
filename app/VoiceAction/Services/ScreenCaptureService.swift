//
//  ScreenCaptureService.swift
//  VoiceAction
//
//  Capture d'écran via ScreenCaptureKit (macOS 14+). Permission TCC
//  "Enregistrement d'écran" requise — préflight explicite avant usage.
//

import AppKit
import CoreGraphics
import ScreenCaptureKit

// MARK: - Capture

/// Capture d'un écran : PNG + géométrie nécessaire pour convertir
/// les coordonnées image (pixels) en coordonnées globales CG (points).
struct ScreenCapture: Sendable, Equatable {
    let png: Data
    let pixelWidth: Int
    let pixelHeight: Int
    /// Origine de l'écran dans l'espace global CG (origine en haut à gauche).
    let originX: CGFloat
    let originY: CGFloat
    /// pixels / points (2.0 sur écran Retina).
    let scale: CGFloat

    /// Convertit un point image (pixels, origine haut-gauche) en point
    /// global CGEvent (points, origine haut-gauche du display principal).
    func globalPoint(imageX: Int, imageY: Int) -> CGPoint {
        CGPoint(
            x: originX + CGFloat(imageX) / scale,
            y: originY + CGFloat(imageY) / scale
        )
    }
}

// MARK: - Erreurs

enum CaptureError: LocalizedError {
    case screenRecordingDenied
    case noDisplay
    case pngEncoding
    case frontmostWindowNotFound(String)

    var errorDescription: String? {
        switch self {
        case .frontmostWindowNotFound(let name):
            "\(name) n'a aucune fenêtre visible — je ne clique pas au hasard dans une autre app. Assure-toi que sa fenêtre est affichée puis réessaie."
        case .screenRecordingDenied:
            "Permission « Enregistrement d'écran » manquante. Réglages → Confidentialité et sécurité → Enregistrement d'écran."
        case .noDisplay:
            "Aucun écran disponible pour la capture."
        case .pngEncoding:
            "Impossible d'encoder la capture en PNG."
        }
    }
}

// MARK: - Service

/// Stateless : chaque capture est indépendante.
final class ScreenCaptureService: Sendable {

    static func isScreenRecordingAuthorized() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    /// Capture la fenêtre de l'app active (multi-écrans OK) : le modèle ne voit
    /// QUE la fenêtre cible — les autres apps/écrans sont hors champ par design.
    /// Fallback : display principal si la fenêtre est introuvable (process sans
    /// fenêtre SC, owningApplication nil…).
    func captureFrontmostWindow(matching app: FrontmostAppInfo) async throws -> ScreenCapture {
        guard Self.isScreenRecordingAuthorized() else {
            throw CaptureError.screenRecordingDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)

        if let window = Self.bestWindow(app: app, in: content) {
            return try await capture(window: window, displays: content.displays)
        }
        // GARDE-FOU 19/09 (clic dans le vent) : pas de fenêtre visible pour
        // l'app active (lancée sans fenêtre, réduite, masquée) → ÉCHEC explicite.
        // L'ancien fallback plein écran capturait L'AUTRE app ouverte et le
        // modèle cliquait dedans. Un plein écran n'est jamais une cible sûre.
        throw CaptureError.frontmostWindowNotFound(app.name)
    }

    /// La porte « regarder » : la fenêtre de cette app dont le cadre est celui de la scène lue (une seule, sinon refus).
    func captureWindow(bundleID: String, frame: CGRect) async throws -> ScreenCapture {
        guard Self.isScreenRecordingAuthorized() else { throw CaptureError.screenRecordingDenied }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let windows = content.windows.filter {
            $0.owningApplication?.bundleIdentifier == bundleID && $0.windowLayer == 0 && DesktopWindowGeometry.matches(frame, $0.frame)
        }
        guard windows.count == 1, let window = windows.first else { throw CaptureError.frontmostWindowNotFound(bundleID) }
        return try await capture(window: window, displays: content.displays)
    }

    /// Fenêtre exacte observée au premier plan : jamais la plus grande par défaut.
    private static func bestWindow(app: FrontmostAppInfo, in content: SCShareableContent) -> SCWindow? {
        guard let windowID = app.windowID else { return nil }
        return content.windows
            .filter {
                $0.owningApplication?.bundleIdentifier == app.bundleID
                    && $0.windowID == windowID
                    && $0.windowLayer == 0
                    && $0.frame.width > 1 && $0.frame.height > 1
            }
            .max { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
    }

    /// Capture d'une fenêtre seule → image = contenu de la fenêtre.
    /// origin = origine de la fenêtre dans l'espace global (top-left),
    /// scale recalculé sur l'image réellement retournée (source de vérité).
    private func capture(window: SCWindow, displays: [SCDisplay]) async throws -> ScreenCapture {
        let frame = window.frame

        // Scale du display contenant la fenêtre (Retina : pixels / points).
        let center = CGPoint(x: frame.midX, y: frame.midY)
        let cgDisplayID = displays
            .first { $0.frame.contains(center) }?
            .displayID ?? CGMainDisplayID()
        let displayPixelWidth = CGDisplayPixelsWide(cgDisplayID)
        let displayPointWidth = CGDisplayBounds(cgDisplayID).width
        let displayScale = displayPointWidth > 0 ? CGFloat(displayPixelWidth) / displayPointWidth : 2

        let configuration = SCStreamConfiguration()
        configuration.width = max(1, Int((frame.width * displayScale).rounded()))
        configuration.height = max(1, Int((frame.height * displayScale).rounded()))
        configuration.showsCursor = false
        configuration.captureResolution = .best
        configuration.ignoreShadowsSingleWindow = true

        let filter = SCContentFilter(desktopIndependentWindow: window)
        let image: CGImage
        if #available(macOS 26.0, *) {
            // Les popovers et feuilles appartiennent à la fenêtre commandée.
            // L'API de capture dédiée les inclut explicitement ; conserver
            // les mêmes dimensions et le même cadrage pour le ciblage AX.
            let screenshot = SCScreenshotConfiguration()
            screenshot.width = configuration.width; screenshot.height = configuration.height
            screenshot.showsCursor = false; screenshot.ignoreShadows = true
            screenshot.includeChildWindows = true; screenshot.ignoreClipping = false
            screenshot.dynamicRange = .sdr
            let output = try await SCScreenshotManager.captureScreenshot(contentFilter: filter, configuration: screenshot)
            guard let captured = output.sdrImage else { throw CaptureError.pngEncoding }
            image = captured
        } else {
            image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        }
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CaptureError.pngEncoding
        }
        guard frame.width > 0, image.width > 0 else {
            throw CaptureError.noDisplay
        }

        return ScreenCapture(
            png: png,
            pixelWidth: image.width,
            pixelHeight: image.height,
            originX: frame.minX,
            originY: frame.minY,
            scale: CGFloat(image.width) / frame.width
        )
    }

    /// FALLBACK — capture le display principal (origine 0,0 de l'espace global).
    /// Pleine surface : ne gère ni le multi-écran ni les apps encombrées.
    /// Utilisé seulement si la fenêtre active est introuvable via ScreenCaptureKit.
    func captureMainDisplay() async throws -> ScreenCapture {
        guard Self.isScreenRecordingAuthorized() else {
            throw CaptureError.screenRecordingDenied
        }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else {
            throw CaptureError.noDisplay
        }

        let cgDisplayID = CGDirectDisplayID(display.displayID)
        let bounds = CGDisplayBounds(cgDisplayID)
        let pixelWidth = CGDisplayPixelsWide(cgDisplayID)
        let pixelHeight = CGDisplayPixelsHigh(cgDisplayID)
        guard bounds.width > 0, pixelWidth > 0, pixelHeight > 0 else {
            throw CaptureError.noDisplay
        }
        let scale = CGFloat(pixelWidth) / bounds.width

        let filter = SCContentFilter(display: display, excludingWindows: [])
        let configuration = SCStreamConfiguration()
        configuration.width = pixelWidth
        configuration.height = pixelHeight
        configuration.showsCursor = false
        configuration.captureResolution = .best

        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let bitmap = NSBitmapImageRep(cgImage: image)
        guard let png = bitmap.representation(using: .png, properties: [:]) else {
            throw CaptureError.pngEncoding
        }

        return ScreenCapture(
            png: png,
            pixelWidth: image.width,
            pixelHeight: image.height,
            originX: bounds.minX,
            originY: bounds.minY,
            scale: scale
        )
    }
}
