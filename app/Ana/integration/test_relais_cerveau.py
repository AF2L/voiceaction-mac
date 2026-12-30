"""Tests du relais du cerveau (10/12/2026) : un faux « cerveau distant » protégé par une clé, qui répond au fil de l'eau ;
le relais doit transmettre la clé, ne rien retenir, et reprendre un cerveau local quand le distant ne répond pas.
Usage : <python d'Ana> -I -B integration/test_relais_cerveau.py"""
import http.client
import json
import socket
import struct
import sys
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI))
import relais_cerveau  # noqa: E402


def port_libre():
    with socket.socket() as s:
        s.bind(("127.0.0.1", 0))
        return s.getsockname()[1]


def faux_cerveau(cle, pause=0.3, nom="distant", etat=None):
    """Un cerveau qui exige la clé (sauf sur /health, comme llama-server), et envoie trois morceaux espacés.
    etat : dict modifiable ; etat["statut"] = 503 (en chargement), etat["couper"] = True (tombe en plein flux)."""
    vus = []
    etat = {} if etat is None else etat

    class Porte(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.0"

        def log_message(self, *a):
            pass

        def _autorise(self):
            vus.append(self.headers.get("Authorization"))
            if cle and self.headers.get("Authorization") != f"Bearer {cle}":
                self.send_response(401); self.end_headers(); return False
            return True

        def do_GET(self):   # /health : public dans llama-server (relecture à froid du 10/12)
            self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers()
            self.wfile.write(b'{"status":"ok"}')

        def do_POST(self):
            corps = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            if not self._autorise():
                return
            if etat.get("statut"):
                self.send_response(etat["statut"]); self.end_headers(); return
            if b'"max_tokens": 1' in corps:          # la sonde du relais
                self.send_response(200); self.end_headers(); self.wfile.write(b"{}"); return
            self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.end_headers()
            if etat.get("couper"):
                self.wfile.write(f'data: {json.dumps({"choices": [{"delta": {"content": "Bon"}}]})}\n\n'.encode())
                self.wfile.flush()
                self.connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0))
                self.connection.close()                # l'autre Mac tombe en pleine réponse
                return
            for mot in ("Bon", "jour", nom):
                self.wfile.write(f'data: {json.dumps({"choices": [{"delta": {"content": mot}}]})}\n\n'.encode())
                self.wfile.flush()
                time.sleep(pause)
            self.wfile.write(b"data: [DONE]\n\n")

    port = port_libre()
    s = ThreadingHTTPServer(("127.0.0.1", port), Porte)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s, port, vus


def demander(port):
    """Comme Ana (cerveau._flux) : une demande en flux ; rend les morceaux et l'instant de chacun."""
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    t0 = time.time()
    c.request("POST", "/v1/chat/completions", body=json.dumps({"stream": True}).encode(),
              headers={"Content-Type": "application/json"})
    r = c.getresponse()
    morceaux = []
    for ligne in r:
        ligne = ligne.decode().strip()
        if ligne.startswith("data: ") and ligne != "data: [DONE]":
            morceaux.append((json.loads(ligne[6:])["choices"][0]["delta"]["content"], round(time.time() - t0, 2)))
    return r.status, morceaux


