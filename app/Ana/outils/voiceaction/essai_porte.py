#!/usr/bin/env python3
"""Essai : le programme de Lia parle à VoiceAction par sa porte, sans rien toucher dans les apps.

Usage : python3 -I outils/voiceaction/essai_porte.py   (VoiceAction doit être ouvert)
Contrôles :
1. avec une fausse porte, l'essai voit bien que VoiceAction ne répond pas (il sait échouer) ;
2. avec la vraie porte : les outils attendus existent (état, consigne, écoute des demandes) ;
3. VoiceAction répond « prêt » et accepte les six apps demandées par Alex.
Résultat écrit dans essais-voiceaction/essai-porte.txt. Code 0 seulement si tout passe.
"""
import sys
import tempfile
import time
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE = ICI.parents[1]
sys.path.insert(0, str(ICI))
from porte_voiceaction import APPS_VOULUES, ErreurPorte, PorteVoiceAction  # noqa: E402

controles = []


def noter(texte, ok):
    controles.append((texte, bool(ok)))


# 1. Fausse porte : on doit voir que personne ne répond.
with tempfile.TemporaryDirectory() as d:
    fausse = PorteVoiceAction(prise=Path(d) / "absente.sock")
    try:
        fausse.etat()
        noter("une fausse porte est vue comme fermée", False)
    except ErreurPorte:
        noter("une fausse porte est vue comme fermée", True)
    finally:
        fausse.fermer()

# 2 et 3. Vraie porte.
details = ""
porte = PorteVoiceAction()
try:
    debut = time.perf_counter()
    noms = porte.outils()
    noter("les outils état, consigne et écoute existent",
          {"voiceaction_status", "voiceaction_instruct", "voiceaction_next_request"} <= set(noms))
    etat = porte.etat()
    duree = time.perf_counter() - debut
    noter("VoiceAction répond prêt", etat.get("enabled") and etat.get("can_start"))
    acceptees = {a["id"].lower() for a in etat.get("applications", [])}
    manquent = [a for a in APPS_VOULUES if a not in acceptees]
    noter("les six apps demandées sont acceptées" + (f" (manquent : {', '.join(manquent)})" if manquent else ""),
          not manquent)
    details = (f"Outils : {', '.join(noms)}\nApps acceptées : {', '.join(sorted(acceptees))}\n"
               f"Temps pour lister les outils et lire l'état : {duree * 1000:.0f} ms")
except ErreurPorte as e:
    noter(f"la vraie porte répond ({e})", False)
finally:
    porte.fermer()

ok = all(r for _, r in controles)
lignes = [("RÉUSSI" if ok else "RATÉ") + f" — {time.strftime('%Y-%m-%d %H:%M:%S')}", ""]
lignes += [f"- {'oui' if r else 'NON'} : {t}" for t, r in controles] + ["", details, ""]
(RACINE / "essais-voiceaction").mkdir(exist_ok=True)
(RACINE / "essais-voiceaction" / "essai-porte.txt").write_text("\n".join(lignes), encoding="utf-8")
print("\n".join(lignes))
sys.exit(0 if ok else 1)
