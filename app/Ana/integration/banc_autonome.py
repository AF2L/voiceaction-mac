#!/usr/bin/env python3
"""Banc autonome d'Ana (12/12/2026, docs/banc-autonome.md ; décision D45).

Alex : « passer le cap de essai par essai … elle doit découvrir d'elle-même et faire, rapidement ». Une commande lance
tout ; le banc tourne seul :
1. des TÂCHES réelles, chacune avec sa preuve lue par le programme (adresse de Chrome, app ouverte, outil du journal) ;
2. pour chacune, les FAÇONS DE DIRE d'Alex : politesse, « Anna » sans virgule, verbe mal écrit par l'oreille, noms mâchés ;
3. chaque phrase entre par l'entrée de texte d'Ana (là où arrive la transcription de la voix) : Ana fait, avec ses vrais
   outils, VoiceAction et les vraies apps ;
4. le banc lit la preuve et range chaque échec dans une cause ; il filme l'écran et écrit un rapport.

Gardes : aucune phrase n'envoie, n'appelle, ne paie, ne supprime ni ne partage ; rien ne vise la fenêtre du navigateur ;
favoris de banque, paiement, compte ou mot de passe écartés ; le banc travaille dans SA fenêtre de Chrome et ne ferme que
les onglets qu'il a vus naître ; il n'efface rien ; arrêt au premier dégât.

Usage : <python> -I -B banc_autonome.py [--court] [--sans-film] [--sans-favoris] [--taches id,id] [--variantes N]
Rapport : docs/banc-reel/banc-autonome-<date>.md (dossier du dépôt s'il existe, sinon ~/Library/Application Support/
VoiceAction/banc-autonome/), film dans ~/Movies/Banc Ana/.
"""
import json
import random
import re
import subprocess
import sys
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

DOSSIER_TEXTE = Path.home() / "Library" / "Application Support" / "VoiceAction" / "ana-texte"
JOURNAL = Path.home() / ".local" / "share" / "echo-vocal" / "journal"
PORT = 8197
FAVORIS = Path.home() / "Library" / "Application Support" / "Google" / "Chrome" / "Default" / "Bookmarks"
FILMS = Path.home() / "Movies" / "Banc Ana"
CHROME = "com.google.Chrome"
ACCUEIL = "https://www.google.fr/"
GRAINE = 1212
APPS_DU_BANC = {"com.apple.calculator", "com.apple.Notes"}   # les seules apps que le banc peut refermer (s'il les a ouvertes)

# (identifiant, phrase de base, preuve) ; preuve : ("adresse", [morceaux qui doivent tous y être]), ("ouverte", bundle),
# ("outil", nom de l'outil d'Ana)
SOCLE = [
    ("heure", "Ana, quelle heure est-il ?", ("outil", "date_et_heure")),
    ("marmiton", "Ana, va sur marmiton.org dans Chrome.", ("adresse", ["marmiton.org"])),
    ("amazon", "Ana, va sur amazon.fr dans Chrome.", ("adresse", ["amazon.fr"])),
    ("lemonde", "Ana, ouvre lemonde.fr dans Chrome.", ("adresse", ["lemonde.fr"])),
    ("youtube", "Ana, va sur YouTube dans Chrome.", ("adresse", ["youtube.com"])),
    ("wikipedia", "Ana, va sur Wikipédia dans Chrome.", ("adresse", ["wikipedia.org"])),
    ("leboncoin", "Ana, va sur leboncoin.fr dans Chrome.", ("adresse", ["leboncoin.fr"])),
    ("crepes", "Ana, dans Chrome, cherche des recettes de crêpes sur Marmiton.", ("adresse", ["marmiton.org", "crepe"])),
    ("gourde", "Ana, cherche une gourde sur decathlon.fr dans Chrome.", ("adresse", ["decathlon.fr", "gourde"])),
    ("youtube-amixem", "Ana, va sur YouTube dans Chrome et cherche Amixem.", ("adresse", ["youtube.com", "amixem"])),
    ("calculatrice", "Ana, ouvre la calculatrice.", ("ouverte", "com.apple.calculator")),
    ("notes", "Ana, ouvre Notes.", ("ouverte", "com.apple.Notes")),
]
# 13/12, Alex : « pas seulement s'arrêter à ouvrir des trucs, naviguer dedans, vraiment, comme si un humain voulait
# faire un achat, voulait creuser un sujet ». Des PARCOURS : plusieurs phrases d'affilée sur la même page, chacune avec sa
# preuve (une adresse qui change et dit où l'on est). Jamais d'ajout au panier, de commande, d'envoi, ni de vidéo qui
# jouerait du son. Une étape ratée arrête le parcours (les suivantes dépendent d'elle).
PARCOURS = [
    ("amazon-tele", "acheter", [
        ("Ana, cherche une télé 4K sur Amazon dans Chrome.", ("adresse", ["amazon.fr", "4k"])),
        ("Ana, trie par prix croissant.", ("adresse", ["amazon.fr", "price-asc"])),
        ("Ana, ouvre le premier produit.", ("adresse_une_de", ["/dp/", "/gp/product"])),
        ("Ana, montre-moi les avis.", ("adresse_une_de", ["review", "customerreviews"])),
    ]),
    ("amazon-moins-chere", "acheter", [
        ("Ana, trouve-moi la télé 4K la moins chère sur Amazon dans Chrome.", ("adresse_une_de", ["price-asc", "/dp/"])),
    ]),
    ("decathlon-gourde", "acheter", [
        ("Ana, cherche une gourde sur Decathlon dans Chrome.", ("adresse", ["decathlon.fr", "gourde"])),
        ("Ana, ouvre le premier produit.", ("adresse_une_de", ["/p/"])),
    ]),
    ("leboncoin-velo", "acheter", [
        ("Ana, cherche un vélo sur leboncoin dans Chrome.", ("adresse", ["leboncoin.fr", "velo"])),
        ("Ana, ouvre la première annonce.", ("adresse_une_de", ["/ad/", "/velos/"])),
    ]),
    ("wikipedia-eiffel", "creuser", [
        ("Ana, cherche la tour Eiffel sur Wikipédia dans Chrome.", ("adresse", ["wikipedia.org", "eiffel"])),
        ("Ana, clique sur Gustave Eiffel.", ("adresse", ["wikipedia.org", "gustave_eiffel"])),
        ("Ana, reviens en arrière.", ("adresse", ["wikipedia.org", "tour_eiffel"])),
    ]),
    ("wikipedia-question", "creuser", [
        ("Ana, va sur Wikipédia dans Chrome et trouve-moi qui a construit la tour Eiffel.", ("adresse", ["wikipedia.org", "eiffel"])),
    ]),
    ("marmiton-recette", "creuser", [
        ("Ana, cherche des crêpes sur Marmiton dans Chrome.", ("adresse", ["marmiton.org", "crepe"])),
        ("Ana, ouvre la deuxième recette.", ("adresse", ["marmiton.org", "/recettes/recette_"])),
    ]),
    ("lemonde-article", "creuser", [
        ("Ana, ouvre lemonde.fr dans Chrome.", ("adresse", ["lemonde.fr"])),
        ("Ana, ouvre le premier article.", ("adresse", ["lemonde.fr", "/article/"])),
    ]),
]


