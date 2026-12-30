#!/usr/bin/env python3
"""L'oreille d'Ana avec Cohere Transcribe 2.0 (12/12/2026, Alex : « oui lance le chantier Cohere »).

Parle exactement comme whisper-server, pour que rien d'autre ne change dans Ana (`chef/services.py`) :
- GET /            → 200 quand le modèle est chargé (le serveur n'écoute qu'après le chargement) ;
- POST /inference  → formulaire multipart avec « file » (wav), rend {"text": "..."}.
Une seule écoute à la fois ; n'écoute que sur l'adresse donnée (127.0.0.1 par Ana) ; n'écrit jamais ce qui est entendu
dans un journal. Lancé avec son propre Python (mlx-audio), par le raccord `oreille_cohere` (raccords.py).

Mesuré sur la vraie voix d'Alex (docs/essais-oreilles-voix.md) : 15,8 % de mots faux contre 22,3 % pour Whisper,
35 noms sur 36 contre 31 ; le mot « Ana » gardé 29 fois sur 30, comme Whisper.

Usage : <python mlx-audio> -I -B oreille_cohere.py --modele <dossier> --host 127.0.0.1 --port 8192 [--langue fr]
"""
import argparse
import email.parser
import email.policy
import json
import os
import sys
import tempfile
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TAILLE_MAX = 50 * 1024 * 1024   # un enregistrement de phrase pèse quelques centaines de ko


def lire_fichier(entete_type, corps):
    """Le contenu du champ « file » d'un formulaire multipart, ou None."""
    message = email.parser.BytesParser(policy=email.policy.HTTP).parsebytes(
        b"Content-Type: " + entete_type.encode("latin-1") + b"\r\n\r\n" + corps)
    if not message.is_multipart():
        return None
    for partie in message.iter_parts():
        if partie.get_param("name", header="content-disposition") == "file":
            return partie.get_payload(decode=True)
    return None


class Oreille:
    def __init__(self, modele, langue="fr"):
        from mlx_audio.stt.utils import load_model   # ici : les essais sans mlx-audio n'en ont pas besoin
        self.modele, self.langue, self.verrou = load_model(modele), langue, threading.Lock()

    def entendre(self, wav_octets):
        with self.verrou, tempfile.TemporaryDirectory(prefix="oreille-") as dossier:
            chemin = os.path.join(dossier, "a.wav")
            with open(chemin, "wb") as f:
                f.write(wav_octets)
            sortie = self.modele.generate(chemin, language=self.langue)
            return " ".join(str(getattr(sortie, "text", "") or "").split())


def porte(oreille):
    class Porte(BaseHTTPRequestHandler):
        def log_message(self, format, *args):  # noqa: A002 - rien de ce qui est entendu n'est écrit
            pass

        def _repondre(self, code, donnees):
            corps = json.dumps(donnees, ensure_ascii=False).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(corps)))
            self.end_headers()
            self.wfile.write(corps)

        def do_GET(self):
            if self.path.split("?")[0] == "/":
                self._repondre(200, {"status": "ok", "oreille": "cohere-transcribe-2.0"})
            else:
                self._repondre(404, {"error": "chemin inconnu"})

        def do_POST(self):
            if self.path.split("?")[0] != "/inference" or self.headers.get("Origin"):
                self._repondre(404, {"error": "chemin inconnu"})
                return
            taille = int(self.headers.get("Content-Length") or 0)
            if taille <= 0 or taille > TAILLE_MAX:
                self._repondre(413, {"error": "taille refusée"})
                return
            fichier = lire_fichier(self.headers.get("Content-Type", ""), self.rfile.read(taille))
            if not fichier:
                self._repondre(400, {"error": "pas de fichier « file »"})
                return
            try:
                self._repondre(200, {"text": oreille.entendre(fichier)})
            except Exception as e:  # noqa: BLE001 - Ana voit une panne, l'oreille reste debout
                self._repondre(500, {"error": str(e)[:200]})
    return Porte


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--modele", required=True)
    p.add_argument("--host", default="127.0.0.1")
    p.add_argument("--port", type=int, required=True)
    p.add_argument("--langue", default="fr")
    a = p.parse_args()
    oreille = Oreille(a.modele, a.langue)
    oreille.entendre(silence())     # première passe : la première vraie phrase n'attend pas
    ThreadingHTTPServer((a.host, a.port), porte(oreille)).serve_forever()


def silence(secondes=1, taux=16000):
    import io
    import wave
    tampon = io.BytesIO()
    with wave.open(tampon, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(taux)
        w.writeframes(b"\x00\x00" * taux * secondes)
    return tampon.getvalue()


if __name__ == "__main__":
    sys.exit(main())
