import Foundation

enum ApplicationFormResolver {
    static func control(_ label: String, roles: Set<String>, scene: DesktopScene) throws -> DesktopControl {
        guard !ApplicationTargetResolver.protected(label) else { throw ApplicationActionError.protectedAction }
        let target = ApplicationTargetResolver.normalized(label)
        guard !target.isEmpty else { throw ApplicationActionError.clarification("Précise le nom du champ.") }
        var candidates = scene.controls.filter { $0.enabled && roles.contains($0.role)
            && (ApplicationTargetResolver.normalized($0.label) == target || ApplicationTargetResolver.normalized($0.identifier) == target) }
        // case ou radio : « le filtre alexexemple » → « Filtrer les personnes assignées par alexexemple »,
        // si UN SEUL contrôle porte tous les mots dits (hors petits mots et mots de forme)
        // banc du 13/12 : de même pour l'option d'une liste ouverte (« prix croissant » → « Prix : Ordre croissant »)
        if candidates.isEmpty, roles.isSubset(of: ["AXCheckBox", "AXRadioButton", "AXMenuItem"]) {
            let skip: Set<String> = ["le", "la", "les", "l", "de", "du", "des", "a", "la case", "case", "filtre", "filter", "option", "the", "box", "checkbox", "cocher"]
            let words = target.split(separator: " ").map(String.init).filter { !skip.contains($0) }
            if !words.isEmpty {
                let loose = scene.controls.filter { c in c.enabled && roles.contains(c.role)
                    && words.allSatisfy { w in ApplicationTargetResolver.normalized(c.label).split(separator: " ").contains { $0 == w } } }
                if loose.count == 1 { candidates = loose }
            }
        }
        guard candidates.count == 1, let item = candidates.first else {
            throw ApplicationActionError.clarification(candidates.isEmpty ? "Le champ \(label) n'est pas visible." : "Plusieurs champs portent le nom \(label). Précise lequel.")
        }
        guard !ApplicationTargetResolver.protected(item.label), !ApplicationTargetResolver.protected(item.identifier) else { throw ApplicationActionError.protectedAction }
        return item
    }
    static func checked(_ control: DesktopControl) -> Bool? {
        switch control.value.lowercased() {
        case "1", "true", "on": true
        case "0", "false", "off": false
        default: nil
        }
    }
    /// L'option est-elle celle qui est choisie ? Le même nom, ou (banc du 13/12) une valeur qui porte tous les mots dits.
    static func optionSelected(_ option: String, control: DesktopControl) -> Bool {
        let value = ApplicationTargetResolver.normalized(control.value), wanted = ApplicationTargetResolver.normalized(option)
        if value == wanted { return true }
        let words = wanted.split(separator: " ").map(String.init).filter { !["le", "la", "les", "l", "de", "du", "des", "par"].contains($0) }
        let have = Set(value.split(separator: " ").map(String.init))
        return !words.isEmpty && !value.isEmpty && words.allSatisfy(have.contains)
    }
}