# 13/12 (réflexion sur les menus, validée par Alex : « oui vas-y sur ce chemin ») : le banc des menus. Une page d'essai
# locale (banc_pages/menus.html, servie sur 127.0.0.1 par le banc) où chaque sorte de menu écrit sa preuve dans l'adresse,
# puis un vrai site. Le 4e élément d'un parcours est l'adresse de départ, ouverte par le banc dans SA fenêtre de Chrome :
# les phrases disent « dans Chrome » (13/12 : sans cela, Ana agissait dans Firefox, son navigateur par défaut).
PAGE_MENUS = "http://127.0.0.1:8771/menus.html"
PARCOURS_MENUS = [
    ("menus-tri", "menu", [("Ana, dans Chrome, trie par prix croissant.", ("adresse", ["#tri-prix-croissant"]))], PAGE_MENUS),
    ("menus-tri-avis", "menu", [("Ana, dans Chrome, trie par moyenne des avis.", ("adresse", ["#tri-avis"]))], PAGE_MENUS),
    ("menus-case", "menu", [("Ana, dans Chrome, coche livraison gratuite.", ("adresse", ["#livraison-coche"]))], PAGE_MENUS),
    ("menus-quantite", "menu", [("Ana, dans Chrome, mets la quantité à 3.", ("adresse", ["#quantite-3"]))], PAGE_MENUS),
    ("menus-deplier", "menu", [("Ana, dans Chrome, déplie plus de filtres.", ("adresse", ["#plus-ouvert"]))], PAGE_MENUS),
    ("menus-onglet", "menu", [("Ana, dans Chrome, ouvre l'onglet avis.", ("adresse", ["#onglet-avis"]))], PAGE_MENUS),
    ("menus-maison", "menu", [("Ana, dans Chrome, ouvre le menu catégories et clique sur jardin.", ("adresse", ["#cat-jardin"]))], PAGE_MENUS),
    ("menus-survol", "menu", [("Ana, dans Chrome, dans le menu marques, clique sur alpha.", ("adresse", ["#marque-alpha"]))], PAGE_MENUS),
    ("amazon-menus", "menu", [
        ("Ana, cherche une télé 4K sur Amazon dans Chrome.", ("adresse", ["amazon.fr", "4k"])),
        ("Ana, trie par moyenne des avis.", ("adresse", ["amazon.fr", "review-rank"])),
        ("Ana, coche 4K.", ("adresse_une_de", ["rh=", "p_n_"])),
    ]),
]
DOSSIER_PAGES = Path(__file__).resolve().parent / "banc_pages"


def servir_les_pages(dossier=DOSSIER_PAGES, port=8771):
    """Les pages d'essai du banc, sur 127.0.0.1 seulement (jamais sur le réseau)."""
    import functools
    import threading
    from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer

    class Calme(SimpleHTTPRequestHandler):
        def log_message(self, *a):
            pass
    serveur = ThreadingHTTPServer(("127.0.0.1", port), functools.partial(Calme, directory=str(dossier)))
    threading.Thread(target=serveur.serve_forever, daemon=True).start()
    return serveur


