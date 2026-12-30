//
//  HUDViewController.swift
//  VoiceAction
//
//  HUD flottant 100 % AppKit — affiche l'avancement sans jamais voler le focus.
//  SwiftUI interdit ici (bug dispatch gestes macOS 26, cf. VoiceActionApp.swift).
//

import AppKit
import Observation

// MARK: - Contrôleur HUD

@MainActor
final class HUDViewController: NSViewController {

    private let stack = NSStackView()
    private let phaseIcon = NSTextField(labelWithString: "")
    private let phaseLabel = NSTextField(wrappingLabelWithString: "")
    private let detailLabel = NSTextField(wrappingLabelWithString: "")
    private let actionStack = NSStackView()

    // Boutons de confirmation (cachés hors confirmation)
    private let confirmButton = NSButton(title: "Confirmer", target: nil, action: nil)
    private let cancelButton = NSButton(title: "Annuler", target: nil, action: nil)

    weak var engineRef: ActionEngineStore?

    static let width: CGFloat = 280

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: Self.width, height: 56))

        // Fond vitré arrondi, discret : une ligne quand tout va bien, plus haut seulement s'il faut lire ou valider
        let visual = NSVisualEffectView()
        visual.material = .hudWindow
        visual.state = .active
        visual.wantsLayer = true
        visual.layer?.cornerRadius = 12
        visual.layer?.masksToBounds = true
        visual.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(visual)

        phaseIcon.font = NSFont.systemFont(ofSize: 16)
        phaseIcon.setContentHuggingPriority(.required, for: .horizontal)
        phaseLabel.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        phaseLabel.textColor = .labelColor
        phaseLabel.maximumNumberOfLines = 2
        detailLabel.font = NSFont.systemFont(ofSize: 11)
        detailLabel.textColor = .secondaryLabelColor
        detailLabel.maximumNumberOfLines = 3
        let textWidth = Self.width - 12 - 22 - 8 - 12
        phaseLabel.preferredMaxLayoutWidth = textWidth
        detailLabel.preferredMaxLayoutWidth = textWidth

        actionStack.orientation = .horizontal
        actionStack.spacing = 8

        confirmButton.bezelStyle = .rounded
        confirmButton.controlSize = .small
        confirmButton.keyEquivalent = "\r"
        confirmButton.target = self
        confirmButton.action = #selector(confirmTapped)

        cancelButton.bezelStyle = .rounded
        cancelButton.controlSize = .small
        cancelButton.keyEquivalent = "\u{1b}"
        cancelButton.target = self
        cancelButton.action = #selector(cancelTapped)

        actionStack.addArrangedSubview(confirmButton)
        actionStack.addArrangedSubview(cancelButton)

        let texts = NSStackView(views: [phaseLabel, detailLabel, actionStack])
        texts.orientation = .vertical
        texts.alignment = .leading
        texts.spacing = 3
        stack.orientation = .horizontal
        stack.alignment = .top
        stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.addArrangedSubview(phaseIcon)
        stack.addArrangedSubview(texts)
        container.addSubview(stack)

        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: Self.width),
            visual.topAnchor.constraint(equalTo: container.topAnchor),
            visual.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            visual.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            visual.trailingAnchor.constraint(equalTo: container.trailingAnchor),

            stack.topAnchor.constraint(equalTo: container.topAnchor, constant: 10),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -10),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -12),
            phaseIcon.widthAnchor.constraint(equalToConstant: 22),
        ])

        view = container
    }

    /// Applique l'état du moteur (appelé par le delegate à chaque changement).
    func apply(engine: ActionEngineStore) {
        engineRef = engine

        // Multi-étapes : préfixe « Étape i/n » sur toutes les lignes du HUD
        // tant qu'une chaîne est active.
        let stepPrefix: String
        if engine.stepPlan.count > 1 {
            stepPrefix = "Étape \(engine.currentStepIndex + 1)/\(engine.stepPlan.count) — "
        } else {
            stepPrefix = ""
        }

        let icon: String
        let title: String
        let detail: String

        switch engine.voice.phase {
        case .listening:
            icon = "🎙️"
            title = "J'écoute…"
            detail = engine.voice.partialText.isEmpty
                ? "Parle — la fin de ta consigne est détectée automatiquement"
                : "« \(engine.voice.partialText) »"
        case .requestingPermission:
            icon = "🎙️"
            title = "Préparation du micro…"
            detail = ""
        case .finishing:
            icon = "⏳"
            title = "Transcription…"
            detail = engine.voice.partialText
        case .idle:
            switch engine.phase {
            case .idle:
                icon = "✅"
                title = "Prêt"
                detail = ""
            case .capturing:
                icon = "📸"; title = "Capture de l'écran…"; detail = ""
            case .resolving:
                icon = "🧠"; title = "Résolution (vision locale)…"
                detail = "« \(engine.instruction) »"
            case .awaitingConfirmation(let x, let y):
                icon = "✋"
                title = "Clic proposé : (\(x), \(y))"
                detail = "Sur \(engine.frontmostName)"
            case .awaitingLaunchConfirmation(let match):
                icon = "🚀"
                title = "Ouvrir \(match.name) ?"
                detail = ""
            case .awaitingQuitConfirmation(let match):
                icon = "🚪"
                title = "Fermer \(match.name) ?"
                detail = ""
            case .launching:
                icon = "🚀"; title = "Lancement…"; detail = ""
            case .clicking:
                icon = "🖱️"; title = "Clic en cours…"; detail = ""
            case .verifying:
                icon = "🔍"; title = "Vérification…"; detail = ""
            case .awaitingTarget(let question):
                icon = "❓"; title = "Quelle cible ?"; detail = question
            case .completed(let message):
                icon = "✅"; title = message; detail = ""
            case .failed(let message):
                icon = "❌"; title = "Échec"; detail = message
            }
        }

        phaseIcon.stringValue = icon
        phaseLabel.stringValue = stepPrefix + title
        detailLabel.stringValue = detail
        detailLabel.isHidden = detail.isEmpty

        // Boutons visibles uniquement en confirmation
        let confirming = engine.phase.isAwaitingConfirmationPhase
        actionStack.isHidden = !confirming
        confirmButton.title = confirmTitle(engine.phase)
        confirmButton.action = confirming ? #selector(confirmTapped) : nil
    }

    private func confirmTitle(_ phase: ActionEngineStore.Phase) -> String {
        switch phase {
        case .awaitingConfirmation: "Clic !"
        case .awaitingLaunchConfirmation: "Ouvrir"
        case .awaitingQuitConfirmation: "Fermer"
        default: "Confirmer"
        }
    }

    @objc private func confirmTapped() {
        guard let engine = engineRef else { return }
        switch engine.phase {
        case .awaitingConfirmation:
            Task { await engine.confirmClick() }
        case .awaitingLaunchConfirmation:
            Task { await engine.confirmLaunch() }
        case .awaitingQuitConfirmation:
            Task { await engine.confirmQuit() }
        default: break
        }
    }

    @objc private func cancelTapped() {
        engineRef?.cancel()
    }
}
