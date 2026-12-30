"""L'écran de Lia (2026-12-01) : ce qu'elle fait, à chaque instant, pour les écrans qui la montrent.

Demande d'Alex : « il faut la brancher au système de voix IA local pour qu'elle sache comment interagir en
fonction de ce que je demande ». Lia annonce chaque étape : elle écoute, réfléchit, cherche (et avec qui), parle
(sa phrase et sa durée), a raté ou n'a pas compris. Les écrans lisent cet état par GET /inbox, au format que lisent
déjà le module Boîte de l'Echo (module-boite/lia.go) et la page ecran-lia/ (source.js) :
  {"docs": [], "lia": {"id": "r-12", "mood": "speaking", "text": "…", "start": "<heure ISO>", "seconds": 2.4,
   "after": "idle"}}
mood : idle, listening, thinking, speaking, happy, puzzled, embarrassed, asleep ; un nouvel id = un nouvel état.
Avec ?wait=N (25 au plus) et l'ETag reçu (If-None-Match), la demande attend un changement : l'écran suit Lia sans
délai, sans la questionner sans cesse.
Sur 127.0.0.1 seulement, sans clé : seuls les programmes du Mac le lisent. Une page web ouverte dans un navigateur
ne peut pas le lire (pas de permission CORS), sauf l'app « Ana dans le coin » (origine lia://app).
D'où viennent les étapes : le journal (demande, outil proposé, panne, refus, secours, et côté Echo : entendu, dit),
plus trois appels directs : ecoute (lia.py, quand Alex appuie pour parler), parle (voix.py, au premier son de chaque
phrase ; parole.py pour le téléphone) et fin_tour (quand la réponse est finie).
"""
import datetime
import http.server
import json
import pathlib
import threading
import time
import urllib.parse

import reglages

# Ce qu'elle cherche, selon l'outil proposé par le cerveau (dit en petit sous son visage)
PENSE = {
    "demander_yukkai": "Je demande à Yukkai…",
    "confier_a_claude": "Je confie ça à Claude…",
    "agir_dans_une_app": "Je m'en occupe…",
    "ouvrir_app": "J'ouvre l'app…",
    "musique": "Je cherche ta musique…",
    "lire_dernier_mail": "Je lis ton dernier mail…",
    "date_et_heure": "Je regarde l'heure…",
    "calculer": "Je calcule…",
}
VITESSE = 16.0          # lettres dites par seconde (voix « estelle » : 20 mesurées ; un peu moins, pour ne pas finir avant elle)
ORIGINE_COIN = "lia://app"
# La page de l'écran (ecran-lia/), servie à /ecran/ : elle lit alors /inbox à la même adresse (un navigateur du Mac,
# demain la télé ou l'Echo). Seulement les fichiers de ce dossier.
DOSSIER_PAGE = (pathlib.Path(__file__).resolve().parent.parent / "ecran-lia").resolve()
TYPES = {".html": "text/html; charset=utf-8", ".js": "text/javascript; charset=utf-8", ".css": "text/css; charset=utf-8",
         ".json": "application/json", ".mp4": "video/mp4", ".png": "image/png", ".jpg": "image/jpeg",
         ".svg": "image/svg+xml", ".m4a": "audio/mp4", ".wav": "audio/wav"}
ATTENTE_MAX = 25        # secondes qu'une demande ?wait peut attendre
ECHEC_DUREE = 8.0       # secondes montrées « gênée » après un échec (un clip), puis repos


def heure_iso(t):
    return datetime.datetime.fromtimestamp(t).astimezone().isoformat(timespec="milliseconds")


def duree_estimee(texte):
    return round(len(texte) / VITESSE + 0.4, 2)


