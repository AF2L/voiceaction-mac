"""Les deux portes de la voix pour l'Echo, au protocole Wyoming (celui de Home Assistant et de TECHO5).

Un événement : une ligne JSON (son type, la longueur de ses données et de sa charge), puis les données
(du JSON), puis la charge (du son brut). Écrit d'après le client de TECHO5 lu le 2026-11-28
(echod/internal/lib/wyoming/wyoming.go) et la description du protocole (github.com/OHF-Voice/wyoming).

- Porte de l'écoute : « transcribe », « audio-start », des « audio-chunk », « audio-stop »
  → « transcript » {text}. Le son est transcrit par notre Whisper.
- Porte de la voix : « synthesize » {text, voice} → « audio-start », « audio-chunk », « audio-stop »,
  en 16 bits mono, avec notre voix « estelle » (Pocket TTS).
- « describe » → « info » sur les deux portes.
Wyoming n'a ni clé ni chiffrement : ces portes n'écoutent que sur une adresse choisie (pour
l'instant 127.0.0.1 ; plus tard le réseau privé seulement, garde-fou partie 5).
"""
import json
import socketserver
import tempfile
import threading
import wave
from pathlib import Path

import numpy as np

import nombres
import reglages
import services

CHARGE_MAX = 8 << 20  # un événement plus gros n'est pas un vrai client : on coupe


def recevoir(fichier):
    ligne = fichier.readline(CHARGE_MAX)
    if not ligne:
        return None
    entete = json.loads(ligne)
    data = entete.get("data") or {}
    longueur, charge_longueur = int(entete.get("data_length") or 0), int(entete.get("payload_length") or 0)
    if not (0 <= longueur <= CHARGE_MAX and 0 <= charge_longueur <= CHARGE_MAX):
        raise ValueError("événement trop gros")
    if longueur:
        data.update(json.loads(fichier.read(longueur)))
    charge = fichier.read(charge_longueur) if charge_longueur else b""
    return entete["type"], data, charge


def envoyer(sortie, type_, data=None, charge=b""):
    corps = json.dumps(data, ensure_ascii=False).encode() if data is not None else b""
    entete = {"type": type_, "data_length": len(corps), "payload_length": len(charge), "version": "1.5.0"}
    sortie.write(json.dumps(entete).encode() + b"\n" + corps + charge)
    sortie.flush()


ATTRIBUTION = {"name": "echo vocal", "url": ""}


def info(journal):
    return {
        "asr": [{"name": "whisper", "attribution": ATTRIBUTION, "installed": True, "version": "1",
                 "description": "Whisper large-v3-turbo, sur le Mac d'Alex",
                 "models": [{"name": "large-v3-turbo", "attribution": ATTRIBUTION, "installed": True,
                             "languages": ["fr"], "version": "1", "description": "Whisper large-v3-turbo"}]}],
        "tts": [{"name": "pocket-tts", "attribution": ATTRIBUTION, "installed": True, "version": "1",
                 "description": "Pocket TTS (Kyutai), sur le Mac d'Alex",
                 "voices": [{"name": reglages.NOM_VOIX_WYOMING, "attribution": ATTRIBUTION, "installed": True,
                             "languages": ["fr_FR"], "version": "1", "description": "voix estelle"}]}],
    }


def _serveur(gestion, port):
    class Serveur(socketserver.ThreadingTCPServer):
        allow_reuse_address = True
        daemon_threads = True

    return Serveur((reglages.HOTE_PORTES, port), gestion)


def porte_ecoute(journal):
    """La porte de l'écoute : le son de l'Echo entre, le texte de Whisper sort."""

    class Ecoute(socketserver.StreamRequestHandler):
        def handle(self):
            son = bytearray()
            forme = {"rate": 16000, "width": 2, "channels": 1}
            while (evenement := recevoir(self.rfile)) is not None:
                type_, data, charge = evenement
                if type_ == "describe":
                    envoyer(self.wfile, "info", info(journal))
                elif type_ == "audio-start":
                    forme.update({k: data[k] for k in ("rate", "width", "channels") if k in data})
                    son.clear()
                elif type_ == "audio-chunk":
                    son += charge
                    if len(son) > CHARGE_MAX:
                        envoyer(self.wfile, "error", {"text": "son trop long"})
                        return
                elif type_ == "audio-stop":
                    with tempfile.TemporaryDirectory() as dossier:
                        wav = Path(dossier) / "echo.wav"
                        with wave.open(str(wav), "wb") as w:
                            w.setnchannels(int(forme["channels"]))
                            w.setsampwidth(int(forme["width"]))
                            w.setframerate(int(forme["rate"]))
                            w.writeframes(bytes(son))
                        texte = services.transcrire(wav)
                    journal.ecrire("echo_entendu", texte=texte)
                    envoyer(self.wfile, "transcript", {"text": texte})
                    return

    return _serveur(Ecoute, reglages.PORT_PORTE_ECOUTE)


def porte_voix(journal, modele, etat):
    """La porte de la voix : le texte de l'Echo entre, la voix « estelle » sort, en 16 bits mono."""
    verrou = threading.Lock()  # une seule fabrication de voix à la fois
    taux = modele.sample_rate

    class Voix(socketserver.StreamRequestHandler):
        def handle(self):
            while (evenement := recevoir(self.rfile)) is not None:
                type_, data, _ = evenement
                if type_ == "describe":
                    envoyer(self.wfile, "info", info(journal))
                elif type_ == "synthesize":
                    texte = nombres.pour_l_oreille(str(data.get("text", "")))
                    forme = {"rate": taux, "width": 2, "channels": 1}
                    envoyer(self.wfile, "audio-start", forme)
                    if texte:
                        with verrou:
                            for morceau in modele.generate_audio_stream(etat, nombres.prononcer(texte)):
                                son = np.clip(morceau.numpy(), -1.0, 1.0)
                                envoyer(self.wfile, "audio-chunk", forme, (son * 32767).astype("<i2").tobytes())
                    envoyer(self.wfile, "audio-stop")
                    journal.ecrire("echo_dit", texte=texte)
                    return

    return _serveur(Voix, reglages.PORT_PORTE_VOIX)
