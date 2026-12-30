//
//  PermissionCenter.swift
//  VoiceAction
//
//  État TCC des 6 autorisations macOS requises par le cycle vocal complet :
//    capture → décision → clic → écoute clavier → micro → transcription.
//
//  Chaque request() passe par l'API Apple officielle qui inscrit le bundle
//  lui-même dans Réglages Système. Règle terrain 18/09/2026 : JAMAIS de
//  bouton « + » manuel dans Réglages (inscription TCC peu fiable).
//
//  Sous macOS 26, ListenEvent/PostEvent sont des permissions distinctes
//  d'Accessibility (vérifié via tccutil + CGPreflight* du SDK 26.5).
//

import AppKit
import AVFoundation
import ApplicationServices
import CoreGraphics
import Observation
import Speech

// MARK: - Catalogue

/// Les 6 permissions macOS nécessaires au fonctionnement complet.
enum AppPermission: String, CaseIterable {
    case screenRecording
    case accessibility
    case listenEvents
    case postEvents
    case microphone
    case speechRecognition

    var title: String {
        switch self {
        case .screenRecording: return "Enregistrement de l'écran"
        case .accessibility: return "Accessibilité"
        case .listenEvents: return "Écoute d'événements"
        case .postEvents: return "Émission d'événements"
        case .microphone: return "Microphone"
        case .speechRecognition: return "Reconnaissance vocale"
        }
    }

    var usage: String {
        switch self {
        case .screenRecording: return "Capture de la fenêtre active pour l'analyse visuelle"
        case .accessibility: return "Clic synthétique aux coordonnées calculées"
        case .listenEvents: return "Détection de la touche push-to-talk (⌘ droit / Fn)"
        case .postEvents: return "Envoi du clic autorisé après confirmation"
        case .microphone: return "Enregistrement de la consigne vocale"
        case .speechRecognition: return "Transcription on-device de la consigne"
        }
    }

    /// Panneau Réglages Système correspondant (lien profond).
    var settingsAnchor: String {
        switch self {
        case .screenRecording: return "Privacy_ScreenCapture"
        case .accessibility: return "Privacy_Accessibility"
        case .listenEvents: return "Privacy_ListenEvent"
        case .postEvents: return "Privacy_PostEvent"
        case .microphone: return "Privacy_Microphone"
        case .speechRecognition: return "Privacy_SpeechRecognition"
        }
    }

    /// true = request() déclenche un prompt système qui répond de lui-même ;
    /// false = macOS ne peut qu'ouvrir le panneau Réglages (toggle manuel).
    var isPromptable: Bool {
        switch self {
        case .accessibility, .microphone, .speechRecognition: return true
        case .screenRecording, .listenEvents, .postEvents: return false
        }
    }
}

// MARK: - Centre

@MainActor
@Observable
final class PermissionCenter {

    /// Statut courant, rafraîchi au démarrage + par le polling + après chaque request.
    private(set) var statuses: [AppPermission: Bool] = [:]
    private var monitorTask: Task<Void, Never>?

    // MARK: Propriétés dérivées (compat ActionEngineStore)

    var allGranted: Bool { AppPermission.allCases.allSatisfy { statuses[$0] == true } }
    var screenRecording: Bool { statuses[.screenRecording] == true }
    var accessibility: Bool { statuses[.accessibility] == true }
    var microphone: Bool { statuses[.microphone] == true }
    var speechRecognition: Bool { statuses[.speechRecognition] == true }

    var grantedCount: Int { AppPermission.allCases.filter { statuses[$0] == true }.count }

    // MARK: Cycle de vie

    init() { refresh() }

    /// Polling léger : détecte un toggle actionné dans Réglages Système.
    /// La boucle s'arrête d'elle-même quand le centre est désalloué ([weak self]).
    func startMonitoring() {
        guard monitorTask == nil else { return }
        monitorTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1.5))
                guard let self else { break }
                self.refresh()
            }
        }
    }

    func refresh() {
        for permission in AppPermission.allCases {
            statuses[permission] = Self.check(permission)
        }
    }

    func isGranted(_ permission: AppPermission) -> Bool {
        statuses[permission] == true
    }

    // MARK: Requêtes

    /// Déclenche le prompt système officiel quand il existe.
    /// - Pour micro / reconnaissance vocale : réponse asynchrone → le
    ///   polling `startMonitoring()` mettra le statut à jour.
    /// - Pour les permissions « Réglages » (écran, écoute, émission) :
    ///   macOS ouvre le panneau correspondant, l'utilisateur y active le toggle.
    func request(_ permission: AppPermission) {
        switch permission {
        case .screenRecording:
            if !CGPreflightScreenCaptureAccess() { CGRequestScreenCaptureAccess() }

        case .accessibility:
            // Prompt natif : l'app s'inscrit elle-même dans la liste.
            let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)

        case .listenEvents:
            if !CGPreflightListenEventAccess() { CGRequestListenEventAccess() }

        case .postEvents:
            if !CGPreflightPostEventAccess() { CGRequestPostEventAccess() }

        case .microphone:
            // @Sendable explicite : sans lui, la closure hérite de l'isolation
            // @MainActor et TCC la rappelle sur une queue d'arrière-plan →
            // dispatch_assert_queue_fail (crash macOS 26, cf. .ips 22:19).
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }

        case .speechRecognition:
            SFSpeechRecognizer.requestAuthorization { @Sendable [weak self] _ in
                Task { @MainActor in self?.refresh() }
            }
        }
        refresh()
    }

    /// Ouvre le panneau Réglages Système de la permission (fallback ou
    /// raccourci pour actionner le toggle manuellement).
    func openSettings(for permission: AppPermission) {
        let url = URL(
            string: "x-apple.systempreferences:com.apple.preference.security?\(permission.settingsAnchor)"
        )
        if let url { NSWorkspace.shared.open(url) }
    }

    // MARK: - Vérification

    /// Statut pur, sans effet de bord (preflight uniquement, jamais de prompt).
    private static func check(_ permission: AppPermission) -> Bool {
        switch permission {
        case .screenRecording:
            return CGPreflightScreenCaptureAccess()
        case .accessibility:
            let options = ["AXTrustedCheckOptionPrompt": false] as CFDictionary
            return AXIsProcessTrustedWithOptions(options)
        case .listenEvents:
            return CGPreflightListenEventAccess()
        case .postEvents:
            return CGPreflightPostEventAccess()
        case .microphone:
            return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speechRecognition:
            return SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }
}
