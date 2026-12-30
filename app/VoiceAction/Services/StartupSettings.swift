//
//  StartupSettings.swift
//  VoiceAction
//
//  Une app qui reste en marche (07/12/2026, après un redémarrage du Mac où ni VoiceAction ni Ana ne sont revenues) :
//  deux réglages, ÉTEINTS au départ, que seul Alex allume dans la fenêtre (Accueil) :
//  - « Ouvrir VoiceAction au démarrage du Mac » : l'élément d'ouverture de session du Mac (SMAppService), visible et
//    retirable aussi dans Réglages du Mac > Général > Ouverture ;
//  - « Démarrer Ana avec VoiceAction » : quand l'app s'ouvre, Ana démarre (depuis sa copie dans l'app, surveillée).
//  Sous les tests, rien ne touche aux vrais réglages ni à l'ouverture de session du Mac.
//

import Foundation
import ServiceManagement

/// L'ouverture de session du Mac (remplaçable dans les tests).
protocol LoginItemService: AnyObject {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

/// Sous les tests : une ouverture de session factice, jamais celle du Mac.
final class InertLoginItem: LoginItemService {
    var status: SMAppService.Status = .notRegistered
    func register() throws { status = .enabled }
    func unregister() throws { status = .notRegistered }
}

@MainActor
enum StartupSettings {
    static let anaWithAppKey = "VoiceAction.demarrage.anaAvecApp"
    nonisolated(unsafe) static var defaults: UserDefaults = RunContext.underTests ? UserDefaults(suiteName: "VoiceActionTests.demarrage")! : .standard
    nonisolated(unsafe) static var loginItem: LoginItemService = RunContext.underTests ? InertLoginItem() : SMAppService.mainApp

    /// VoiceAction s'ouvre-t-elle à l'ouverture de session ? (« à approuver » : le Mac attend l'accord dans ses réglages)
    static var openAtLogin: Bool { [.enabled, .requiresApproval].contains(loginItem.status) }
    static var needsApproval: Bool { loginItem.status == .requiresApproval }

    /// Allume ou éteint l'ouverture au démarrage. Rend la raison d'un échec, à dire tel quel.
    @discardableResult
    static func setOpenAtLogin(_ on: Bool) -> String? {
        do {
            if on { try loginItem.register() } else { try loginItem.unregister() }
            return nil
        } catch {
            return "Le Mac a refusé : \(error.localizedDescription)"
        }
    }

    static var startAnaWithApp: Bool {
        get { defaults.bool(forKey: anaWithAppKey) }
        set { defaults.set(newValue, forKey: anaWithAppKey) }
    }

    /// Au lancement de l'app : Ana démarre si Alex l'a choisi, si elle est dans l'app et ne tourne pas déjà.
    static func shouldStartAna(bundled: Bool, running: Bool) -> Bool { startAnaWithApp && bundled && !running }
}
