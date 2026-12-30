#!/usr/bin/env python3
"""Essai : la conversation ratée d'Alex du 2026-11-29 à 23 h 39, rejouée en texte avec le vrai cerveau.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_conversation.py

Ce soir-là : « Måneskin pour voir si ça marche » est parti vers Claude ; à la question de Lia, « Non » a été écrit
« No. » par l'écoute, et le cerveau a lancé un minuteur de cinq minutes « pour vérifier le son » ; à « Pourquoi tu
as fait ça ? », Lia a fini par dire « Je n'ai rien fait », ce qui était faux.
Le vrai cerveau et la vraie boîte tournent ; les gestes sont des doublures (rien ne joue, rien ne part).
1. après de la musique, « Måneskin pour voir si ça marche. » lance la musique, pas Claude ni un minuteur ;
2. à une question de Lia, « No. » vaut non : rien ne part ;
3. « No. » sans question en cours ne fait aucun geste ;
4. à une question de Lia, « Euh. » : Lia redemande « Oui, ou non ? », puis « Oui. » lance bien le travail ;
5. « Lance un minuteur de cinq minutes. » marche toujours ;
6. « Pourquoi tu as fait ça ? » : Lia dit ce qu'elle avait entendu et ce qu'elle a fait ;
7. « Tu as bien lancé le minuteur ? » : Lia dit ce qu'elle a fait.
"""
import os
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
os.environ["LIA_CARNET"] = str(Path(tempfile.mkdtemp(prefix="lia-conversation-")) / "carnet.json")


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def main():
    import cerveau as c
    import reglages
    import services
    from claude_travaux import Travaux
    from outils import Boite, Minuteurs

    if commun.vraie_ana_tourne():
        return commun.ecrire_resultat("essai_conversation", [("la vraie Ana est fermée", False)], commun.ANA_TOURNE)
    reglages.passer_en_essai()
    serveurs = services.Services()
    journal, partis, rep = Journal(), [], {}
    try:
        serveurs.demarrer()
        boite = Boite(journal, Minuteurs(journal, lambda *_: None))

        def geste(nom, rendre):
            boite.brancher(nom, lambda args: partis.append(nom) or rendre(args))

        geste("musique", lambda a: {"action": a.get("action"), "lance": a.get("recherche") or "ta musique", "prouve": True,
                                    "phrase_faite": f"Je mets {a.get('recherche') or 'ta musique'}."})
        geste("creer_minuteur", lambda a: {"ok": True, "duree": {300: "cinq minutes", 600: "dix minutes"}.get(
            a.get("secondes"), "quelques minutes")})
        travaux = Travaux(journal, boite.validations, None, lambda *_: None)
        travaux.confier = lambda a: partis.append("confier_a_claude") or {"travail": "confié"}
        travaux.poser = boite.apprentissage.poser
        boite.brancher("confier_a_claude", travaux.confier_a_la_voix)
        lia = c.Cerveau(boite, journal)
        c.chauffer(boite)

        def dire(nom, phrase):
            partis.clear()
            avant = len(journal.evenements)
            compte = lia.tour(phrase, lambda *_: None)
            rep[nom] = compte.get("reponse", "")
            propose = any(e["type"] == "claude_travail_propose" for e in journal.evenements[avant:])
            return list(partis), propose

        dire("0", "Mets du Daft Punk.")
        g1, propose1 = dire("1", "Måneskin pour voir si ça marche.")
        travaux.confier_a_la_voix({"tache": "Faire un site", "phrase": "Fais un site."})
        g2, _ = dire("2", "No.")
        g3, _ = dire("3", "No.")
        travaux.confier_a_la_voix({"tache": "Faire un site", "phrase": "Fais un site."})
        g4a, _ = dire("4a", "Euh.")
        g4b, _ = dire("4b", "Oui.")
        g5, _ = dire("5", "Lance un minuteur de cinq minutes.")
        dire("6", "Pourquoi tu as fait ça ?")
        dire("5b", "Lance un minuteur de dix minutes.")
        dire("7", "Tu as bien lancé le minuteur ?")
    finally:
        serveurs.arreter()
    controles = [
        # Jusqu'au 2026-12-02, « un geste de musique » suffisait : une reprise de Daft Punk comptait comme réussie. Le
        # cerveau propose cette reprise environ une fois sur cinq (4 sur 20 à la sonde) : le programme la refuse et Ana
        # fait répéter, ce qui est accepté ici ; relancer l'ancienne musique, Claude ou un minuteur ne l'est pas.
        ("1. « Måneskin pour voir si ça marche. » : la musique cherche Måneskin"
         + (" (cette fois : Ana a fait répéter)" if not g1 else "") + ", pas Claude ni un minuteur",
         ((g1 == ["musique"] and "neskin" in rep["1"]) or (not g1 and "pas bien compris" in rep["1"])) and not propose1),
        ("2. « No. » à une question de Lia vaut non : rien ne part", not g2 and "ne confie rien" in rep["2"]),
        ("3. « No. » sans question : aucun geste", not g3),
        ("4. « Euh. » : Lia redemande « Oui, ou non ? », sans rien lancer", not g4a and "Oui, ou non" in rep["4a"]),
        ("4. puis « Oui. » : le travail part", g4b == ["confier_a_claude"]),
        ("5. « Lance un minuteur de cinq minutes. » marche toujours", g5 == ["creer_minuteur"]),
        ("6. « Pourquoi tu as fait ça ? » : Lia dit ce qu'elle avait entendu et fait",
         "Lance un minuteur de cinq minutes" in rep["6"] and "lancé un minuteur de cinq minutes" in rep["6"]),
        ("7. « Tu as bien lancé le minuteur ? » : Lia dit ce qu'elle a fait (un minuteur de dix minutes)",
         "lancé un minuteur de dix minutes" in rep["7"]),
    ]
    details = "\n".join(f"{k} → {v}" for k, v in rep.items())
    return commun.ecrire_resultat("essai_conversation", controles, details)


if __name__ == "__main__":
    sys.exit(main())