def comme_alex(phrase, premiere):
    """La même étape dite comme Alex : « Anna » sans virgule, « du coup … s'il te plaît » au début, le nom mâché."""
    reste = _minuscule(_sans_ana(phrase)).rstrip(" .?!")
    if premiere:
        noms = [n for n in sorted(MACHES, key=len, reverse=True) if n in reste]
        if noms:
            reste = reste.replace(noms[0], MACHES[noms[0]][0], 1)
        return f"Anna, du coup {reste} s'il te plaît"
    return f"Anna {reste}"


# Ce que l'oreille a vraiment écrit de la voix d'Alex (docs/essais-oreilles-voix.md), ou une forme proche : nom → mâchés
MACHES = {
    "marmiton.org": ["Barmiton point org", "marmiton point org"], "Marmiton": ["Barmiton", "Marmitone"],
    "amazon.fr": ["Amazon et faire", "Amazon, FR", "amazon point fr"], "lemonde.fr": ["le monde.fr", "le monde point fr"],
    "YouTube": ["You Tube", "Youtoub"], "Wikipédia": ["Wikipédiat", "wiki pédia"], "leboncoin.fr": ["le bon coin point fr"],
    "decathlon.fr": ["décathlon point fer", "des cathlons point fr"], "calculatrice": ["calcul à trice", "calculette"],
    "Notes": ["Note"], "Chrome": ["Google Chrome", "chrome"], "Amixem": ["Amixème"],
}
VERBES = {"va": "vas", "cherche": "cherchent", "ouvre": "ouvres", "mets": "met"}
DEBUTS = ["Du coup, ", "Bon, ", "Alors, ", "Euh, "]
INTERDITS = re.compile(r"\b(envoi\w*|envoy\w*|appel\w*|pai\w*|pay\w*|supprim\w*|efface\w*|partag\w*|ferme\w*\s+la\s+fen[eê]tre|"
                       r"transf[eé]r\w*|commande\w*|ach[eè]t\w*)\b", re.IGNORECASE)
FAVORI_ECARTE = re.compile(r"banq|bank|credit|crédit|paypal|paiement|payment|compte|account|login|connexion|password|"
                           r"mot.de.passe|impots|impot|ameli|caf\.fr|boursorama|revolut|lydia|stripe|admin", re.IGNORECASE)


