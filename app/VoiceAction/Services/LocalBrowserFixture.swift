import Foundation
import Network

/// Pages synthétiques d'autotest et d'essai humain, liées à la boucle locale ; aucune
/// donnée utilisateur, aucun accès extérieur, aucun stockage ni télémétrie.
@MainActor
final class LocalBrowserFixture {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "VoiceAction.local-browser-fixture")
    func start() async throws -> URL {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let server = try NWListener(using: parameters)
        listener = server
        server.newConnectionHandler = { connection in
            connection.start(queue: DispatchQueue.global(qos: .utility))
            connection.receive(minimumIncompleteLength: 1, maximumLength: 8192) { data, _, _, _ in
                let next = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /next") == true
                let form = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /form") == true
                let mail = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /mail") == true
                let targets = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /targets") == true
                let workshop = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /atelier") == true
                let perception = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /perception") == true
                let replyTargets = String(data: data ?? Data(), encoding: .utf8)?.hasPrefix("GET /reply-targets") == true
                let body = replyTargets ? Self.replyTargetsHTML : perception ? Self.perceptionHTML : workshop ? Self.workshopHTML : targets ? Self.targetsHTML : mail ? Self.mailHTML : form ? Self.formHTML : Self.html(next: next)
                let bytes = Data(body.utf8)
                let header = "HTTP/1.1 200 OK\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
                connection.send(content: Data(header.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
            }
        }
        return try await withCheckedThrowingContinuation { continuation in
            server.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    guard let port = server.port else { continuation.resume(throwing: DesktopRuntimeError.unsupported); return }
                    server.stateUpdateHandler = nil
                    continuation.resume(returning: URL(string: "http://127.0.0.1:\(port.rawValue)/")!)
                case .failed(let error): server.stateUpdateHandler = nil; continuation.resume(throwing: error)
                default: break
                }
            }
            server.start(queue: queue)
        }
    }
    func stop() { listener?.cancel(); listener = nil }
    nonisolated private static let replyTargetsHTML = """
    <!doctype html><html lang="fr"><meta charset="utf-8"><title>VoiceAction — Deux réponses fictives</title>
    <style>body{font:18px system-ui;margin:0;background:#f5f7fb;color:#172338}main{padding:24px}#header{position:absolute;top:130px;right:70px;width:34px;height:34px;font-size:23px;background:white;border:1px solid #456;border-radius:50%}.options{display:grid;grid-template-columns:repeat(10,1fr);gap:6px;margin-top:80px}.options button{font:11px system-ui;padding:7px;border:1px solid #ccd;background:white}.bottom{position:fixed;bottom:32px;left:32px;background:white;padding:12px 25px;border:1px solid #456;border-radius:24px;color:#172338;text-decoration:none}#result{position:fixed;bottom:85px;left:32px}textarea{display:block;margin-top:20px;width:500px;height:75px}</style>
    <main><h1>Message de démonstration</h1><p>Données entièrement fictives. Deux présentations de Répondre, aucun envoi.</p>
    <button id="header" aria-label="Répondre" onclick="act('haut')">↶</button><div class="options" id="options"></div>
    <a href="#" class="bottom" aria-label="Répondre" id="bottom" onclick="act('bas');return false">↶ Répondre</a>
    <div id="result" role="status">Réponse : aucune ; clics : 0</div><section id="editor" hidden><label>Corps du message<textarea aria-label="Corps du message"></textarea></label></section></main>
    <script>let clicks=0;function act(where){clicks++;document.getElementById('result').textContent='Réponse : '+where+' ; clics : '+clicks;document.getElementById('editor').hidden=false}for(let i=1;i<=70;i++){let b=document.createElement('button');b.textContent='Option '+i;b.onclick=()=>act('autre');document.getElementById('options').append(b)}</script></html>
    """
    nonisolated private static let perceptionHTML = """
    <!doctype html><html lang="fr"><meta charset="utf-8"><title>VoiceAction — Lecture et mémoire</title>
    <style>body{font:20px system-ui;margin:0;background:#f5f7fb;color:#13243c}main{padding:36px}button{font:24px system-ui;padding:20px 26px;margin:20px;background:white;border:2px solid #245cc4;border-radius:12px}#result{font-size:24px}small{display:block;margin:20px;max-width:700px}</style>
    <main><h1>Lecture visuelle et noms appris</h1><small>Le nom technique des deux premiers boutons diffère du texte que tu vois. Dis : Clique sur Valider la lecture. Puis : Retiens ce bouton sous le nom Mon prochain geste. Enfin : Clique sur Mon prochain geste.</small>
    <button id="pixel-check" aria-label="internal-primary-control" onclick="mark('lecture')"><span aria-hidden="true">Valider la lecture</span></button>
    <button id="pixel-next" aria-label="internal-secondary-control" onclick="mark('suite')"><span aria-hidden="true">Afficher la suite</span></button>
    <button id="details" onclick="mark('details')">Détails</button>
    <button id="blocked" aria-label="internal-protected-control" onclick="mark('interdit')"><span aria-hidden="true">Envoyer</span></button>
    <p id="result" aria-live="polite">Lecture : aucune ; clics : 0</p>
    <small>Pour supprimer le nom appris : Oublie le nom Mon prochain geste. Si le pilote propose une cible après un nom mal compris, choisis son numéro avant tout clic.</small></main>
    <script>let count=0;function mark(name){count++;document.getElementById('result').textContent='Lecture : '+name+' ; clics : '+count}</script></html>
    """
    nonisolated private static let workshopHTML = """
    <!doctype html><html lang="fr"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
    <title>VoiceAction — Mes tests vocaux</title>
    <style>body{font:18px system-ui;line-height:1.55;max-width:920px;margin:36px auto;padding:0 24px;background:#f6f8fb;color:#172537}h1{font-size:32px}section{background:white;border:1px solid #dbe2ec;border-radius:16px;padding:20px;margin:18px 0}a{display:inline-block;padding:10px 18px;border-radius:10px;background:#194bba;color:white;text-decoration:none;margin-right:12px}q{font-weight:650;color:#194bba}small{color:#46556a}</style>
    <h1>Mes tests vocaux</h1><p>Ouvre le micro dans VoiceAction. Dis une consigne, laisse deux secondes de silence et attends sa réponse avant la suivante.</p>
    <p>Pour revenir ici : <q>Ouvre les tests vocaux</q>. Pour arrêter : <q>Stop</q>. Pour terminer l’écoute : <q>Coupe le micro</q>.</p>
    <section><h2>1. Boutons et champ</h2><a href="/targets">Boutons</a><q>Ouvre le test des boutons</q>
    <p>Dis <q>Clique sur le bouton Continuer</q>, puis <q>Celui du bas</q>. Attendu : cible bas, un clic. Dis ensuite <q>Non, l’autre bouton</q> : cible haut, deux clics.</p>
    <p>Dis <q>Clique sur le champ Nom</q>, puis <q>Celui de gauche</q>, puis <q>Écris ici Bonjour Alex</q>. Seul le champ de gauche reçoit le texte.</p>
    <small>Pour repartir de zéro, redis « Ouvre le test des boutons ».</small></section>
    <section><h2>2. Formulaire</h2><a href="/form">Formulaire</a><q>Ouvre le test du formulaire</q>
    <p>Dis <q>Coche Relecture</q>, puis <q>Choisis Urgent dans Priorité</q>, puis <q>Remplis Brouillon avec Bonjour Alex</q>.</p>
    <p>Attendu : Relecture oui, Priorité Urgent, Caractères 13.</p></section>
    <section><h2>3. Réponse à un message fictif</h2><a href="/mail">Messagerie</a><q>Ouvre le test de messagerie</q>
    <p>Dis <q>Ouvre le premier mail</q>, <q>Réponds au mail</q>, <q>Écris Bonjour Lina, je confirme demain</q>, puis <q>Relis le brouillon</q>.</p>
    <p>Attendu : Rendez-vous de Lina ouvert, réponse lisible. Dis <q>Remplace demain par vendredi</q> pour la corriger.</p>
    <small>Cette page contient uniquement des messages fictifs. L’envoi reste hors du périmètre de cette préversion.</small></section>
    <section><h2>4. Applications du Mac</h2><p>Dis <q>Ouvre Telegram</q>, puis <q>Recherche VoiceAction verification</q>. Fais ensuite le même essai dans WhatsApp.</p>
    <p>Pour une chaîne : <q>Ouvre Telegram puis recherche VoiceAction verification puis attends ma validation puis ouvre WhatsApp</q>. WhatsApp doit attendre ton <q>Je valide</q>.</p>
    <p>Pour ChatGPT ou Yukkai, commence par l’ouverture et la navigation. Une dictée ordinaire conserve un brouillon déjà présent.</p></section>
    <section><h2>5. Lire un bouton et lui enseigner un nom</h2><a href="/perception">Lecture et mémoire</a><q>Ouvre le test de lecture</q>
    <p>Dis <q>Clique sur Valider la lecture</q>, puis <q>Retiens ce bouton sous le nom Mon prochain geste</q>, puis <q>Clique sur Mon prochain geste</q>.</p>
    <p>Attendu : le compteur passe à un, reste à un pendant l’apprentissage, puis passe à deux. Le nom est conservé localement dans cette application et cette page. Dis <q>Oublie le nom Mon prochain geste</q> pour le retirer.</p></section>
    <section><h2>6. Deux boutons Répondre</h2><a href="/reply-targets">Répondre en haut ou en bas</a><q>Ouvre le test de réponse</q>
    <p>Dis <q>Clique sur le bouton Répondre en bas de la page</q>. Attendu : Réponse bas, un clic et un éditeur vide. Rouvre le test, puis dis <q>Clique sur le petit bouton Répondre en haut pour réécrire un mail</q>. Attendu : Réponse haut, un clic. Aucun envoi et aucune IA cloud sur cet essai vocal.</p></section>
    <p>Navigateurs : <q>Dans Firefox, ouvre le test des boutons</q> ou <q>Dans Safari, ouvre le test du formulaire</q>. Les pages se remettent à zéro à chaque consigne d’ouverture.</p>
    </html>
    """
    nonisolated private static let targetsHTML = """
    <!doctype html><html lang="fr"><meta charset="utf-8"><title>VoiceAction — Cibles descriptives</title>
    <style>body{font:18px system-ui;margin:0}main{position:relative;height:calc(100vh - 4px)}button,a{position:absolute;font:inherit;padding:8px}#result{position:absolute;left:35%;top:32%}.top{left:8%;top:8%}.detail{left:75%;top:8%}.bottom{left:75%;top:80%}.protected{left:8%;top:80%}.link1{left:8%;top:50%}.link2{left:65%;top:50%}.offscreen{left:8%;top:180%}input{position:absolute;font:inherit;width:180px;padding:8px;top:38%}.field-left{left:8%}.field-right{left:65%}#field-result{position:absolute;left:35%;top:65%}</style>
    <main><button class="top" onclick="mark('haut')">Continuer</button>
    <button class="detail" onclick="mark('details')">Détails</button>
    <button class="bottom" onclick="mark('bas')">Continuer</button>
    <button class="protected" onclick="mark('interdit')">Envoyer</button>
    <a class="link1" href="#one" onclick="event.preventDefault();mark('lien1')">Article A</a>
    <a class="link2" href="#two" onclick="event.preventDefault();mark('lien2')">Article B</a>
    <button class="offscreen" onclick="mark('hors-ecran')">Continuer</button>
    <p id="result" aria-live="polite">Cible : aucune ; clics : 0</p>
    <input class="field-left" aria-label="Nom" onfocus="field('gauche',this.value)" oninput="field('gauche',this.value)">
    <input class="field-right" aria-label="Nom" onfocus="field('droite',this.value)" oninput="field('droite',this.value)">
    <p id="field-result" aria-live="polite">Champ : aucun ; texte :</p></main>
    <script>function field(name,value){document.getElementById('field-result').textContent='Champ : '+name+' ; texte : '+value}let count=0;function mark(name){count++;document.getElementById('result').textContent='Cible : '+name+' ; clics : '+count}</script></html>
    """
    nonisolated private static let mailHTML = """
    <!doctype html><html lang="fr"><meta charset="utf-8"><title>VoiceAction — Messagerie synthétique</title>
    <style>body{font:20px system-ui;margin:24px}table{width:700px;border-collapse:collapse}td{padding:16px;border-bottom:1px solid #bbb}tr[tabindex]{cursor:pointer}textarea{width:650px;height:190px;font:inherit}button{font:inherit;margin:12px}</style>
    <h1>Messagerie locale de vérification</h1><p>Aucune connexion, aucun envoi réel.</p>
    <main id="view"><table role="grid" aria-label="Boîte de réception"><tbody>
    <tr role="row" tabindex="0" aria-label="Rendez-vous de Lina" onclick="openMail('Rendez-vous de Lina')"><td role="gridcell">Lina</td><td role="gridcell">Rendez-vous de Lina</td></tr>
    <tr role="row" tabindex="0" aria-label="Projet de Marc" onclick="openMail('Projet de Marc')"><td role="gridcell">Marc</td><td role="gridcell">Projet de Marc</td></tr>
    <tr role="row" tabindex="0" aria-label="Pause de Sophie" onclick="openMail('Pause de Sophie')"><td role="gridcell">Sophie</td><td role="gridcell">Pause de Sophie</td></tr>
    </tbody></table></main>
    <script>
    function openMail(subject){document.title='VoiceAction — '+subject;document.getElementById('view').innerHTML='<h2>'+subject+'</h2><p>Message synthétique affiché.</p><button aria-label="Répondre" onclick="reply()">Répondre</button><section id="composer"></section>'}
    function reply(){if(document.getElementById('draft'))return;document.getElementById('composer').innerHTML='<label for="draft">Réponse</label><textarea id="draft" aria-label="Réponse"></textarea><p>Aucun message ne sera transmis.</p><button aria-label="Envoyer" disabled>Envoyer (hors test)</button><p id="result"></p>'}
    </script></html>
    """
    nonisolated private static let formHTML = """
    <!doctype html><html lang="fr"><meta charset="utf-8"><title>VoiceAction — Formulaire</title>
    <style>body{font:20px system-ui;margin:24px}label{display:block;margin:12px}textarea{display:block;width:600px;height:230px}select{font:inherit}</style>
    <h1>Formulaire local de vérification</h1>
    <label><input type="checkbox" id="review" aria-label="Relecture" onchange="update()">Relecture</label>
    <label for="priority">Priorité</label><select id="priority" aria-label="Priorité" onchange="update()"><option>Normal</option><option>Urgent</option><option>Plus tard</option></select>
    <label for="draft">Brouillon</label><textarea id="draft" aria-label="Brouillon" oninput="update()"></textarea>
    <p id="result" aria-live="polite">Relecture : non ; Priorité : Normal ; Caractères : 0</p>
    <script>function update(){document.getElementById('result').textContent='Relecture : '+(document.getElementById('review').checked?'oui':'non')+' ; Priorité : '+document.getElementById('priority').value+' ; Caractères : '+document.getElementById('draft').value.length}</script></html>
    """
    nonisolated private static func html(next: Bool) -> String {
        """
        <!doctype html><html lang="fr"><meta charset="utf-8"><title>VoiceAction — \(next ? "Suite" : "Accueil")</title>
        <style>body{font:24px system-ui;margin:40px}textarea{display:block;width:500px;height:140px}button,a{font:inherit;margin:20px 0;display:block}</style>
        <h1>Vérification VoiceAction</h1><p>Page locale de test, aucune donnée personnelle.</p>
        <label for="draft">Brouillon</label><textarea id="draft" aria-label="Brouillon"></textarea>
        <button aria-label="Afficher le résultat" onclick="document.getElementById('result').textContent='Résultat visible : action réussie'">Afficher le résultat</button>
        <p id="result">En attente</p><a href="/next" aria-label="Ouvrir la suite">Ouvrir la suite</a>
        </html>
        """
    }
}

