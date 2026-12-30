import AppKit
import Observation

/// An explicit transmission grant, separate from permissions to move the mouse.
/// Closing the app ends the grant; neither old experiments nor key presence
/// authorize a future private screenshot.
@MainActor @Observable
final class QwenVisionAccess {
    enum Scope {
        case applications(Set<String>)
        case fixture(URL, nativeBundle: String?)
        func permits(_ scene: DesktopScene) -> Bool {
            switch self {
            case .applications(let bundles): return bundles.contains(scene.bundleID)
            case .fixture(let origin, let native):
                if let native, scene.bundleID == native { return true }
                guard let page = ApplicationContextAnchor.primaryPage(scene), let url = URL(string:page.url),
                      [SupportedApplication.chrome,.firefox,.safari].contains(where:{$0.bundleID == scene.bundleID}) else { return false }
                return origin.scheme == "http" && origin.host == "127.0.0.1" && url.scheme == origin.scheme
                    && url.host == origin.host && url.port == origin.port
                    && ["/reply-targets","/targets","/form","/","/next"].contains(url.path)
            }
        }
    }
    struct Ledger: Codable { var calls = 0; var chargedUSD = 0.0; var pending: [String:Double] = [:] }
    static let shared = QwenVisionAccess()
    private(set) var scope: Scope?
    private(set) var ledger = Ledger()
    private(set) var generation = UUID()
    let maxCalls: Int
    let maxUSD: Double
    // Conservatively retain this amount when an HTTP error or cancellation
    // prevents billing from being reported. max_price is a provider-price
    // filter, not a hard per-completion spending limit.
    let reservationUSD = 0.01
    private let ledgerFile: URL?
    var enabled: Bool { scope != nil }
    var accountedUSD: Double { ledger.chargedUSD + ledger.pending.values.reduce(0,+) }
    init(maxCalls: Int = 100, maxUSD: Double = 0.10, ledgerFile: URL? = nil) {
        self.maxCalls=maxCalls;self.maxUSD=maxUSD;self.ledgerFile=ledgerFile
        if let ledgerFile, FileManager.default.fileExists(atPath:ledgerFile.path) {
            // A corrupted persisted budget must fail closed, not become free.
            if let data=try? Data(contentsOf:ledgerFile),let loaded=try? JSONDecoder().decode(Ledger.self,from:data),
               loaded.calls >= 0,loaded.chargedUSD.isFinite,loaded.chargedUSD >= 0,
               loaded.pending.values.allSatisfy({$0.isFinite && $0 >= 0}) { ledger=loaded }
            else { ledger.calls=maxCalls;ledger.chargedUSD=maxUSD }
        }
    }
    func authorize(_ scope: Scope) { self.scope=scope;generation=UUID() }
    func revoke() { scope=nil;generation=UUID() }
    func permits(_ scene: DesktopScene) -> Bool { scope?.permits(scene) == true }
    func reserve(for scene: DesktopScene) throws -> (String,UUID) {
        guard permits(scene) else { throw ApplicationActionError.notExecuted("Qwen attend ton autorisation pour recevoir cette fenêtre et ta consigne. Aucun envoi.") }
        guard ledger.calls < maxCalls,accountedUSD+reservationUSD <= maxUSD+0.0000001 else {
            throw ApplicationActionError.notExecuted("Le plafond Qwen de cette session est atteint. Aucun nouvel envoi.")
        }
        let old=ledger,id=UUID().uuidString
        ledger.calls += 1;ledger.pending[id]=reservationUSD
        do { try persist() } catch { ledger=old;throw error }
        return (id,generation)
    }
    func settle(_ id: String, cost: Double?) throws {
        guard ledger.pending[id] != nil else { return }
        if let cost,cost.isFinite,cost >= 0 {
            ledger.pending.removeValue(forKey:id);ledger.chargedUSD += cost
            try persist()
            if ledger.chargedUSD > maxUSD { revoke();throw ApplicationActionError.notExecuted("Le coût signalé dépasse le plafond ; Qwen est arrêté.") }
        }
    }
    func validate(_ grant: UUID, scene: DesktopScene) throws {
        guard generation == grant,permits(scene) else { throw ApplicationActionError.notExecuted("L'autorisation Qwen a été retirée ou la fenêtre a changé. Aucun clic.") }
    }
    private func persist() throws {
        guard let ledgerFile else { return }
        try FileManager.default.createDirectory(at:ledgerFile.deletingLastPathComponent(),withIntermediateDirectories:true)
        try JSONEncoder().encode(ledger).write(to:ledgerFile,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:ledgerFile.path)
    }
}
