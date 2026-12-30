//
//  ProtectedValidation.swift
//  VoiceAction
//
//  La garde des gestes protégés telle que l'app la donne au pilote (décision D30 d'Alex, 03/12/2026).
//  Un interrupteur allumé ne laisse rien partir seul. Pour chaque geste :
//    1. une petite fenêtre montre TOUT ce qui va se passer : l'app, le bouton, le destinataire, le texte entier ;
//    2. si Alex choisit « Valider », le système lui demande son empreinte (Touch ID) ;
//    3. le pilote relit la fenêtre visée, et ne clique que si rien n'a changé.
//  Un clic simulé peut presser « Valider », jamais donner l'empreinte : c'est elle, la protection.
//
//  La petite fenêtre ne prend pas le premier plan (comme le petit panneau de suivi) : l'app visée reste devant.
//  100 % AppKit (SwiftUI interdit ici, bug dispatch gestes macOS 26).
//

import AppKit
import CoreAudio

/// Le fond de la demande d'accord : un rectangle arrondi plein, avec un liseré.
private final class ValidationBackground: NSView {
    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
        NSColor.windowBackgroundColor.setFill()
        path.fill()
        NSColor.separatorColor.setStroke()
        path.lineWidth = 1
        path.stroke()
    }
}

/// Montre une demande d'accord et attend le choix de l'humain. Une seule demande à la fois.
@MainActor
final class ProtectedValidationPanel: NSObject {
    private var panel: NSPanel?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var expiry: Task<Void, Never>?
    /// Sans réponse au bout de ce temps, la demande est refusée.
    static let patience: Duration = .seconds(600)

    var isShowing: Bool { panel != nil }

    /// Les phrases affichées, dans l'ordre. Séparé de l'affichage pour être testé sans écran.
    static func lines(for request: ProtectedGestureRequest) -> [(title: String, value: String)] {
        let families = request.families.map(\.title).sorted().joined(separator: ", ")
        return [
            ("Geste", "« \(request.control) » dans \(request.app) (\(families))"),
            ("Fenêtre", request.window.isEmpty ? "sans titre" : request.window),
            ("Destinataire", request.recipient.isEmpty ? "non lu dans la fenêtre" : request.recipient),
            ("Texte", request.text.isEmpty ? "aucun texte lu dans la fenêtre" : request.text),
        ]
    }

    func ask(_ request: ProtectedGestureRequest) async -> Bool {
        finish(false)   // une demande plus ancienne restée ouverte est refusée
        let width: CGFloat = 520
        let title = NSTextField(labelWithString: "✋  Ton accord est demandé")
        title.font = NSFont.systemFont(ofSize: 15, weight: .semibold)
        var rows: [NSView] = [title]
        for line in Self.lines(for: request) where line.title != "Texte" {
            let label = NSTextField(wrappingLabelWithString: line.title + " : " + line.value)
            label.font = NSFont.systemFont(ofSize: 12)
            label.isSelectable = true
            label.preferredMaxLayoutWidth = width - 40
            rows.append(label)
        }
        let caption = NSTextField(labelWithString: "Texte prêt à partir, en entier :")
        caption.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        caption.textColor = .secondaryLabelColor
        rows.append(caption)

        let text = NSTextView()
        text.isEditable = false
        text.isSelectable = true
        text.drawsBackground = false
        text.font = NSFont.systemFont(ofSize: 12)
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.string = request.text.isEmpty ? "aucun texte lu dans la fenêtre" : request.text
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.borderType = .lineBorder
        scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        rows.append(scroll)

        let reminder = NSTextField(wrappingLabelWithString: "Vérifie le destinataire et le texte. Rien ne part sans ton empreinte, et ton accord ne vaut que pour ce geste.")
        reminder.font = NSFont.systemFont(ofSize: 11)
        reminder.textColor = .secondaryLabelColor
        reminder.preferredMaxLayoutWidth = width - 40
        rows.append(reminder)

        let refuse = NSButton(title: "Refuser", target: self, action: #selector(refuseTapped))
        refuse.bezelStyle = .rounded
        refuse.identifier = NSUserInterfaceItemIdentifier("accord-refuser")
        let accept = NSButton(title: "Valider avec mon empreinte", target: self, action: #selector(acceptTapped))
        accept.bezelStyle = .rounded
        accept.bezelColor = .controlAccentColor
        accept.identifier = NSUserInterfaceItemIdentifier("accord-valider")
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let buttons = NSStackView(views: [spacer, refuse, accept])
        buttons.orientation = .horizontal
        buttons.spacing = 8
        rows.append(buttons)

        let stack = NSStackView(views: rows)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.edgeInsets = NSEdgeInsets(top: 18, left: 20, bottom: 16, right: 20)
        stack.translatesAutoresizingMaskIntoConstraints = false

        // fond plein, aux couleurs du système : une demande d'accord doit se lire sans effort, en clair comme en sombre
        let background = ValidationBackground()
        background.translatesAutoresizingMaskIntoConstraints = false
        let container = NSView()
        container.addSubview(background)
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: width),
            background.topAnchor.constraint(equalTo: container.topAnchor),
            background.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            background.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            background.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            stack.topAnchor.constraint(equalTo: container.topAnchor),
            stack.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            scroll.widthAnchor.constraint(equalToConstant: width - 40),
            scroll.heightAnchor.constraint(equalToConstant: 150),
            buttons.widthAnchor.constraint(equalToConstant: width - 40),
        ])
        container.layoutSubtreeIfNeeded()
        let size = NSSize(width: width, height: max(260, container.fittingSize.height))

