"""Tests du service de voix unique (app/VoiceAction/Resources/voix_service.py), sans Pocket TTS ni haut-parleur :
un faux modèle remplace pocket_tts, un faux lecteur remplace ffmpeg. Relecture à froid du 06/12 : lecteur introuvable,
file d'attente qui parlait pendant l'écoute du « oui », « complet » trop facile, Documents lus au démarrage."""
import importlib.util
import os
import sys
import tempfile
import threading
import time
import types
import unittest
from pathlib import Path

SERVICE = Path(__file__).resolve().parents[2] / "app" / "VoiceAction" / "Resources" / "voix_service.py"


class Son:
    def __init__(self, n):
        self.n = n

    def numpy(self):
        return self

    def astype(self, _):
        return self

    def tobytes(self):
        return b"\0" * (4 * self.n)

    def __len__(self):
        return self.n


class FauxModele:
    sample_rate = 1000
    echantillons_par_signe = 70       # 0,07 s par lettre : un débit normal
    pause = 0.0

    @classmethod
    def load_model(cls, language):
        return cls()

    def get_state_for_audio_prompt(self, nom):
        return {"voix": nom}

    def generate_audio(self, conditions, texte):
        return None

    def generate_audio_stream(self, conditions, texte):
        for mot in texte.split():
            if FauxModele.pause:
                time.sleep(FauxModele.pause)
            yield Son(FauxModele.echantillons_par_signe * sum(c.isalnum() for c in mot))


class FauxLecteur:
    code = 0

    def __init__(self, *args, **kwargs):
        self.stdin = types.SimpleNamespace(write=lambda b: None, flush=lambda: None, close=lambda: None)

    def poll(self):
        return None

    def kill(self):
        pass

    def wait(self, timeout=None):
        return FauxLecteur.code


def charger(dossier, ffmpeg):
    faux = types.ModuleType("pocket_tts")
    faux.TTSModel = FauxModele
    faux.default_parameters = types.SimpleNamespace(DEFAULT_VOICE_FOR_LANGUAGE={"fr": "estelle"}, DEFAULT_VOICE_FALLBACK="alba",
                                                    _ORIGINS_OF_PREDEFINED_VOICES={"lola": 1})
    sys.modules["pocket_tts"] = faux
    sys.modules["pocket_tts.default_parameters"] = faux.default_parameters
    ancien = sys.argv
    sys.argv = ["voix_service.py", str(dossier), "estelle", str(ffmpeg)]
    try:
        spec = importlib.util.spec_from_file_location("voix_service_essai", SERVICE)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
    finally:
        sys.argv = ancien
    module.choisir_voix("estelle")
    module.subprocess = types.SimpleNamespace(Popen=FauxLecteur, PIPE=-1)
    return module


