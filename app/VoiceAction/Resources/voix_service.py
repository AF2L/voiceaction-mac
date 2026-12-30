#!/usr/bin/env python3
"""La SEULE voix de VoiceAction (D38, décision d'Alex du 06/12/2026) : Pocket TTS, la voix d'Ana, pour tout ce que l'app
dit. Lancée par VoiceAction comme une petite app d'aide à part (par les services du Mac, jamais en programme enfant) :
elle n'a AUCUN droit (ni accessibilité, ni écran, ni micro), seulement la sortie du son.

Serveur local sur 127.0.0.1, port choisi par le système, protégé par un jeton (fichier 0600 écrit par VoiceAction).
  GET  /sante                       → {"pret": true, "lecteur": true, "voix": "estelle", "parle": false}
  GET  /voix                        → {"voix": ["estelle", …], "actuelle": "estelle"}
  POST /voix   {"nom": "lola"}      → change de voix (catalogue de Pocket TTS)
  POST /dire   {"texte": "…", "attendre": true, "muet": false}
                                    → dit la phrase par morceaux (premier son en ~0,1 s) ; « attendre » rend la main
                                      quand tout est joué ; « muet » fabrique sans jouer (essais) et rend les durées
  POST /arreter                     → coupe la voix tout de suite (D31 : rien ne parle pendant l'écoute du « oui »)
  POST /retenir {"secondes"} et /liberer → pendant l'écoute du « oui », les autres phrases attendent leur tour
  POST /flux   {"texte", "brut", "sortie"} → la même chose, avec des événements au fil de l'eau (une ligne JSON chacun) :
                                      premier son, phrase fabriquée (durée, volume toutes les 50 ms, silence final, reste
                                      à jouer), fin (complet). C'est par là qu'Ana parle depuis la fusion (une seule voix)
  POST /fabriquer {"texte"}         → le son seul (float32, X-Taux), sans le jouer : la réponse d'Ana au téléphone
Usage : <python avec pocket_tts> -I voix_service.py <dossier d'état> [voix] [chemin de ffmpeg]
Relecture à froid du 06/12 : une app lancée par les services du Mac n'a pas le PATH du terminal (ffmpeg est dans
/opt/homebrew/bin) ; VoiceAction donne donc le chemin COMPLET du lecteur, et /sante dit s'il est là.
"""
import importlib.util
import json
import os
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ETAT = Path(sys.argv[1])
VOIX_DEPART = sys.argv[2] if len(sys.argv) > 2 else "estelle"
FFMPEG = sys.argv[3] if len(sys.argv) > 3 else "/opt/homebrew/bin/ffmpeg"
JETON = (ETAT / "jeton").read_text(encoding="utf-8").strip()


def _charger_nombres():
    """Les chiffres dits en lettres, comme Ana : SA règle (nombres.py), copiée par VoiceAction dans le dossier d'état.
    Jamais lue ailleurs (ni dans le projet d'Ana, ni ajoutée aux chemins de Python) ; absente : le texte tel quel."""
    def charger(nom, fichier):
        spec = importlib.util.spec_from_file_location(nom, fichier)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        return module
    try:
        # sa règle lit ses réglages (« Alex » se dit « Alexe ») : copiés eux aussi par VoiceAction (essai réel du 06/12)
        if (ETAT / "reglages.py").is_file():
            sys.modules["reglages"] = charger("reglages", ETAT / "reglages.py")
        module = charger("nombres_voix", ETAT / "nombres.py")
    except Exception:  # noqa: BLE001
        return lambda t: t

    def regle(t):
        # une panne de la règle des chiffres ne coupe jamais la voix : le texte tel quel
        try:
            return module.prononcer(module.pour_l_oreille(t))
        except Exception:  # noqa: BLE001
            try:
                return module.pour_l_oreille(t)
            except Exception:  # noqa: BLE001
                return t
    return regle


pour_l_oreille = _charger_nombres()

from pocket_tts import TTSModel  # noqa: E402
from pocket_tts import default_parameters as defauts  # noqa: E402