class Ecran:
    def __init__(self):
        self._cond = threading.Condition()
        self._n = 0
        self.lia = {"id": "r-0", "mood": "idle"}
        self._minuterie = None
        self.historique = []  # chaque état posé, avec l'état prévu ensuite (les essais le lisent en entier)
        self.micro = None       # le mot de réveil écoute-t-il ? (None : pas de mot de réveil)
        self.sur_micro = None   # appelé avec True/False par le bouton Micro du menu du coin
        self._nouveau_tour()

    # ─── l'état ───
    def _nouveau_tour(self):
        self._rate = self._doute = False
        self._fin_parole = 0.0

    def _poser(self, etat, puis=None, dans=0.0):
        """Pose un état ; « puis » : l'état suivant, posé « dans » secondes s'il ne s'est rien passé entre-temps."""
        with self._cond:
            if self._minuterie:
                self._minuterie.cancel()
                self._minuterie = None
            self._n += 1
            self.lia = {"id": f"r-{self._n}", **etat}
            n = self._n
            self.historique.append({"t": round(time.time(), 2), **self.lia,
                                    **({"puis": puis.get("mood"), "dans": round(dans, 1)} if puis else {})})
            del self.historique[:-500]
            self._cond.notify_all()
            if puis is not None:
                def plus_tard():
                    with self._cond:
                        if self._n != n:
                            return
                    self._poser(puis)
                self._minuterie = threading.Timer(max(0.0, dans), plus_tard)
                self._minuterie.daemon = True
                self._minuterie.start()

    def version(self):
        with self._cond:
            return self._n

    def etat(self):
        with self._cond:
            return self._n, dict(self.lia)

    def _humeur_d_apres(self):
        return "embarrassed" if self._rate else "puzzled" if self._doute else "idle"

    # ─── les étapes ───
    def ecoute(self, attente=None):
        """Elle écoute : Alex appuie pour parler, ou a dit « Ana » seul. attente : secondes avant de revenir au
        repos si rien ne vient (après « Ana » seul)."""
        self._nouveau_tour()
        self._poser({"mood": "listening"}, puis={"mood": "idle"} if attente else None, dans=attente or 0.0)

    def reflechit(self, texte="Je réfléchis…"):
        self._poser({"mood": "thinking", "text": texte})

    def parle(self, texte, secondes=None, debut=None, niveaux=None, corrige=False):
        """Une phrase dite : à partir de « debut » (maintenant par défaut), pendant « secondes » (estimées sinon).
        niveaux : le volume de la voix toutes les 50 ms, de 0 à 1 (l'écran fait parler la bouche avec) ; corrige : la
        même phrase, avec sa vraie durée et son volume, une fois toute fabriquée (2026-12-01, lèvres décalées)."""
        secondes = float(secondes) if secondes else duree_estimee(texte)
        debut = debut or time.time()
        if not corrige:
            self._fin_avant = self._fin_parole
        self._fin_parole = max(getattr(self, "_fin_avant", 0.0) if corrige else self._fin_parole, debut + secondes)
        etat = {"mood": "speaking", "text": texte, "start": heure_iso(debut), "seconds": round(secondes, 2),
                "after": self._humeur_d_apres()}
        if niveaux:
            etat["level"] = [round(float(x), 3) for x in niveaux[:2400]]
        self._poser(etat)

    def fin_tour(self, voix_finie=False):
        """La réponse est finie. voix_finie : le Mac a fini de la dire (sinon, on attend la fin estimée)."""
        reste = 0.0 if voix_finie else max(0.0, self._fin_parole - time.time())
        humeur = self._humeur_d_apres()
        if humeur == "idle":
            if reste:
                self._poser(dict(self.lia), puis={"mood": "idle"}, dans=reste + 0.3)
            else:
                self._poser({"mood": "idle"})
            return
        texte = "Ça n'a pas marché." if humeur == "embarrassed" else "Je n'ai pas bien compris."
        if reste:  # elle finit sa phrase, puis montre l'échec, puis revient au repos
            def montrer():
                self._poser({"mood": humeur, "text": texte}, puis={"mood": "idle"}, dans=ECHEC_DUREE)
            minuterie = threading.Timer(reste + 0.3, montrer)
            minuterie.daemon = True
            minuterie.start()
        else:
            self._poser({"mood": humeur, "text": texte}, puis={"mood": "idle"}, dans=ECHEC_DUREE)

    def rien_entendu(self):
        self._poser({"mood": "puzzled", "text": "Je n'ai rien entendu."}, puis={"mood": "idle"}, dans=4.0)

    # ─── le journal : ce que fait le cerveau ───
    def evenement(self, ev):
        t = ev.get("type")
        if t in ("demande", "echo_entendu", "echo_demande"):
            if t != "echo_demande":
                self._nouveau_tour()
            if self.lia.get("mood") != "thinking":
                self.reflechit()
        elif t == "outil_propose":
            self.reflechit(PENSE.get(ev.get("nom"), "Je cherche…"))
        elif t in ("outil_en_panne", "outil_pas_branche", "echo_erreur"):
            self._rate = True
        elif t == "outil_execute" and isinstance(ev.get("resultat"), dict) and "erreur" in ev["resultat"]:
            self._rate = True  # l'outil a répondu par une erreur (pas encore branché, rien trouvé…)
        elif t == "outil_refuse" and "validation" not in str(ev.get("raison", "")):
            self._rate = True  # un message qui attend ta validation n'est pas un échec
        elif t == "secours":
            self._doute = True
        elif t == "echo_dit" and ev.get("texte"):
            # côté Echo : la voix est fabriquée pour l'Echo, qui la dit tout de suite ; elle revient seule au repos
            self.parle(str(ev["texte"]))
            self.fin_tour()

    # ─── la porte : GET /inbox ───
    def ouvrir(self, port=None):
        ecran = self

        class Porte(http.server.BaseHTTPRequestHandler):
            def log_message(self, *_):
                pass

            def _entetes_coin(self):
                if self.headers.get("Origin") == ORIGINE_COIN:
                    self.send_header("Access-Control-Allow-Origin", ORIGINE_COIN)
                    self.send_header("Access-Control-Expose-Headers", "ETag")
                    self.send_header("Vary", "Origin")

            def do_OPTIONS(self):  # l'app du coin demande la permission d'envoyer If-None-Match
                self.send_response(204)
                self._entetes_coin()
                if self.headers.get("Origin") == ORIGINE_COIN:
                    self.send_header("Access-Control-Allow-Methods", "GET")
                    self.send_header("Access-Control-Allow-Headers", "If-None-Match, X-Ana-Micro")
                    self.send_header("Access-Control-Allow-Methods", "GET, POST")
                    self.send_header("Access-Control-Max-Age", "600")
                self.end_headers()

            def _page(self, nom):
                fichier = (DOSSIER_PAGE / nom).resolve()
                if not fichier.is_relative_to(DOSSIER_PAGE) or not fichier.is_file() or fichier.suffix not in TYPES:
                    self.send_response(404)
                    self.end_headers()
                    return
                donnees = fichier.read_bytes()
                self.send_response(200)
                self.send_header("Content-Type", TYPES[fichier.suffix])
                self.send_header("Content-Length", str(len(donnees)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(donnees)

            def _json(self, code, donnees):
                corps = json.dumps(donnees, ensure_ascii=False).encode("utf-8")
                self.send_response(code)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(corps)))
                self.send_header("Cache-Control", "no-store")
                self._entetes_coin()
                self.end_headers()
                self.wfile.write(corps)

            def do_POST(self):
                # Le bouton Micro du menu du coin (2026-12-01). Une page web ne peut pas l'appuyer : il faut l'en-tête
                # X-Ana-Micro, qu'un navigateur n'envoie à une autre adresse qu'après une permission donnée seulement à
                # l'app du coin (lia://app) ; une page d'une autre origine est refusée d'office.
                if urllib.parse.urlsplit(self.path).path != "/micro":
                    return self._json(404, {"erreur": "inconnu"})
                origine = self.headers.get("Origin")
                if self.headers.get("X-Ana-Micro") != "1" or (origine and origine != ORIGINE_COIN):
                    return self._json(403, {"erreur": "refusé"})
                try:
                    longueur = min(1000, int(self.headers.get("Content-Length") or 0))
                    actif = json.loads(self.rfile.read(longueur) or b"{}").get("actif")
                except (ValueError, AttributeError):
                    actif = None
                if not isinstance(actif, bool):
                    return self._json(400, {"erreur": "actif : vrai ou faux"})
                if ecran.sur_micro is None:
                    return self._json(409, {"erreur": "pas de mot de réveil"})
                ecran.sur_micro(actif)
                with ecran._cond:  # les écrans qui attendent (GET /inbox?wait) voient tout de suite le micro changé
                    ecran.micro = actif
                    ecran._n += 1
                    ecran._cond.notify_all()
                return self._json(200, {"actif": actif})

            def do_GET(self):
                adresse = urllib.parse.urlsplit(self.path)
                if adresse.path == "/micro":
                    return self._json(200, {"actif": ecran.micro})
                if adresse.path.startswith("/ecran/"):
                    return self._page(urllib.parse.unquote(adresse.path[len("/ecran/"):]) or "index.html")
                if adresse.path != "/inbox":
                    self.send_response(404)
                    self.end_headers()
                    return
                try:
                    attente = min(ATTENTE_MAX, max(0.0, float(urllib.parse.parse_qs(adresse.query).get("wait", ["0"])[0])))
                except ValueError:
                    attente = 0.0
                vu = self.headers.get("If-None-Match", "")
                limite = time.monotonic() + attente
                with ecran._cond:
                    while f'"v{ecran._n}"' == vu and time.monotonic() < limite:
                        ecran._cond.wait(timeout=limite - time.monotonic())
                    n, lia = ecran._n, dict(ecran.lia)
                etag = f'"v{n}"'
                if etag == vu:
                    self.send_response(304)
                    self.send_header("ETag", etag)
                    self._entetes_coin()
                    self.end_headers()
                    return
                corps = json.dumps({"docs": [], "lia": lia, "micro": ecran.micro}, ensure_ascii=False).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(corps)))
                self.send_header("ETag", etag)
                self.send_header("Cache-Control", "no-store")
                self._entetes_coin()
                self.end_headers()
                self.wfile.write(corps)

        serveur = http.server.ThreadingHTTPServer(("127.0.0.1", port or reglages.PORT_ECRAN), Porte)
        serveur.daemon_threads = True
        threading.Thread(target=serveur.serve_forever, daemon=True).start()
        return serveur
