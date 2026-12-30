#!/usr/bin/env python3
"""Premier essai réel : Lia demande à VoiceAction d'ouvrir une page sans rien de privé, dans Chrome puis Firefox.

Usage : python3 -I outils/voiceaction/essai_navigateurs.py [site]   (VoiceAction ouvert ; il va prendre la main)
example.com, example.org et example.net affichent tous « Example Domain ».
Pour chaque navigateur :
1. Lia transmet la phrase « Ouvre le site example.com » (comme le ferait l'outil agir_dans_une_app) ;
2. on mesure le temps jusqu'à la réponse de VoiceAction ;
3. contrôle à part : on attend que le titre de la fenêtre contienne « Example Domain ».
Résultat dans essais-voiceaction/essai-navigateurs.txt (et le détail brut en .json). Code 0 si tout passe.
"""
import json
import sys
import time
import uuid
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE = ICI.parents[1]
sys.path.insert(0, str(ICI))
from porte_voiceaction import ErreurPorte, PorteVoiceAction  # noqa: E402

SITE = sys.argv[1] if len(sys.argv) > 1 else "example.com"  # changer de site : sinon la page est déjà là
PHRASE = f"Ouvre le site {SITE}"
TITRE = "Example Domain"
controles, brut = [], {}

porte = PorteVoiceAction()
try:
    porte.etat()
    for app in ("chrome", "firefox"):
        debut = time.perf_counter()
        donnees, erreur = porte.consigne(PHRASE, app=app, request_id=str(uuid.uuid4()))
        duree = time.perf_counter() - debut
        verif, verif_erreur = porte.appeler("voiceaction_wait_for", {
            "session": porte.session, "app": app, "condition": {"title_contains": TITRE}, "timeout_ms": 8000})
        titre_ok = not verif_erreur and bool(verif.get("met", verif.get("ok")))
        etat = donnees.get("state") if isinstance(donnees, dict) else None
        brut[app] = {"consigne": donnees, "consigne_en_erreur": erreur, "secondes": round(duree, 2),
                     "controle_titre": verif}
        # Réussi = VoiceAction dit « completed » lui-même, sans demander l'humain (accepter ne prouve rien).
        prouve = not erreur and etat == "completed" and not donnees.get("requires_human")
        raison = "" if prouve else f" — état « {etat} » : {donnees.get('error', '')}"
        controles.append((f"{app} : VoiceAction a fait ET prouvé la consigne, en {duree:.1f} s{raison}", prouve))
        controles.append((f"{app} : la fenêtre montre bien « {TITRE} » (contrôle à part)", titre_ok))
        if isinstance(donnees, dict) and donnees.get("requires_human") and donnees.get("request_id"):
            # Sinon VoiceAction reste en attente et refuse la suite. Annuler ne vaut pas validation.
            porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": donnees["request_id"]})
except ErreurPorte as e:
    controles.append((f"VoiceAction répond ({e})", False))
finally:
    porte.fermer()

ok = bool(controles) and all(r for _, r in controles)
dossier = RACINE / "essais-voiceaction"
dossier.mkdir(exist_ok=True)
(dossier / "essai-navigateurs.json").write_text(json.dumps(brut, ensure_ascii=False, indent=1), encoding="utf-8")
lignes = [("RÉUSSI" if ok else "RATÉ") + f" — {time.strftime('%Y-%m-%d %H:%M:%S')}", f"Phrase : « {PHRASE} »", ""]
lignes += [f"- {'oui' if r else 'NON'} : {t}" for t, r in controles]
(dossier / "essai-navigateurs.txt").write_text("\n".join(lignes) + "\n", encoding="utf-8")
print("\n".join(lignes))
sys.exit(0 if ok else 1)