        let window = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        window.contentView = container
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.level = .floating
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let screen = (NSScreen.main ?? NSScreen.screens.first)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        window.setFrame(NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height), display: true)
        window.orderFrontRegardless()
        panel = window

        expiry = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.patience)
            if !Task.isCancelled { self?.finish(false) }
        }
        return await withCheckedContinuation { continuation = $0 }
    }

    @objc func acceptTapped() { finish(true) }
    @objc func refuseTapped() { finish(false) }

    /// Ferme la demande en cours avec cette réponse. Sans demande en cours : ne fait rien.
    func finish(_ accepted: Bool) {
        expiry?.cancel()
        expiry = nil
        panel?.orderOut(nil)
        panel = nil
        continuation?.resume(returning: accepted)
        continuation = nil
    }
}

// MARK: - L'accord à la voix (D31)

/// D31 (décision d'Alex du 04/12/2026, « Ma voix seule ») : quand c'est une IA qui demande d'envoyer, l'app dit
/// elle-même ce qui va partir, puis écoute le micro du Mac. Seule une réponse courte et nette vaut accord.
enum VoiceConfirmation {
    /// Le temps laissé à l'humain pour répondre, une fois la phrase dite.
    static let patience: Duration = .seconds(30)
    /// 11/12 : pour une étape d'achat ou de panier seulement, réglable dans « Tests d'achat » (15 à 90 s) ; un envoi garde 30 s (D31).
    static var purchasePatience: Duration { .seconds(TestIdentity.yesDelaySeconds()) }

    /// Ce que l'app dit : l'app, le destinataire, le texte en entier, puis la question.
    static func phrase(for request: ProtectedGestureRequest) -> String {
        let who = request.recipient.isEmpty ? "" : " à \(request.recipient)"
        return "Envoyer\(who), dans \(request.app), le message : \(request.text). Dis oui pour l'envoyer."
    }

    /// Les réponses qui valent accord : courtes, entières. « oui mais attends », « tu valides ? » ou une phrase
    /// du message lu à voix haute ne valent rien.
    static let yes: Set<String> = ["oui", "oui envoie", "oui envoie le", "oui vas y", "oui c est bon", "oui valide", "oui je valide",
                                   "envoie", "envoie le", "vas y", "valide", "je valide", "c est bon", "ok", "ok envoie", "d accord",
                                   "yes", "send", "send it", "yes send it", "go"]

    /// Mots en minuscules, sans accents ni ponctuation (la dictée ajoute « Oui. » ou « Oui, envoie-le ! »).
    static func normalized(_ heard: String) -> String {
        let folded = heard.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "fr_FR"))
        let spaced = folded.map { $0.isLetter || $0.isNumber ? $0 : " " }
        return String(spaced).split(separator: " ").joined(separator: " ")
    }

    static func isYes(_ heard: String?) -> Bool {
        guard let heard else { return false }
        return yes.contains(normalized(heard))
    }
}