class RelaisTests(unittest.TestCase):
    def test_au_fil_de_l_eau_avec_la_cle(self):
        cerveau, port_d, vus = faux_cerveau("cle-essai")
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_d}", "cle-essai", port_libre(), ecrire=lambda t: None).demarrer()
        statut, morceaux = demander(relais.port_local)
        self.assertEqual(statut, 200)
        self.assertEqual([m for m, _ in morceaux], ["Bon", "jour", "distant"])
        self.assertLess(morceaux[0][1], 0.25)                      # le premier morceau arrive AVANT la fin de la réponse
        self.assertGreater(morceaux[-1][1] - morceaux[0][1], 0.4)   # … les suivants à leur rythme (pas tout d'un coup)
        self.assertTrue(all(v == "Bearer cle-essai" for v in vus))  # la clé part à chaque demande
        c = http.client.HTTPConnection("127.0.0.1", relais.port_local, timeout=5); c.request("GET", "/health")
        self.assertEqual(c.getresponse().status, 200)
        relais.arreter(); cerveau.shutdown()

    def test_mauvaise_cle_vue_au_demarrage_et_jamais_transmise_comme_reponse(self):
        cerveau, port_d, _ = faux_cerveau("la-bonne")
        dits = []
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_d}", "une-autre", port_libre(), ecrire=dits.append).demarrer()
        self.assertFalse(relais.distant_repond())                      # /health répondrait 200 : il ne prouve rien
        self.assertTrue(any("refuse notre clé" in d for d in dits))
        statut, morceaux = demander(relais.port_local)
        self.assertEqual((statut, morceaux), (502, []))                # sans secours : une panne nette, pas un 401 muet
        relais.arreter(); cerveau.shutdown()

    def test_seuls_les_chemins_d_ana_passent_et_jamais_depuis_une_page_web(self):
        cerveau, port_d, vus = faux_cerveau("cle")
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_d}", "cle", port_libre(), ecrire=lambda t: None).demarrer()
        for methode, chemin, entetes in (("GET", "/props", {}), ("POST", "/slots/0?action=erase", {}),
                                         ("POST", "/v1/chat/completions", {"Origin": "https://exemple.org"})):
            c = http.client.HTTPConnection("127.0.0.1", relais.port_local, timeout=5)
            c.request(methode, chemin, body=b"{}" if methode == "POST" else None, headers=entetes)
            self.assertEqual(c.getresponse().status, 404, chemin)
        self.assertEqual(vus, [])                                       # rien n'est parti vers l'autre Mac
        relais.arreter(); cerveau.shutdown()

    def test_flux_coupe_en_route_coupe_net_pour_ana(self):
        cerveau, port_d, _ = faux_cerveau("cle", etat={"couper": True})
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_d}", "cle", port_libre(), ecrire=lambda t: None).demarrer()
        with self.assertRaises((OSError, http.client.HTTPException)):  # Ana voit une panne, pas une réponse finie
            demander(relais.port_local)
        relais.arreter(); cerveau.shutdown()

    def test_repli_sur_le_cerveau_local_si_le_distant_ne_repond_pas(self):
        port_l = port_libre()                                        # le « local » n'est lancé qu'au moment du repli
        dits = []
        # le repli lance VRAIMENT un programme (comme llama-server) qui écoute sur le port de secours
        commande = [sys.executable, "-I", "-B", "-c",
                    f"import sys, time; sys.path.insert(0, {str(ICI)!r}); import test_relais_cerveau as t; "
                    f"t.servir_sur({port_l}); time.sleep(30)"]
        mort = port_libre()                                          # personne n'écoute ici : l'autre Mac est « éteint »
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{mort}", "cle", port_libre(), repli=(commande, port_l),
                                       ecrire=dits.append, delai_connexion=1).demarrer()
        statut, morceaux = demander(relais.port_local)
        self.assertEqual(statut, 200)
        self.assertEqual([m for m, _ in morceaux], ["Bon", "jour", "local"])
        self.assertTrue(relais.en_repli and any("je reprends le cerveau local" in d for d in dits))
        statut, morceaux = demander(relais.port_local)                # la suite reste sur le local, sans attendre
        self.assertEqual(morceaux[-1][0], "local")
        relais.arreter()
        time.sleep(0.3)
        self.assertIsNotNone(relais.processus_repli.poll())          # le cerveau de secours est arrêté avec le relais

    def test_cerveau_en_chargement_repli_puis_retour_a_l_autre_mac(self):
        etat = {"statut": 503}
        cerveau, port_d, _ = faux_cerveau("cle", pause=0.01, etat=etat)
        port_l, dits = port_libre(), []
        commande = [sys.executable, "-I", "-B", "-c",
                    f"import sys, time; sys.path.insert(0, {str(ICI)!r}); import test_relais_cerveau as t; "
                    f"t.servir_sur({port_l}); time.sleep(30)"]
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_d}", "cle", port_libre(), repli=(commande, port_l),
                                       ecrire=dits.append, delai_connexion=1, reessai=0.5).demarrer()
        self.assertEqual(demander(relais.port_local)[1][-1][0], "local")   # 503 : le local prend la demande
        etat["statut"] = None                                             # l'autre Mac a fini de charger
        fin = time.time() + 10
        while relais.en_repli and time.time() < fin:
            time.sleep(0.2)
        self.assertFalse(relais.en_repli)
        self.assertEqual(demander(relais.port_local)[1][-1][0], "distant")
        time.sleep(0.5)
        self.assertIsNotNone(relais.processus_repli.poll())              # le cerveau local est arrêté
        self.assertTrue(any("de retour" in d for d in dits))
        relais.arreter(); cerveau.shutdown()

    def test_secours_qui_ne_demarre_pas_ne_reste_pas_en_memoire(self):
        dits = []
        commande = [sys.executable, "-I", "-B", "-c", "import time; time.sleep(30)"]   # n'écoute jamais
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_libre()}", "cle", port_libre(),
                                       repli=(commande, port_libre()), ecrire=dits.append, delai_connexion=1)
        relais_cerveau.time = _Horloge(relais_cerveau.time)               # 120 s d'attente → quelques secondes
        try:
            self.assertFalse(relais._passer_au_repli("essai"))
        finally:
            relais_cerveau.time = relais_cerveau.time.vraie
        self.assertIsNotNone(relais.processus_repli.poll())              # arrêté, pas orphelin
        self.assertTrue(any("n'a pas démarré" in d for d in dits))

    def test_jamais_la_cle_en_clair_sur_un_reseau(self):
        sur = relais_cerveau.chemin_sur
        avec_ts = lambda ip: ("utun4", {"100.64.1.2"})                  # route par l'interface de Tailscale
        sans_ts = lambda ip: ("en0", {"192.168.1.5"})                    # Tailscale arrêté : la route sort par le Wi-Fi
        faux_utun = lambda ip: ("utun2", {"10.8.0.2"})                   # un autre VPN, pas Tailscale
        self.assertIsNone(sur("http://127.0.0.1:8490", sans_ts))
        self.assertIsNone(sur("https://cerveau.exemple.org", sans_ts))
        self.assertIsNone(sur("http://100.101.2.3:8490", avec_ts))
        self.assertIn("Tailscale n'est pas allumé", sur("http://100.101.2.3:8490", sans_ts))
        self.assertIn("Tailscale n'est pas allumé", sur("http://100.101.2.3:8490", faux_utun))
        self.assertIn("en clair", sur("http://192.168.1.20:8490", avec_ts))
        self.assertIn("en clair", sur("http://8.8.8.8:8490", avec_ts))
        self.assertIn("en chiffres", sur("http://mon-mac.tailnet.ts.net:8490", avec_ts))   # pas de nom en http
        # le relais lui-même : rien ne part vers une adresse en clair, pas même la clé
        vus = []
        relais = relais_cerveau.Relais("http://192.168.1.20:8490", "cle", port_libre(), ecrire=vus.append,
                                       delai_connexion=1).demarrer()
        self.assertFalse(relais.distant_repond())
        statut, _ = demander(relais.port_local)
        self.assertEqual(statut, 502)
        self.assertTrue(any("en clair" in d for d in vus))
        relais.arreter()

    def test_sans_repli_le_relais_le_dit(self):
        dits = []
        relais = relais_cerveau.Relais(f"http://127.0.0.1:{port_libre()}", "cle", port_libre(), ecrire=dits.append,
                                       delai_connexion=1).demarrer()
        statut, _ = demander(relais.port_local)
        self.assertEqual(statut, 502)
        self.assertTrue(any("pas de cerveau local de secours" in d for d in dits))
        relais.arreter()


