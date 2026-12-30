import Foundation

/// Liste exhaustive de textes créés par nos suites ; pas de normalisation,
/// préfixe, reconnaissance floue ou contenu provenant d'un document personnel.
enum YukkaiAcceptanceData {
    static func ownedTexts() throws -> Set<String> {
        let planning = try ApplicationDocumentSource.capture(reference: "Planning Jarvis", catalog: .demo).text
        return [planning, "VoiceAction : brouillon local de test, sans envoi.", "Brouillon de la mission longue, sans envoi.", "brouillon local de vérification", "brouillon local de vérification."]
    }
}