modele = TTSModel.load_model(language="french_24l")
verrou = threading.Lock()          # une phrase à la fois
etat = {"voix": None, "conditions": None, "lecteur": None, "parle": False, "coupe": 0, "retenue_jusqua": 0.0}


def choisir_voix(nom):
    etat["conditions"] = modele.get_state_for_audio_prompt(nom)
    etat["voix"] = nom


def catalogue():
    noms = set(getattr(defauts, "DEFAULT_VOICE_FOR_LANGUAGE", {}).values()) | {getattr(defauts, "DEFAULT_VOICE_FALLBACK", "alba")}
    origines = getattr(defauts, "_ORIGINS_OF_PREDEFINED_VOICES", {})
    if isinstance(origines, dict):
        noms |= set(origines)
    return sorted(noms)


def lecteur_present():
    return os.path.isfile(FFMPEG) and os.access(FFMPEG, os.X_OK)


def lecteur(sortie=None):
    """Un lecteur de son vers la sortie choisie du Mac (comme Ana : ffmpeg vers audiotoolbox), par son chemin complet."""
    choix = ["-audio_device_index", str(int(sortie))] if isinstance(sortie, int) and not isinstance(sortie, bool) else []
    return subprocess.Popen([FFMPEG, "-loglevel", "error", "-f", "f32le", "-ar", str(modele.sample_rate), "-ac", "1",
                             "-i", "pipe:0", "-f", "audiotoolbox", *choix, "-"], stdin=subprocess.PIPE)


def fabriquer(texte):
    """Le son d'un texte déjà prêt pour l'oreille, sans le jouer (la réponse d'Ana au téléphone)."""
    with verrou:
        return modele.generate_audio(etat["conditions"], texte).numpy().astype("float32").tobytes()


# Relecture à froid du 06/12 : « complet » doit être plus qu'« au moins un son ». Un morceau peut s'arrêter tôt (fin de
# phrase devinée trop tôt, mots sautés) : la durée dite doit être plausible pour le texte (au moins 0,035 s par lettre
# ou chiffre, la moitié d'un débit normal), et le lecteur doit finir sans erreur.
SECONDES_MIN_PAR_SIGNE = 0.035


def signes(texte):
    return sum(1 for c in texte if c.isalnum())


def volume_par_50_ms(sons, taux):
    """Le volume toutes les 50 ms, de 0 à 1 (même règle qu'Ana, voix.py) : l'écran fait parler la bouche avec."""
    import numpy as np
    son = np.concatenate(sons) if sons else np.zeros(0, dtype="float32")
    pas = max(1, int(taux * 0.05))
    n = len(son) // pas
    if n == 0:
        return [], 0.0
    rms = np.sqrt(np.mean(np.square(son[:n * pas].reshape(n, pas).astype(np.float64)), axis=1))
    haut = float(np.percentile(rms, 95)) or 1.0
    fort = np.flatnonzero(np.abs(son) > 0.03 * (float(np.abs(son).max()) or 1.0))
    silence = (len(son) - 1 - int(fort[-1])) / taux if len(fort) else len(son) / taux
    return [round(min(1.0, float(x) / haut), 3) for x in rms], silence


