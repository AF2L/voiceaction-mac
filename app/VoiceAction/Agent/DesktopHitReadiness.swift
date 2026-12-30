import Foundation

struct DesktopHitApproximation: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

/// A browser can expose a container before the exact hit is ready. Re-read
/// only, validating the same control each time; never click that container.
@MainActor
enum DesktopHitReadiness {
    static func verify(retryApproximation: Bool, probe: () throws -> Void,
                       revalidate: () throws -> Void,
                       pause: (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async throws {
        let waits: [Duration] = retryApproximation ? [.milliseconds(60), .milliseconds(120), .milliseconds(180)] : []
        for index in 0...waits.count {
            try Task.checkCancellation()
            try revalidate()
            do { try probe(); return }
            catch let approximation as DesktopHitApproximation {
                guard index < waits.count else { throw approximation }
                try await pause(waits[index])
            }
        }
    }
}
