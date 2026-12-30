#!/usr/bin/env python3
"""Mesure : les cinq phrases à plusieurs questions (essai_plusieurs_questions), rejouées N fois avec le vrai cerveau,
avec la fiche d'envoyer_message d'aujourd'hui (argument « canal ») puis sans cet argument (fiche d'avant 22 h 41).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/mesure_plusieurs_questions.py [passages]
(Ana fermée ; seul le cerveau est lancé, sur son port d'essai ; aucun son, les minuteurs sont muets.)
Juge comme l'essai : pour chaque phrase, les outils attendus ont été lancés et les faits sont dits. Ce n'est pas la
voix à la voix (l'essai passe par Whisper et la voix) : seul le cerveau et ses outils sont mesurés.
"""
import copy
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402
import essai_plusieurs_questions as essai  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def main():
    passages = int(sys.argv[1]) if len(sys.argv) > 1 else 5
    if commun.vraie_ana_tourne():
        sys.exit(commun.ANA_TOURNE)
    import reglages
    reglages.passer_en_essai()
    import fiches
    import outils
    import services
    from cerveau import Cerveau
    from journal import Journal
    from outils import Boite, Minuteurs

    vrai_catalogue = outils.catalogue

    def sans_canal(minuteurs):
        liste = vrai_catalogue(minuteurs)
        for o in liste:
            if o.nom == "envoyer_message" and "canal" in o.proprietes:
                o.proprietes = {k: v for k, v in copy.deepcopy(o.proprietes).items() if k != "canal"}
        return liste

    lignes, bilan = [], []
    serveurs = services.Services()
    try:
        serveurs._lancer("cerveau-mesure", ["llama-server", "-m", str(reglages.CERVEAU_MODELE), "--host", reglages.HOTE,
                                            "--port", str(reglages.PORT_CERVEAU), "--jinja", "--reasoning", "off",
                                            "-c", "8192", "--parallel", "1", "-ngl", "99", "--no-mmproj"],
                         reglages.PORT_CERVEAU, "/health")
        for nom, cat in (("avec « canal » (aujourd'hui)", vrai_catalogue), ("sans « canal » (avant 22 h 41)", sans_canal)):
            outils.catalogue = cat
            bons = total = passages_bons = 0
            for p in range(passages):
                if commun.vraie_ana_tourne():
                    bilan.append("La vraie Ana a été lancée : mesure arrêtée.")
                    raise SystemExit
                journal = Journal()
                boite = Boite(journal, Minuteurs(journal, lambda _phrase: None))
                cerveau = Cerveau(boite, journal)
                cerveau.fiches = fiches.Classeur()
                tout_bon = True
                for phrase, attendus, faits in essai.CAS:
                    dit = []
                    compte = cerveau.tour(phrase, dit.append)
                    lances = [o["nom"] for o in compte["outils_executes"]]
                    texte = commun.simplifier(" ".join(dit) or compte.get("reponse", ""))
                    ok = all(o in lances for o in attendus) and all(any(f in texte for f in formes) for formes in faits())
                    bons += ok
                    total += 1
                    tout_bon &= ok
                    if not ok:
                        lignes.append(f"[{nom}] passage {p + 1} : « {phrase[:50]}… » outils {lances} ; dit : {texte[:160]}")
                passages_bons += tout_bon
            bilan.append(f"{nom} : {bons} phrases justes sur {total} ; passages entièrement réussis : {passages_bons} sur {passages}")
    finally:
        outils.catalogue = vrai_catalogue
        serveurs.arreter()
    sortie = commun.RESULTATS / "mesure_plusieurs_questions.txt"
    sortie.write_text(f"Mesure du {time.strftime('%Y-%m-%d %H:%M')}\n" + "\n".join(bilan) + "\n\nRatés :\n" + "\n".join(lignes) + "\n",
                      encoding="utf-8")
    print("\n".join(bilan))
    return 0


if __name__ == "__main__":
    sys.exit(main())
