//
//  ClickExecutorService.swift
//  VoiceAction
//
//  Exécuteur de clic CGEvent. Permission TCC "Accessibilité" requise.
//  C'est la SEULE brique qui agit sur le système — le serveur Python
//  ne clique jamais (contrat de sécurité).
//

import ApplicationServices
import CoreGraphics

enum ClickExecutionError: LocalizedError {
    case targetChanged
    case eventUnavailable
    var errorDescription: String? {
        switch self {
        case .targetChanged: "La fenêtre active a changé — aucun clic effectué."
        case .eventUnavailable: "Impossible de créer l'événement de clic."
        }
    }
}

struct ClickExecutorService: Sendable {

    /// Clic gauche synchrone (move → down → up) aux coordonnées globales CG
    /// (points, origine en haut à gauche du display principal).
    @MainActor
    func click(at globalPoint: CGPoint, validate: @escaping @MainActor () throws -> Void) async throws {
        let source = CGEventSource(stateID: .combinedSessionState)

        func event(_ type: CGEventType) -> CGEvent? {
            CGEvent(
                mouseEventSource: source,
                mouseType: type,
                mouseCursorPosition: globalPoint,
                mouseButton: .left
            )
        }

        guard let move = event(.mouseMoved), let down = event(.leftMouseDown),
              let up = event(.leftMouseUp) else { throw ClickExecutionError.eventUnavailable }
        try validate()
        move.postSynthetic(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(60))
        try validate()
        down.postSynthetic(tap: .cghidEventTap)
        // Toujours relâcher le bouton, même si l'arrêt survient pendant l'appui.
        defer { up.postSynthetic(tap: .cghidEventTap) }
        try await Task.sleep(for: .milliseconds(70))
    }
}
