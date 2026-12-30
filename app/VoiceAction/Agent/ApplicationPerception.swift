import Foundation
import PeekabooAutomationKit

/// L'image reste exploitable quand seul un texte annexe évolue. Les contrôles
/// visibles, leur contenu, leurs cadres et le document doivent rester identiques.
struct ApplicationPerceptionAnchor {
    private let context: ApplicationContextAnchor
    private let controls: [String]
    private let pageURL: String?
    init(_ scene: DesktopScene) throws {
        context = try ApplicationContextAnchor(scene)
        pageURL = ApplicationContextAnchor.primaryPage(scene)?.url
        controls = Self.signature(scene)
    }
    private static func signature(_ scene: DesktopScene) -> [String] {
        let roles: Set<String> = ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXTab", "AXMenuButton", "AXPopUpButton", "AXTextField", "AXTextArea", "AXComboBox", "AXMenu", "AXMenuItem", "AXDialog", "AXSheet"]
        let page = ApplicationContextAnchor.primaryPage(scene)
        return scene.controls.filter { item in
            (roles.contains(item.role) || item.identifier.hasPrefix("SidebarButton_"))
                && item.frame.map { scene.windowFrame?.intersects($0) == true } == true
                && (page == nil || item.parentPath?.contains(page!.id) == true)
        }.map {
            // L'OCR attribue du texte selon la POSITION des contrôles : identité + cadre suffisent.
            // L'état des boutons (valeur, sélection, survol) bouge sans cesse sur Drive/Gmail ;
            // celui des champs et cases reste comparé, il change ce qu'un geste ferait.
            let stateful = $0.textInput || ["AXCheckBox", "AXRadioButton", "AXPopUpButton"].contains($0.role)
            let state = stateful ? "|\($0.value)|\($0.selected)|\(String(describing: $0.expanded))" : ""
            return "\($0.role)|\($0.label)|\($0.identifier)|\($0.url)|\($0.enabled)|\($0.actions)|\($0.frame?.debugDescription ?? "")" + state
        }.sorted()
    }
    func matches(_ scene: DesktopScene) -> Bool {
        guard let fresh = try? ApplicationContextAnchor(scene),
              context.window == fresh.window, context.document == fresh.document,
              context.bundle == fresh.bundle, context.frame == fresh.frame,
              pageURL == ApplicationContextAnchor.primaryPage(scene)?.url else { return false }
        return controls == Self.signature(scene)
    }
}

/// Complète un contrôle AX réel avec son texte visible. L'OCR ne crée pas de
/// coordonnées cliquables : le geste reste soumis à la validation AX fraîche.
struct ApplicationPerception: Sendable {
    let recognizer: any OCRRecognizing
    init(recognizer: any OCRRecognizing = OCRService()) { self.recognizer = recognizer }

    func read(_ capture: ScreenCapture, scene: DesktopScene) async throws -> OCRTextResult {
        guard let window = scene.windowFrame else { throw DesktopRuntimeError.changed() }
        let page = ApplicationContextAnchor.primaryPage(scene)
        let controls = scene.controls.filter { c in
            c.enabled && ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXTab", "AXMenuButton", "AXPopUpButton"].contains(c.role)
                && (page == nil || c.parentPath?.contains(page!.id) == true)
                && c.frame.map { window.contains(CGPoint(x: $0.midX, y: $0.midY)) } == true
        }
        guard !controls.isEmpty else {
            throw ApplicationActionError.notExecuted("Aucun cadre de contrôle visible ne permet la lecture.")
        }
        let frames: [CGRect]
        if controls.count > 64 {
            // Une page réelle peut exposer des dizaines de commandes. Une
            // seule lecture de sa zone visible remplace les dizaines de crops.
            // Les textes hors contrôles ne deviennent pas des cibles cliquables.
            frames = [(page?.frame ?? window).intersection(window)]
        } else { frames = controls.compactMap(\.frame) }
        let regions = frames.compactMap { f -> OCRRecognitionRegion? in
            let rect = f.insetBy(dx: -3, dy: -3).intersection(window)
            return .init(normalizedBounds: CGRect(x: (rect.minX - window.minX) / window.width,
                y: (rect.minY - window.minY) / window.height,
                width: rect.width / window.width, height: rect.height / window.height))
        }
        // Lecture locale transitoire. Sur une page dense, d'autres textes de la
        // page peuvent être reconnus ; ils ne sont ni conservés ni envoyés.
        let result = try await recognizer.recognizeText(in: capture.png, timeoutSeconds: 10, regions: regions)
        try Task.checkCancellation()
        guard result.isComplete, !result.deadlineReached else {
            throw ApplicationActionError.notExecuted("La lecture visuelle est incomplète. Précise la cible ; aucun clic effectué.")
        }
        return result
    }

