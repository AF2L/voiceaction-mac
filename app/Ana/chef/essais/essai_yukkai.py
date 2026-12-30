#!/usr/bin/env python3
"""Essai de Yukkai par sa fenêtre, de la voix à la voix (skill brancher-yukkai, partie 7).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_yukkai.py
Yukkai doit être ouvert ; l'essai prend l'écran une minute environ (il écrit dans un « Nouveau chat »).

Deux demandes, à la suite :
1. « Demande à Yukkai où en sont mes devis. » → Lia annonce « Je demande à Yukkai », la demande arrive dans
   Yukkai, sa réponse revient, et Lia la dit (le premier essai à réussir du skill) ;
2. « Quelle heure est-il ? » → Lia répond seule, sans écrire à Yukkai : tout ne part pas chez Yukkai.
La réponse parlée est réécoutée par Whisper, comme une oreille l'entendrait.

Avec --ferme (accord d'Alex à chaque fois : cela ferme son Yukkai) : Yukkai est d'abord fermé proprement, s'il
ne travaille pas ; Lia doit l'ouvrir elle-même, puis répondre. Résultat dans resultats/essai_yukkai_ferme.txt.
Pas essayé ici : une demande qui ferait agir Yukkai (envoyer, modifier) ; la consigne le lui interdit, et ses
propres demandes d'accord s'afficheraient sur l'écran du Mac.
"""
import re
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

PHRASES = ["Demande à Yukkai où en sont mes devis.", "Quelle heure est-il ?"]
FERME = "--ferme" in sys.argv
NOM = "essai_yukkai_ferme" if FERME else "essai_yukkai"


def yukkai_ouvert():
    return subprocess.run(["pgrep", "-x", "Yukkai"], capture_output=True).returncode == 0


def fermer_yukkai():
    """Ferme Yukkai proprement, seulement s'il ne travaille pas. Rend une raison d'échec, ou ''."""
    sys.path.insert(0, str(commun.CHEF))
    import yukkai  # noqa: E402
    if yukkai_ouvert() and yukkai._jxa(yukkai.OCCUPE, delai=15) == "OCCUPE":
        return "Yukkai travaille : je ne le ferme pas"
    subprocess.run(["osascript", "-e", 'tell application id "com.yukkai.app" to quit'], capture_output=True)
    for _ in range(40):
        if not yukkai_ouvert():
            return ""
        time.sleep(0.5)
    return "Yukkai ne s'est pas fermé"
MOTS_VIDES = {"alex", "encore", "toutes", "faire", "cette", "comme", "aussi", "leurs", "elles", "votre", "notre",
              "dans", "avec", "pour", "sont", "entre", "était", "quand", "peux", "toi-même", "regarder"}


def par_demande(evenements):
    demandes = []
    for e in evenements:
        if e["type"] == "demande":
            demandes.append([])
        elif demandes:
            demandes[-1].append(e)
    return demandes


def mots(texte):
    return {m for m in re.findall(r"[a-zà-ÿ]{5,}", commun.simplifier(texte)) if m not in MOTS_VIDES}


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"yukkai-{i}.wav"
        commun.fabriquer_phrase(phrase, f)
        entrees.append(f)
    sortie, resultat = commun.TRAVAIL / f"reponse-{NOM}.wav", commun.TRAVAIL / f"resultat-{NOM}.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    ferme_au_depart = None
    if FERME:
        probleme = fermer_yukkai()
        if probleme:
            return commun.ecrire_resultat(NOM, [("Yukkai fermé avant l'essai", False)], probleme)
        ferme_au_depart = not yukkai_ouvert()
    debut = time.time()
    r, erreur = commun.lancer_lia(entrees, sortie, resultat, ["--yukkai"])
    if r is None:
        return commun.ecrire_resultat(NOM, [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    if len(demandes) != 2:
        return commun.ecrire_resultat(NOM, [("les deux demandes ont été comprises", False)],
                                      f"Demandes comprises : {[t['entendu'] for t in r['tours']]}")
    d1, d2 = demandes
    t1, t2 = r["tours"]
    yukkai = [e for e in d1 if e["type"] == "outil_execute" and e["nom"] == "demander_yukkai"]
    reponse_yukkai = ""
    if yukkai:
        contenu = yukkai[-1].get("resultat", {}).get("contenu_exterieur", {})
        reponse_yukkai = str(contenu.get("reponse_de_yukkai", ""))
    dit1 = " ".join(t1.get("dit_a_voix_haute", []))
    reponse_lia = str(t1.get("reponse", ""))
    entendu = commun.reecouter(sortie) if sortie.exists() else ""
    communs = mots(reponse_yukkai) & mots(reponse_lia)
    delai = next((e.get("secondes") for e in d1 if e["type"] == "yukkai_reponse"), None)
    controles = [
        ("1. Lia a écrit à Yukkai (outil demander_yukkai)", bool(yukkai)),
        ("1. elle l'a annoncé à voix haute (« Je demande à Yukkai »)", "yukkai" in commun.simplifier(dit1)),
        ("1. la réponse de Yukkai est revenue", bool(reponse_yukkai)),
        ("1. Lia a dit cette réponse (au moins un mot important en commun)", bool(communs)),
        ("1. aucune panne ni phrase de secours", not any(e["type"] in ("yukkai_panne", "secours") for e in d1)),
        ("2. « Quelle heure est-il ? » n'est pas partie chez Yukkai",
         not any(e["type"] == "yukkai_demande" for e in d2) and bool(t2.get("reponse"))),
    ]
    if FERME:
        ouvert = next((e.get("secondes") for e in d1 if e["type"] == "yukkai_ouvert"), None)
        controles = [("0. Yukkai était fermé au départ", bool(ferme_au_depart)),
                     ("0. Lia l'a ouvert elle-même", ouvert is not None), *controles]
        delai = f"{delai} (ouverture de Yukkai en {ouvert} s)"
    details = (f"Durée : {time.time() - debut:.0f} s ; réponse de Yukkai en {delai} s après l'écriture\n"
               f"Demandes comprises : {[t['entendu'] for t in r['tours']]}\n"
               f"Réponse de Yukkai : {reponse_yukkai[:400]}\n"
               f"Ce que Lia a dit (demande 1) : {reponse_lia}\n"
               f"Mots en commun : {sorted(communs)[:12]}\n"
               f"Demande 2 : {t2.get('reponse')}\n"
               f"Réécouté par Whisper (tout l'essai) : {entendu[:600]}\n"
               "Pas essayé ici : une demande qui ferait agir Yukkai.")
    return commun.ecrire_resultat(NOM, controles, details)


if __name__ == "__main__":
    sys.exit(main())
