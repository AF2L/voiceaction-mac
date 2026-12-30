"""Le relais du cerveau (10/12/2026, Alex : « que l'IA de 128 Go héberge une IA plus puissante que mon Mac appelle »).

Ana garde tout sur le Mac d'Alex (écoute, voix, bras, réglages) ; seul son cerveau tourne sur un autre Mac. Ana parle
toujours à 127.0.0.1:8191 ; le relais, à cette adresse, transmet chaque demande au cerveau distant (avec la clé d'accès)
et renvoie la réponse AU FIL DE L'EAU (morceau par morceau : la voix d'Ana démarre aussi vite qu'avec un cerveau local).
Si l'autre Mac ne répond pas (éteint, réseau coupé, clé refusée, cerveau en chargement), le relais lance le cerveau
local (sur un port à part) et lui confie la demande : Ana continue, et le journal dit pourquoi. Toutes les minutes, il
réessaie l'autre Mac ; dès qu'il répond, Ana y revient et le cerveau local est arrêté. Rien n'est gardé : ni les
demandes, ni les réponses.

Relecture à froid du 10/12 (corrigée) : `/health` répond SANS clé dans llama-server → la santé se vérifie par une vraie
petite demande avec la clé ; 401/403/503 = injoignable ; un flux coupé en route est coupé net pour Ana (comme si son
cerveau local tombait), jamais rendu comme une réponse complète ; seules /health et /v1/chat/completions passent, et
jamais une demande venue d'une page web (en-tête Origin).
Contrôle de sécurité du 10/12 : la clé et les réponses ne passent JAMAIS en clair sur un réseau. Adresse en http://
acceptée seulement sur ce Mac (127.0.0.1) ou sur Tailscale (100.64.0.0/10, chiffré de bout en bout), et seulement quand
Tailscale est vraiment allumé sur ce Mac (sinon une adresse 100.x pourrait partir chez le fournisseur d'accès) ;
toute autre adresse exige https://. Une adresse refusée ne reçoit rien, pas même la clé.

Usage dans Ana : raccords.cerveau_distant (fichier ~/Library/Application Support/VoiceAction/ana-cerveau.json :
{"distant": "http://<adresse>:8490"} ; clé dans ~/.config/voiceaction/cle-cerveau-distant, jamais dans le JSON).
"""
import http.client
import ipaddress
import json
import socket
import struct
import subprocess
import threading
import time
import urllib.parse
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

ENTETES_TRANSMIS = ("content-type", "accept")
CHEMINS = {("GET", "/health"), ("POST", "/v1/chat/completions")}
INJOIGNABLE = (401, 403, 502, 503, 504)
DELAI_LECTURE = 110        # Ana abandonne une lecture au bout de 120 s (cerveau._flux) : le relais lâche avant
SONDE = json.dumps({"messages": [{"role": "user", "content": "OK"}], "max_tokens": 1}).encode()


class _Injoignable(Exception):
    pass


TAILSCALE = ipaddress.ip_network("100.64.0.0/10")


def _interface_vers(ip):
    """L'interface par laquelle CE Mac joindrait cette adresse (table de routage), et les adresses IPv4 de celle-ci."""
    try:
        route = subprocess.run(["/sbin/route", "-n", "get", ip], capture_output=True, text=True, timeout=5).stdout
        nom = next((l.split(":", 1)[1].strip() for l in route.splitlines() if l.strip().startswith("interface:")), "")
        if not nom:
            return "", set()
        conf = subprocess.run(["/sbin/ifconfig", nom], capture_output=True, text=True, timeout=5).stdout
    except (OSError, subprocess.SubprocessError):
        return "", set()
    return nom, {l.split()[1] for l in conf.splitlines() if l.strip().startswith("inet ")}


def chemin_sur(url, interface_vers=_interface_vers):
    """None si la clé peut partir vers cette adresse, sinon la raison du refus.
    https : toujours (chiffré). http : seulement une adresse EN CHIFFRES (pas de nom qui changerait d'adresse entre la
    vérification et la connexion), sur ce Mac, ou sur Tailscale ET routée par l'interface de Tailscale (une interface
    qui porte elle-même une adresse 100.64.0.0/10) : jamais vers un fournisseur d'accès qui utiliserait aussi 100.x."""
    u = urllib.parse.urlparse(url)
    if u.scheme == "https":
        return None
    if u.scheme != "http" or not u.hostname:
        return f"adresse invalide : {url}"
    try:
        ip = ipaddress.ip_address(u.hostname)
    except ValueError:
        return f"{u.hostname} : en http, seulement une adresse en chiffres (celle que donne cerveau-distant.sh)"
    if ip.is_loopback:
        return None
    if ip.version != 4 or ip not in TAILSCALE:
        return f"{u.hostname} n'est pas une adresse Tailscale : la clé passerait en clair (utiliser Tailscale ou https://)"
    nom, adresses = interface_vers(str(ip))
    if not nom.startswith("utun") or not any(ipaddress.ip_address(a) in TAILSCALE for a in adresses if a.count(".") == 3):
        return "Tailscale n'est pas allumé sur ce Mac (la route vers l'autre Mac ne passe pas par lui)"
    return None


