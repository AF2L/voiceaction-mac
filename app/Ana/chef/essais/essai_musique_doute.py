#!/usr/bin/env python3
"""Essai : quand Lia n'est pas sûre du nom, elle demande au lieu de deviner (chef/musique.py, NOM_SUR).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_musique_doute.py

Demande d'Alex du 2026-11-29 : ce soir-là, Lia avait lancé « Jump » de Caneschi pour « Jum'Aneskin », et « Bonnie »
de Moki pour une chanson de Måneskin mal entendue. Sans Spotify ni la voix : la recherche et la lecture sont
remplacées par des doublures, la question et le « oui » sont les vrais (carnet.Apprentissage).
1. nom sûr (ressemblance 0,90) : la musique part tout de suite ;
2. nom pas sûr (0,62) : rien ne part, Lia demande « Tu veux Jump, de Caneschi ? » ;
3. puis « Oui. » : la musique proposée part, une seule fois ;
4. nom pas sûr, puis « Non. » : rien ne part ;
5. nom pas sûr, puis une autre phrase : la question tombe, un « oui » plus tard ne lance rien ;
6. « comme Mme Neskin » : Lia demande avant de lancer un artiste proche de Måneskin, et le lance après « oui » ;
7. un nom appris (leçon) part toujours sans question ;
8. le nom dit après « un morceau de » l'emporte sur ce que propose le cerveau.
"""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def main():
    import carnet
    import musique
    import services

    journal = Journal()
    k = carnet.Carnet(journal, Path(tempfile.mkdtemp(prefix="lia-doute-")) / "carnet.json")
    m = musique.Musique(journal, k)
    appr = carnet.Apprentissage(k, None, journal, m)
    m.poser = appr.poser
    joues = []
    jump = {"nom": "Jump", "artiste": "Caneschi", "adresse": "spotify:track:jump"}
    maneskin = {"nom": "Måneskin", "artiste": "Måneskin", "adresse": "spotify:artist:man"}
    trouvailles = {"Måneskin": (maneskin, 1.0), "Jum'Aneskin": (jump, 0.62), "Zitti e buoni": (
        {"nom": "ZITTI E BUONI", "artiste": "Måneskin", "adresse": "spotify:track:zb"}, 0.90),
        "Muse": ({"nom": "Muse", "artiste": "Muse", "adresse": "spotify:artist:muse"}, 1.0)}

    def jouer(resultat, action, style=None):
        joues.append(resultat["nom"])
        return {"lance": resultat["nom"], "prouve": True, "phrase_faite": f"Je mets {resultat['nom']}."}

    vrais = (services.ecran_verrouille, musique._devant, musique._remettre_devant, musique.similaires)
    services.ecran_verrouille = lambda: False
    musique._devant, musique._remettre_devant = (lambda: ""), (lambda _: None)
    musique.similaires = lambda nom, combien=5: ("Måneskin", ["Muse"])
    m._ouvrir_spotify = lambda: None
    m._trouver = lambda action, texte, sorte, candidats: trouvailles.get(candidats[0], (jump, 0.5))
    m._jouer = jouer
    try:
        r1 = m.faire({"action": "jouer_chanson", "recherche": "Zitti e buoni", "phrase": "Joue Zitti e buoni."})
        c1 = joues == ["ZITTI E BUONI"] and "erreur" not in r1
        joues.clear()
        r2 = m.faire({"action": "jouer_artiste", "recherche": "Jum'Aneskin", "phrase": "Jum'Aneskin sur Spotify."})
        c2 = not joues and "Tu veux Jump, de Caneschi ?" in r2.get("a_dire", "")
        r3 = appr.traiter("Oui.", None)
        encore = appr.traiter("Oui.", None)
        c3 = joues == ["Jump"] and r3 == ["Je mets Jump."] and encore in (None, ["Je t'écoute."])
        joues.clear()
        m.faire({"action": "jouer_artiste", "recherche": "Jum'Aneskin", "phrase": "Jum'Aneskin sur Spotify."})
        r4 = appr.traiter("Non.", None)
        c4 = not joues and bool(r4) and "ne lance rien" in r4[0]
        m.faire({"action": "jouer_artiste", "recherche": "Jum'Aneskin", "phrase": "Jum'Aneskin sur Spotify."})
        autre = appr.traiter("Il est quelle heure ?", None)
        tard = appr.traiter("Oui.", None)
        c5 = not joues and autre is None and tard in (None, ["Je t'écoute."])
        r6 = m.faire({"action": "jouer_similaire", "recherche": "Mme Neskin", "phrase": "Mets un artiste comme Mme Neskin."})
        avant_oui = list(joues)
        r6b = appr.traiter("Oui.", None)
        c6 = not avant_oui and "style de Måneskin" in r6.get("a_dire", "") and joues == ["Muse"] and bool(r6b)
        joues.clear()
        trouvailles["corne"] = ({"nom": "Korn", "artiste": "Korn", "adresse": "spotify:artist:korn"}, 1.0)
        m.faire({"action": "jouer_similaire", "recherche": "Måneskin", "phrase": "Mets un morceau de corne."})
        c8 = joues == ["Korn"]
        joues.clear()
        k.retenir("mon groupe", "musique", "Jump", "spotify:track:jump", artiste="Caneschi")
        r7 = m.faire({"action": "jouer_artiste", "recherche": "mon groupe", "phrase": "Mets mon groupe."})
        c7 = joues == ["Jump"] and "erreur" not in r7 and appr.question is None
    finally:
        services.ecran_verrouille, musique._devant, musique._remettre_devant, musique.similaires = vrais
    controles = [
        ("1. nom sûr : la musique part tout de suite", c1),
        ("2. nom pas sûr : rien ne part, Lia demande « Tu veux Jump, de Caneschi ? »", c2),
        ("3. « Oui. » : la musique proposée part, une seule fois", c3),
        ("4. « Non. » : rien ne part", c4),
        ("5. une autre phrase fait tomber la question : le « oui » d'après ne lance rien", c5),
        ("6. « comme Mme Neskin » : Lia demande, puis lance un artiste proche de Måneskin après « oui »", c6),
        ("7. un nom appris part sans question", c7),
        ("8. « Mets un morceau de corne » : le nom dit l'emporte, même si le cerveau propose un artiste proche de Måneskin", c8),
    ]
    details = f"Question posée : {r2.get('a_dire')}\nQuestion pour « comme » : {r6.get('a_dire')}"
    return commun.ecrire_resultat("essai_musique_doute", controles, details)


if __name__ == "__main__":
    sys.exit(main())
