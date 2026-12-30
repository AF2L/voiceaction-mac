//
//  CharacterPanel.swift
//  VoiceAction
//
//  Le personnage d'Ana DANS VoiceAction (07/12/2026, suite de D39 : « pas de système à part, tout dans un produit »).
//  Reprend l'app « Ana dans le coin » (projet d'Ana, ecran-lia/coin-mac/LiaCoin.swift, lue le 07/12) : une fenêtre sans
//  bord, transparente, toujours devant et sur tous les bureaux, qui ne prend jamais le clavier ; on l'attrape seulement
//  sur le dessin (la page dit si le dessin est opaque sous la souris : coin.js, liaSonde), à côté les clics passent aux
//  fenêtres dessous ; elle garde sa place, sa taille et son écran. Sa page (`Resources/Personnage`, recopiée à
//  l'identique, empreintes) est servie par l'app à l'adresse lia://app/ : aucun serveur à lancer. Branchée sur Ana
//  (son écran, port 8196) : elle suit ce qu'Ana fait (écoute, parle, travaille).
//  Les réglages de l'ancienne app (io.github.af2l.lia-coin) sont repris une fois.
//

import AppKit
import WebKit

/// Les réglages du personnage, et leur reprise depuis l'ancienne app.
enum CharacterSettings {
    enum Corner: String, CaseIterable {
        case basDroite = "En bas à droite", basGauche = "En bas à gauche"
        case hautDroite = "En haut à droite", hautGauche = "En haut à gauche"
    }
    /// Largeur en points ; la hauteur suit sa vidéo (9:16). Les mêmes que l'ancienne app.
    static let sizes: [(name: String, width: CGFloat)] = [("Petite", 150), ("Moyenne", 210), ("Grande", 290)]
    static let prefix = "VoiceAction.personnage."
    static let oldDomain = "io.github.af2l.lia-coin"
    static let keys = ["coin", "taille", "position", "ecran", "cachee", "serveur"]

    /// Le corps choisi par Alex (09/12) : en entier (le jeu « anna » d'Ana, 9:16) ou en buste (le jeu de VoiceAction,
    /// `Personnage/buste/lia-buste.*`, 576 × 480 : écoute, réflexion, parole). La page n'est pas modifiée : quand le buste
    /// est choisi, les fichiers servis pour `avatar/lia-anna.*` sont ceux du buste (`CharacterAssets.body`).
    enum Body: String, CaseIterable {
        case entier = "Entier", buste = "Buste"
    }
    static let bustFolder = "buste"

    static func size(_ index: Int, body: Body = .entier) -> NSSize {
        let w = sizes[min(max(index, 0), sizes.count - 1)].width
        switch body {
        case .entier: return NSSize(width: w, height: (w * 16 / 9).rounded())
        case .buste:                                     // plus large que haute : un peu plus large, pour un visage aussi grand
            let bw = (w * 1.4).rounded()
            return NSSize(width: bw, height: (bw * 480 / 576).rounded())
        }
    }

    /// Là où Alex l'a posée si c'est encore sur un écran branché, sinon dans le coin choisi de l'écran choisi.
    static func frame(size: NSSize, saved: NSPoint?, corner: Corner, screens: [NSRect], visible: NSRect) -> NSRect {
        if let p = saved, screens.contains(where: { $0.contains(NSPoint(x: p.x + size.width / 2, y: p.y + size.height / 2)) }) {
            return NSRect(origin: p, size: size)
        }
        let margin: CGFloat = 8
        let left = corner == .basGauche || corner == .hautGauche
        let bottom = corner == .basGauche || corner == .basDroite
        return NSRect(x: left ? visible.minX + margin : visible.maxX - size.width - margin,
                      y: bottom ? visible.minY + margin : visible.maxY - size.height - margin,
                      width: size.width, height: size.height)
    }