    static func enrich(_ scene: DesktopScene, result: OCRTextResult) -> DesktopScene {
        guard result.isComplete, !result.deadlineReached, let window = scene.windowFrame else { return scene }
        let roles: Set<String> = ["AXButton", "AXLink", "AXCheckBox", "AXRadioButton", "AXTab", "AXMenuButton", "AXPopUpButton"]
        let page = ApplicationContextAnchor.primaryPage(scene)
        let browser = SupportedApplication.allCases.contains { $0.browser && $0.bundleID == scene.bundleID }
        // Une page principale absente n'autorise pas à lire une extension.
        if browser && page == nil { return scene }
        let eligible = scene.controls.filter { c in
            c.enabled && roles.contains(c.role) && c.frame.map {
                $0.width > 1 && $0.height > 1 && window.contains(CGPoint(x: $0.midX, y: $0.midY))
            } == true && (!browser || c.parentPath?.contains(page!.id) == true)
        }
        var textByID: [Int: [String]] = [:]
        for observation in result.observations where observation.confidence >= 0.75 {
            let text = observation.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 120 else { continue }
            // Vision : origine bas-gauche normalisée. AX : haut-gauche global,
            // y compris les écrans situés à gauche/au-dessus de l'écran principal.
            let b = observation.boundingBox
            let rect = CGRect(x: window.minX + b.minX * window.width,
                y: window.minY + (1 - b.maxY) * window.height,
                width: b.width * window.width, height: b.height * window.height)
            guard rect.width > 0, rect.height > 0 else { continue }
            let matches = eligible.filter { c in
                guard let frame = c.frame else { return false }
                let overlap = frame.intersection(rect)
                return !overlap.isNull && overlap.width * overlap.height / (rect.width * rect.height) >= 0.85
            }
            // Aucun texte commun à deux boutons superposés n'est exploité.
            guard matches.count == 1 else { continue }
            textByID[matches[0].id, default: []].append(text)
        }
        var enriched = scene
        enriched = DesktopScene(revision: scene.revision, bundleID: scene.bundleID,
            windowTitle: scene.windowTitle, controls: scene.controls.map { c in
                var copy = c; copy.visibleText = textByID[c.id] ?? []; return copy
            }, documentURL: scene.documentURL, windowURL: scene.windowURL,
            windowFrame: scene.windowFrame, windowIdentity: scene.windowIdentity,
            documentIdentity: scene.documentIdentity, focusedControlID: scene.focusedControlID)
        return enriched
    }
}

/// Une faute de transcription peut proposer des candidats ; elle ne donne
/// jamais le droit de cliquer sans le choix explicite de l'humain.
enum ApplicationNameSuggestion {
    static func candidates(_ description: String, scene: DesktopScene) -> [DesktopControl] {
        let query = ApplicationControlDescription.parse(description)
        let name = query?.name ?? ApplicationTargetResolver.normalized(description)
        guard name.count >= 5, query?.rank == nil, !ApplicationTargetResolver.protected(name) else { return [] }
        let roles = query?.roles ?? ["AXButton", "AXLink", "AXTab", "AXCheckBox", "AXRadioButton", "AXMenuButton", "AXPopUpButton"]
        let page = ApplicationContextAnchor.primaryPage(scene)
        let scope = page?.frame ?? scene.windowFrame
        let eligible = scene.controls.filter { c in
            guard c.enabled, roles.contains(c.role), let frame = c.frame, let scope,
                  scope.contains(CGPoint(x: frame.midX, y: frame.midY)),
                  !ApplicationTargetResolver.protected(c.label + " " + c.visibleText.joined(separator: " ")) else { return false }
            if let page, c.parentPath?.contains(page.id) != true { return false }
            return query.map { $0.contains(frame, in: scope) } ?? true
        }
        return eligible.filter { c in
            ([c.label] + c.visibleText).contains { label in
                let normalized = ApplicationTargetResolver.normalized(label)
                guard !normalized.isEmpty else { return false }
                let maxLength = max(name.count, normalized.count)
                let d = distance(name, normalized)
                return d > 0 && d <= (maxLength >= 10 ? 2 : 1)
            }
        }
    }
    static func distance(_ a: String, _ b: String) -> Int {
        let left = Array(a), right = Array(b)
        var row = Array(0...right.count)
        for (i, x) in left.enumerated() {
            var next = [i + 1]
            for (j, y) in right.enumerated() {
                next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (x == y ? 0 : 1)))
            }
            row = next
        }
        return row.last ?? 0
    }
}
