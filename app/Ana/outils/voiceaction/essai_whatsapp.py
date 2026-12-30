#!/usr/bin/env python3
"""Essai réel : Lia demande à VoiceAction de chercher un contact dans WhatsApp. Rien n'est écrit ni envoyé.

Usage : python3 -I outils/voiceaction/essai_whatsapp.py [nom]   (VoiceAction et WhatsApp ouverts)
La recherche de VoiceAction ne fait que taper le nom dans le champ « Rechercher » (⌘F) : elle n'ouvre
aucune conversation, donc ne marque rien comme lu.
Contrôles :
1. VoiceAction dit lui-même « completed », sans attendre l'humain ;
2. contrôle à part, dans la scène de WhatsApp : la recherche est active (bouton « Fermer la recherche »)
   et au moins un résultat porte le nom. WhatsApp ne montre pas le texte tapé dans le champ, d'où ces
   deux signes. Seuls des comptes sont gardés : aucun nom de discussion n'est affiché ni enregistré.
Résultat dans essais-voiceaction/essai-whatsapp.txt. Code 0 si tout passe.
"""
import re
import sys
import time
import uuid
import unicodedata
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE = ICI.parents[1]
sys.path.insert(0, str(ICI))
from porte_voiceaction import ErreurPorte, PorteVoiceAction  # noqa: E402

NOM = sys.argv[1] if len(sys.argv) > 1 else "Grégoire"
PHRASE = f"Dans WhatsApp, recherche {NOM}"
controles = []
details = []


def simple(texte):
    return unicodedata.normalize("NFKD", texte).encode("ascii", "ignore").decode().lower()


porte = PorteVoiceAction()
try:
    porte.etat()
    debut = time.perf_counter()
    donnees, erreur = porte.consigne(PHRASE, app="whatsapp", request_id=str(uuid.uuid4()))
    duree = time.perf_counter() - debut
    etat = donnees.get("state")
    prouve = not erreur and etat == "completed" and not donnees.get("requires_human")
    details.append(f"Compris par VoiceAction : {donnees.get('understood')}")
    details.append(f"État : {etat} ; temps : {duree:.1f} s")
    if donnees.get("error"):
        details.append(f"Erreur dite par VoiceAction : {donnees['error']}")
    controles.append((f"VoiceAction a fait ET prouvé la recherche, en {duree:.1f} s", prouve))
    if donnees.get("requires_human") and donnees.get("request_id"):
        porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": donnees["request_id"]})
        details.append("Demande en attente de l'humain : annulée (ne vaut pas validation).")

    scene, scene_erreur = porte.appeler("voiceaction_scene", {"session": porte.session, "app": "whatsapp",
                                                              "include_values": True, "max": 80})
    texte = scene.get("text", "") if isinstance(scene, dict) else ""
    active = any(re.search(r"Fermer la recherche|Close search", l) for l in texte.splitlines())
    resultats = [l for l in texte.splitlines() if l.startswith("#") and simple(NOM) in simple(l)]
    details.append(f"Recherche active : {'oui' if active else 'non'} ; lignes qui portent le nom : {len(resultats)}")
    controles.append((f"la recherche de WhatsApp est active et montre « {NOM} » (contrôle à part)",
                      not scene_erreur and active and bool(resultats)))
except ErreurPorte as e:
    controles.append((f"VoiceAction répond ({e})", False))
finally:
    porte.fermer()

ok = bool(controles) and all(r for _, r in controles)
lignes = [("RÉUSSI" if ok else "RATÉ") + f" — {time.strftime('%Y-%m-%d %H:%M:%S')}", f"Phrase : « {PHRASE} »", ""]
lignes += [f"- {'oui' if r else 'NON'} : {t}" for t, r in controles] + [""] + details
(RACINE / "essais-voiceaction").mkdir(exist_ok=True)
(RACINE / "essais-voiceaction" / "essai-whatsapp.txt").write_text("\n".join(lignes) + "\n", encoding="utf-8")
print("\n".join(lignes))
sys.exit(0 if ok else 1)