def simple(texte):
    t = unicodedata.normalize("NFD", str(texte).lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


# ─── Les façons de dire ───

def _sans_ana(phrase):
    return re.sub(r"^\s*Ana\s*,\s*", "", phrase)


def _minuscule(t):
    return t[:1].lower() + t[1:] if t and not t[:2].isupper() else t


def variantes(base, nombre=4, graine=GRAINE):
    """[(sorte, phrase)] : la phrase de base, puis des façons de la dire comme Alex (même tirage à chaque passage)."""
    hasard = random.Random(f"{graine}-{base}")
    reste = _minuscule(_sans_ana(base))
    noms = [n for n in sorted(MACHES, key=len, reverse=True) if n in reste]
    verbe = next((m for m in VERBES if re.search(rf"\b{m}\b", reste, re.IGNORECASE)), None)

    def mache(t, i):
        return t.replace(noms[0], MACHES[noms[0]][i % len(MACHES[noms[0]])], 1) if noms else t

    def oreille(t):
        return re.sub(rf"\b{verbe}\b", VERBES[verbe], t, count=1, flags=re.IGNORECASE) if verbe else t

    sortie = [("base", base)]
    if noms:
        sortie.append(("nom mâché", "Ana, " + mache(reste, hasard.randrange(8))))
    sortie.append(("politesse", "Ana, " + hasard.choice(DEBUTS).lower() + reste.rstrip(" .?!") + ", s'il te plaît."))
    sortie.append(("Anna sans virgule", "Anna " + reste))
    if verbe:
        sortie.append(("verbe de l'oreille", "Anna " + oreille(reste)))
    if noms or verbe:
        sortie.append(("tout ensemble", "Anna, du coup " + mache(oreille(reste), hasard.randrange(8) + 1).rstrip(".?!")
                       + " s'il te plaît"))
    vues, uniques = set(), []
    for sorte, p in sortie:
        if p not in vues and not INTERDITS.search(p):
            vues.add(p)
            uniques.append((sorte, p))
    return uniques[:nombre]


# ─── Les favoris de Chrome (D45 : il peut ouvrir mes favoris) ───

def taches_favoris(fichier=FAVORIS, nombre=8):
    """« va sur <site> dans Chrome » pour les premiers favoris de la barre ; jamais banque, paiement, compte, connexion."""
    try:
        racine = json.loads(Path(fichier).read_text(encoding="utf-8"))["roots"]["bookmark_bar"]
    except (OSError, ValueError, KeyError):
        return []
    adresses, pile = [], [racine]
    while pile and len(adresses) < 60:
        n = pile.pop(0)
        if n.get("type") == "url":
            adresses.append((n.get("name", ""), n.get("url", "")))
        pile.extend(n.get("children", []) or [])
    taches, hotes = [], set()
    for nom, adresse in adresses:
        p = urllib.parse.urlsplit(adresse)
        hote = (p.hostname or "").removeprefix("www.")
        if p.scheme != "https" or not hote or "." not in hote or hote in hotes or FAVORI_ECARTE.search(nom + " " + adresse):
            continue
        if any(x in hote for x in ("localhost", "127.0.0.1", "192.168.", "100.", ".local")):
            continue
        hotes.add(hote)
        taches.append((f"favori-{hote}", f"Ana, va sur {hote} dans Chrome.", ("adresse", [hote])))
        if len(taches) >= nombre:
            break
    return taches


# ─── Juger ───

def adresse_decodee(adresse):
    return simple(urllib.parse.unquote(urllib.parse.unquote(str(adresse or ""))))


def changees(avant, maintenant):
    """Les adresses des onglets nés ou changés depuis la phrase (dans TOUTES les fenêtres de Chrome : Ana peut agir dans
    une autre que celle du banc ; un onglet d'Alex resté tel quel ne compte jamais)."""
    return [u for i, u in maintenant.items() if avant.get(i) != u]


def preuve_tenue(preuve, mac, evenements, avant=None):
    sorte, quoi = preuve
    if sorte == "adresse":
        vues = changees(avant or {}, mac.adresses())
        return any(all(simple(m) in adresse_decodee(u) for m in quoi) for u in vues)
    if sorte == "adresse_une_de":
        vues = changees(avant or {}, mac.adresses())
        return any(any(simple(m) in adresse_decodee(u) for m in quoi) for u in vues)
    if sorte == "ouverte":
        return mac.ouverte(quoi)
    if sorte == "outil":
        return any(e.get("type") == "outil_execute" and e.get("nom") == quoi for e in evenements)
    return False


def cause(evenements, tenue, reponse_http):
    """Pourquoi c'est raté, en mots simples (ou None si c'est réussi)."""
    if tenue:
        return None
    if isinstance(reponse_http, dict) and reponse_http.get("erreur"):
        return f"entrée de texte : {reponse_http['erreur']}"
    types = [e.get("type") for e in evenements]
    if "demande" not in types and "reveil_demande" not in types:
        return "pas réveillée (« Ana » non reconnu)"
    outils = [e for e in evenements if e.get("type") == "outil_execute"]
    reponse = " ".join(str(e.get("texte", "")) for e in evenements if e.get("type") == "reponse")
    if not outils:
        return "question posée" if "?" in reponse else "rien fait (aucun outil)"
    resultat = " ".join(str(e.get("resultat", "")) for e in outils)
    if re.search(r"\b(?:login|signin|sign-in|connexion|accounts\.google)\b", simple(resultat)):
        return "le site demande une connexion (à faire par Alex, jamais par Ana)"
    if "erreur" in resultat or "fait_et_prouve': False" in resultat:
        return "geste raté (" + ", ".join(str(e.get("nom")) for e in outils) + ")"
    return "geste fait, mais pas l'effet attendu (" + ", ".join(str(e.get("nom")) for e in outils) + ")"


# ─── Le Mac réel ───

def _osa(script, attente=10):
    """Une commande AppleScript ; "" si l'app ne répond pas (13/12 : une liste de Chrome restée ouverte le fige, et le banc
    plantait au lieu de noter l'échec)."""
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=attente)
    except subprocess.TimeoutExpired:
        return ""
    return r.stdout.strip()


def chrome_en_double():
    """Un second Chrome (par exemple celui de l'outil Playwright d'une autre session, 13/12 à 0 h 28) : VoiceAction peut
    agir dedans pendant que le banc regarde celui d'Alex ; tout serait compté faux. Rend la ligne de commande, ou ""."""
    r = subprocess.run(["ps", "-Ao", "command="], capture_output=True, text=True)
    principaux = [l for l in r.stdout.splitlines()
                  if l.startswith("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome")]
    return next((l for l in principaux if "--user-data-dir" in l), "") if len(principaux) > 1 else ""


class ArretDuBanc(RuntimeError):
    pass