    /// Reprend UNE fois les réglages de l'ancienne app (place, taille, écran, caché, serveur) ; jamais par-dessus.
    @discardableResult
    static func migrate(from old: UserDefaults?, to defaults: UserDefaults) -> Bool {
        guard !defaults.bool(forKey: prefix + "repris"), let old else { return false }
        for key in keys where defaults.object(forKey: prefix + key) == nil {
            if let value = old.object(forKey: key) { defaults.set(value, forKey: prefix + key) }
        }
        defaults.set(true, forKey: prefix + "repris")
        return true
    }
}

/// Les fichiers de la page, lus dans le dossier du personnage et rien d'autre (comme l'ancienne app).
final class CharacterAssets: NSObject, WKURLSchemeHandler {
    static let types = ["html": "text/html; charset=utf-8", "js": "text/javascript; charset=utf-8", "css": "text/css; charset=utf-8",
                        "json": "application/json", "mp4": "video/mp4", "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg",
                        "svg": "image/svg+xml", "m4a": "audio/mp4", "mp3": "audio/mpeg", "woff2": "font/woff2"]
    let folder: URL
    /// Le corps à montrer : en buste, `avatar/lia-anna.json` et `.mp4` sont servis depuis `buste/lia-buste.*`.
    var body: CharacterSettings.Body = .entier
    /// Les fichiers demandés et introuvables (ou hors du dossier) : un essai vérifie qu'il n'y en a aucun.
    private(set) var misses: [String] = []
    /// Les fichiers vraiment servis (leur chemin dans le dossier) : un essai vérifie que le buste est bien celui joué.
    private(set) var served: [String] = []
    init(folder: URL) { self.folder = folder.standardizedFileURL }

    /// Le fichier servi pour ce chemin, seulement s'il est DANS le dossier (« ../ » refusé).
    func file(for path: String) -> URL? {
        var relative = String(path.drop(while: { $0 == "/" }))
        if body == .buste, relative.hasPrefix("avatar/lia-anna.") {
            relative = CharacterSettings.bustFolder + "/lia-buste." + relative.dropFirst("avatar/lia-anna.".count)
        }
        let file = folder.appendingPathComponent(relative).standardizedFileURL
        guard file.path.hasPrefix(folder.path + "/"), FileManager.default.fileExists(atPath: file.path) else { return nil }
        return file
    }

