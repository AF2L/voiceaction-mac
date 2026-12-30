import Testing
@testable import VoiceAction

@Suite("Observation : navigation visible malgré un historique long")
struct DesktopTraversalTests {
    @Test("Un historique de mille éléments n'empêche pas d'atteindre la recherche dans le budget")
    func navigationBeforeHistory() throws {
        var queue = DesktopTraversalQueue<String>()
        queue.push("recherche")
        queue.push("historique")
        #expect(queue.pop() == "historique")
        for index in (0..<1000).reversed() { queue.push("message-\(index)", deferContent: true) }
        #expect(queue.pop() == "recherche")
        #expect(queue.pop() == "message-0")
    }

    @Test("Après le contenu, une nouvelle branche de contrôles reste prioritaire")
    func nestedControlsBeforeRemainingRows() {
        var queue = DesktopTraversalQueue<String>()
        queue.push("autre ligne", deferContent: true)
        queue.push("éditeur", deferContent: true)
        #expect(queue.pop() == "éditeur")
        queue.push("champ du brouillon")
        #expect(queue.pop() == "champ du brouillon")
        #expect(queue.pop() == "autre ligne")
        #expect(queue.isEmpty)
    }

    @Test("Le contenu différé n'est pas abandonné et garde l'ordre de parcours")
    func contentIsStillAvailable() {
        var queue = DesktopTraversalQueue<Int>()
        for item in (0..<500).reversed() { queue.push(item, deferContent: true) }
        var visited: [Int] = []
        while let item = queue.pop() { visited.append(item) }
        #expect(visited == Array(0..<500))
        #expect(queue.pop() == nil)
    }

    @Test("Un champ ou bouton ne devient jamais un historique différé")
    func editableControlsAreImmediate() {
        for role in ["AXTextArea", "AXTextField", "AXButton", "AXWebArea", "AXCheckBox"] {
            #expect(!DesktopTraversalQueue<Int>.isLongContent(role))
        }
        for role in ["AXList", "AXTable", "AXOutline", "AXScrollArea"] {
            #expect(DesktopTraversalQueue<Int>.isLongContent(role))
        }
    }
    @Test("Un panneau d'extension long passe après tout le document principal, y compris son contenu différé")
    func extensionAfterDocument() {
        var queue = DesktopTraversalQueue<String>()
        queue.push("page", deferContent: true)
        for index in (0..<1000).reversed() { queue.push("extension-\(index)", deferAccessory: true) }
        #expect(queue.pop() == "page")
        queue.push("bouton principal")
        #expect(queue.pop() == "bouton principal")
        #expect(queue.pop() == "extension-0")
        queue.push("enfant extension", deferAccessory: true)
        queue.push("nouveau contrôle principal", deferContent: true)
        #expect(queue.pop() == "nouveau contrôle principal")
        #expect(queue.pop() == "enfant extension")
        #expect(DesktopTraversalQueue<String>.isAccessoryWebArea(role: "AXWebArea", url: "chrome-extension://test/panel", bundleID: "com.google.Chrome"))
        #expect(!DesktopTraversalQueue<String>.isAccessoryWebArea(role: "AXWebArea", url: "https://example.org", bundleID: "com.google.Chrome"))
        #expect(!DesktopTraversalQueue<String>.isAccessoryWebArea(role: "AXWebArea", url: "chrome-extension://test/panel", bundleID: "com.apple.Safari"))
    }

}
