import AppKit

/// The product name is not a stable bundle identifier. Resolve the installed
/// native app, without substituting a browser or connecting an assistant API.
enum ApplicationInstallation {
    static let chatGPTBundles = ["com.openai.chat", "com.openai.codex"]
    static func candidates(_ app: SupportedApplication) -> [String] {
        app == .chatGPT ? chatGPTBundles : [app.bundleID]
    }
    static var allowedBundles: Set<String> { Set(SupportedApplication.allCases.flatMap(candidates)) }
    static func resolve(_ app: SupportedApplication, installed: (String) -> Bool) -> String? {
        candidates(app).first(where: installed)
    }
    @MainActor static func resolve(_ app: SupportedApplication) -> String? {
        resolve(app) { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0).map { FileManager.default.fileExists(atPath: $0.path) } == true }
    }
}

enum ApplicationConversationTarget {
    enum Kind { case generic, chat, task }
    static let chats = ["nouveau chat", "new chat", "nouvelle conversation", "new conversation", "nouvelle discussion", "new thread", "nouveau fil"]
    static let tasks = ["nouvelle tache", "new task"]
    static func intent(_ request: String) -> Kind? {
        guard !request.contains("\""), !request.contains("«") else { return nil }
        var text = ApplicationTargetResolver.normalized(ApplicationClickPurpose.target(request) ?? request)
        if let query = ApplicationControlDescription.parse(text) { text = query.name }
        for prefix in ["le ", "la ", "un ", "une "] where text.hasPrefix(prefix) { text = String(text.dropFirst(prefix.count)); break }
        if ["nouveau", "nouvelle", "new"].contains(text) { return .generic }
        if chats.contains(text) { return .chat }
        if tasks.contains(text) { return .task }
        return nil
    }
    static func candidates(_ request: String, app: SupportedApplication, scene: DesktopScene) -> [DesktopControl]? {
        guard [.chatGPT, .claude, .yukkai].contains(app), let kind = intent(request),
              ApplicationInstallation.candidates(app).contains(scene.bundleID), let window = scene.windowFrame else { return nil }
        let query = ApplicationControlDescription.parse(request)
        let labels = kind == .chat ? chats : kind == .task ? tasks : chats + tasks + ["nouveau", "new"]
        return scene.controls.filter { control in
            guard control.enabled, ["AXButton", "AXLink", "AXMenuButton"].contains(control.role),
                  let frame = control.frame, frame.width > 1, frame.height > 1,
                  window.contains(CGPoint(x: frame.midX, y: frame.midY)), query?.contains(frame, in: window) != false else { return false }
            return ([control.label, control.help] + control.visibleText).contains { value in
                let name = ApplicationTargetResolver.normalized(value)
                return labels.contains(name)
            }
        }
    }
    static func emptyNewView(_ scene: DesktopScene) -> Bool {
        guard let field = try? ApplicationTargetResolver.input(scene, purpose: "draft"),
              field.value.isEmpty || ApplicationTargetResolver.requiresHintTyping(field, scene: scene) else { return false }
        let cues = ["qu avez vous en tete aujourd hui", "what s on your mind today", "how can i help you today", "comment puis je vous aider", "start a new chat", "demarrer une nouvelle conversation", "commencer une nouvelle conversation", "nouvelle conversation", "nouveau chat", "new chat"]
        let headings = scene.controls.filter { ["AXHeading", "AXStaticText"].contains($0.role) && $0.frame.map { scene.windowFrame?.contains(CGPoint(x: $0.midX,y: $0.midY)) == true } == true }
        return cues.contains(ApplicationTargetResolver.normalized(scene.windowTitle)) || headings.contains { cues.contains(ApplicationTargetResolver.normalized($0.label.isEmpty ? $0.value : $0.label)) }
    }
}
