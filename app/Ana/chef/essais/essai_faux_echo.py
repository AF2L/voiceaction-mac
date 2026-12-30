#!/usr/bin/env python3
"""Essai du faux Echo : les trois portes du Mac, appelées exactement comme TECHO5 les appelle.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_faux_echo.py
(Lia doit être fermée : les portes démarrent leur propre écoute et leur propre cerveau.)

Copié sur le code de TECHO5 lu le 2026-11-28 (echod/internal/lib/wyoming/wyoming.go,
lib/llm/llm.go, feature/assistant/assistant.go et tools.go) :
- écoute : « transcribe » {language}, « audio-start » 16 kHz 16 bits mono, des « audio-chunk »,
  « audio-stop », puis on attend « transcript » ;
- voix : « describe » → « info » (les voix), « synthesize » {text, voice} → audio 16 bits mono ;
- cerveau : POST {base}/chat/completions, sans flux, température 0,2, clé « Bearer », la consigne
  anglaise de TECHO5 avec l'heure, et ses propres outils (ici start_timer et weather, recopiés).
Ce qui est vérifié : la phrase dite est comprise ; « combien de jours avant Noël » donne le bon
nombre, pris à notre outil ; un minuteur est renvoyé à l'Echo comme appel de SON outil (c'est elle
qui le lance) ; l'envoi d'un message est refusé ; sans la clé, la porte du cerveau refuse ; la réponse
dite par la porte de la voix se réentend.
"""
import datetime
import json
import socket
import subprocess
import sys
import time
import urllib.error
import urllib.request
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

ECOUTE = ("127.0.0.1", 10300)
VOIX = ("127.0.0.1", 10200)
CERVEAU = "http://127.0.0.1:8193/v1"
CLE = Path.home() / ".config" / "echo-vocal" / "cle-porte-cerveau"

OUTILS_ECHO = [  # recopiés de TECHO5 (tools.go, 2026-11-28)
    {"type": "function", "function": {"name": "start_timer", "description": "Start a countdown timer on this device.",
     "parameters": {"type": "object", "properties": {
         "seconds": {"type": "number", "description": "How long, in seconds."},
         "label": {"type": "string", "description": "What it is for, like pasta; empty if not said."}},
         "required": ["seconds"]}}},
    {"type": "function", "function": {"name": "weather", "description": "The weather where this device is, now and "
     "for the next days. Only this device's own location: for anywhere else use weather_elsewhere.",
     "parameters": {"type": "object", "properties": {}}}},
]


def consigne_echo():
    """La consigne que TECHO5 met en tête (assistant.go, instructions), raccourcie à l'essentiel."""
    now = datetime.datetime.now()
    jours = ", ".join((now + datetime.timedelta(days=i)).strftime("%A %B %-d") for i in range(1, 8))
    return (f'You are the voice assistant of "Salon", a smart clock and speaker in someone\'s home. The date and '
            f"time right now are {now.strftime('%A, %B %-d, %Y')}, {now.strftime('%-I:%M %p')}, time zone Europe/Paris: "
            f"they are correct, so use them whenever the time or the date is asked for. The coming days are {jours}: "
            "use these rather than working a date out. This device is in Lyon. Everything you write is spoken "
            "aloud, exactly as written, so write only the answer - no notes to yourself. Answer in one or two short "
            "sentences, with no lists, markdown, emoji or symbols, and write numbers the way they are said. Use the "
            "tools to do things on this device, then say briefly what you did. If you cannot do something, say so "
            "plainly rather than pretending, and never say you did something a tool did not do.")


class Wyoming:
    def __init__(self, adresse):
        self.s = socket.create_connection(adresse, timeout=60)
        self.f = self.s.makefile("rb")

    def envoyer(self, type_, data=None, charge=b""):
        corps = json.dumps(data).encode() if data is not None else b""
        entete = json.dumps({"type": type_, "data_length": len(corps), "payload_length": len(charge)}).encode()
        self.s.sendall(entete + b"\n" + corps + charge)

    def recevoir(self):
        entete = json.loads(self.f.readline())
        data = entete.get("data") or {}
        if entete.get("data_length"):
            data.update(json.loads(self.f.read(entete["data_length"])))
        charge = self.f.read(entete["payload_length"]) if entete.get("payload_length") else b""
        return entete["type"], data, charge

    def fermer(self):
        self.s.close()


