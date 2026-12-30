import Foundation
import CryptoKit

/// Le contenu d'un document reste une donnée. Il n'est jamais transmis au
/// parseur de commandes ni à un modèle ; seules des références nommées sont résolues.
struct ApplicationDocumentSource: Sendable {
    let catalog: FileMissionCatalog
    let filename: String
    let file: URL
    let text: String
    let sha256: String

    static func capture(reference: String, catalog: FileMissionCatalog) throws -> Self {
        guard !reference.contains("/"), !reference.contains("\\") else {
            throw ApplicationActionError.clarification("Donne le nom du document dans le dossier choisi, sans chemin.")
        }
        if catalog.isDemonstration { try catalog.prepareDemo() }
        let names = try catalog.names()
        let matches = FileVoiceTarget.matches(reference, filenames: names)
        guard matches.count == 1 else {
            throw FileSelectionRequired(filenames: matches.isEmpty ? names : matches,
                reason: matches.isEmpty ? "Ce document n'est pas dans le dossier choisi." : "Plusieurs documents correspondent à ce nom.")
        }
        let file = try catalog.resolve(matches[0])
        let data = try boundedRead(file)
        guard let text = String(data: data, encoding: .utf8), !text.isEmpty, text.count <= 4000 else {
            throw ApplicationActionError.clarification("Le transfert accepte un document UTF-8 non vide de 4 000 caractères maximum.")
        }
        return .init(catalog: catalog, filename: matches[0], file: file, text: text, sha256: digest(data))
    }
    func validate() throws {
        let current = try catalog.resolve(filename)
        guard current == file, Self.digest(try Self.boundedRead(current)) == sha256 else {
            throw ApplicationActionError.noEvidence("Le document \(filename) a changé depuis la préparation. Redonne la consigne pour utiliser sa nouvelle version.")
        }
    }
    private static func boundedRead(_ file: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: 12001) ?? Data()
        guard data.count <= 12000 else { throw ApplicationActionError.clarification("Le document dépasse 12 000 octets.") }
        return data
    }
    private static func digest(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
}
extension ApplicationOperation {
    var documentReference: String? {
        switch self { case .draftDocument(let reference), .fillDocument(_, let reference): reference; default: nil }
    }
}