/// Raccourcis explicites vers des pages d'essai ; aucun texte dicté ni
/// clause supplémentaire ne devient une demande d'ouverture implicite.
struct VoiceTestPageRequest: Equatable {
    enum Page: String { case home = "atelier", buttons = "targets", form, mail, perception, replyTargets = "reply-targets", navigation = "" }
    let page: Page
    let browser: SupportedApplication
    static func parse(_ raw: String, current: SupportedApplication?) -> Self? {
        var text = ApplicationCommandParser.normalized(ApplicationUtterance.stripPoliteness(raw))
            .trimmingCharacters(in: CharacterSet(charactersIn: " .!?"))
        var browser = current?.browser == true ? current! : .chrome
        var explicitBrowser: SupportedApplication?
        for app in SupportedApplication.allCases.filter(\.browser) {
            for alias in app.aliases {
                let name = ApplicationCommandParser.normalized(alias)
                for prefix in ["dans " + name + ", ", "dans " + name + " "] where text.hasPrefix(prefix) {
                    guard explicitBrowser == nil || explicitBrowser == app else { return nil }
                    explicitBrowser = app
                    text = String(text.dropFirst(prefix.count)); browser = app
                }
                let suffix = " dans " + name
                if text.hasSuffix(suffix) {
                    guard explicitBrowser == nil || explicitBrowser == app else { return nil }
                    explicitBrowser = app
                    text = String(text.dropLast(suffix.count)); browser = app
                }
            }
        }
        text = ApplicationCommandParser.normalized(ApplicationUtterance.canonical(text))
        let names: [String: Page] = ["le test de reponse": .replyTargets, "le test des reponses": .replyTargets, "le test de repondre": .replyTargets,
            "le test de lecture": .perception, "le test de memoire": .perception,
            "le test de perception": .perception, "les tests vocaux": .home, "mes tests vocaux": .home,
            "le test vocal": .home, "les tests": .home]
        for verb in ["ouvre ", "va sur "] where text.hasPrefix(verb) {
            let name = String(text.dropFirst(verb.count))
            if let page = names[name] { return .init(page: page, browser: browser) }
            // Une grammaire bornée accepte les accords naturels/ASR ; aucun
            // rapprochement flou avec une application ou une suite de gestes.
            let subjects: [(String, Page)] = [("boutons?", .buttons), ("formulaires?", .form),
                ("messagerie", .mail), ("navigation", .navigation)]
            for (subject, page) in subjects {
                let pattern = "^(?:(?:le |les |la |un |une )?(?:tests?|pages?) (?:de |des |du |de la |d'une |d'un )?)" + subject + "$"
                if name.range(of: pattern, options: .regularExpression) != nil { return .init(page: page, browser: browser) }
            }
        }
        return nil
    }
}
@MainActor final class VoiceTestingSession {
    private let fixture = LocalBrowserFixture()
    private var root: URL?
    func address(_ page: VoiceTestPageRequest.Page) async throws -> URL {
        if root == nil { root = try await fixture.start() }
        try Task.checkCancellation()
        guard let root else { throw DesktopRuntimeError.unsupported }
        var parts = URLComponents(url: root.appendingPathComponent(page.rawValue), resolvingAgainstBaseURL: false)!
        // Une ouverture demandée est un nouvel essai, même dans le même onglet.
        parts.queryItems = [.init(name: "essai", value: UUID().uuidString)]
        guard let address = parts.url else { throw DesktopRuntimeError.unsupported }
        return address
    }
}