/// Qui joue du son en ce moment, d'après Core Audio (lecture seule). Sert à refuser un « oui » qui pourrait venir
/// d'un haut-parleur : Ana parle par les haut-parleurs, elle ne doit jamais pouvoir valider à la place d'Alex.
enum AudioOutputWatch {
    private static func value<T>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T) -> T? {
        var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var result = initial
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(object, &address, 0, nil, &size, &result) == noErr ? result : nil
    }

    /// Vrai si un autre programme que VoiceAction joue du son. Liste ou programme illisible : on considère que oui
    /// (refus). VoiceAction elle-même est mise sous silence pendant l'écoute (`VoiceFeedbackService.silenced`) : son
    /// micro peut faire tourner son moteur audio, c'est pourquoi elle n'est pas comptée ici.
    static func othersArePlaying() -> Bool {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return true }
        var objects = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &objects) == noErr else { return true }
        let me = ProcessInfo.processInfo.processIdentifier
        return objects.contains { object in
            guard let pid = value(object, kAudioProcessPropertyPID, pid_t(0)) else { return true }
            guard pid != me else { return false }
            return (value(object, kAudioProcessPropertyIsRunningOutput, UInt32(0)) ?? 1) != 0
        }
    }
}

/// Écoute une réponse dans le micro du Mac (reconnaissance sur l'appareil), au plus `patience`.
@MainActor
final class MicrophoneConfirmation {
    private final class Flag { var done = false }

    func listen(for patience: Duration) async -> String? {
        let ear = VoiceInputService()
        let finished = Flag()
        ear.onSilenceEnd = { @MainActor in finished.done = true }
        await ear.start()
        guard ear.phase == .listening else { return nil }
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: patience)
        while !finished.done, clock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        let heard = await ear.stop()
        if ear.phase != .idle { await ear.cancel() }
        return heard
    }
}

/// La garde que l'app donne au pilote : les interrupteurs du trousseau, la petite fenêtre, puis l'empreinte.
@MainActor
final class AppProtectedGate: ProtectedGestureGate {
    private let switches: ProtectedSwitchStore
    private let presence: HumanPresence
    private let log: (String) -> Void
    let panel = ProtectedValidationPanel()
    /// Montre la demande et rend le choix de l'humain. Remplaçable dans les tests (pas d'écran).
    var present: (ProtectedGestureRequest) async -> Bool

    init(switches: ProtectedSwitchStore = ProtectedSwitchStore(), presence: HumanPresence = TouchIDPresence(), log: @escaping (String) -> Void = { _ in }) {
        self.switches = switches
        self.presence = presence
        self.log = log
        let panel = self.panel
        self.present = { await panel.ask($0) }
    }

    /// Lu dans le trousseau à chaque fois : illisible ou absent = rien d'allumé.
    var enabledFamilies: Set<ProtectedFamily> { switches.enabled() }

    // MARK: Accord à la voix (D31)

    /// Ce qu'une IA peut demander à faire valider à la voix : envoyer ou publier, si l'interrupteur est allumé.
    /// D31 : envoyer ; D41 (11/12) : supprimer, payer, donner un accès, toujours avec le « oui » à voix haute.
    var voiceFamilies: Set<ProtectedFamily> { enabledFamilies.intersection([.send, .delete, .pay, .access]) }
    /// Dit la phrase en entier puis attend la fin (remplaçable dans les tests : pas de haut-parleur).
    /// Vrai si la relecture a été dite en entier (sinon : refus, rien ne part).
    var say: (String) async -> Bool = { text in await VoiceFeedbackService().speakInFullAndWait(text) }
    /// Écoute la réponse de l'humain dans le micro (remplaçable dans les tests : pas de micro).
    var hear: (Duration) async -> String? = { patience in await MicrophoneConfirmation().listen(for: patience) }
    /// Un autre programme joue-t-il du son en ce moment ? (remplaçable dans les tests)
    var othersSounding: () -> Bool = { AudioOutputWatch.othersArePlaying() }
    /// Retenir les autres phrases de la voix unique pendant l'écoute du « oui » (Ana), puis les libérer.
    var holdOthers: (Bool) async -> Void = { on in
        if on { await VoiceService.shared.hold(seconds: 45) } else { await VoiceService.shared.release() }
    }
    /// Après la phrase, le temps laissé pour que tout son s'arrête avant d'ouvrir le micro.
    var silenceWait: Duration = .seconds(3)
    /// Pourquoi le dernier accord à la voix a été refusé : redit tel quel par Ana. Jamais de nom ni de texte.
    private(set) var voiceRefusal: String?
    static let soundBefore = "Un autre son joue sur le Mac (musique, vidéo ?) : arrête-le, puis redemande. Rien n'a été envoyé."
    static let soundDuring = "Un autre son a joué pendant que j'écoutais ton « oui » (musique, vidéo ?) : arrête-le, puis redemande. Rien n'a été envoyé."
    /// Le destinataire d'un message à une personne est-il dans les contacts autorisés ? Lecture seule du fichier
    /// d'Ana, comparé avec la même clé qu'elle ; la garde n'écrit jamais dans la liste.
    var allowedRecipient: (String) -> Bool = { name in (try? AllowedContactsStore().load().contains(name)) ?? false }
    /// D32 : pendant le banc d'apprentissage lancé par Alex, les comptes d'essai. Un envoi vers EUX part sans « oui » ;
    /// tout autre destinataire est refusé sans rien demander (Alex n'est peut-être pas là). Nil hors du banc.
    var benchRecipients: TestAccounts?
    /// D32 : vrai pendant TOUT le passage du banc. Tout envoi qui n'est pas le clic d'envoi du banc vers un compte
    /// d'essai est alors refusé sans rien demander (pas de retour à la règle de la voix : Alex n'est peut-être pas là).
    var benchActive = false
    /// Les apps où l'on écrit à une personne : son nom doit être dans la liste.
    static let personalMessaging: Set<String> = [SupportedApplication.whatsapp.name, SupportedApplication.telegram.name]

