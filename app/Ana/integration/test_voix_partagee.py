"""Tests de la voix d'Ana branchée sur la voix unique de VoiceAction (voix_partagee.py), avec un faux service HTTP
local : rien n'est joué, aucun modèle chargé. À lancer avec le Python d'Ana (numpy) :
    ~/.local/share/echo-vocal/voix-pocket/bin/python -I -B app/Ana/integration/test_voix_partagee.py
"""
import json
import sys
import tempfile
import threading
import time
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parent / "chef"))
sys.path.insert(0, str(ICI))
import nombres  # noqa: E402
import voix_partagee  # noqa: E402


class FauxService(BaseHTTPRequestHandler):
    recus = []
    pret = True

    def log_message(self, *args):
        pass

    def _ok(self):
        return self.headers.get("X-Jeton") == "jeton-essai"

    def do_GET(self):
        if not self._ok():
            self.send_response(403); self.end_headers(); return
        corps = json.dumps({"pret": FauxService.pret, "taux": 1000}).encode()
        self.send_response(200); self.send_header("Content-Length", str(len(corps))); self.end_headers(); self.wfile.write(corps)

    def do_POST(self):
        if not self._ok():
            self.send_response(403); self.end_headers(); return
        corps = json.loads(self.rfile.read(int(self.headers.get("Content-Length", "0"))) or b"{}")
        FauxService.recus.append((self.path, corps))
        if self.path == "/flux":
            self.send_response(200); self.end_headers()
            for evt in ({"evt": "premier"}, {"evt": "fabrique", "secondes": 1.2, "niveaux": [0.2, 1.0], "silence_final": 0.4,
                                              "reste_a_jouer": 0.3}, {"evt": "fini", "complet": True}):
                self.wfile.write((json.dumps(evt) + "\n").encode()); self.wfile.flush()
                time.sleep(0.02)
            self.close_connection = True
        elif self.path == "/fabriquer":
            import numpy as np
            son = np.ones(500, dtype=np.float32).tobytes()
            self.send_response(200); self.send_header("Content-Length", str(len(son))); self.end_headers(); self.wfile.write(son)


class Ecran:
    def __init__(self):
        self.appels = []

    def parle(self, phrase, **options):
        self.appels.append((phrase, options))


class VoixPartageeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.serveur = ThreadingHTTPServer(("127.0.0.1", 0), FauxService)
        threading.Thread(target=cls.serveur.serve_forever, daemon=True).start()
        cls.dossier = Path(tempfile.mkdtemp())
        (cls.dossier / "etat.json").write_text(json.dumps({"port": cls.serveur.server_address[1], "pid": 1}))
        (cls.dossier / "jeton").write_text("jeton-essai")

    @classmethod
    def tearDownClass(cls):
        cls.serveur.shutdown()

    def setUp(self):
        FauxService.recus.clear()
        FauxService.pret = True

    def voix(self, **options):
        return voix_partagee.Voix(service=voix_partagee.Service(self.dossier), **options)

    def test_dire_passe_par_la_voix_unique_avec_la_regle_d_ana(self):
        v = self.voix()
        v.ecran = Ecran()
        v.nouveau_tour()
        v.dire("Il est 10 h 30.")
        v.attendre()
        chemin, corps = FauxService.recus[-1]
        self.assertEqual(chemin, "/flux")
        attendu = nombres.prononcer(nombres.pour_l_oreille("Il est 10 h 30."))
        self.assertEqual(corps["texte"], attendu)            # la règle d'Ana appliquée une seule fois, chez Ana
        self.assertTrue(corps["brut"])                        # le service ne la réapplique pas
        self.assertEqual(v.dit, [nombres.pour_l_oreille("Il est 10 h 30.")])
        self.assertIsNotNone(v.premier_son)
        self.assertEqual(len(v.ecran.appels), 2)              # au premier son, puis avec la durée et le volume
        self.assertEqual(v.ecran.appels[1][1]["niveaux"], [0.2, 1.0])
        self.assertFalse(v.occupee())

    def test_s_entend_tant_que_la_voix_sort(self):
        v = self.voix()
        self.assertFalse(v.s_entend())
        v.dire("Bonjour.")
        v.attendre()
        self.assertFalse(v.s_entend())                        # fini : le micro écoute de nouveau

    def test_telephone_fabrique_le_son_sans_le_jouer(self):
        v = self.voix()
        son = v.modele.generate_audio(v.etat, "Bonjour.").numpy()
        self.assertEqual(len(son), 500)
        self.assertEqual(FauxService.recus[-1][0], "/fabriquer")
        self.assertEqual(v.taux, 1000)

    def test_vers_fichier_ne_joue_rien(self):
        v = self.voix(vers_fichier=True)
        v.dire("Bonjour.")
        v.attendre()
        self.assertEqual([c for c, _ in FauxService.recus], ["/fabriquer"])
        self.assertEqual(len(v.morceaux), 2)

    def test_sans_voix_de_l_app_ana_ne_demarre_pas(self):
        with self.assertRaises(voix_partagee.VoixIndisponible):
            voix_partagee.Service(Path(tempfile.mkdtemp()))
        FauxService.pret = False
        with self.assertRaises(voix_partagee.VoixIndisponible):
            self.voix()

    def test_la_voix_redemarre_ana_se_reconnecte(self):
        """Relecture du 07/12 : la voix de l'app redémarre (nouveau port, nouveau jeton) ; Ana relit l'adresse et parle."""
        v = self.voix()
        nouveau = ThreadingHTTPServer(("127.0.0.1", 0), FauxService)
        threading.Thread(target=nouveau.serve_forever, daemon=True).start()
        try:
            (self.dossier / "etat.json").write_text(json.dumps({"port": nouveau.server_address[1], "pid": 2}))
            FauxService.recus.clear()
            v.service.port = 1          # l'ancienne adresse ne répond plus
            v.dire("Bonjour.")
            v.attendre()
            self.assertEqual([c for c, _ in FauxService.recus], ["/flux"])
            self.assertEqual(v.service.port, nouveau.server_address[1])
        finally:
            (self.dossier / "etat.json").write_text(json.dumps({"port": self.serveur.server_address[1], "pid": 1}))
            nouveau.shutdown()

    def test_aucun_modele_charge(self):
        self.assertNotIn("pocket_tts", sys.modules)            # une seule voix en mémoire : celle de l'app


if __name__ == "__main__":
    unittest.main()