class _Horloge:
    """Le temps qui passe 60 fois plus vite (pour l'attente de 120 s du cerveau de secours)."""
    def __init__(self, vraie):
        self.vraie, self.debut = vraie, vraie.time()

    def time(self):
        return self.debut + (self.vraie.time() - self.debut) * 60

    def sleep(self, s):
        self.vraie.sleep(s)


def servir_sur(port):
    """Pour le test du repli : un faux cerveau local sur un port donné (lancé dans un autre programme)."""
    class Porte(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.0"

        def log_message(self, *a):
            pass

        def do_GET(self):
            self.send_response(200); self.end_headers(); self.wfile.write(b'{"status":"ok"}')

        def do_POST(self):
            self.rfile.read(int(self.headers.get("Content-Length") or 0))
            self.send_response(200); self.send_header("Content-Type", "text/event-stream"); self.end_headers()
            for mot in ("Bon", "jour", "local"):
                self.wfile.write(f'data: {json.dumps({"choices": [{"delta": {"content": mot}}]})}\n\n'.encode())
            self.wfile.write(b"data: [DONE]\n\n")

    s = ThreadingHTTPServer(("127.0.0.1", port), Porte)
    threading.Thread(target=s.serve_forever, daemon=True).start()


if __name__ == "__main__":
    unittest.main()