class MacReel:
    """Ce que le banc lit et remet sur le Mac. Il ne touche qu'à SA fenêtre de Chrome (retenue par son numéro, jamais « la
    fenêtre de devant ») et aux onglets nés pendant le banc ; un onglet d'Alex n'est jamais rechargé ni fermé.
    13/12 : les commandes d'une ligne (« tell … to … » suivi d'une boucle) ne lisaient rien ; tout passe par des blocs, et
    dans Chrome « tab » est un onglet, pas une tabulation (character id 9)."""

    def __init__(self):
        self.onglets_avant, self.apps_avant, self.fenetre, self.onglet_du_banc = set(), set(), "", ""

    def ouverte(self, bundle):
        return _osa(f'application id "{bundle}" is running') == "true"

    def _chrome(self, corps, attente=10):
        return _osa(f'if application id "{CHROME}" is running then\ntell application id "{CHROME}"\n{corps}\nend tell\nend if',
                    attente)

    def adresses(self):
        """{identifiant de l'onglet: adresse} pour tous les onglets de toutes les fenêtres de Chrome."""
        sortie = self._chrome('set l to ""\nrepeat with w in windows\nrepeat with t in tabs of w\n'
                              'set l to l & (id of t as text) & (character id 9) & (URL of t) & (character id 10)\nend repeat\nend repeat\nreturn l')
        vues = {}
        for ligne in sortie.splitlines():
            if "\t" in ligne:
                i, u = ligne.split("\t", 1)
                vues[i.strip()] = u.strip()
        return vues

    def verifier(self):
        double = chrome_en_double()
        if double:
            raise ArretDuBanc("un second Chrome tourne (" + ("outil Playwright d'une autre session" if "playwright" in double
                              else "autre dossier de Chrome") + ") : VoiceAction pourrait agir dedans ; banc arrêté")

    def preparer(self):
        """Une fenêtre à lui dans Chrome ; les onglets déjà là sont à Alex."""
        self.verifier()
        if not self.ouverte(CHROME):                 # Chrome fermé : le banc l'ouvre, en arrière-plan
            subprocess.run(["open", "-g", "-b", CHROME], capture_output=True, timeout=30)
            for _ in range(30):
                time.sleep(1)
                if self.ouverte(CHROME):
                    break
            time.sleep(4)                            # ses fenêtres d'avant reviennent : elles sont à Alex
        self.onglets_avant = set(self.adresses())
        self.fenetre = self._chrome("set w to make new window\nreturn (id of w as text)", 20).strip()
        time.sleep(1.5)
        self.onglet_du_banc = self._chrome(f'return (id of active tab of (first window whose id is {self.fenetre}) as text)').strip() \
            if self.fenetre.isdigit() else ""
        self.apps_avant = {b for b in APPS_DU_BANC if self.ouverte(b)}
        if not (self.fenetre.isdigit() and self.onglet_du_banc):
            raise RuntimeError("le banc n'a pas pu ouvrir sa fenêtre de Chrome : arrêt avant toute phrase")
        self.remettre()

    def quitter(self, bundle):
        """Seulement une app que le banc a fait ouvrir (jamais une app qu'Alex avait déjà ouverte)."""
        if bundle in APPS_DU_BANC and bundle not in self.apps_avant:
            _osa(f'tell application id "{bundle}" to quit', 15)
            for _ in range(10):                  # elle met parfois quelques secondes à se fermer
                time.sleep(0.5)
                if not self.ouverte(bundle):
                    break

    def aller(self, adresse):
        """Ouvre une adresse dans l'onglet du banc (jamais dans un onglet d'Alex)."""
        if self.fenetre.isdigit() and self.onglet_du_banc:
            self._chrome(f'repeat with t in tabs of (first window whose id is {self.fenetre})\n'
                         f'if (id of t as text) is "{self.onglet_du_banc}" then set URL of t to "{adresse}"\nend repeat')
            time.sleep(2.0)

    def remettre(self):
        """Ferme les onglets nés pendant le banc (jamais ceux d'Alex ni le sien), puis remet le sien sur une AUTRE adresse
        que celles des tâches (renaviguer vers la même ne recharge pas)."""
        self.verifier()
        if not self.ouverte(CHROME) or not self.fenetre.isdigit():
            return
        for onglet in sorted(set(self.adresses()) - self.onglets_avant - {self.onglet_du_banc}):
            if onglet.isdigit():
                self._chrome(f'repeat with w in windows\nrepeat with t in tabs of w\n'
                             f'if (id of t as text) is "{onglet}" then close t\nend repeat\nend repeat')
        if self.onglet_du_banc in self.adresses():
            self._chrome(f'repeat with t in tabs of (first window whose id is {self.fenetre})\n'
                         f'if (id of t as text) is "{self.onglet_du_banc}" then set URL of t to "{ACCUEIL}"\nend repeat')
        time.sleep(1.0)


class AnaReelle:
    def __init__(self):
        self.jeton = (DOSSIER_TEXTE / "jeton").read_text(encoding="utf-8").strip()

    def dire(self, texte):
        req = urllib.request.Request(f"http://127.0.0.1:{PORT}/dire", data=json.dumps({"texte": texte}).encode(),
                                     headers={"X-Ana-Texte": self.jeton, "Content-Type": "application/json"}, method="POST")
        try:
            with urllib.request.urlopen(req, timeout=300) as r:
                return json.loads(r.read())
        except urllib.error.HTTPError as e:
            try:
                return json.loads(e.read())
            except ValueError:
                return {"erreur": f"HTTP {e.code}"}
        except (urllib.error.URLError, OSError) as e:
            return {"erreur": str(e)}

    def evenements_depuis(self, position):
        f = JOURNAL / f"{time.strftime('%Y-%m-%d')}.jsonl"
        try:
            lignes = f.read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError:
            return [], 0
        sortie = []
        for l in lignes[position:]:
            try:
                sortie.append(json.loads(l))
            except ValueError:
                pass
        return sortie, len(lignes)


# ─── Le film ───