class VoixServiceTests(unittest.TestCase):
    def setUp(self):
        self.dossier = Path(tempfile.mkdtemp())
        (self.dossier / "jeton").write_text("jeton-essai")
        self.ffmpeg = self.dossier / "ffmpeg"
        self.ffmpeg.write_text("#!/bin/sh\n")
        os.chmod(self.ffmpeg, 0o700)
        FauxModele.echantillons_par_signe, FauxModele.pause, FauxLecteur.code = 70, 0.0, 0
        self.v = charger(self.dossier, self.ffmpeg)

    def test_lecteur_par_son_chemin_complet(self):
        self.assertEqual(self.v.FFMPEG, str(self.ffmpeg))
        self.assertTrue(self.v.lecteur_present())
        self.ffmpeg.unlink()
        self.assertFalse(self.v.lecteur_present())   # /sante dira « pas prêt » au lieu d'une voix muette

    def test_rien_lu_dans_documents(self):
        source = SERVICE.read_text(encoding="utf-8")
        self.assertNotIn("Documents", source)
        self.assertNotIn("sys.path.insert", source)

    def test_nombres_seulement_depuis_le_dossier_d_etat(self):
        self.assertEqual(self.v.pour_l_oreille("10 h"), "10 h")   # absent : le texte tel quel
        (self.dossier / "nombres.py").write_text("def pour_l_oreille(t):\n    return t.replace('10', 'dix')\n"
                                                 "def prononcer(t):\n    return t\n")
        v = charger(self.dossier, self.ffmpeg)
        self.assertEqual(v.pour_l_oreille("10 h"), "dix h")

    def test_regle_des_chiffres_avec_ses_reglages_et_jamais_bloquante(self):
        # la vraie règle d'Ana lit « reglages » (essai réel du 06/12 : ModuleNotFoundError coupait la voix)
        (self.dossier / "reglages.py").write_text("PRONONCIATIONS = {'Alex': 'Alexe'}\n")
        (self.dossier / "nombres.py").write_text("def pour_l_oreille(t):\n    return t\n"
                                                 "def prononcer(t):\n    import reglages\n"
                                                 "    for a, b in reglages.PRONONCIATIONS.items():\n        t = t.replace(a, b)\n    return t\n")
        v = charger(self.dossier, self.ffmpeg)
        self.assertEqual(v.pour_l_oreille("Bonjour Alex"), "Bonjour Alexe")
        (self.dossier / "reglages.py").unlink()
        (self.dossier / "nombres.py").write_text("def pour_l_oreille(t):\n    return t + '!'\n"
                                                 "def prononcer(t):\n    raise RuntimeError('panne')\n")
        sys.modules.pop("reglages", None)
        v = charger(self.dossier, self.ffmpeg)
        self.assertEqual(v.pour_l_oreille("Bonjour"), "Bonjour!")   # la panne ne coupe pas la voix
        self.assertTrue(v.dire("Bonjour Personne Fictive.", attendre=True)["complet"])

    def test_complet_quand_tout_est_dit_et_joue(self):
        r = self.v.dire("Personne Fictive : on se voit demain.", attendre=True)
        self.assertTrue(r["complet"], r)
        self.assertEqual(r["caracteres"], len("Personne Fictive : on se voit demain."))

    def test_pas_complet_si_des_mots_manquent(self):
        FauxModele.echantillons_par_signe = 10   # un débit impossible : la moitié du texte n'a pas été dite
        r = self.v.dire("Personne Fictive : on se voit demain matin à la gare.", attendre=True)
        self.assertFalse(r["complet"])
        self.assertFalse(r["plausible"])

    def test_pas_complet_si_le_lecteur_echoue(self):
        FauxLecteur.code = 1
        self.assertFalse(self.v.dire("Bonjour Personne Fictive.", attendre=True)["complet"])

    def test_pas_complet_si_le_lecteur_est_introuvable(self):
        def absent(*a, **k):
            raise FileNotFoundError("ffmpeg")
        self.v.subprocess = types.SimpleNamespace(Popen=absent, PIPE=-1)
        r = self.v.dire("Bonjour Personne Fictive.", attendre=True)
        self.assertFalse(r["complet"])

    def test_flux_pour_ana_premier_son_phrase_fabriquee_puis_fin(self):
        evts = []
        r = self.v.dire("Bonjour Personne Fictive.", attendre=True, evenement=evts.append)
        self.assertEqual([e["evt"] for e in evts], ["premier", "fabrique", "fini"])
        self.assertEqual(evts[-1]["complet"], r["complet"])
        self.assertIn("reste_a_jouer", evts[1])

    def test_brut_ne_reapplique_pas_la_regle_des_chiffres(self):
        (self.dossier / "nombres.py").write_text("def pour_l_oreille(t):\n    return t.replace('10', 'dix')\n"
                                                 "def prononcer(t):\n    return t\n")
        v = charger(self.dossier, self.ffmpeg)
        vus = []
        v.modele.generate_audio_stream = lambda conditions, texte: (vus.append(texte) or iter([Son(700)]))
        v.dire("10 h", attendre=True, brut=True)
        v.dire("10 h", attendre=True)
        self.assertEqual(vus, ["10 h", "dix h"])

    def test_retenue_pendant_l_ecoute_du_oui(self):
        """Audit du 07/12 : pendant que VoiceAction écoute le « oui », une phrase d'Ana attend, puis passe à la libération."""
        self.v.etat["retenue_jusqua"] = time.time() + 5
        debut, fini = time.time(), []
        t = threading.Thread(target=lambda: fini.append(self.v.dire("Bonjour Personne Fictive.", attendre=True)))
        t.start()
        time.sleep(0.3)
        self.assertEqual(fini, [])                        # retenue
        self.v.etat["retenue_jusqua"] = 0.0               # /liberer
        t.join(3)
        self.assertTrue(fini and fini[0]["complet"])
        self.assertLess(time.time() - debut, 3)

    def test_arreter_coupe_aussi_les_phrases_en_attente(self):
        FauxModele.pause = 0.05
        resultats = []
        premiere = threading.Thread(target=lambda: resultats.append(self.v.dire("un deux trois quatre cinq six", attendre=True)))
        premiere.start()
        time.sleep(0.02)
        en_attente = threading.Thread(target=lambda: resultats.append(self.v.dire("phrase en attente qui ne doit pas sortir", attendre=True)))
        en_attente.start()
        time.sleep(0.02)
        self.v.arreter()           # l'écoute du « oui » commence
        premiere.join(2); en_attente.join(2)
        self.assertEqual(len(resultats), 2)
        self.assertTrue(all(r["coupee"] and not r["complet"] for r in resultats), resultats)
        self.assertEqual(min(r["duree_son_s"] for r in resultats), 0)   # la phrase en attente n'a rien joué


if __name__ == "__main__":
    unittest.main()