class Relais:
    def __init__(self, distant, cle, port_local, repli=None, ecrire=print, delai_connexion=4.0, journal_repli=None,
                 reessai=60.0):
        """distant : « http://hote:port » ; cle : la clé d'accès ; repli : (commande qui lance le cerveau local, son
        port) ou None ; ecrire : où dire ce qui se passe ; journal_repli : fichier des sorties du cerveau local ;
        reessai : toutes les combien de secondes reprendre l'autre Mac après un repli."""
        u = urllib.parse.urlparse(distant)
        self.hote, self.port, self.chiffre = u.hostname, u.port or (443 if u.scheme == "https" else 80), u.scheme == "https"
        self.distant = distant
        self.cle, self.port_local, self.repli, self.ecrire = cle, port_local, repli, ecrire
        self.delai_connexion, self.journal_repli, self.reessai = delai_connexion, journal_repli, reessai
        self.processus_repli = None
        self.en_repli = False
        self._verrou = threading.Lock()
        self._en_cours_repli = 0          # demandes en cours vers le cerveau local (on ne le coupe pas en pleine réponse)
        self._arret = threading.Event()
        self.serveur = None

    # --- où envoyer ---
    def _connexion(self, au_repli):
        if au_repli:
            return http.client.HTTPConnection("127.0.0.1", self.repli[1], timeout=DELAI_LECTURE)
        refus = chemin_sur(self.distant)          # avant CHAQUE connexion : Tailscale a pu s'éteindre entre-temps
        if refus:
            raise OSError(refus)
        classe = http.client.HTTPSConnection if self.chiffre else http.client.HTTPConnection
        c = classe(self.hote, self.port, timeout=self.delai_connexion)
        c.connect()                      # échoue vite si l'autre Mac est éteint ou injoignable
        c.sock.settimeout(DELAI_LECTURE)
        return c

    def _entetes(self, entetes, avec_cle=True):
        h = {k: v for k, v in entetes.items() if k.lower() in ENTETES_TRANSMIS}
        if avec_cle:
            h["Authorization"] = f"Bearer {self.cle}"
        return h

    def distant_repond(self):
        """Une vraie petite demande AVEC la clé (/health répond même sans clé : il ne prouve rien)."""
        try:
            c = self._connexion(False)
            c.request("POST", "/v1/chat/completions", body=SONDE,
                      headers=self._entetes({"Content-Type": "application/json"}))
            r = c.getresponse()
            r.read()
            c.close()
            if r.status == 401:
                self.ecrire("Cerveau distant : il refuse notre clé (la renvoyer à l'autre Mac).")
            return r.status == 200
        except (OSError, http.client.HTTPException):
            return False

    def _passer_au_repli(self, raison):
        with self._verrou:
            if self.en_repli:
                return True
            if not self.repli:
                self.ecrire(f"Cerveau distant injoignable ({raison}) et pas de cerveau local de secours.")
                return False
            commande, port = self.repli
            vivant = self.processus_repli is not None and self.processus_repli.poll() is None
            if not vivant:
                with socket.socket() as s:
                    if s.connect_ex(("127.0.0.1", port)) == 0:
                        self.ecrire(f"Cerveau distant injoignable ({raison}) et le port de secours {port} est déjà pris.")
                        return False
                self.ecrire(f"Cerveau distant injoignable ({raison}) : je reprends le cerveau local.")
                sortie = open(self.journal_repli, "w") if self.journal_repli else subprocess.DEVNULL
                self.processus_repli = subprocess.Popen(commande, stdout=sortie, stderr=subprocess.STDOUT)
            fin = time.time() + 120
            while time.time() < fin and self.processus_repli.poll() is None:
                try:
                    c = http.client.HTTPConnection("127.0.0.1", port, timeout=1)
                    c.request("GET", "/health")
                    if c.getresponse().status == 200:
                        self.en_repli = True
                        threading.Thread(target=self._revenir_au_distant, daemon=True).start()
                        return True
                except (OSError, http.client.HTTPException):
                    pass
                time.sleep(0.5)
            self.ecrire("Le cerveau local n'a pas démarré non plus.")
            self._arreter_repli()
            return False

    def _revenir_au_distant(self):
        """Après un repli : toutes les minutes, réessayer l'autre Mac ; s'il répond, y revenir et arrêter le local."""
        while not self._arret.wait(self.reessai):
            if self.en_repli and self.distant_repond():
                with self._verrou:
                    self.en_repli = False
                self.ecrire("Cerveau distant de retour : Ana y revient.")
                while self._en_cours_repli and not self._arret.wait(0.5):
                    pass
                with self._verrou:
                    if not self.en_repli:
                        self._arreter_repli()
                return

    def _arreter_repli(self):
        p = self.processus_repli
        if p and p.poll() is None:
            p.terminate()
            try:
                p.wait(timeout=20)
            except subprocess.TimeoutExpired:
                p.kill()

    # --- le serveur local ---
    def demarrer(self):
        relais = self

        class Porte(BaseHTTPRequestHandler):
            protocol_version = "HTTP/1.0"   # la fin de la réponse = la fin de la connexion : rien à compter

            def log_message(self, *a):
                pass

            def _couper_net(self):
                """Flux interrompu : Ana doit le voir comme une panne (connexion réinitialisée), pas comme une fin."""
                try:
                    self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                    # fermée tout de suite : sinon le serveur envoie d'abord une fin normale (shutdown), et Ana prend
                    # la réponse coupée pour une réponse finie (vu 2 fois sur 7, puis 2 fois sur 12, le 12/12)
                    self.connection.close()
                except OSError:
                    pass
                self.close_connection = True

            def _transmettre(self, methode):
                chemin = self.path.split("?")[0]
                if (methode, chemin) not in CHEMINS or self.headers.get("Origin"):
                    self.send_error(404)
                    return
                corps = self.rfile.read(int(self.headers.get("Content-Length") or 0)) if methode == "POST" else None
                for essai in (0, 1):
                    au_repli = relais.en_repli
                    if au_repli:
                        relais._en_cours_repli += 1
                    try:
                        try:
                            c = relais._connexion(au_repli)
                            c.request(methode, self.path, body=corps, headers=relais._entetes(self.headers, not au_repli))
                            r = c.getresponse()
                            if not au_repli and r.status in INJOIGNABLE:
                                c.close()
                                raise _Injoignable(f"réponse {r.status}")
                        except (OSError, http.client.HTTPException, _Injoignable) as e:
                            if essai == 0 and not au_repli and relais._passer_au_repli(str(e)[:80]):
                                continue
                            self.send_error(502, "cerveau injoignable")
                            return
                        self.send_response(r.status)
                        for k, v in r.getheaders():
                            if k.lower() in ("content-type", "cache-control"):
                                self.send_header(k, v)
                        self.end_headers()
                        # 12/12 : en HTTP/1.0, l'autre Mac qui tombe peut ressembler à une fin normale (la connexion se
                        # ferme) ; un flux d'événements qui s'arrête sans « data: [DONE] » est donc une panne, coupée
                        # net pour Ana, jamais une réponse finie (test qui échouait 2 fois sur 7).
                        flux = "text/event-stream" in (r.getheader("Content-Type") or "")
                        fin_vue, queue = not flux, b""
                        try:
                            while True:
                                morceau = r.read1(65536)   # au fil de l'eau : ce qui arrive part aussitôt
                                if not morceau:
                                    break
                                queue = (queue + morceau)[-64:]
                                fin_vue = fin_vue or b"data: [DONE]" in queue
                                self.wfile.write(morceau)
                                self.wfile.flush()
                            if not fin_vue:
                                self._couper_net()
                        except (OSError, http.client.HTTPException):
                            self._couper_net()
                        finally:
                            c.close()
                        return
                    finally:
                        if au_repli:
                            relais._en_cours_repli -= 1

            def do_GET(self):
                self._transmettre("GET")

            def do_POST(self):
                self._transmettre("POST")

        self.serveur = ThreadingHTTPServer(("127.0.0.1", self.port_local), Porte)
        threading.Thread(target=self.serveur.serve_forever, daemon=True).start()
        return self

    def arreter(self):
        self._arret.set()
        if self.serveur:
            self.serveur.shutdown()
            self.serveur.server_close()
        self._arreter_repli()


def port_libre(port):
    with socket.socket() as s:
        return s.connect_ex(("127.0.0.1", port)) != 0