    func authorizeByVoice(_ request: ProtectedGestureRequest) async -> Bool {
        voiceRefusal = "L'envoi n'est pas autorisé : rien n'a été envoyé."
        let families = request.families.map(\.title).sorted().joined(separator: ", ")
        // le journal ne porte jamais le destinataire ni le texte
        guard !request.families.isEmpty, request.families.isSubset(of: voiceFamilies) else {
            log("Geste protégé demandé par une IA (\(families)) : interrupteur éteint, refusé.")
            voiceRefusal = "L'interrupteur « Envoyer ou publier » est éteint dans VoiceAction : rien n'a été envoyé."
            return false
        }
        guard !request.recipient.isEmpty, !request.text.isEmpty else {
            log("Geste protégé demandé par une IA (\(families)) : destinataire ou texte illisible, refusé sans rien demander.")
            voiceRefusal = "Je ne lis pas à qui part le message ou son texte : rien n'a été envoyé."
            return false
        }
        if benchActive || benchRecipients != nil {
            guard let bench = benchRecipients, request.families == [.send], bench.isTestRecipient(request.recipient, app: request.app) else {
                log("Banc d'apprentissage : un envoi vers un autre destinataire que les comptes d'essai est refusé.")
                voiceRefusal = "Pendant le banc, seuls les comptes d'essai peuvent recevoir un envoi : rien n'a été envoyé."
                return false
            }
            log("Banc d'apprentissage lancé par toi : envoi vers le compte d'essai, sans demander.")
            voiceRefusal = nil
            return true
        }
        if Self.personalMessaging.contains(request.app), !allowedRecipient(request.recipient) {
            log("Geste protégé demandé par une IA dans \(request.app) : destinataire hors des contacts autorisés, refusé sans rien demander.")
            voiceRefusal = "Le nom de cette discussion n'est pas dans ta liste de contacts autorisés : rien n'a été envoyé."
            return false
        }
        log("Geste protégé demandé par une IA (\(families)) dans \(request.app) : je lis le message à voix haute et j'attends ton « oui ».")
        let (granted, refusal) = await listenForYes(question: VoiceConfirmation.phrase(for: request), what: "Geste protégé (\(families))",
                                                     nothing: "rien n'a été envoyé")
        voiceRefusal = refusal
        return granted
    }

    /// D37 : demander à Alex un « oui » à la voix pour autre chose qu'un envoi (une étape d'achat, un banc découverte
    /// demandé par une IA). Mêmes règles que l'envoi : la question dite en entier, le silence avant, aucun autre son
    /// pendant l'écoute, un « oui » net ; une IA ne valide jamais.
    func confirmByVoice(_ question: String, what: String) async -> Bool {
        let (granted, refusal) = await listenForYes(question: question, what: what, nothing: "rien n'a été fait", patience: VoiceConfirmation.purchasePatience)
        voiceRefusal = refusal
        return granted
    }

    /// Dire la question en entier, attendre le silence, écouter 30 s ; vrai seulement pour un « oui » net sans autre son.
    private func listenForYes(question: String, what: String, nothing: String, patience: Duration = VoiceConfirmation.patience) async -> (Bool, String?) {
        // échoue fermé : sans question entendue en entier, on n'écoute pas de « oui » (revue de sécurité du 06/12)
        guard await say(question) else {
            log("\(what) : la phrase n'a pas pu être dite en entier, refusé sans écouter.")
            return (false, "Je n'ai pas pu te le dire à voix haute : \(nothing).")
        }
        await holdOthers(true)
        let answer = await listenInSilence(what: what, nothing: nothing, patience: patience)
        await holdOthers(false)
        return answer
    }