    /// Raccord de page (09/12, Alex : « les lèvres ne sont pas calées avec le son », choix « Démarrer pile avec la voix ») :
    /// au début de la parole, la page cherchait de nouveau l'image de départ déjà prête puis faisait un fondu de 0,22 s.
    /// Mesuré à l'écran avec le son : l'image partait en fait 0,2 à 0,5 s AVANT la voix (la latence du son était sous-estimée).
    /// Servie par l'app, la page attend que la voix s'entende pour parler ; `visages/corps.js` ne cherche plus une image prête et passe à
    /// la parole en 0,05 s ; les autres fondus ne changent pas. Le fichier d'Ana n'est pas modifié sur le disque ; si un
    /// repère manque (page d'Ana changée), la page est servie telle quelle et le manque est noté.
    nonisolated static func patchCorps(_ text: String) -> String? {
        let pairs = [
            ("    lancer(l, file[0], true);\n    fondu = { vers, debut: null, demande: T };",
             "    const versParole = !!file[0] && file[0].act === \"parle\";\n    lancer(l, file[0], !versParole);\n    fondu = { vers, debut: null, demande: T, duree: versParole ? 0.05 : null };"),
            // 2e mesure du 09/12 : l'image partait AVANT le son (0,2 à 0,5 s). La parole ne commence qu'au moment où la voix
            // s'entend (« parle » de l'écran, qui tient compte de la latence du son) ; avant, elle garde l'air de réfléchir.
            // Une fois commencée, elle ne se coupe plus jusqu'à la fin de sa réponse (règle d'Alex du 01/12).
            ("  function dessiner({ humeur, niveau, parle: enParole, T, mode, nuit }) {",
             "  let parleCommence = false;\n  function dessiner({ humeur, niveau, parle: enParole, T, mode, nuit }) {"),
            ("    piloter(mode, humeur, mode === \"parle\", T);",
             "    if (mode !== \"parle\") parleCommence = false; else if (enParole) parleCommence = true;\n    piloter(mode, mode === \"parle\" && !parleCommence ? \"reflechit\" : humeur, mode === \"parle\" && parleCommence, T);"),
        ]
        var out = text
        for (old, new) in pairs {
            guard out.components(separatedBy: old).count == 2 else { return nil }
            out = out.replacingOccurrences(of: old, with: new)
        }
        let duree = "(info.fondu || FONDU)"
        guard out.components(separatedBy: duree).count - 1 == 2 else { return nil }
        return out.replacingOccurrences(of: duree, with: "(fondu && fondu.duree != null ? fondu.duree : (info.fondu || FONDU))")
    }
    private(set) var patchMisses: [String] = []

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        guard let file = file(for: url.path), var data = try? Data(contentsOf: file) else {
            misses.append(url.path)
            task.didReceive(HTTPURLResponse(url: url, statusCode: 404, httpVersion: "HTTP/1.1", headerFields: ["Content-Length": "0"])!)
            task.didReceive(Data())
            task.didFinish()
            return
        }
        served.append(String(file.path.dropFirst(folder.path.count + 1)))
        if file.path.hasSuffix("/visages/corps.js"), let text = String(data: data, encoding: .utf8) {
            if let patched = Self.patchCorps(text) { data = Data(patched.utf8) } else { patchMisses.append("visages/corps.js") }
        }
        let type = Self.types[file.pathExtension.lowercased()] ?? "application/octet-stream"
        task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": type, "Content-Length": "\(data.count)", "Access-Control-Allow-Origin": "*", "Cache-Control": "no-store"])!)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

/// Une fenêtre qui ne prend jamais la main : le clavier reste à l'app où travaille Alex.
final class CharacterWindow: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Posée sur la page : prend le clic quand la souris est sur le dessin, et fait glisser la fenêtre.
final class CharacterHandle: NSView {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
}

@MainActor
final class CharacterPanel: NSObject, WKScriptMessageHandler {
    static let shared = CharacterPanel()

    var folder: URL? = Bundle.main.resourceURL?.appendingPathComponent("Personnage", isDirectory: true)
    var defaults: UserDefaults = RunContext.underTests ? UserDefaults(suiteName: "VoiceActionTests.personnage")! : .standard
    var log: (String) -> Void = { _ in }
    /// Montrer la fenêtre (remplaçable dans les tests : rien ne s'affiche à l'écran pendant un essai).
    var present: (NSWindow) -> Void = { $0.orderFrontRegardless() }
    private(set) var presented = 0
    /// L'écran d'Ana (chef/reglages.py, PORT_ECRAN) : la page suit ce qu'elle fait.
    nonisolated static let anaScreenServer = "http://127.0.0.1:8196"

    private(set) var window: CharacterWindow?
    private(set) var webView: WKWebView?
    private(set) var assets: CharacterAssets?
    private(set) var pageMessages: [String] = []
    private var tracking: Timer?
    private var placing = false
    private var inside = false
    private var lastPoint = CGPoint(x: -1, y: -1)

    /// L'app contient-elle le personnage (sa page et sa vidéo) ?
    var available: Bool {
        guard let folder else { return false }
        let fm = FileManager.default
        return fm.fileExists(atPath: folder.appendingPathComponent("coin.html").path)
            && fm.fileExists(atPath: folder.appendingPathComponent("avatar/lia-anna.mp4").path)   // le jeu du coin (coin.js)
    }
    var isShown: Bool { window?.isVisible == true }
    /// Le buste est-il dans l'app ? (sinon, seul le corps entier est proposé)
    var bustAvailable: Bool {
        guard let folder else { return false }
        let fm = FileManager.default
        return ["json", "mp4"].allSatisfy { fm.fileExists(atPath: folder.appendingPathComponent("\(CharacterSettings.bustFolder)/lia-buste.\($0)").path) }
    }
    /// Le corps choisi, s'il est là (un buste choisi puis absent de l'app : le corps entier).
    var body: CharacterSettings.Body {
        let chosen = CharacterSettings.Body(rawValue: value("corps") as? String ?? "") ?? .entier
        return chosen == .buste && !bustAvailable ? .entier : chosen
    }
    var currentSize: NSSize { CharacterSettings.size(sizeIndex, body: body) }

