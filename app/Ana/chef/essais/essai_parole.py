#!/usr/bin/env python3
"""Essai : parler à Lia depuis le téléphone (étape 8.5), côté Mac, par le vrai chemin.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_parole.py

Un faux téléphone se relie avec le code, puis envoie « Lia, il est quelle heure ? » enregistré comme le fait
l'app (son AAC dans un fichier .m4a), signé avec sa clé de lecture. Ce qui doit passer : Lia comprend, prend
l'heure à son outil, et renvoie sa réponse en son, réentendue avec la bonne heure ; rien n'est joué sur le
haut-parleur du Mac. Ce qui doit être refusé : une demande sans signature, un son trop gros, un son inconnu.
Un silence ne dérange pas le cerveau.
"""
import base64
import hashlib
import hmac
import json
import os
import subprocess
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402
from essai_voix_a_voix import heures_possibles  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT = 8297
BASE = f"http://127.0.0.1:{PORT}"


def appeler(methode, chemin, corps=None, cle=None, telephone=""):
    donnees = json.dumps(corps).encode() if corps is not None else b""
    entetes = {"Content-Type": "application/json"}
    if cle:
        heure, unique = str(int(time.time())), os.urandom(16).hex()
        message = f"{methode}\n{chemin}\n{heure}\n{unique}\n{hashlib.sha256(donnees).hexdigest()}".encode()
        entetes |= {"X-Lia-Telephone": telephone, "X-Lia-Heure": heure, "X-Lia-Unique": unique,
                    "X-Lia-Signature": hmac.new(cle, message, hashlib.sha256).hexdigest()}
    req = urllib.request.Request(BASE + chemin, data=donnees if methode == "POST" else None, headers=entetes,
                                 method=methode)
    try:
        with urllib.request.urlopen(req, timeout=120) as r:
            return r.status, r.read(), r.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        return e.code, e.read(), ""
    except (urllib.error.URLError, ConnectionError):  # la porte a coupé (son trop gros) : un refus
        return 413, b"", ""


def en_m4a(source, cible):
    """Comme l'app : AAC dans un .m4a, 44,1 kHz mono."""
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", *source, "-ac", "1", "-ar", "44100", "-c:a", "aac",
                    "-b:a", "96k", str(cible)], check=True)


def main():
    try:
        import reglages
        import services
        from cerveau import Cerveau, chauffer
        from journal import Journal
        from outils import Boite, Minuteurs
        from parole import Parole
        from porte_validations import ouvrir_portes_validations
        from telephones import Telephones
        from voix import Voix
    except ImportError as e:
        return commun.ecrire_resultat("essai_parole", [("parler à Lia depuis le téléphone existe", False)],
                                      f"Pas encore écrit : {e}")
    dossier = Path(tempfile.mkdtemp(prefix="essai-parole-"))
    reglages.passer_en_essai()
    reglages.JOURNAL = dossier / "journal"
    reglages.TELEPHONES = dossier / "telephones.json"
    reglages.PORT_PORTE_VALIDATIONS = PORT
    question_wav, question, silence = dossier / "question.wav", dossier / "question.m4a", dossier / "silence.m4a"
    commun.fabriquer_phrase("Ana, il est quelle heure ?", question_wav)
    en_m4a(["-i", str(question_wav)], question)
    en_m4a(["-f", "lavfi", "-t", "1.5", "-i", "anullsrc=r=44100:cl=mono"], silence)

    serveurs, portes, c, details = services.Services(), [], [], []
    try:
        serveurs.demarrer()
        journal = Journal()
        voix_maison = Voix(vers_fichier=True)  # la voix du salon : elle ne doit rien dire pour le téléphone
        boite = Boite(journal, Minuteurs(journal, voix_maison.dire))
        cerveau = Cerveau(boite, journal)
        services.chauffer_whisper()
        chauffer(boite)
        parole = Parole(cerveau, voix_maison, journal, threading.Lock())
        telephones = Telephones(journal)
        portes = ouvrir_portes_validations(boite.validations, telephones, journal, lambda: None, parole=parole)
        statut, brut, _ = appeler("POST", "/appairer", {"code": telephones.nouveau_code(), "nom": "essai"})
        fiche = json.loads(brut)
        numero, cle = fiche["telephone"], bytes.fromhex(fiche["cle_lecture"])

        corps = {"audio": base64.b64encode(question.read_bytes()).decode(), "format": "m4a"}
        c.append(("sans signature, Lia refuse d'écouter", appeler("POST", "/parler", corps)[0] == 401))
        avant = len(journal.evenements)
        debut = time.monotonic()
        statut, brut, _ = appeler("POST", "/parler", corps, cle, numero)
        duree = time.monotonic() - debut
        reponse = json.loads(brut) if statut == 200 else {}
        details.append(f"Réponse ({duree:.1f} s) : {reponse.get('entendu')!r} → {reponse.get('reponse')!r}")
        c.append(("signée, la question est comprise", statut == 200 and "heure" in reponse.get("entendu", "").lower()))
        executes = [e["nom"] for e in journal.evenements[avant:] if e["type"] == "outil_execute"]
        c.append(("l'heure vient de l'outil du programme (date_et_heure)", "date_et_heure" in executes))

        lien = reponse.get("audio", "")
        statut_son, son, type_son = appeler("GET", lien) if lien.startswith("/parler/") else (0, b"", "")
        entendu = ""
        if statut_son == 200:
            wav = dossier / "reponse.wav"
            wav.write_bytes(son)
            entendu = commun.simplifier(commun.reecouter(wav))
        details.append(f"Réponse réentendue : {entendu!r}")
        c.append(("la réponse revient en son (wav), et se réentend avec la bonne heure",
                  statut_son == 200 and "audio/wav" in type_son and any(f in entendu for f in heures_possibles())))
        c.append(("rien n'a été dit par la voix du salon (haut-parleur du Mac)", voix_maison.dit == []))

        corps_silence = {"audio": base64.b64encode(silence.read_bytes()).decode(), "format": "m4a"}
        avant = len(journal.evenements)
        statut, brut, _ = appeler("POST", "/parler", corps_silence, cle, numero)
        rien = json.loads(brut) if statut == 200 else {}
        c.append(("un silence est ignoré : rien entendu, le cerveau n'est pas dérangé",
                  statut == 200 and rien.get("rien") is True
                  and not any(e["type"] == "demande" for e in journal.evenements[avant:])))

        gros = {"audio": base64.b64encode(os.urandom(5 * 1024 * 1024)).decode(), "format": "m4a"}
        c.append(("un son trop gros est refusé", appeler("POST", "/parler", gros, cle, numero)[0] in (400, 413)))
        c.append(("un son inconnu n'est pas servi", appeler("GET", "/parler/" + "0" * 32 + ".wav")[0] == 404))
    except Exception as e:  # noqa: BLE001 — l'essai dit ce qui a cassé au lieu de s'arrêter
        c.append((f"l'essai s'est déroulé sans erreur ({type(e).__name__}: {e})", False))
    finally:
        for p in portes:
            p.shutdown()
            p.server_close()
        serveurs.arreter()
    return commun.ecrire_resultat("essai_parole", c, "\n".join(details) + f"\nDossier de l'essai : {dossier}")


if __name__ == "__main__":
    sys.exit(main())
