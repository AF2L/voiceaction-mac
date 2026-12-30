#!/usr/bin/env python3
"""Essai : un site nommé suffit (chef/sites.py, chef/voiceaction.py, route directe de chef/carnet.py), sans le Mac.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_site_nomme.py

Les phrases sont celles d'Alex dans le journal du 2026-12-02 à 0 h. VoiceAction et le cerveau sont des doublures.
A. Lire la phrase : site, navigateur, ce qu'il faut chercher ; rien sans verbe d'action, ni avec deux sites.
B. Agir : la recherche du site s'ouvre, la première VIDÉO est cliquée (ni la publicité, ni la fiche de la chaîne) et
   prouvée par l'adresse ; sans preuve, Ana le dit ; site déjà ouvert : pas de nouvel onglet ; une demande en plus
   passe à la boucle ; envoyer reste refusé ; l'adresse vient toujours de la table.
C. La route directe : la phrase n'attend pas que le cerveau choisisse un outil ; une question sur YouTube y va.
D. Une question polie devient un ordre, sans changer un autre mot ; le menu d'outils se montre pour un site nommé.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

VIDEO = "ON A TESTÉ LES PIRES HÔTELS DU MONDE par Amixem 2,3 M de vues il y a 3 jours 28 minutes"


def e(n, role, name, zone="milieu"):
    return {"n": n, "role": role, "name": name, "states": [], "zone": zone}


RESULTATS = [e(1, "champ", "Rechercher", "haut"), e(2, "lien", "Accueil", "haut"),
             e(3, "lien", "Cyber Monday : 60 % de remise sur Adobe Creative Cloud"), e(4, "lien", "Visiter le site"),
             e(5, "lien", "Amixem"), e(6, "lien", "S’abonner"), e(7, "lien", VIDEO),
             e(8, "lien", "Amixem : le best-of · 12:41"), e(9, "bouton", "Envoyer")]
ACCUEIL = [e(1, "champ", "Rechercher", "haut"), e(2, "lien", "Accueil", "haut"), e(3, "lien", "Jazz pour travailler · 3:02:11")]


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


class FaussePorte:
    """Un navigateur de carton : sait sur quel site il est, et si une vidéo est ouverte."""
    dernier = None

    def __init__(self, sur="", video_ok=True, ouvre=True, scene=None):
        self.session, self.appels = "s", []
        self.sur, self.video, self.video_ok, self.ouvre, self.scene = sur, False, video_ok, ouvre, scene or RESULTATS
        FaussePorte.dernier = self

    def etat(self):
        return {"ready": True, "session": "s"}

    def appeler(self, nom, a=None):
        a = a or {}
        self.appels.append((nom, a))
        if nom == "voiceaction_scene":
            return {"entries": self.scene}, False
        if nom == "voiceaction_wait_for":
            (cle, valeur), = a["condition"].items()
            return {"met": (valeur == "watch" and self.video) or (valeur != "watch" and valeur in self.sur)}, False
        if nom == "voiceaction_act":
            action = a["action"]
            if action["action"] == "navigate":
                if not self.ouvre:
                    return {"state": "failed"}, True
                self.sur = action["url"]
            if action["action"] == "click":
                vise = next(x for x in self.scene if f"#{x['n']}" == a.get("target"))
                self.video = self.video_ok and any(c.isdigit() for c in vise["name"]) and "Adobe" not in vise["name"]
        return {"state": "completed"}, False

    def consigne(self, texte, app=None, request_id=None):
        self.appels.append(("voiceaction_instruct", {"text": texte, "app": app}))
        return {"state": "completed", "understood": ["fait"]}, False

    def fermer(self):
        pass

    def adresses(self):
        return [a["action"]["url"] for n, a in self.appels if n == "voiceaction_act" and a["action"]["action"] == "navigate"]

    def clics(self):
        return [a.get("target") for n, a in self.appels if n == "voiceaction_act" and a["action"]["action"] == "click"]

    def apps(self):
        return {a["action"]["app"] for n, a in self.appels if n == "voiceaction_act"}


class FausseBoite:
    def __init__(self):
        self.appels = []

    def executer(self, nom, args, tour=None, annoncer=None):
        self.appels.append((nom, args, getattr(tour, "entendu", None)))
        if annoncer:
            annoncer("Je m'en occupe.")

        class R:
            sorte, phrase, faits = "fait", "Dans Firefox, j'ai ouvert YouTube.", {}
        return R()


def main():
    import carnet
    import outils
    import services
    import sites
    import voiceaction as va

    va._ouvrir = lambda ident, pret: True
    va._mettre_devant = lambda ident: True
    va._devant = lambda: "essai"
    va.time.sleep = lambda s: None
    va.bras.PAUSE_PAGE = 0
    services.ecran_verrouille = lambda: False
    c = []
    amixem = "Est-ce que tu peux mettre une vidéo d'Amixem sur YouTube, s'il te plaît ?"
    # A. Lire la phrase
    lus = {p: sites.lire(p) for p in (
        amixem, "Non, tu peux le faire toi, ouvrir Firefox, YouTube et mettre une vidéo dans Mixem.",
        "Est-ce que tu peux ouvrir YouTube sur Chrome ?", "Non, mais tu peux ouvrir YouTube sur Facebook sur...",
        "C'est quoi YouTube ?", "Firefox.", "Mets du Måneskin sur Spotify.", "Cherche la tour Eiffel sur Wikipédia.",
        "Dans Chrome, cherche jazz sur YouTube et ouvre le premier résultat.", "Ana, ouvre Gmail.")}
    v = list(lus.values())
    c += [("A. « mettre une vidéo d'Amixem sur YouTube » : YouTube, Firefox, chercher « Amixem », lire",
           v[0] and (v[0]["cle"], v[0]["navigateur"], v[0]["recherche"], v[0]["lecture"]) == ("youtube", "firefox", "Amixem", True)),
          ("A. « ouvrir Firefox, YouTube et mettre une vidéo dans Mixem » : chercher « Mixem », lire",
           v[1] and (v[1]["recherche"], v[1]["lecture"], v[1]["navigateur"]) == ("Mixem", True, "firefox")),
          ("A. « ouvrir YouTube sur Chrome ? » : YouTube dans Chrome, rien à chercher",
           v[2] and (v[2]["cle"], v[2]["navigateur"], v[2]["recherche"]) == ("youtube", "chrome", "")),
          ("A. deux sites nommés, une question sans ordre, « Firefox. », Spotify : rien n'est décidé ici",
           v[3] is None and v[4] is None and v[5] is None and v[6] is None),
          ("A. « cherche la tour Eiffel sur Wikipédia » : la recherche du site, avec ses mots",
           v[7] and v[7]["adresse"] == "https://fr.wikipedia.org/w/index.php?search=tour+Eiffel" and not v[7]["lecture"]),
          ("A. une demande en plus (« et ouvre le premier résultat ») : pas « simple », la boucle fera la suite",
           v[8] and not v[8]["simple"] and v[8]["navigateur"] == "chrome"),
          ("A. « va sur wikipedia.org » : le site de la table, « .org » n'est pas pris pour une recherche",
           (lambda d: d and (d["cle"], d["recherche"], d["adresse"]) == ("wikipedia", "", "https://fr.wikipedia.org/"))(
               sites.lire("Dans Firefox, va sur wikipedia.org."))),
          ("A. « Ana, ouvre Gmail. » : son prénom n'est pas pris pour une recherche",
           v[9] and (v[9]["cle"], v[9]["recherche"], v[9]["simple"]) == ("gmail", "", True))]

    pieges = {  # phrases de l'épreuve de la session écran (epreuve_fiches.py) et du journal du 2026-12-02
        "Mets-moi une vidéo de Squeezie sur YouTube.": ("youtube", "Squeezie", True, "firefox"),
        "Tu peux chercher des chaussures de running sur Amazon ?": ("amazon", "chaussures de running", False, "firefox"),
        "Sur YouTube, lance un tuto de guitare dans Chrome.": ("youtube", "tuto de guitare", True, "chrome"),
        "Je voudrais regarder un documentaire sur les volcans sur YouTube.": ("youtube", "documentaire sur les volcans", True, "firefox"),
        "Est-ce que tu pourrais aller sur Amazon ?": ("amazon", "", False, "firefox"),
        "Tu m'ouvres YouTube ?": ("youtube", "", False, "firefox"),
        "Non mais ouvre Netflix dans Chrome.": ("netflix", "", False, "chrome"),
        "Je regarde souvent Netflix le soir.": None,
        "Mets-moi une vidéo de Mcfly et Carlito sur YouTube.": ("youtube", "Mcfly et Carlito", True, "firefox"),
        "Cherche Simon et Garfunkel sur Wikipédia": ("wikipedia", "Simon et Garfunkel", False, "firefox"),
        # la dictée d'Alex et la voix d'Ana, prises pour des ordres le 2026-12-02 à 12 h 17
        "Les actions. Ce YouTube n'est pas capable d'arrêter une vidéo alors qu'il suffit juste de cliquer sur la vidéo "
        "pour la mettre en pause.": None,
        "Tu veux que je confie ça à Claude ? Trouvez pourquoi le micro ne fonctionne pas sur YouTube ?": None,
        "Elle a du mal à comprendre les actions sur YouTube.": None,
        "Il suffit de cliquer sur la vidéo YouTube pour la mettre en pause.": None,
        "Tu connais YouTube ?": None, "J'ai regardé une vidéo sur YouTube hier soir.": None, "Alors tu as ouvert Gmail ?": None,
        "Envoie un mail à Grégoire sur Gmail.": None, "Supprime mes mails dans Gmail.": None, "Ouvre Google Chrome.": None,
        "Tu m'ouvres le mail de Google Agenda ?": None, "Ouvre le mail de la banque.": None, "Ouvre WhatsApp.": None,
        # « Laisse tomber la musique, … » : le début parle de la musique, la suite est l'ordre (mesure du 2026-12-03)
        "Laisse tomber la musique, mets une vidéo de cuisine sur YouTube.": ("youtube", "cuisine", True, "firefox"),
        "Arrête la musique et mets une vidéo de cuisine sur YouTube.": ("youtube", "cuisine", True, "firefox"),
        "Coupe la musique, ouvre Gmail dans Chrome.": ("gmail", "", False, "chrome"),
        "Bon, laisse tomber la musique. Mets-moi une vidéo de Mcfly et Carlito sur YouTube.": ("youtube", "Mcfly et Carlito", True, "firefox"),
        "Laisse tomber la musique.": None, "Arrête la musique sur YouTube.": None, "Laisse tomber YouTube.": None,
        "Laisse tomber la musique, c'est nul YouTube.": None,
        "Dans Firefox, tu as ouvert Gmail et je veux que tu ouvres le mail Google Agenda.": None}
    rates = [p for p, a in pieges.items()
             if (lambda d: d and (d["cle"], d["recherche"], d["lecture"], d["navigateur"]))(sites.lire(p)) != a]
    c.append((f"A. {len(pieges)} phrases pièges : un geste déjà fait, une question, un mail « de Google Agenda », "
              "envoyer, supprimer ne déclenchent rien" + (f" — ratées : {rates}" if rates else ""), not rates))

    # B. Agir
    def jouer(app, phrase, **porte):
        va.PorteVoiceAction = lambda: FaussePorte(**porte)
        FaussePorte.dernier = None
        journal = Journal()
        outil = va.AgirDansApp(journal)
        outil.choisir = lambda *a: {"action": "aucun"}
        return outil.faire({"app": app, "phrase": phrase}), FaussePorte.dernier, journal.evenements

    r, p, ev = jouer("whatsapp", amixem)
    c += [("B. la recherche YouTube s'ouvre dans Firefox, même si le cerveau avait dit une autre app",
           p.adresses() == ["https://www.youtube.com/results?search_query=Amixem"] and p.apps() == {"firefox"}),
          ("B. la première VIDÉO est cliquée : ni la publicité, ni la fiche de la chaîne", p.clics() == ["#7"]),
          ("B. Ana dit ce qu'elle a fait, titre court, sans « trouvé »",
           r.get("phrase_faite") == "Dans Firefox, j'ai cherché Amixem sur YouTube, puis ouvert la vidéo ON A TESTÉ LES "
           "PIRES HÔTELS DU MONDE."),
          ("B. aucune phrase n'est partie telle quelle à VoiceAction", "voiceaction_instruct" not in [n for n, _ in p.appels]),
          ("B. le journal note la façon « site » et « completed »",
           [(x.get("facon"), x.get("etat")) for x in ev if x["type"] == "voiceaction_consigne"] == [("site", "completed")])]
    r, p, ev = jouer("firefox", amixem, video_ok=False)
    c.append(("B. la vidéo ne s'ouvre pas : Ana le dit, sans prétendre l'avoir lancée",
              "erreur" in r and "pas réussi à lancer une vidéo" in r.get("a_dire", "") and "phrase_faite" not in r))
    r, p, ev = jouer("firefox", "Est-ce que tu peux ouvrir YouTube sur Chrome ?")
    c.append(("B. « ouvrir YouTube sur Chrome ? » : YouTube s'ouvre dans Chrome, et c'est tout",
              p.adresses() == ["https://www.youtube.com/"] and p.apps() == {"chrome"} and not p.clics()
              and r.get("phrase_faite") == "Dans Google Chrome, j'ai ouvert YouTube."))
    r, p, ev = jouer("firefox", "Ouvre YouTube.", sur="https://www.youtube.com/watch?v=1")
    c.append(("B. YouTube déjà ouvert : pas de nouvel onglet, Ana dit qu'il l'était déjà",
              not p.adresses() and "déjà ouvert" in r.get("phrase_faite", "")))
    r, p, ev = jouer("chrome", "Dans Chrome, cherche jazz sur YouTube et ouvre le premier résultat.",
                     sur="https://www.youtube.com/", scene=ACCUEIL)
    gestes = [a["action"]["action"] for n, a in p.appels if n == "voiceaction_act"]
    c.append(("B. une demande en plus sur un site déjà ouvert : la boucle fait la suite (chercher dans la page, cliquer)",
              not p.adresses() and gestes == ["search_page", "click"]))
    r, p, ev = jouer("firefox", "Envoie un message à Marc sur Facebook.")
    c.append(("B. « envoie un message sur Facebook » : refusé avant toute ouverture", "erreur" in r and p is None))
    r, p, ev = jouer("firefox", "Ouvre Gmail.", ouvre=False)
    c.append(("B. le site ne s'ouvre pas : Ana le dit", "erreur" in r and "Gmail" in r.get("a_dire", "")))
    table = [s["adresse"] for s in sites.table().values()] + [str(s.get("recherche", "x")).split("{q}")[0]
                                                               for s in sites.table().values()]
    toutes = []
    for phrase in list(lus) + ["Trouve-moi un clavier sans fil sur Leboncoin.", "Lance la dernière vidéo de Squeezie sur YouTube"]:
        d = sites.lire(phrase)
        if d:
            toutes.append(any(d["adresse"].startswith(t) for t in table))
    c.append(("B. toute adresse ouverte commence par une adresse de la table des sites", bool(toutes) and all(toutes)))

    # C. La route directe
    boite, journal, dits = FausseBoite(), Journal(), []
    appr = carnet.Apprentissage(carnet.Carnet(journal, commun.TRAVAIL / "carnet-site-essai.json"), boite, journal, None, None)
    tour = outils.Tour(entendu="Ana, " + amixem, annoncer=dits.append)
    reponse = appr.traiter("Ana, " + amixem, tour)
    c += [("C. la phrase part droit vers l'outil, navigateur Firefox, sans attendre le cerveau",
           [(n, a) for n, a, _ in boite.appels] == [("agir_dans_une_app", {"app": "firefox"})]
           and reponse == ["Dans Firefox, j'ai ouvert YouTube."]),
          ("C. Ana annonce « Je m'en occupe » pendant qu'elle agit", dits == ["Je m'en occupe."])]
    boite.appels.clear()
    # « Laisse tomber la musique, mets une vidéo… » : la vidéo part, et la musique est mise en pause si elle joue.
    class FausseMusique:
        def __init__(self, joue):
            self._joue, self.dernier = joue, None

        def joue(self):
            return self._joue

    laisse = "Laisse tomber la musique, mets une vidéo de cuisine sur YouTube."
    cas = {}
    for nom, joue in (("joue", True), ("silence", False)):
        b = FausseBoite()
        a = carnet.Apprentissage(carnet.Carnet(journal, commun.TRAVAIL / "carnet-site-essai.json"), b, journal, FausseMusique(joue), None)
        cas[nom] = (a.traiter(laisse, outils.Tour(entendu=laisse)), [(n, x) for n, x, _ in b.appels])
    c += [("C. « Laisse tomber la musique, mets une vidéo de cuisine sur YouTube. », la musique joue : elle est mise en pause, "
           "puis la vidéo part, et Ana dit les deux",
           cas["joue"][1] == [("musique", {"action": "pause"}), ("agir_dans_une_app", {"app": "firefox"})]
           and cas["joue"][0] == ["J'ai mis la musique en pause. Dans Firefox, j'ai ouvert YouTube."]),
          ("C. la même phrase quand rien ne joue : Spotify n'est pas touché, la vidéo part",
           cas["silence"][1] == [("agir_dans_une_app", {"app": "firefox"})] and cas["silence"][0] == ["Dans Firefox, j'ai ouvert YouTube."])]
    arrete = "Arrête la musique et mets une vidéo de cuisine sur YouTube."
    c.append(("C. « Arrête la musique et mets une vidéo de cuisine sur YouTube. » n'est plus pris pour « mets la vidéo en pause »",
              sites.lecture(arrete, False) is None and sites.lecture(arrete, True) is None
              and sites.lecture("Arrête la musique et la vidéo.", False) == "pause"
              and sites.lecture("Arrête la musique et mets la vidéo en pause.", False) == "pause"
              and sites.lecture("Arrête la vidéo.", False) == "pause"))
    c.append(("C. « C'est quoi YouTube ? » et « Mets du Måneskin » partent au cerveau",
              appr.traiter("C'est quoi YouTube ?", None) is None and appr.traiter("Mets du Måneskin.", None) is None
              and not boite.appels))

    # D. Question polie → ordre ; menu d'outils
    cas = {"Est-ce que tu peux ouvrir YouTube sur Chrome ?": "ouvre YouTube sur Chrome",
           "Dans Firefox, tu peux cliquer sur Brouillons s'il te plaît ?": "Dans Firefox, clique sur Brouillons",
           "Dans WhatsApp, recherche Grégoire.": "Dans WhatsApp, recherche Grégoire.",
           "Dans Firefox, recherche les horaires du Louvre.": "Dans Firefox, recherche les horaires du Louvre.",
           "Non, clique sur le lien": "Non, clique sur le lien"}
    c.append(("D. le titre d'une vidéo se dit sans sa durée (vu au vrai essai : « … #7 36 minutes »)",
              va.titre_court("CACHE-CACHE ÉDITION CAMOUFLAGE EXTRÊME #7 36 minutes") == "CACHE-CACHE ÉDITION CAMOUFLAGE EXTRÊME #7"))
    c += [("D. une question polie devient un ordre ; une phrase déjà à l'ordre ne change pas (5 phrases)",
           all(va.ordre(p) == attendu for p, attendu in cas.items())),
          ("D. un site nommé montre les outils d'app au cerveau ; une question d'heure, non",
           outils.parle_d_une_app("mets une vidéo d'Amixem sur YouTube") and not outils.parle_d_une_app("quelle heure est-il"))]
    return commun.ecrire_resultat("essai_site_nomme", c, f"Lu : { {p: (d and d['adresse']) for p, d in lus.items()} }")


if __name__ == "__main__":
    sys.exit(main())
