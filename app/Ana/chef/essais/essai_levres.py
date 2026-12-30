#!/usr/bin/env python3
"""Essai : la voix donne à l'écran la vraie durée et le vrai volume de chaque phrase (2026-12-01).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_levres.py

Alex : « il y a un décalage labial entre la voix et le personnage, qui arrête de bouger les lèvres après qu'elle a
fini de parler ». Avant, l'écran recevait seulement une durée devinée (16 lettres par seconde, plus 0,4 s), plus
longue que la vraie, et inventait le volume. Maintenant, chaque phrase est annoncée deux fois : à son premier son
(durée devinée), puis dès qu'elle est toute fabriquée, avec sa durée exacte et son volume toutes les 50 ms.
La vraie voix (Pocket, « estelle ») dit deux phrases, sans haut-parleur ; le vrai écran (chef/ecran.py) les reçoit.
Contrôles, pour chaque phrase :
1. une annonce corrigée arrive, avec le même début que la première ;
2. sa durée est celle du son fabriqué (la somme des deux phrases, plus les 0,25 s de silence entre elles, à 0,05 s près) ;
3. le volume a une valeur toutes les 50 ms, monte jusqu'à 1 et a des silences (sous 0,06) ;
4. la durée devinée était plus longue que la vraie (ce que voyait Alex).
Pas vérifié ici : le retard du haut-parleur (LATENCE_SORTIE, estimé à 0,2 s), le dessin (ecran-lia/verifier-levres.py).
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
from ecran import Ecran  # noqa: E402
from voix import Voix  # noqa: E402

PHRASES = ["Il est quinze heures trente.", "La musique continue, et le volume reste à neuf."]


def main():
    if commun.vraie_ana_tourne():  # ne pas charger une 2e voix ou une 2e écoute pendant qu'Alex lui parle
        return commun.ecrire_resultat("essai_levres", [("la vraie Ana ne tourne pas pendant l'essai", False)],
                                      "Essai pas lancé : la vraie Ana tourne (ferme-la, puis relance l'essai).")
    debut = time.time()
    voix = Voix(vers_fichier=True)
    ecran = Ecran()
    voix.ecran = ecran
    for p in PHRASES:
        voix.dire(p)
    voix.attendre()
    parles = [h for h in ecran.historique if h.get("mood") == "speaking"]
    total = sum(len(m) for m in voix.morceaux) / voix.taux
    controles, details = [], []
    vraies = []
    for k, phrase in enumerate(voix.dit, 1):
        annonces = [h for h in parles if h.get("text") == phrase]
        premiere = annonces[0] if annonces else {}
        corrigee = next((h for h in annonces[1:] if h.get("level")), {})
        niveaux = corrigee.get("level") or []
        vraies.append(corrigee.get("seconds") or 0)
        controles += [
            (f"{k}. une annonce corrigée, avec le même début", bool(corrigee) and corrigee.get("start") == premiere.get("start")),
            (f"{k}. un volume toutes les 50 ms, jusqu'à 1, avec des silences",
             bool(niveaux) and abs(len(niveaux) - corrigee["seconds"] / 0.05) <= 1 and max(niveaux) >= 0.99
             and min(niveaux) < 0.06),
            (f"{k}. la durée devinée était plus longue que la vraie",
             bool(corrigee) and premiere.get("seconds", 0) > corrigee.get("seconds", 0)),
        ]
        details.append(f"Phrase {k} : « {phrase} » — devinée {premiere.get('seconds')} s, vraie {corrigee.get('seconds')} s, "
                       f"{len(niveaux)} volumes")
    attendu = sum(vraies) + 0.25 * len(vraies)
    controles.insert(0, ("0. les durées données à l'écran sont celles du son fabriqué (à 0,05 s près)",
                         len(vraies) == len(PHRASES) and abs(attendu - total) <= 0.05))
    details.insert(0, f"Son fabriqué : {total:.2f} s ; durées données à l'écran + silences : {attendu:.2f} s")
    details.append(f"Durée de l'essai : {time.time() - debut:.0f} s")
    details.append("Pas vérifié ici : le retard du haut-parleur (estimé), le dessin (ecran-lia/verifier-levres.py).")
    return commun.ecrire_resultat("essai_levres", controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