def dire(texte, attendre=True, muet=False, brut=False, evenement=None, sortie=None):
    """`brut` : le texte est déjà prêt pour l'oreille (Ana l'a préparé avec sa règle) ; `evenement(dict)` reçoit le
    premier son, la phrase fabriquée et la fin ; `sortie` : numéro de sortie du son (réglage d'Ana, sinon celle du Mac)."""
    numero = etat["coupe"]   # relevé AVANT d'attendre son tour : un « arrêter » coupe aussi les phrases en attente
    evenement = evenement or (lambda e: None)
    # VoiceAction écoute le « oui » d'Alex : les autres phrases attendent leur tour (audit des parcours du 07/12)
    while time.time() < etat["retenue_jusqua"] and etat["coupe"] == numero:
        time.sleep(0.1)
    with verrou:
        if etat["coupe"] != numero:
            evenement({"evt": "fini", "complet": False, "coupee": True})
            return {"premier_son_s": 0, "duree_son_s": 0, "coupee": True, "complet": False, "caracteres": len(texte)}
        debut, premier, echantillons, lect, fin_lecture = time.time(), None, 0, None, 0.0
        dit = texte if brut else pour_l_oreille(texte)
        sons = []
        lecteur_ok, erreur = True, False
        etat["parle"] = True
        try:
            for morceau in modele.generate_audio_stream(etat["conditions"], dit):
                if etat["coupe"] != numero:
                    break
                son = morceau.numpy().astype("float32")
                sons.append(son)
                echantillons += len(son)
                if not muet:
                    lect = lect or lecteur(sortie)
                    etat["lecteur"] = lect
                    lect.stdin.write(son.tobytes()); lect.stdin.flush()
                    fin_lecture = max(fin_lecture, time.monotonic()) + len(son) / modele.sample_rate
                if premier is None:
                    premier = time.time() - debut
                    evenement({"evt": "premier"})
            if sons and etat["coupe"] == numero:
                try:   # l'animation de la bouche ne doit jamais faire échouer la parole
                    niveaux, silence = volume_par_50_ms(sons, modele.sample_rate)
                except Exception:  # noqa: BLE001
                    niveaux, silence = [], 0.0
                evenement({"evt": "fabrique", "secondes": round(echantillons / modele.sample_rate, 3), "niveaux": niveaux,
                           "silence_final": round(silence, 3), "reste_a_jouer": round(max(0.0, fin_lecture - time.monotonic()), 3)})
            if lect:
                lect.stdin.close()
                if attendre:
                    while time.monotonic() < fin_lecture + 0.1 and etat["coupe"] == numero:
                        time.sleep(0.05)
                    if etat["coupe"] == numero:
                        lecteur_ok = lect.wait(timeout=5) == 0
                else:
                    lecteur_ok = False   # sans attendre la fin, on ne sait pas si tout a été joué
        except Exception:  # noqa: BLE001  (lecteur introuvable, tuyau cassé, génération en échec) : rien n'est prouvé
            lecteur_ok, erreur = False, True
        finally:
            etat["parle"], etat["lecteur"] = False, None
        coupee = etat["coupe"] != numero
        duree = echantillons / modele.sample_rate
        plausible = duree >= SECONDES_MIN_PAR_SIGNE * signes(dit)
        # « complet » n'est vrai que si TOUT le texte a été fabriqué et joué sans coupure (D31 : la relecture d'un envoi)
        complet = not coupee and not erreur and echantillons > 0 and plausible and (muet or lecteur_ok)
        evenement({"evt": "fini", "complet": complet, "coupee": coupee})
        return {"premier_son_s": round(premier or 0, 3), "duree_son_s": round(duree, 2), "coupee": coupee,
                "complet": complet, "plausible": plausible, "lecteur_ok": lecteur_ok, "caracteres": len(texte)}


def arreter():
    etat["coupe"] += 1
    lect = etat["lecteur"]
    if lect and lect.poll() is None:
        lect.kill()