    private func value(_ key: String) -> Any? { defaults.object(forKey: CharacterSettings.prefix + key) }
    private func set(_ value: Any?, _ key: String) { defaults.set(value, forKey: CharacterSettings.prefix + key) }
    var corner: CharacterSettings.Corner { CharacterSettings.Corner(rawValue: value("coin") as? String ?? "") ?? .basDroite }
    var sizeIndex: Int { min(max(value("taille") as? Int ?? 1, 0), CharacterSettings.sizes.count - 1) }
    var hidden: Bool { value("cachee") as? Bool ?? false }
    var saved: NSPoint? { (value("position") as? String).map(NSPointFromString) }
    var screenName: String? { value("ecran") as? String }

    /// La page, branchée sur l'écran d'Ana (ou sans serveur : sa démonstration).
    func pageURL(server: String? = CharacterPanel.anaScreenServer) -> URL {
        var address = "lia://app/coin.html"
        if let server, let code = server.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { address += "?serveur=" + code }
        return URL(string: address)!
    }

    // MARK: La fenêtre

    /// Construit la fenêtre et charge la page (sans la montrer). Rend faux si le personnage n'est pas dans l'app.
    @discardableResult
    func prepare(server: String? = CharacterPanel.anaScreenServer) -> Bool {
        if window != nil { return true }
        guard available, let folder else { return false }
        CharacterSettings.migrate(from: RunContext.underTests ? nil : UserDefaults(suiteName: CharacterSettings.oldDomain), to: defaults)
        let config = WKWebViewConfiguration()
        let assets = CharacterAssets(folder: folder)
        assets.body = body
        config.setURLSchemeHandler(assets, forURLScheme: "lia")
        config.mediaTypesRequiringUserActionForPlayback = []
        // les erreurs de la page vont au journal de l'app (comme l'ancienne app)
        let spy = """
        (() => {
          const send = (m) => { try { webkit.messageHandlers.journal.postMessage(String(m)); } catch (_) {} };
          addEventListener("error", (e) => send("erreur : " + e.message + " (" + e.filename + ":" + e.lineno + ")"));
          addEventListener("unhandledrejection", (e) => send("promesse : " + ((e.reason && (e.reason.stack || e.reason.message)) || e.reason)));
          const ce = console.error.bind(console);
          console.error = (...a) => { send("console : " + a.join(" ")); ce(...a); };
        })();
        """
        config.userContentController.addUserScript(WKUserScript(source: spy, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        config.userContentController.add(self, name: "journal")
        config.userContentController.add(self, name: "survol")
        let size = currentSize
        let webView = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: config)
        webView.setValue(false, forKey: "drawsBackground")
        webView.underPageBackgroundColor = .clear
        webView.autoresizingMask = [.width, .height]
        let window = CharacterWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                                     backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        let content = NSView(frame: NSRect(origin: .zero, size: size))
        let handle = CharacterHandle(frame: content.bounds)
        handle.autoresizingMask = [.width, .height]
        content.addSubview(webView)
        content.addSubview(handle)   // au-dessus de la page : la page ne reçoit jamais la souris
        window.contentView = content
        self.window = window; self.webView = webView; self.assets = assets
        webView.load(URLRequest(url: pageURL(server: server)))
        place()
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSWindow.didMoveNotification, object: window)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged), name: NSApplication.didChangeScreenParametersNotification, object: nil)
        return true
    }

    /// Avec Ana qui démarre : comme l'ancienne app, montrée sauf si Alex l'a cachée.
    func start() {
        guard prepare() else { return }
        quitOldApp()
        if !hidden { reveal() }
    }

    /// « Afficher le personnage » : montrée, et retenue comme montrée.
    func show() {
        guard prepare() else { return }
        quitOldApp()
        set(false, "cachee")
        reveal()
    }

    /// « Cacher le personnage » : cachée, et retenue comme cachée.
    func hide() {
        set(true, "cachee")
        conceal()
    }

    /// Ana s'arrête : le personnage s'en va, sans changer le choix d'Alex.
    func close() { conceal() }

    private func reveal() {
        if let window { present(window); presented += 1 }
        tracking?.invalidate()
        // 30 fois par seconde : la souris est-elle sur la fenêtre ? (lecture de sa place, sans autorisation)
        tracking = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.followMouse() }
        }
    }

    private func conceal() {
        tracking?.invalidate(); tracking = nil
        window?.orderOut(nil)
    }

    /// L'ancienne app « Ana dans le coin » : jamais deux personnages à l'écran.
    func quitOldApp() {
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: CharacterSettings.oldDomain) { app.terminate() }
    }

    func place() {
        guard let window else { return }
        let size = currentSize
        let screen = NSScreen.screens.first { $0.localizedName == screenName } ?? NSScreen.screens.first
        let frame = CharacterSettings.frame(size: size, saved: saved, corner: corner, screens: NSScreen.screens.map(\.frame),
                                            visible: screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900))
        placing = true
        window.setFrame(frame, display: true)
        placing = false
    }

    @objc private func moved() {
        guard !placing, let window else { return }
        set(NSStringFromPoint(window.frame.origin), "position")
        if let name = window.screen?.localizedName { set(name, "ecran") }
    }

    @objc private func screensChanged() { place() }   // télé branchée ou débranchée

    func choose(size index: Int) {
        let before = window?.frame
        set(index, "taille")
        keepFeet(before)
        place()
    }

    /// Elle garde ses pieds (ou le bas du buste) à la même place quand sa taille change.
    private func keepFeet(_ before: NSRect?) {
        guard saved != nil, let before else { return }
        let size = currentSize
        set(NSStringFromPoint(NSPoint(x: (before.midX - size.width / 2).rounded(), y: before.minY)), "position")
    }

    /// « Entier » ou « Buste » : retenu, puis la page est rechargée avec l'autre vidéo (la fenêtre prend sa forme).
    func choose(body chosen: CharacterSettings.Body) {
        guard chosen == .entier || bustAvailable else { return }
        let before = window?.frame
        set(chosen.rawValue, "corps")
        keepFeet(before)
        if let window, let assets, let webView {
            assets.body = body
            place()
            webView.frame = window.contentView?.bounds ?? webView.frame
            webView.reload()
        }
        log("Personnage : \(chosen == .buste ? "en buste" : "en entier").")
    }

    func choose(corner: CharacterSettings.Corner) {
        set(corner.rawValue, "coin"); set(nil, "position"); place()
    }

    func choose(screen name: String) {
        set(name, "ecran"); set(nil, "position"); place()
    }

    // MARK: La souris : attrapée seulement sur le dessin

    private func followMouse() {
        guard let window, let webView else { return }
        let mouse = NSEvent.mouseLocation
        let frame = window.frame
        guard window.isVisible, frame.contains(mouse) else {
            if inside {
                inside = false
                lastPoint = CGPoint(x: -1, y: -1)
                window.ignoresMouseEvents = true
                webView.evaluateJavaScript("window.liaSonde && liaSonde(null)", completionHandler: nil)
            }
            return
        }
        inside = true
        let p = CGPoint(x: (mouse.x - frame.minX).rounded(), y: (frame.maxY - mouse.y).rounded())   // haut gauche, comme la page
        guard p != lastPoint else { return }
        lastPoint = p
        webView.evaluateJavaScript("window.liaSonde && liaSonde(\(Int(p.x)), \(Int(p.y)))", completionHandler: nil)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        if message.name == "survol" {
            window?.ignoresMouseEvents = !(((message.body as? Bool) ?? false) && inside)
        } else {
            let text = String(describing: message.body)
            pageMessages.append(text)
            log("Personnage : \(text.prefix(200))")
        }
    }
}