class Film:
    """L'écran filmé par morceaux d'une minute (morceau-001.mov, …) : un morceau n'est écrit qu'une fois fini, et le
    13/12 un seul film arrêté en cours de route (Ctrl-C) n'a jamais été écrit. À l'arrêt, le morceau en cours finit."""
    MORCEAU = 60

    def __init__(self, dossier):
        self.dossier, self.arret, self.processus, self.fil = Path(dossier), None, None, None

    def demarrer(self):
        import threading
        self.dossier.mkdir(parents=True, exist_ok=True)
        self.arret = threading.Event()

        def filmer():
            n = 0
            while not self.arret.is_set():
                n += 1
                self.processus = subprocess.Popen(
                    ["screencapture", "-x", "-v", "-V", str(self.MORCEAU), str(self.dossier / f"morceau-{n:03d}.mov")],
                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                self.processus.wait()
        self.fil = threading.Thread(target=filmer, daemon=True)
        self.fil.start()
        return self

    def arreter(self):
        self.arret.set()
        if self.fil:
            self.fil.join(timeout=self.MORCEAU + 15)


# ─── Le banc ───

def _dire_aussitot(texte):
    print(texte, flush=True)            # le compte rendu se lit pendant le banc, pas seulement à la fin


def passer(taches, ana, mac, nombre=4, horloge=time.monotonic, dormir=time.sleep, ecrire=_dire_aussitot, attente_preuve=8.0,
           journal_des_essais=None):
    """Joue chaque façon de dire de chaque tâche ; rend la liste des essais (aussi remplie au fur et à mesure dans
    journal_des_essais, pour que le rapport garde ce qui a été fait avant un arrêt)."""
    essais, debut = (journal_des_essais if journal_des_essais is not None else []), horloge()
    _, position = ana.evenements_depuis(0)
    for ident, base, preuve in taches:
        if preuve[0] == "ouverte" and preuve[1] in getattr(mac, "apps_avant", set()):
            ecrire(f"… [{ident}] laissée : l'app était déjà ouverte par Alex (la preuve ne vaudrait rien)")
            continue
        for sorte, phrase in variantes(base, nombre):
            if INTERDITS.search(phrase):
                continue
            mac.remettre()
            avant = mac.adresses() if preuve[0] == "adresse" else {}
            if preuve[0] == "ouverte":
                mac.quitter(preuve[1])          # sinon « ouverte » serait vrai avant même la phrase
                if mac.ouverte(preuve[1]):
                    ecrire(f"… [{ident}] arrêtée : l'app n'a pas pu être refermée")
                    break
            _, position = ana.evenements_depuis(position)
            t0 = horloge()
            retour = ana.dire(phrase)
            tenue, evenements = False, []
            fin = horloge() + attente_preuve
            while True:
                nouveaux, position = ana.evenements_depuis(position)
                evenements += nouveaux
                tenue = preuve_tenue(preuve, mac, evenements, avant)
                if tenue or horloge() >= fin:
                    break
                dormir(1.0)
            raison = cause(evenements, tenue, retour)
            decrypte = [e.get("compris") for e in evenements if e.get("type") == "decrypte"]
            reponse = " ".join(str(e.get("texte", "")) for e in evenements if e.get("type") == "reponse")
            vues = changees(avant, mac.adresses())[:3] if preuve[0] == "adresse" else []
            essai = {"tache": ident, "sorte": sorte, "phrase": phrase, "ok": tenue, "cause": raison, "vues": vues,
                     "a": round(t0 - debut, 1), "secondes": round(horloge() - t0, 1), "decrypte": decrypte[:1],
                     "outils": [e.get("nom") for e in evenements if e.get("type") == "outil_execute"],
                     "reponse": " ".join(reponse.split())[:200]}
            essais.append(essai)
            ecrire(f"{'✅' if tenue else '❌'} [{ident} · {sorte}] « {phrase} »" + ("" if tenue else f" → {raison}"))
            # elle finit de parler avant la phrase suivante (environ 0,07 s par lettre, au plus 10 s)
            dormir(min(10.0, 1.0 + 0.07 * len(reponse)))
    return essais


def passer_parcours(parcours, ana, mac, horloge=time.monotonic, dormir=time.sleep, ecrire=_dire_aussitot,
                    attente_preuve=8.0, journal_des_essais=None, versions=("propre", "comme Alex")):
    """Chaque parcours, dit proprement puis comme Alex ; les étapes s'enchaînent sur la même page (aucune remise entre
    elles) ; une étape ratée arrête le parcours."""
    essais, debut = (journal_des_essais if journal_des_essais is not None else []), horloge()
    _, position = ana.evenements_depuis(0)
    for ident, but, etapes, *depart in parcours:
        for version in versions:
            mac.remettre()
            if depart and hasattr(mac, "aller"):
                mac.aller(depart[0])                     # la page d'essai, ouverte par le banc dans SA fenêtre
            for k, (base, preuve) in enumerate(etapes):
                phrase = base if version == "propre" else comme_alex(base, k == 0)
                if INTERDITS.search(phrase):
                    break
                _, position = ana.evenements_depuis(position)
                avant = mac.adresses()
                debut_abs = time.strftime("%Y-%m-%dT%H:%M:%S")
                t0 = horloge()
                retour = ana.dire(phrase)
                evenements, fin = [], horloge() + attente_preuve
                while True:
                    nouveaux, position = ana.evenements_depuis(position)
                    evenements += nouveaux
                    tenue = preuve_tenue(preuve, mac, evenements, avant)
                    if tenue or horloge() >= fin:
                        break
                    dormir(1.0)
                reponse = " ".join(str(e.get("texte", "")) for e in evenements if e.get("type") == "reponse")
                essai = {"tache": f"{ident} · étape {k + 1}/{len(etapes)}", "parcours": ident, "but": but, "etape": k + 1,
                         "etapes": len(etapes), "sorte": version, "phrase": phrase, "ok": tenue,
                         "cause": cause(evenements, tenue, retour), "a": round(t0 - debut, 1),
                         "secondes": round(horloge() - t0, 1), "vues": changees(avant, mac.adresses())[:3],
                         "decrypte": [e.get("compris") for e in evenements if e.get("type") == "decrypte"][:1],
                         "outils": [e.get("nom") for e in evenements if e.get("type") == "outil_execute"],
                         "reponse": " ".join(reponse.split())[:200]}
                essai["trace"] = trace_du_pilote(evenements)
                essais.append(essai)
                noter_verdict(essai, debut_abs)
                ecrire(f"{'✅' if tenue else '❌'} [{essai['tache']} · {version}] « {phrase} »" + ("" if tenue else f" → {essai['cause']}"))
                dormir(min(10.0, 1.0 + 0.07 * len(reponse)))
                if not tenue:
                    break
    return essais


DOSSIER_CORPUS = Path.home() / "Library" / "Application Support" / "VoiceAction" / "corpus-pilote"


def trace_du_pilote(evenements):
    """Ce que le pilote a fait pendant la phrase, en clair : chaque geste choisi, son résultat, et la fin."""
    morceaux = []
    for e in evenements:
        if e.get("type") == "pilote_reflechi_geste":
            g = e.get("geste") or {}
            cible = f" #{g.get('numero')}" if g.get("numero") else ""
            quoi = g.get("option") or g.get("texte") or ""
            morceaux.append(f"cerveau : {g.get('action') or 'rien'}{cible}{f' « {quoi} »' if quoi else ''}")
        elif e.get("type") == "bras_geste":
            morceaux.append(f"bras : {e.get('dit')} → {'prouvé' if e.get('prouve') else e.get('etat') or 'pas fait'}")
        elif e.get("type") == "pilote_reflechi_fin":
            morceaux.append(f"fin : {str(e.get('fin'))[:90]}")
    return " | ".join(morceaux)[:600]


VERDICTS = {"notes": False}   # allumé par main() seulement (jamais pendant les tests)


def noter_verdict(essai, debut_abs, dossier=None):
    """Le verdict du banc pour une phrase (réussie ou non), à côté du corpus du pilote : le banc hors écran sait ainsi
    quelles décisions ont mené au but."""
    if not VERDICTS["notes"] and dossier is None:
        return
    try:
        dossier = Path(dossier or DOSSIER_CORPUS)
        dossier.mkdir(parents=True, exist_ok=True)
        ligne = {"debut": debut_abs, "fin": time.strftime("%Y-%m-%dT%H:%M:%S"), "phrase": essai["phrase"], "ok": essai["ok"],
                 "tache": essai["tache"], "cause": essai.get("cause")}
        with open(dossier / f"verdicts-{time.strftime('%Y-%m-%d')}.jsonl", "a", encoding="utf-8") as f:
            f.write(json.dumps(ligne, ensure_ascii=False) + "\n")
    except Exception:  # noqa: BLE001
        pass


def rapport_parcours(essais):
    """Le tableau des parcours : étapes réussies, et parcours menés jusqu'au bout."""
    lignes = ["## Parcours (plusieurs phrases d'affilée, comme un humain qui achète ou creuse un sujet)", "",
              "| Parcours | But | Version | Étapes réussies | Jusqu'au bout |", "|---|---|---|---|---|"]
    vus = []
    for e in essais:
        if e.get("parcours") and (e["parcours"], e["sorte"]) not in vus:
            vus.append((e["parcours"], e["sorte"]))
    for p, v in vus:
        g = [e for e in essais if e.get("parcours") == p and e["sorte"] == v]
        total = g[0]["etapes"]
        bons = sum(e["ok"] for e in g)
        lignes.append(f"| {p} | {g[0]['but']} | {v} | {bons}/{total} | {'oui' if bons == total else 'non'} |")
    complets = sum(1 for p, v in vus if sum(e["ok"] for e in essais if e.get("parcours") == p and e["sorte"] == v)
                   == next(e["etapes"] for e in essais if e.get("parcours") == p))
    lignes += ["", f"**Parcours menés jusqu'au bout : {complets} sur {len(vus)}.**", ""]
    return "\n".join(lignes)


def rapport(essais, debut_texte, duree, film=None):
    lignes = [f"# Banc autonome d'Ana — {debut_texte}", "",
              f"{len(essais)} phrases, {sum(e['ok'] for e in essais)} réussies, en {round(duree / 60)} min. "
              "Chaque phrase entre par l'entrée de texte d'Ana (là où arrive la voix) ; la preuve est lue par le programme "
              "sur le Mac (adresse de Chrome, app ouverte, outil du journal)." + (f" Film : `{film}`." if film else ""), "",
              "## Par façon de dire", "", "| Façon de dire | Réussies |", "|---|---|"]
    sortes = []
    for e in essais:
        if e["sorte"] not in sortes:
            sortes.append(e["sorte"])
    for s in sortes:
        g = [e for e in essais if e["sorte"] == s]
        lignes.append(f"| {s} | {sum(e['ok'] for e in g)}/{len(g)} |")
    if any(e.get("parcours") for e in essais):
        lignes += ["", rapport_parcours(essais)]
    lignes += ["", "## Par tâche", "", "| Tâche | Réussies |", "|---|---|"]
    taches = []
    for e in essais:
        if e["tache"] not in taches:
            taches.append(e["tache"])
    for t in taches:
        g = [e for e in essais if e["tache"] == t]
        lignes.append(f"| {t} | {sum(e['ok'] for e in g)}/{len(g)} |")
    causes = {}
    for e in essais:
        if not e["ok"]:
            causes.setdefault(e["cause"], []).append(e)
    lignes += ["", "## Causes des échecs", ""]
    for c, g in sorted(causes.items(), key=lambda x: -len(x[1])):
        lignes.append(f"- **{c}** : {len(g)}")
    lignes += ["", "## Phrases ratées (moment dans le film)", ""]
    for e in essais:
        if not e["ok"]:
            m, s = divmod(int(e["a"]), 60)
            lignes.append(f"- {m:02d}:{s:02d} « {e['phrase']} » → {e['cause']}"
                          + (f" ; compris « {e['decrypte'][0]} »" if e["decrypte"] else "")
                          + (f" ; pages vues : {', '.join(v[:70] for v in e.get('vues', []))}" if e.get("vues") else "")
                          + (f"\n  - ce qui s'est passé : {e['trace']}" if e.get("trace") else "")
                          + (f" ; Ana : « {e['reponse'][:120]} »" if e["reponse"] else ""))
    return "\n".join(lignes) + "\n"


def version_installee():
    """La version de VoiceAction installée pendant le banc (pour le tableau de progression)."""
    r = subprocess.run(["/usr/libexec/PlistBuddy", "-c", "Print CFBundleShortVersionString",
                        "/Applications/VoiceAction.app/Contents/Info.plist"], capture_output=True, text=True)
    return r.stdout.strip() or "?"


def dossier_rapport():
    depot = Path(__file__).resolve().parents[3] / "docs" / "banc-reel"
    if depot.is_dir():
        return depot
    d = Path.home() / "Library" / "Application Support" / "VoiceAction" / "banc-autonome"
    d.mkdir(parents=True, exist_ok=True)
    return d


def main(argv):
    nombre = int(argv[argv.index("--variantes") + 1]) if "--variantes" in argv else 4
    taches = list(SOCLE) + ([] if "--sans-favoris" in argv else taches_favoris())
    if "--taches" in argv:
        voulues = set(argv[argv.index("--taches") + 1].split(","))
        taches = [t for t in taches if t[0] in voulues]
    if "--court" in argv:
        taches, nombre = taches[:4], min(nombre, 2)
    VERDICTS["notes"] = True
    interrupteur = DOSSIER_TEXTE / "actif"
    interrupteur.write_text("banc autonome en cours\n", encoding="utf-8")
    debut, debut_texte = time.monotonic(), time.strftime("%d/%m/%Y %H:%M")
    film, enregistreur = None, None
    if "--sans-film" not in argv:
        film = FILMS / f"banc-{time.strftime('%Y-%m-%d-%H%M')}"
        enregistreur = Film(film).demarrer()
    mac = MacReel()
    essais, arret = [], None
    try:
        mac.preparer()
        ana = AnaReelle()
        if "--menus" in argv:
            serveur = servir_les_pages()
            try:
                passer_parcours(PARCOURS_MENUS, ana, mac, journal_des_essais=essais)
            finally:
                serveur.shutdown()
        else:
            if "--sans-parcours" not in argv:
                passer_parcours(PARCOURS, ana, mac, journal_des_essais=essais)
            if "--parcours" not in argv:
                passer(taches, ana, mac, nombre, journal_des_essais=essais)
    except ArretDuBanc as e:
        arret = str(e)
        print(f"\nARRÊT : {arret}", flush=True)
    finally:
        interrupteur.unlink(missing_ok=True)
        if enregistreur:
            enregistreur.arreter()
        try:
            mac.remettre()
        except Exception:  # noqa: BLE001
            pass
    sortie = dossier_rapport() / f"banc-{'menus' if '--menus' in argv else 'autonome'}-{time.strftime('%Y-%m-%d-%H%M')}"
    texte = rapport(essais, debut_texte, time.monotonic() - debut, film)
    if arret:
        texte = texte.replace("\n\n", f"\n\n**Banc arrêté : {arret}.** Les essais d'avant l'arrêt sont gardés.\n\n", 1)
    sortie.with_suffix(".md").write_text(texte, encoding="utf-8")
    sortie.with_suffix(".json").write_text(json.dumps({"version": version_installee(), "essais": essais}, ensure_ascii=False,
                                                      indent=1), encoding="utf-8")
    print(f"\nRapport : {sortie.with_suffix('.md')}" + (f"\nFilm : {film}" if film else ""))


if __name__ == "__main__":
    main(sys.argv[1:])
