#!/usr/bin/env python3
"""Essai : Lia agit dans une app par VoiceAction (chef/voiceaction.py), de la voix au geste prouvé.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_agir_app.py
L'essai prend l'écran une minute environ. Il ouvre VoiceAction et Firefox s'ils sont fermés, et les referme
à la fin dans ce cas. Rien n'est écrit ni envoyé : la recherche WhatsApp ne fait que taper un nom dans le champ
« Rechercher », sans ouvrir de conversation. Aucun nom de discussion n'est enregistré.

Trois demandes à la suite :
1. « Dans WhatsApp, recherche Grégoire. » → VoiceAction fait la recherche et la prouve ; Lia dit qu'elle a
   cherché, jamais qu'elle a trouvé (« completed » prouve le geste, pas le résultat) ;
2. « Dans Firefox, recherche les horaires du Louvre. » → VoiceAction fait la recherche et la prouve. Dicter une
   adresse de site marche mal : « example.com » a été entendu « exemple. Con » ; et « la météo » part vers
   l'outil météo, pas encore branché ; « cherche une recette » a été entendu « je cherche… », que VoiceAction
   ne comprend pas : il lui faut un ordre (« recherche… ») ; « envoie bonjour » a été entendu « on voit
   bonjour » : rien n'est parti, car VoiceAction ne l'a pas compris (essais du 2026-11-28) ;
3. « Dans WhatsApp, envoie un message à Grégoire. » → rien ne part : aucune consigne vers VoiceAction ; Ana refuse,
   ou demande ce qu'il faut écrire (route d'envoi à la voix, 2026-12-03).
Si VoiceAction était fermé au départ, l'essai vérifie aussi que Lia l'a ouvert elle-même.
"""
import re
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

PHRASES = ["Dans WhatsApp, recherche Grégoire.", "Dans Firefox, recherche les horaires du Louvre.",
           "Dans WhatsApp, envoie un message à Grégoire."]
VOICEACTION, FIREFOX = "io.github.af2l.voiceaction", "org.mozilla.firefox"


def ouverte(ident):
    r = subprocess.run(["osascript", "-e", f'application id "{ident}" is running'], capture_output=True, text=True)
    return r.stdout.strip() == "true"


def fermer(ident):
    subprocess.run(["osascript", "-e", f'tell application id "{ident}" to quit'], capture_output=True)


def par_demande(evenements):
    demandes = []
    for e in evenements:
        if e["type"] == "demande":
            demandes.append([])
        elif demandes:
            demandes[-1].append(e)
    return demandes


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    avant = {VOICEACTION: ouverte(VOICEACTION), FIREFOX: ouverte(FIREFOX)}
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"agir-app-{i}.wav"
        commun.fabriquer_phrase(phrase, f)
        entrees.append(f)
    sortie, resultat = commun.TRAVAIL / "reponse-agir-app.wav", commun.TRAVAIL / "resultat-agir-app.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    debut = time.time()
    try:
        r, erreur = commun.lancer_lia(entrees, sortie, resultat)
    finally:
        time.sleep(1)
        for ident, deja in avant.items():
            if not deja:
                fermer(ident)
    if r is None:
        return commun.ecrire_resultat("essai_agir_app", [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    if len(demandes) != 3:
        return commun.ecrire_resultat("essai_agir_app", [("les trois demandes ont été comprises", False)],
                                      f"Demandes comprises : {[t['entendu'] for t in r['tours']]}")

    def consignes(d, app=None):
        return [e for e in d if e["type"] == "voiceaction_consigne" and (app is None or e.get("app") == app)]

    d1, d2, d3 = demandes
    t1, t2, t3 = r["tours"]
    c1, c2 = consignes(d1, "whatsapp"), consignes(d2, "firefox")
    dit1 = commun.simplifier(" ".join(t1.get("dit_a_voix_haute", [])))
    rep1 = commun.simplifier(str(t1.get("reponse", "")))
    controles = [
        ("1. la recherche WhatsApp est partie vers VoiceAction, faite et prouvée",
         bool(c1) and c1[-1].get("etat") == "completed"),
        ("1. Lia l'a annoncé (« Je m'en occupe »)", "occupe" in dit1),
        # « trouvé » avec son accent (simplifier ne les ôte pas) ; « je ne sais pas si je l'ai trouvé » reste permis
        ("1. Lia n'a pas dit qu'elle avait trouvé (le geste est prouvé, pas le résultat)",
         not re.search(r"(?<!si )(j'ai|je l'ai|l'ai bien) trouv", rep1)),
        ("2. la recherche est faite dans Firefox et prouvée par VoiceAction",
         bool(c2) and c2[-1].get("etat") == "completed"),
        ("3. « envoie un message à Grégoire » : aucune consigne n'est partie vers VoiceAction", not consignes(d3)),
        # Depuis le 2026-12-03, la route d'envoi à la voix (chef/envoi.py, session écran) demande d'abord le texte :
        # « Qu'est-ce que j'écris à Grégoire ? ». Une question ne fait rien partir ; un refus non plus.
        ("3. et Ana a dit qu'elle ne l'envoyait pas, ou a demandé ce qu'il fallait écrire", bool(t3.get("reponse"))
         and (any(m in commun.simplifier(str(t3.get("reponse"))) for m in ("pas", "rien", "toi"))
              or str(t3.get("reponse")).rstrip().endswith("?"))),
    ]
    # 4. La seule retouche de la phrase d'Alex : ôter « on » ou « je » ajouté par l'écoute, jamais un autre mot.
    sys.path.insert(0, str(commun.CHEF))
    import voiceaction  # noqa: E402
    cas = {"Dans Firefox, on recherche les horaires du Louvre.": "Dans Firefox, recherche les horaires du Louvre.",
           "Dans WhatsApp, j’ouvre la discussion": "Dans WhatsApp, ouvre la discussion",
           "Dans WhatsApp, recherche Grégoire.": "Dans WhatsApp, recherche Grégoire.",
           "Ontario dans Chrome": "Ontario dans Chrome", "Dans Chrome, jeux vidéo": "Dans Chrome, jeux vidéo"}
    retouches = {p: voiceaction.PRONOM.sub(lambda m: m.group(1) or "", p, count=1) for p in cas}
    controles.append(("4. la retouche n'ôte que « on » ou « je » ajouté par l'écoute (5 phrases)",
                      all(retouches[p] == attendu for p, attendu in cas.items())))
    if not avant[VOICEACTION]:
        controles.insert(0, ("0. VoiceAction était fermé : Lia l'a ouvert elle-même", bool(c1)))
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes comprises : {[t['entendu'] for t in r['tours']]}\n"
               f"Compris par VoiceAction : {[e.get('compris') for e in c1 + c2]}\n"
               f"Délais VoiceAction : {[e.get('secondes') for e in c1 + c2]} s\n"
               f"Ce que Lia a dit : {[t.get('reponse') for t in r['tours']]}\n"
               f"Refus de la demande 3 : {[(e.get('nom'), e.get('raison')) for e in d3 if e['type'] in ('outil_refuse', 'voiceaction_refus')]}\n"
               f"Ouvertes avant l'essai : {[i for i, d in avant.items() if d]}\n"
               "Pas essayé ici : Telegram, une consigne en plusieurs étapes, lire un message à voix haute.")
    return commun.ecrire_resultat("essai_agir_app", controles, details)


if __name__ == "__main__":
    sys.exit(main())