    private func listenInSilence(what: String, nothing: String, patience: Duration) async -> (Bool, String?) {
        // le micro ne s'ouvre que dans le silence : la fin de notre phrase, et aucun autre son
        let clock = ContinuousClock()
        let limit = clock.now.advanced(by: silenceWait)
        while othersSounding(), clock.now < limit { try? await Task.sleep(for: .milliseconds(100)) }
        guard !othersSounding() else {
            log("\(what) : un autre programme joue du son (Ana, une vidéo, de la musique ?) : je n'écoute pas, \(nothing).")
            return (false, Self.soundBefore)
        }
        // pendant l'écoute, l'app ne dit rien, et aucun autre programme ne doit jouer de son, dès la première
        // seconde : un « oui » sorti d'un haut-parleur (Ana, une vidéo, une IA) ne vaut rien
        VoiceFeedbackService.silenced = true
        defer { VoiceFeedbackService.silenced = false }
        let sounding = othersSounding
        let watch = Task { @MainActor in
            var sounded = false
            while !Task.isCancelled {
                if sounding() { sounded = true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return sounded
        }
        let heard = await hear(patience)
        watch.cancel()
        let sounded = await watch.value || othersSounding()
        let granted = !sounded && VoiceConfirmation.isYes(heard)
        let refusal: String? = granted ? nil
            : sounded ? Self.soundDuring
            : heard == nil ? "Je n'ai pas entendu de réponse en 30 secondes : \(nothing)."
            : "Ta réponse n'était pas un « oui » net : \(nothing)."
        if sounded {
            log("\(what) : un autre programme jouait du son pendant l'écoute (Ana, une vidéo, de la musique ?) : ce « oui » ne compte pas, \(nothing).")
        } else {
            log(granted ? "\(what) : « oui » entendu dans le micro, pour cette fois seulement."
                        : (heard == nil ? "\(what) : pas de réponse entendue en 30 s, \(nothing)."
                                        : "\(what) : la réponse entendue n'est pas un « oui » net, \(nothing)."))
        }
        return (granted, refusal)
    }

    func authorize(_ request: ProtectedGestureRequest) async -> Bool {
        let families = request.families.map(\.title).sorted().joined(separator: ", ")
        // le journal ne porte jamais le destinataire ni le texte
        guard !request.families.isEmpty, request.families.isSubset(of: enabledFamilies) else {
            log("Geste protégé (\(families)) : famille éteinte, refusé.")
            return false
        }
        log("Geste protégé (\(families)) dans \(request.app) : ton accord est demandé.")
        guard await present(request) else {
            log("Geste protégé (\(families)) : refusé par toi, rien n'est fait.")
            return false
        }
        let confirmed = await presence.confirm("valider « \(request.control) » dans \(request.app)")
        log(confirmed ? "Geste protégé (\(families)) : accord donné par ton empreinte, pour ce geste seulement."
                      : "Geste protégé (\(families)) : empreinte refusée ou annulée, rien n'est fait.")
        return confirmed
    }

    /// Allume ou éteint une famille. Allumer demande l'empreinte ; éteindre, jamais. Rend l'état obtenu.
    @discardableResult
    func set(_ family: ProtectedFamily, enabled: Bool) async -> Bool {
        guard family.switchable else { return false }
        var current = switches.enabled()
        if enabled {
            guard !current.contains(family) else { return true }
            guard await presence.confirm("allumer « \(family.title) » dans VoiceAction") else {
                log("Interrupteur « \(family.title) » : empreinte refusée ou annulée, il reste éteint.")
                return false
            }
            current.insert(family)
        } else {
            current.remove(family)
        }
        guard switches.save(current) else {
            log("Interrupteur « \(family.title) » : le trousseau a refusé l'écriture, rien n'a changé.")
            return switches.enabled().contains(family)
        }
        log(enabled ? "Interrupteur « \(family.title) » allumé à la main, avec ton empreinte. Chaque geste attendra encore ton accord."
                    : "Interrupteur « \(family.title) » éteint à la main : ces gestes sont de nouveau refusés.")
        return switches.enabled().contains(family)
    }
}
