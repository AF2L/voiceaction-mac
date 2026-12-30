"""La Boîte de Lia : ce que Claude envoie à Alex (textes, captures, pages HTML, audios, fichiers).

Chaque envoi est rangé dans reglages.BOITE (un dossier par envoi, avec sa fiche), que le Finder montre, et
servi au téléphone d'Alex par la porte des validations, sous un nom tiré au hasard (le navigateur du téléphone
peut ainsi ouvrir une page HTML ou une image sans signature). Seul le réseau privé y mène, et la règle
Tailscale n'y laisse entrer que le téléphone d'Alex.
Garde-fou : un fichier n'est accepté que s'il vient du dossier du travail de Claude ou du dossier temporaire
(jamais une clé, un réglage ou un dossier personnel), et pas au-delà de 50 Mo.
"""
import json
import mimetypes
import re
import secrets
import shutil
import tempfile
import threading
import time
from pathlib import Path

import reglages

TAILLE_MAX = 50 * 1024 * 1024
GARDES = 50  # envois joints à /validations (l'app 1.2.0 et d'avant) ; l'app 1.3.0 lit tout par /boite
SORTES = {"image": {".png", ".jpg", ".jpeg", ".gif", ".webp", ".heic"}, "audio": {".mp3", ".m4a", ".wav", ".aac", ".ogg"},
          "video": {".mp4", ".mov", ".m4v", ".webm", ".3gp", ".mkv"},
          "page": {".html", ".htm"}, "texte": {".txt", ".md", ".csv", ".json", ".log"}, "pdf": {".pdf"}}
# Types que mimetypes ne connaît pas, ou mal, pour le lecteur du téléphone (2026-12-03).
TYPES = {".md": "text/plain", ".log": "text/plain", ".csv": "text/plain", ".json": "text/plain", ".m4a": "audio/mp4",
         ".mkv": "video/x-matroska"}
JETON = re.compile(r"[0-9a-f]{32}")


def sorte_de(nom):
    ext = Path(nom).suffix.lower()
    return next((s for s, exts in SORTES.items() if ext in exts), "fichier")


class BoiteAuxLettres:
    def __init__(self, journal):
        self.journal = journal
        self.dossier = Path(reglages.BOITE)
        self._verrou = threading.Lock()

    def deposer(self, titre, texte="", chemin="", dossiers_permis=(), travail="", projet=""):
        """Range un envoi ; rend sa fiche, ou {"erreur": …}."""
        titre = str(titre or "").strip()[:200] or "Sans titre"
        texte = str(texte or "")[:20000]
        source = None
        if chemin:
            source = Path(chemin).expanduser().resolve()
            permis = [Path(d).resolve() for d in (*dossiers_permis, tempfile.gettempdir(), "/private/tmp")]
            if not any(source == p or p in source.parents for p in permis):
                self.journal.ecrire("boite_refus", titre=titre, chemin=str(source), raison="hors des dossiers permis")
                return {"erreur": "ce fichier n'est pas dans le dossier du travail : il n'est pas envoyé"}
            if not source.is_file():
                return {"erreur": "fichier introuvable"}
            if source.stat().st_size > TAILLE_MAX:
                return {"erreur": "fichier trop gros (50 Mo au plus)"}
        if not source and not texte:
            return {"erreur": "rien à envoyer : ni texte ni fichier"}
        jeton = secrets.token_hex(16)
        ici = self.dossier / f"{time.strftime('%Y-%m-%d %H%M%S')} {jeton[:6]}"
        ici.mkdir(parents=True, exist_ok=True)
        fiche = {"jeton": jeton, "titre": titre, "texte": texte, "depuis": time.time(), "travail": travail,
                 "projet": projet, "nom": "", "sorte": "texte", "taille": 0}
        if source:
            nom = re.sub(r"[^\w.\- ]", "_", source.name)[:120] or "fichier"
            shutil.copy2(source, ici / nom)
            fiche |= {"nom": nom, "sorte": sorte_de(nom), "taille": (ici / nom).stat().st_size}
        (ici / "fiche.json").write_text(json.dumps(fiche, ensure_ascii=False, indent=1), encoding="utf-8")
        self.journal.ecrire("boite_envoi", titre=titre, sorte=fiche["sorte"], nom=fiche["nom"], travail=travail)
        return {"envoye": titre, "sorte": fiche["sorte"]}

    def _fiches(self):
        if not self.dossier.exists():
            return []
        fiches = []
        for f in self.dossier.glob("*/fiche.json"):
            try:
                fiche = json.loads(f.read_text(encoding="utf-8"))
                fiche["_dossier"] = f.parent
                fiches.append(fiche)
            except (OSError, json.JSONDecodeError):
                continue
        return sorted(fiches, key=lambda x: x.get("depuis", 0), reverse=True)

    def _vue(self, f, maintenant):
        return {"jeton": f["jeton"], "titre": f["titre"], "texte": f.get("texte", ""),
                "sorte": sorte_de(f["nom"]) if f.get("nom") else f.get("sorte", "texte"),
                "nom": f.get("nom", ""), "taille": f.get("taille", 0), "projet": f.get("projet", ""),
                "depuis": int(maintenant - f.get("depuis", 0)), "date": int(f.get("depuis", 0)),
                "lien": f"/boite/{f['jeton']}/{f['nom']}" if f.get("nom") else ""}

    def liste(self):
        """Les 50 derniers envois, du plus récent au plus ancien (joints à /validations, pour l'app 1.2.0 et d'avant)."""
        with self._verrou:
            maintenant = time.time()
            return [self._vue(f, maintenant) for f in self._fiches()[:GARDES]]

    def tout(self):
        """Tout l'historique, du plus récent au plus ancien (GET /boite, app 1.3.0) : pour retrouver un envoi d'il y a
        deux semaines (demande d'Alex, 2026-12-03). « date » est l'heure de l'envoi, en secondes Unix."""
        with self._verrou:
            maintenant = time.time()
            return [self._vue(f, maintenant) for f in self._fiches()]

    def fichier(self, jeton, nom):
        """Le fichier d'un envoi (chemin, type), ou None : seulement par son jeton et son nom exacts."""
        if not JETON.fullmatch(jeton or ""):
            return None
        with self._verrou:
            for f in self._fiches():
                if f["jeton"] == jeton and f.get("nom") and f["nom"] == nom:
                    chemin = f["_dossier"] / f["nom"]
                    if chemin.is_file():
                        ext = Path(f["nom"]).suffix.lower()
                        return chemin, TYPES.get(ext) or mimetypes.guess_type(f["nom"])[0] or "application/octet-stream"
        return None