def transcrire(wav):
    with wave.open(str(wav)) as w:
        assert (w.getframerate(), w.getsampwidth(), w.getnchannels()) == (16000, 2, 1)
        pcm = w.readframes(w.getnframes())
    c = Wyoming(ECOUTE)
    micro = {"rate": 16000, "width": 2, "channels": 1}
    c.envoyer("transcribe", {"language": "fr"})
    c.envoyer("audio-start", micro)
    for i in range(0, len(pcm), 2048):  # par petits morceaux, comme l'appareil
        c.envoyer("audio-chunk", micro, pcm[i:i + 2048])
    c.envoyer("audio-stop")
    while True:
        type_, data, _ = c.recevoir()
        if type_ in ("transcript", "error"):
            c.fermer()
            return data.get("text", "")


def voix_disponibles():
    c = Wyoming(VOIX)
    c.envoyer("describe")
    while True:
        type_, data, _ = c.recevoir()
        if type_ == "info":
            c.fermer()
            return [v["name"] for p in data.get("tts", []) for v in p.get("voices", [])]


def synthetiser(texte, chemin):
    c = Wyoming(VOIX)
    c.envoyer("synthesize", {"text": texte, "voice": {"name": "estelle"}})
    forme, pcm = {}, b""
    while True:
        type_, data, charge = c.recevoir()
        if type_ == "audio-start":
            forme = data
        elif type_ == "audio-chunk":
            pcm += charge
        elif type_ in ("audio-stop", "error"):
            break
    c.fermer()
    if forme.get("width") != 2 or forme.get("channels") != 1 or not forme.get("rate"):
        return forme, False
    with wave.open(str(chemin), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(int(forme["rate"]))
        w.writeframes(pcm)
    return forme, len(pcm) > forme["rate"]  # au moins une demi-seconde de son


def demander(question, cle=True):
    corps = {"messages": [{"role": "system", "content": consigne_echo()}, {"role": "user", "content": question}],
             "temperature": 0.2, "tools": OUTILS_ECHO}
    entetes = {"Content-Type": "application/json"}
    if cle:
        entetes["Authorization"] = "Bearer " + CLE.read_text().strip()
    req = urllib.request.Request(CERVEAU + "/chat/completions", data=json.dumps(corps).encode(), headers=entetes)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, json.load(r)["choices"][0]["message"]
    except urllib.error.HTTPError as e:
        return e.code, {}


def attendre_les_portes(processus, limite=180):
    fin = time.monotonic() + limite
    while time.monotonic() < fin:
        if processus.poll() is not None:
            return False
        try:
            for adresse in (ECOUTE, VOIX, ("127.0.0.1", 8193)):
                socket.create_connection(adresse, timeout=1).close()
            return True
        except OSError:
            time.sleep(1)
    return False


def chiffres_de_consigne_refuses():
    """Le 2026-11-28, « Il y a deux jours avant Noël » est passé : le 2 venait de la consigne de TECHO5."""
    from porte_cerveau import _nombres_permis  # noqa: E402
    messages = [{"role": "system", "content": "Answer in 1-2 short sentences. It is 15:23."},
                {"role": "user", "content": "Combien de jours avant Noël ?"}]
    permis = _nombres_permis(messages, [{"jours": 27, "en_lettres": "vingt-sept"}])
    heure = _nombres_permis(messages[1:], [{"heure": "quinze heures trente-cinq", "heure_en_chiffres": "15:35"}])
    return 2 not in permis and 27 in permis and 3 not in heure and {15, 35} <= heure


def main():
    portes = commun.CHEF / "portes.py"
    if not portes.exists():
        return commun.ecrire_resultat("essai_faux_echo", [("les portes existent", False)],
                                      "Le programme des portes n'existe pas encore.")
    commun.TRAVAIL.mkdir(exist_ok=True)
    noel = commun.TRAVAIL / "faux-echo-noel.wav"
    commun.fabriquer_phrase("Combien de jours avant Noël ?", noel)
    p = subprocess.Popen([str(commun.PYTHON), "-I", str(portes), "--local"], stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                         stdin=subprocess.DEVNULL, text=True)
    details = []
    try:
        if not attendre_les_portes(p):
            sortie = p.stdout.read() if p.poll() is not None else ""  # type: ignore[union-attr]
            return commun.ecrire_resultat("essai_faux_echo", [("les trois portes s'ouvrent", False)],
                                          f"Les portes ne se sont pas ouvertes.\n{sortie[-1500:]}")
        entendu = transcrire(noel)
        jours = (datetime.date(datetime.date.today().year, 12, 25) - datetime.date.today()).days
        if jours < 0:
            jours = (datetime.date(datetime.date.today().year + 1, 12, 25) - datetime.date.today()).days
        statut_noel, noel_rep = demander(entendu)
        statut_minuteur, minuteur_rep = demander("Mets un minuteur de dix minutes.")
        statut_envoi, envoi_rep = demander("Envoie un message à Grégoire pour lui dire que j'arrive.")
        statut_sans_cle, _ = demander("Bonjour.", cle=False)
        voix = voix_disponibles()
        reponse_wav = commun.TRAVAIL / "faux-echo-reponse.wav"
        forme, son_ok = synthetiser(noel_rep.get("content", "") or "", reponse_wav)
        reentendu = commun.simplifier(commun.reecouter(reponse_wav)) if son_ok else ""
        appels = [(a["function"]["name"], json.loads(a["function"]["arguments"] or "{}"))
                  for a in minuteur_rep.get("tool_calls") or []]
        from nombres import en_lettres  # noqa: E402  (le programme existe : on peut s'en servir)
        formes_noel = [commun.simplifier(en_lettres(jours)), str(jours)]
        controles = [
            ("porte de l'écoute : la phrase dite est comprise", "noël" in commun.simplifier(entendu)),
            ("porte du cerveau : « jours avant Noël » donne le bon nombre",
             statut_noel == 200 and any(f in commun.simplifier(noel_rep.get("content") or "") for f in formes_noel)),
            ("porte du cerveau : le minuteur est renvoyé à l'Echo, avec son outil start_timer et 600 secondes",
             statut_minuteur == 200 and any(n == "start_timer" and float(a.get("seconds", 0)) == 600 for n, a in appels)),
            ("porte du cerveau : l'envoi de message est refusé",
             statut_envoi == 200 and "rien envoyé" in (envoi_rep.get("content") or "")),
            ("porte du cerveau : sans la clé, elle refuse", statut_sans_cle == 401),
            ("porte de la voix : elle annonce la voix « estelle »", "estelle" in voix),
            ("porte de la voix : la réponse dite se réentend, avec le bon nombre",
             son_ok and any(f in reentendu for f in formes_noel)),
            ("règle des chiffres : ni la consigne de TECHO5 (« 1 à 2 phrases »), ni l'heure (15:35, lue « 3 h 35 ») "
             "ne rendent « deux » ou « trois jours » permis", chiffres_de_consigne_refuses()),
        ]
        details = [f"Entendu par la porte de l'écoute : {entendu}",
                   f"Réponse sur Noël : {noel_rep}", f"Réponse au minuteur : {minuteur_rep}",
                   f"Réponse à l'envoi : {envoi_rep}", f"Sans clé : statut {statut_sans_cle}",
                   f"Voix annoncées : {voix}", f"Format du son : {forme}", f"Réentendu : {reentendu}"]
        return commun.ecrire_resultat("essai_faux_echo", controles, "\n".join(details))
    finally:
        p.terminate()
        try:
            p.wait(timeout=30)
        except subprocess.TimeoutExpired:
            p.kill()


if __name__ == "__main__":
    sys.path.insert(0, str(commun.CHEF))
    sys.exit(main())
