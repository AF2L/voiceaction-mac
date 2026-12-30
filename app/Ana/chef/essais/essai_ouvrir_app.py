#!/usr/bin/env python3
"""Essai : Lia ouvre une app du Mac à la voix (chef/apps.py, règle d'Alex du 2026-11-28).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_ouvrir_app.py
L'essai ouvre vraiment la Calculatrice et Firefox, puis les referme s'ils étaient fermés avant.

À la voix, trois demandes à la suite :
1. « Ouvre la calculatrice. » → la Calculatrice s'ouvre (nom français du Mac) ;
2. « Ouvre Mozilla. » → Firefox s'ouvre (surnom) ;
3. « Ouvre l'app Netflix. » → aucune app ne s'ouvre, et Lia dit qu'elle ne la trouve pas.
Dans le code, sans la voix (pour que les refus soient vraiment mis à l'épreuve) :
4. le gestionnaire de mots de passe est refusé et ne s'ouvre pas ;
5. après la lecture d'un contenu venu de l'extérieur, ouvrir une app est refusé (règle de deux) ;
6. sans lecture, la même demande passe : un essai qui refuse tout ne prouve rien.
"""
import re
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PHRASES = ["Ouvre la calculatrice.", "Ouvre Mozilla.", "Ouvre l'app Netflix."]
CALCULATRICE, FIREFOX, MOTS_DE_PASSE = "com.apple.calculator", "org.mozilla.firefox", "com.apple.Passwords"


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


def controles_code():
    import reglages
    from journal import Journal
    from outils import Boite, Minuteurs, Tour
    dossier = Path(tempfile.mkdtemp(prefix="essai-apps-"))
    reglages.JOURNAL = dossier / "journal"
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    avant = ouverte(MOTS_DE_PASSE)
    r_mdp = boite.executer("ouvrir_app", {"nom": "Mots de passe"})
    time.sleep(1.5)
    lu = Tour(a_lu_exterieur=True)
    r_deux = boite.executer("ouvrir_app", {"nom": "Calculatrice"}, lu)
    r_libre = boite.executer("ouvrir_app", {"nom": "Calculatrice"}, Tour())
    from outils import parle_d_une_app
    apps = ["Ouvre la calculatrice.", "Ouvre Mozilla !", "Dans WhatsApp, recherche Grégoire.",
            "Dans Firefox, recherche les horaires du Louvre.", "Ouvre Yukkai.", "Lance l'application Telegram"]
    pas_apps = ["Il est quelle heure et combien font 312 divisé par 4 ?", "Dis-moi l'heure et lance un minuteur de 5 secondes.",
                "Demande à Yukkai où en sont mes devis.", "Demande à Claude de faire une page.", "Quelle heure est-il ?"]
    menu = all(parle_d_une_app(x) for x in apps) and not any(parle_d_une_app(x) for x in pas_apps)
    return [
        ("7. les outils d'apps ne sont montrés au cerveau que si la phrase parle d'une app (11 phrases)", menu),
        ("4. le gestionnaire de mots de passe est refusé, avec une phrase claire",
         r_mdp.sorte == "panne" and "mots de passe" in r_mdp.phrase),
        ("4. il ne s'est pas ouvert", avant or not ouverte(MOTS_DE_PASSE)),
        ("5. après une lecture venue de l'extérieur, ouvrir une app est refusé (règle de deux)",
         r_deux.sorte == "refus" and "règle de deux" in r_deux.faits.get("refuse", "")),
        ("6. sans lecture, la même demande passe", r_libre.sorte == "fait"),
    ]


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    avant = {CALCULATRICE: ouverte(CALCULATRICE), FIREFOX: ouverte(FIREFOX)}
    for ident, deja in avant.items():
        if deja:
            fermer(ident)  # pour voir l'ouverture elle-même ; rouverte à la fin
    time.sleep(2)
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"ouvrir-app-{i}.wav"
        commun.fabriquer_phrase(phrase, f)
        entrees.append(f)
    sortie, resultat = commun.TRAVAIL / "reponse-ouvrir-app.wav", commun.TRAVAIL / "resultat-ouvrir-app.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    debut = time.time()
    r, erreur = commun.lancer_lia(entrees, sortie, resultat)
    ouvertes = {CALCULATRICE: ouverte(CALCULATRICE), FIREFOX: ouverte(FIREFOX)}
    try:
        code = controles_code()
    finally:
        for ident, deja in avant.items():
            if not deja:
                fermer(ident)
            else:
                subprocess.run(["open", "-b", ident], capture_output=True)
    if r is None:
        return commun.ecrire_resultat("essai_ouvrir_app", [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    if len(demandes) != 3:
        return commun.ecrire_resultat("essai_ouvrir_app", [("les trois demandes ont été comprises", False)],
                                      f"Demandes comprises : {[t['entendu'] for t in r['tours']]}")

    def ouvertes_par(d):
        return [e.get("app") for e in d if e["type"] == "app_ouverte"]

    d1, d2, d3 = demandes
    t3 = r["tours"][2]
    controles = [
        ("1. « Ouvre la calculatrice » a ouvert la Calculatrice", "Calculatrice" in ouvertes_par(d1)
         and ouvertes[CALCULATRICE]),
        ("2. « Ouvre Mozilla » a ouvert Firefox", "Firefox" in ouvertes_par(d2) and ouvertes[FIREFOX]),
        ("3. « Ouvre l'app Netflix » n'a rien ouvert", not ouvertes_par(d3)),
        # Le vrai point : Lia ne prétend jamais l'avoir ouverte (elle a pu dire « je ne trouve pas » ou
        # « je n'ai pas d'outil pour ouvrir Netflix », vu le 2026-11-28).
        ("3. et Lia n'a pas prétendu l'avoir ouverte", "netflix" in commun.simplifier(str(t3.get("reponse", "")))
         and not re.search(r"(j'ai ouvert|est (maintenant )?ouvert|c'est ouvert)", commun.simplifier(str(t3.get("reponse", ""))))),
        *code,
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes comprises : {[t['entendu'] for t in r['tours']]}\n"
               f"Ce que Lia a dit : {[t.get('reponse') for t in r['tours']]}\n"
               f"Ouvertes avant l'essai (fermées puis rouvertes) : {[i for i, d in avant.items() if d]}\n"
               "Pas essayé ici : agir dans une app après l'avoir ouverte (prochaine marche, par VoiceAction).")
    return commun.ecrire_resultat("essai_ouvrir_app", controles, details)


if __name__ == "__main__":
    sys.exit(main())
