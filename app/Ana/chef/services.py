"""Les programmes qui tournent à côté : Whisper (écoute) et llama.cpp (cerveau), sur 127.0.0.1 seulement."""
import array
import json
import re
import socket
import unicodedata
import wave
import subprocess
import sys
import time
import urllib.request
import uuid
from pathlib import Path

import reglages


def _port_libre(port):
    with socket.socket() as s:
        return s.connect_ex((reglages.HOTE, port)) != 0


def _attendre(url, processus, nom, limite=120):
    fin = time.monotonic() + limite
    while time.monotonic() < fin:
        try:
            with urllib.request.urlopen(url, timeout=2):
                return
        except Exception:
            pass
        if processus.poll() is not None:
            sys.exit(f"{nom} s'est arrêté au démarrage (voir son journal dans {reglages.DONNEES}).")
        time.sleep(0.3)
    sys.exit(f"{nom} n'a pas démarré en {limite} secondes.")


class Services:
    def __init__(self):
        self.processus = []
        reglages.DONNEES.mkdir(parents=True, exist_ok=True)

    def _lancer(self, nom, commande, port, chemin_sante):
        if not _port_libre(port):
            sys.exit(f"Le port {port} est déjà pris : l'assistant tourne peut-être déjà dans une autre fenêtre.")
        journal = open(reglages.DONNEES / f"{nom}.log", "w")
        p = subprocess.Popen(commande, stdout=journal, stderr=subprocess.STDOUT)
        self.processus.append(p)
        _attendre(f"http://{reglages.HOTE}:{port}{chemin_sante}", p, nom)

    def demarrer(self):
        self._lancer("whisper", ["whisper-server", "-m", str(reglages.WHISPER_MODELE), "-l", "fr", "-nt",
                                 "--prompt", reglages.VOCABULAIRE, "--host", reglages.HOTE,
                                 "--port", str(reglages.PORT_WHISPER)], reglages.PORT_WHISPER, "/")
        self._lancer("cerveau", ["llama-server", "-m", str(reglages.CERVEAU_MODELE), "--host", reglages.HOTE,
                                 "--port", str(reglages.PORT_CERVEAU), "--jinja", "--reasoning", "off",
                                 "-c", "8192", "--parallel", "1", "-ngl", "99", "--no-mmproj"],
                     reglages.PORT_CERVEAU, "/health")

    def arreter(self):
        for p in self.processus:
            p.terminate()
        for p in self.processus:
            try:
                p.wait(timeout=20)
            except subprocess.TimeoutExpired:
                p.kill()
        self.processus = []


SEUIL_SILENCE = 0.02  # crête sous environ -34 dB : rien de dit (Whisper « entend » des mots dans un silence)
# Phrases que Whisper invente sur un silence ou un bruit : « Sous-titrage Société Radio-Canada » a lancé un travail
# de Claude le 2026-11-29 à 16:36, sur le Mac, où rien ne filtrait le silence.
# Motifs, pas phrases exactes : la même invention revient déformée (« Sous-titrage au Cité Radio-Canada »).
HALLUCINATIONS = (r"sous[- ]?titr\w*[^.!?]*radio[- ]?canada", r"[^.!?]*amara\.?\s?org", r"sous[- ]?titrage st'? ?501",
                  r"merci d'avoir regarde (cette|la) video", r"abonnez[- ]vous")


VERROUILLE = ("Le Mac est verrouillé : je ne peux pas piloter ses apps tant qu'il l'est. Déverrouille-le, puis "
              "redemande-moi.")


def ecran_verrouille() -> bool:
    """L'écran du Mac est-il verrouillé ? Alors macOS ne montre aucune fenêtre aux programmes : Lia ne peut ni écrire
    à Yukkai ni passer par VoiceAction (vu le 2026-11-29 à 18:26 : « Je n'ai pas réussi à ouvrir Yukkai »)."""
    r = subprocess.run(["ioreg", "-n", "Root", "-d1"], capture_output=True, text=True)
    return '"CGSSessionScreenIsLocked"=Yes' in r.stdout


def assez_fort(fichier: Path) -> bool:
    """Le son a-t-il une crête au-dessus du seuil ? Sinon, ce n'est que du silence : ne pas l'envoyer à Whisper."""
    try:
        with wave.open(str(fichier), "rb") as w:
            if w.getsampwidth() != 2 or w.getnframes() == 0:
                return w.getnframes() > 0
            echantillons = array.array("h", w.readframes(w.getnframes()))
    except (wave.Error, EOFError, OSError):
        return True  # illisible ici : on laisse Whisper juger
    return bool(echantillons) and max(abs(min(echantillons)), abs(max(echantillons))) / 32768 >= SEUIL_SILENCE


def hallucination(entendu: str) -> bool:
    """La transcription n'est-elle faite que de phrases que Whisper invente sur du silence ?"""
    t = unicodedata.normalize("NFD", entendu.lower()).replace("’", "'")
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    for motif in HALLUCINATIONS:
        t = re.sub(motif, " ", t)
    return t.strip() != entendu.strip().lower() and not re.search(r"[a-z]{2,}", t)


def transcrire(fichier: Path) -> str:
    borne = uuid.uuid4().hex
    corps = b"".join([
        f"--{borne}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\n"
        "Content-Type: audio/wav\r\n\r\n".encode(), fichier.read_bytes(), b"\r\n",
        f"--{borne}\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n".encode(),
        f"--{borne}\r\nContent-Disposition: form-data; name=\"temperature\"\r\n\r\n0.0\r\n".encode(),
        f"--{borne}--\r\n".encode()])
    req = urllib.request.Request(f"http://{reglages.HOTE}:{reglages.PORT_WHISPER}/inference", data=corps,
                                 headers={"Content-Type": f"multipart/form-data; boundary={borne}"})
    with urllib.request.urlopen(req, timeout=60) as r:
        return " ".join(json.load(r)["text"].split())


def index_micro():
    sortie = subprocess.run(["ffmpeg", "-hide_banner", "-f", "avfoundation", "-list_devices", "true", "-i", ""],
                            capture_output=True, text=True).stderr
    audio = False
    for ligne in sortie.splitlines():
        if "audio devices" in ligne:
            audio = True
        if audio and reglages.MICRO in ligne:
            return ligne.split("[")[2].split("]")[0]
    sys.exit(f"Micro « {reglages.MICRO} » introuvable.")


def enregistrer(fichier: Path, micro: str):
    """Écoute jusqu'à ce qu'Alex appuie sur Entrée. Rend l'instant où il a fini de parler."""
    p = subprocess.Popen(["ffmpeg", "-loglevel", "error", "-y", "-f", "avfoundation", "-i", f":{micro}",
                          "-ac", "1", "-ar", "16000", str(fichier)], stdin=subprocess.PIPE)
    try:
        input()
        fin = time.perf_counter()
        p.communicate(b"q", timeout=10)  # « q » arrête ffmpeg proprement, le fichier reste lisible
    except BaseException:
        # Ana est arrêtée pendant l'écoute (icône, bouton, fenêtre fermée) : le micro ne doit JAMAIS rester
        # enregistré. Le 2026-12-01, un ffmpeg est resté 19 minutes à enregistrer la pièce après un arrêt.
        p.kill()
        raise
    return fin, time.perf_counter() - fin  # instant de la fin de parole, temps pour clore le fichier


def chauffer_whisper():
    """Une transcription à vide au démarrage, pour que la première vraie phrase ne soit pas lente."""
    import wave
    silence = reglages.DONNEES / "silence.wav"
    with wave.open(str(silence), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(b"\x00\x00" * 16000)
    transcrire(silence)
