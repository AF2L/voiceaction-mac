// Lit dans l'app Spotify (accessibilité du Mac) les liens visibles vers des titres, artistes, albums et playlists,
// dans l'ordre de la page. Sortie : une ligne JSON par lien {"sorte","id","texte"}. Usage : liens [secondes_max]
import AppKit
import ApplicationServices

let maxi = CommandLine.arguments.count > 1 ? Double(CommandLine.arguments[1]) ?? 4 : 4
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.spotify.client").first else {
    print("{\"erreur\":\"spotify fermé\"}"); exit(2)
}
let racine = AXUIElementCreateApplication(app.processIdentifier)
AXUIElementSetAttributeValue(racine, "AXManualAccessibility" as CFString, kCFBooleanTrue)
// Après un redémarrage de Spotify, AXManualAccessibility seul ne suffisait plus : la page restait vide (226 éléments,
// aucun lien, vu le 2026-11-29 à 21 h 25). AXEnhancedUserInterface, posé aussi par le premier lecteur, la rouvre.
AXUIElementSetAttributeValue(racine, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)

func valeur(_ e: AXUIElement, _ nom: String) -> CFTypeRef? {
    var v: CFTypeRef?
    return AXUIElementCopyAttributeValue(e, nom as CFString, &v) == .success ? v : nil
}
func texte(_ e: AXUIElement, _ nom: String) -> String { (valeur(e, nom) as? String) ?? "" }
func enfants(_ e: AXUIElement) -> [AXUIElement] { (valeur(e, kAXChildrenAttribute) as? [AXUIElement]) ?? [] }
func echapper(_ s: String) -> String {
    let d = try! JSONSerialization.data(withJSONObject: [s]); let t = String(data: d, encoding: .utf8)!
    return String(t.dropFirst().dropLast())
}
let debut = Date()
// Parcours en profondeur, dans l'ordre de la page.
var pile = [racine]
var vus = 0
var sortie: [String] = []
while let e = pile.popLast(), vus < 30000, Date().timeIntervalSince(debut) < maxi {
    vus += 1
    if texte(e, kAXRoleAttribute) == "AXLink", let u = valeur(e, "AXURL") {
        let url = (u as? URL)?.absoluteString ?? (u as? String) ?? "\(u)"
        for sorte in ["track", "artist", "album", "playlist"] {
            if let r = url.range(of: "/\(sorte)/") {
                let id = String(url[r.upperBound...].prefix { $0.isLetter || $0.isNumber })
                var t = [texte(e, kAXTitleAttribute), texte(e, kAXDescriptionAttribute)].first { !$0.isEmpty } ?? ""
                if t.isEmpty { t = enfants(e).map { texte($0, kAXValueAttribute) }.joined(separator: " ") }
                sortie.append("{\"sorte\":\"\(sorte)\",\"id\":\"\(id)\",\"texte\":\(echapper(t))}")
            }
        }
    }
    pile.append(contentsOf: enfants(e).reversed())
}
for s in sortie { print(s) }
FileHandle.standardError.write("éléments lus : \(vus) en \(String(format: "%.1f", Date().timeIntervalSince(debut))) s\n".data(using: .utf8)!)