class Porte(BaseHTTPRequestHandler):
    def log_message(self, *args):  # aucun texte dit n'est écrit dans un journal
        pass

    def _repondre(self, code, corps):
        donnees = json.dumps(corps, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(donnees)))
        self.end_headers()
        self.wfile.write(donnees)

    def _autorise(self):
        if self.headers.get("X-Jeton") != JETON or self.headers.get("Origin"):  # jamais depuis une page web
            self._repondre(403, {"erreur": "refusé"})
            return False
        return True

    def do_GET(self):
        if not self._autorise():
            return
        if self.path == "/sante":
            return self._repondre(200, {"pret": lecteur_present(), "lecteur": lecteur_present(), "voix": etat["voix"], "parle": etat["parle"],
                                        "taux": modele.sample_rate})
        if self.path == "/voix":
            return self._repondre(200, {"voix": catalogue(), "actuelle": etat["voix"]})
        self._repondre(404, {"erreur": "inconnu"})

    def do_POST(self):
        if not self._autorise():
            return
        try:
            longueur = min(int(self.headers.get("Content-Length", "0")), 64_000)
            corps = json.loads(self.rfile.read(longueur) or b"{}")
        except Exception:  # noqa: BLE001
            return self._repondre(400, {"erreur": "illisible"})
        if self.path == "/dire":
            texte = str(corps.get("texte", "")).strip()
            if not texte:
                return self._repondre(400, {"erreur": "texte vide"})
            if len(texte) > 4000:  # jamais tronqué en silence : refusé
                return self._repondre(413, {"erreur": "texte trop long (4000 caractères au plus)", "complet": False})
            if corps.get("attendre", True):
                return self._repondre(200, dire(texte, True, bool(corps.get("muet"))))
            threading.Thread(target=dire, args=(texte, False, bool(corps.get("muet"))), daemon=True).start()
            return self._repondre(202, {"accepte": True})
        if self.path == "/flux":
            texte = str(corps.get("texte", "")).strip()
            if not texte or len(texte) > 4000:
                return self._repondre(400, {"erreur": "texte vide ou trop long"})
            self.send_response(200)
            self.send_header("Content-Type", "application/x-ndjson")
            self.end_headers()

            def evenement(e):
                try:
                    self.wfile.write((json.dumps(e, ensure_ascii=False) + "\n").encode()); self.wfile.flush()
                except OSError:
                    pass   # Ana ne lit plus (arrêtée) : la phrase se finit quand même, sans témoin
            sortie = corps.get("sortie")
            dire(texte, True, bool(corps.get("muet")), bool(corps.get("brut")), evenement, sortie if isinstance(sortie, int) else None)
            self.close_connection = True
            return
        if self.path == "/fabriquer":
            texte = str(corps.get("texte", "")).strip()
            if not texte or len(texte) > 4000:
                return self._repondre(400, {"erreur": "texte vide ou trop long"})
            donnees = fabriquer(texte)
            self.send_response(200)
            self.send_header("Content-Type", "application/octet-stream")
            self.send_header("X-Taux", str(modele.sample_rate))
            self.send_header("Content-Length", str(len(donnees)))
            self.end_headers()
            self.wfile.write(donnees)
            return
        if self.path == "/retenir":
            try:
                secondes = max(0.0, min(120.0, float(corps.get("secondes", 0))))
            except (TypeError, ValueError):
                return self._repondre(400, {"erreur": "secondes"})
            etat["retenue_jusqua"] = time.time() + secondes
            return self._repondre(200, {"retenue": secondes})
        if self.path == "/liberer":
            etat["retenue_jusqua"] = 0.0
            return self._repondre(200, {"retenue": 0})
        if self.path == "/arreter":
            arreter()
            return self._repondre(200, {"arretee": True})
        if self.path == "/voix":
            nom = str(corps.get("nom", ""))
            if nom not in catalogue():
                return self._repondre(400, {"erreur": "voix inconnue", "voix": catalogue()})
            arreter()
            with verrou:
                choisir_voix(nom)
            return self._repondre(200, {"actuelle": nom})
        self._repondre(404, {"erreur": "inconnu"})


def main():
    choisir_voix(VOIX_DEPART if VOIX_DEPART in catalogue() else "estelle")
    modele.generate_audio(etat["conditions"], "Bonjour.")  # première passe : le premier vrai son n'attend pas
    serveur = ThreadingHTTPServer(("127.0.0.1", 0), Porte)
    (ETAT / "etat.json").write_text(json.dumps({"port": serveur.server_address[1], "pid": os.getpid(), "voix": etat["voix"]}), encoding="utf-8")
    os.chmod(ETAT / "etat.json", 0o600)
    serveur.serve_forever()


if __name__ == "__main__":
    main()
