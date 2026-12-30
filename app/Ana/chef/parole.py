"""Parler à Lia depuis le téléphone (étape 8.5), même loin de la maison.

L'app envoie la phrase enregistrée (son AAC dans un .m4a) par la porte des validations : POST /parler, signé
avec la clé de lecture, donc seulement par le réseau privé et le téléphone d'Alex. Le Mac l'écoute avec
Whisper, le cerveau répond avec les mêmes outils et le même garde-fou qu'à la maison (la voix n'est pas une
clé : ce qui engage demande toujours l'empreinte dans l'app), et la voix « estelle » fabrique la réponse dans
un fichier. Rien ne sort du haut-parleur du Mac. Le son de la réponse est gardé cinq minutes sous un nom tiré
au hasard, que l'app lit ensuite (GET /parler/<nom>.wav).
"""
import io
import re
import secrets
import subprocess
import tempfile
import threading
import time
from pathlib import Path

import numpy as np
import scipy.io.wavfile as wavfile

import nombres
import services

GARDE = 300  # secondes pendant lesquelles le son d'une réponse reste à prendre
SEUIL_SILENCE = services.SEUIL_SILENCE  # le même seuil que sur le Mac
NOM = re.compile(r"[0-9a-f]{32}")


class Parole:
    def __init__(self, cerveau, voix, journal, verrou, ecran=None):
        """verrou : le même que pour les demandes faites au micro du Mac, une demande à la fois.
        ecran : l'écran de Lia (ecran.py), qui montre qu'elle réfléchit puis qu'elle parle."""
        self.cerveau, self.voix, self.journal, self.verrou, self.ecran = cerveau, voix, journal, verrou, ecran
        self._sons: dict[str, tuple[bytes, float]] = {}
        self._garde = threading.Lock()

    def repondre(self, audio: bytes) -> dict:
        debut = time.perf_counter()
        with tempfile.TemporaryDirectory(prefix="lia-telephone-") as d:
            brut, wav = Path(d) / "phrase", Path(d) / "phrase.wav"
            brut.write_bytes(audio)
            lu = subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(brut), "-ac", "1", "-ar", "16000",
                                 str(wav)], capture_output=True)
            if lu.returncode != 0:
                self.journal.ecrire("parole_telephone_illisible")
                return {"erreur": "son illisible"}
            _, echantillons = wavfile.read(wav)
            crete = float(np.abs(echantillons.astype(np.float32)).max()) / 32768 if echantillons.size else 0.0
            entendu = services.transcrire(wav) if crete >= SEUIL_SILENCE else ""
        if (not re.search(r"[^\W\d_]", entendu) or entendu in ("[BLANK_AUDIO]", "(silence)")
                or services.hallucination(entendu)):
            self.journal.ecrire("parole_telephone", rien=True, hallucination=entendu or None)
            return {"rien": True, "entendu": "", "reponse": ""}
        phrases: list[str] = []
        with self.verrou:
            compte = self.cerveau.tour(entendu, phrases.append)
            son = self._fabriquer(phrases)
        reponse = compte.get("reponse") or " ".join(phrases)
        if self.ecran:  # le téléphone la dit dans un instant (le temps de prendre le son) : l'écran la montre parler
            self.ecran.parle(reponse, secondes=self._duree(son), debut=time.time() + 1.0)
            self.ecran.fin_tour()
        nom = secrets.token_hex(16)
        with self._garde:
            self._ranger()
            self._sons[nom] = (son, time.monotonic())
        self.journal.ecrire("parole_telephone", entendu=entendu, reponse=reponse,
                            secondes=round(time.perf_counter() - debut, 2))
        print(f"\n  Depuis ton téléphone : {entendu}\n  Ana : {reponse}", flush=True)
        return {"entendu": entendu, "reponse": reponse, "audio": f"/parler/{nom}.wav"}

    def _duree(self, son: bytes) -> float:
        """La durée du son fabriqué (wav 16 bits mono), en secondes."""
        return max(0.0, (len(son) - 44) / 2 / self.voix.taux)

    def son(self, nom: str) -> bytes | None:
        if not NOM.fullmatch(nom):
            return None
        with self._garde:
            self._ranger()
            garde = self._sons.get(nom)
        return garde[0] if garde else None

    def _ranger(self):
        maintenant = time.monotonic()
        self._sons = {n: v for n, v in self._sons.items() if maintenant - v[1] < GARDE}

    def _fabriquer(self, phrases) -> bytes:
        """Les phrases de la réponse, dites par la voix « estelle », dans un fichier wav (16 bits, mono)."""
        taux = self.voix.taux
        morceaux = []
        for phrase in phrases:
            phrase = nombres.pour_l_oreille(phrase)
            if phrase:
                morceaux.append(self.voix.modele.generate_audio(self.voix.etat, nombres.prononcer(phrase)).numpy().astype(np.float32))
                morceaux.append(np.zeros(int(0.25 * taux), dtype=np.float32))
        son = np.concatenate(morceaux) if morceaux else np.zeros(int(0.1 * taux), dtype=np.float32)
        tampon = io.BytesIO()
        wavfile.write(tampon, taux, (np.clip(son, -1.0, 1.0) * 32767).astype(np.int16))
        return tampon.getvalue()
