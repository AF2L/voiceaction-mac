//
//  FrontmostAppService.swift
//  VoiceAction
//
//  App active + titre de fenêtre = clé du cache (app_id, window_title).
//  Le titre vient de CGWindowListCopyWindowInfo (kCGWindowName), couvert
//  par la permission « Enregistrement d'écran » déjà requise pour capturer.
//

import AppKit
import CoreGraphics

struct FrontmostAppInfo: Sendable, Equatable {
    let bundleID: String
    let name: String
    let windowTitle: String
    var windowID: CGWindowID? = nil
    var windowBounds: CGRect? = nil

    static let unknown = FrontmostAppInfo(bundleID: "unknown", name: "", windowTitle: "")
}

@MainActor
final class FrontmostAppService {

    /// À appeler AVANT que l'UI de VoiceAction prenne le focus
    /// (sinon frontmostApplication = VoiceAction elle-même).
    func snapshot() -> FrontmostAppInfo {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return .unknown
        }
        let bundleID = app.bundleIdentifier ?? "unknown"
        let name = app.localizedName ?? bundleID
        let window = Self.frontmostWindow(pid: app.processIdentifier)
        return FrontmostAppInfo(bundleID: bundleID, name: name, windowTitle: window?.title ?? "",
                                windowID: window?.id, windowBounds: window?.bounds)
    }

    /// Attend que l'app `expectedBundleID` devienne réellement l'app active
    /// (jusqu'à `timeout` secondes), PUIS capture son snapshot.
    ///
    /// Multi-écrans / multi-étapes (19/09) : après « ouvre Notes », un timer
    /// fixe de 600 ms capturait encore l'app précédente (lancement à froid
    /// = 2-4 s d'activation). La vérité terrain, c'est NSWorkspace —
    /// pas une horloge.
    ///
    /// GARDE-FOU 19/09 (clic dans le vent) : timeout SANS activation → nil.
    /// L'appelant doit ÉCHOUER, jamais capturer l'app active de substitution :
    /// l'ancien comportement dégradé enchaînait le pipeline sur la mauvaise
    /// app et le modèle cliquait dedans.
    func snapshot(waitingFor expectedBundleID: String, timeout: TimeInterval, onWait: ((TimeInterval) -> Void)? = nil) async -> FrontmostAppInfo? {
        let deadline = Date().addingTimeInterval(timeout)
        var waited: TimeInterval = 0
        while Date() < deadline {
            guard !Task.isCancelled else { return nil }
            if let app = NSWorkspace.shared.frontmostApplication,
               app.bundleIdentifier == expectedBundleID {
                if waited > 0.3, let onWait { onWait(waited) }
                return snapshot()
            }
            try? await Task.sleep(for: .milliseconds(150))
            waited += 0.15
        }
        onWait?(timeout)
        return nil
    }

    /// Première fenêtre normale dans l'ordre frontal fourni par WindowServer.
    private static func frontmostWindow(pid: pid_t) -> (title: String, id: CGWindowID, bounds: CGRect)? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? Int,
                  owner == Int(pid), window[kCGWindowLayer as String] as? Int == 0,
                  let id = window[kCGWindowNumber as String] as? CGWindowID,
                  let rawBounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: rawBounds),
                  bounds.width > 1, bounds.height > 1 else { continue }
            return (window[kCGWindowName as String] as? String ?? "", id, bounds)
        }
        return nil
    }
}
