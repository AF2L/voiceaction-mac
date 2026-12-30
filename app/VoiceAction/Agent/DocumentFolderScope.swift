import Foundation
import Observation

/// Le choix est fait par le panneau macOS, et conservé par un signet local.
@MainActor
@Observable
final class DocumentFolderScope {
    private(set) var directory: URL?
    private let defaults: UserDefaults
    private var hasScopedAccess = false
    private var generation = UUID()
    private let key = "VoiceAction.documentFolderBookmark"

    var catalog: FileMissionCatalog { directory.map { .init(directory: $0) } ?? .demo }
    var label: String { directory.map { "Documents : \($0.lastPathComponent) (.txt)" } ?? "Documents : démonstration" }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func restore() async throws {
        guard directory == nil else { return }
        let id = generation
        guard let data = defaults.data(forKey: key) else { return }
        let url = try await Task.detached {
            var stale = false
            return try URL(resolvingBookmarkData: data, options: .withoutUI, relativeTo: nil, bookmarkDataIsStale: &stale)
        }.value
        try Task.checkCancellation()
        guard id == generation, directory == nil else { return }
        apply(url)
    }

    func select(_ url: URL) async throws {
        generation = UUID()
        let id = generation
        let data = try await Task.detached {
            guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw MissionAgentError.invalidFile }
            return try url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        }.value
        try Task.checkCancellation()
        guard id == generation else { return }
        defaults.set(data, forKey: key)
        apply(url)
    }

    func useDemo() {
        generation = UUID()
        if hasScopedAccess { directory?.stopAccessingSecurityScopedResource() }
        hasScopedAccess = false
        directory = nil
        defaults.removeObject(forKey: key)
    }

    private func apply(_ url: URL) {
        if hasScopedAccess { directory?.stopAccessingSecurityScopedResource() }
        directory = url
        hasScopedAccess = url.startAccessingSecurityScopedResource()
    }
}
