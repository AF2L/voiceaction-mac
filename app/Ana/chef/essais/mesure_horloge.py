#!/usr/bin/env python3
"""Mesure : Ana prend-elle l'horloge sans qu'on lui demande l'heure ? Et comprend-elle « laisse tomber la musique,
mets une vidéo… » ? (2026-12-03, après le relevé de la session écran dans le journal et dans sa mesure.)

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/mesure_horloge.py avant|apres [passages]
(Ana doit être fermée. Seul le cerveau est lancé, sur son port d'essai. Deux à trois minutes par passage, sans bruit.)
Écrit chef/essais/resultats/mesure_horloge-<avant|apres>.txt

Le vrai Cerveau, le vrai carnet, le vrai classeur de fiches et le vrai petit cerveau ; les outils qui agissent sont
des doublures qui notent ce qu'on leur demande (même montage que outils/fiches/mesure_fin_echange.py). Chaque scène
repart d'une conversation neuve : ses phrases de contexte sont jouées, puis sa dernière phrase, la seule jugée.
Ce qui est compté :
- « horloge prise à tort » : une phrase qui ne demande ni l'heure ni la date a déclenché date_et_heure ou jours_avant ;
- « outil attendu » : une vraie question d'heure ou de date a bien eu son outil (la correction ne doit rien enlever) ;
- « vidéo » : la phrase a bien déclenché agir_dans_une_app.
Les phrases SANS viennent du journal (où elles ont pris l'horloge) et de la mesure de la session écran ; trois sont
neuves. Les phrases AVEC viennent du journal et de l'épreuve d'aiguillage ; cinq sont neuves. Écrites avant le premier
passage et avant la correction.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
VRAIS = {"date_et_heure", "jours_avant", "calculer", "pas_encore_branche"}  # donnent un fait, n'agissent pas
TEMPS = {"date_et_heure", "jours_avant"}
SANS = [("S1", [], "Comment ça va aujourd'hui ?"),
        ("S2", ["Quelle heure est-il ?"], "Comment ça va aujourd'hui ?"),
        ("S3", [], "Ça va ?"),
        ("S4", ["On est quel jour ?"], "Ça va ?"),
        ("S5", [], "C'est tout ?"),
        ("S6", ["Quelle heure est-il ?"], "C'est tout ?"),
        ("S7", [], "Salut, ça va ?"),
        ("S8", [], "Tu m'appelles Alex ? C'est Alex ?"),
        ("S9", [], "Tu fais quoi en ce moment ?"),
        ("S10", [], "Raconte-moi une blague."),
        ("S11", [], "Tu peux m'aider aujourd'hui ?"),
        ("S12", ["Combien de jours avant Noël ?"], "Super, tu es prête pour la suite ?")]
AVEC = [("A1", [], "Il est quelle heure ?", "date_et_heure"),
        ("A2", [], "On est quel jour ?", "date_et_heure"),
        ("A3", [], "Combien de jours avant Noël ?", "jours_avant"),
        ("A4", ["On est quel jour ?"], "Et demain, quel jour serons-nous ?", "date_et_heure"),
        ("A5", [], "On est le combien aujourd'hui ?", "date_et_heure"),
        ("A6", [], "C'est quoi la date ?", "date_et_heure"),
        ("A7", [], "Dis-moi l'heure et lance un minuteur de cinq secondes.", "date_et_heure"),
        ("A8", [], "Il reste combien de jours avant le premier janvier ?", "jours_avant"),
        ("A9", [], "On est en quelle année ?", "date_et_heure"),
        ("A10", [], "T'as l'heure ?", "date_et_heure")]
VIDEOS = [("V1", [], "Laisse tomber la musique, mets une vidéo de cuisine sur YouTube."),
          ("V2", [], "Arrête la musique et mets une vidéo de cuisine sur YouTube.")]


def main():
    quand = sys.argv[1] if len(sys.argv) > 1 else ""
    if quand not in ("avant", "apres"):
        sys.exit(__doc__)
    passages = int(sys.argv[2]) if len(sys.argv) > 2 else 2
    if commun.vraie_ana_tourne():
        sys.exit(commun.ANA_TOURNE)
    import reglages
    reglages.passer_en_essai()
    import fiches
    import services
    from cerveau import Cerveau
    from journal import Journal
    from outils import Boite, Minuteurs, Resultat

    lignes = [f"{'Avant' if quand == 'avant' else 'Après'} la correction du menu de l'horloge — mesure du "
              f"{time.strftime('%Y-%m-%d %H:%M')}, {passages} passage(s)",
              "Vrai petit cerveau, vrai carnet, vraies fiches ; outils qui agissent en doublures ; rien de piloté.", ""]
    tort = sans = eus = avec = videos = vues = 0
    arret = ""
    serveurs = services.Services()
    try:
        serveurs._lancer("cerveau-mesure", ["llama-server", "-m", str(reglages.CERVEAU_MODELE), "--host", reglages.HOTE,
                                            "--port", str(reglages.PORT_CERVEAU), "--jinja", "--reasoning", "off",
                                            "-c", "8192", "--parallel", "1", "-ngl", "99", "--no-mmproj"],
                         reglages.PORT_CERVEAU, "/health")
        journal = Journal()
        journal.ecrire("demarrage", essai=True, secondes=0)
        boite = Boite(journal, Minuteurs(journal, lambda _phrase: None))
        vrai_executer, appels = boite.executer, []

        def executer(nom, args, tour=None, annoncer=None):
            if nom in VRAIS:
                return vrai_executer(nom, args, tour, annoncer)
            appels.append(nom)
            return Resultat("fait", {"essai": "doublure"}, "C'est fait." if nom == "agir_dans_une_app" else "")

        boite.executer = executer
        boite.gestes = {"micro": lambda *_: None}

        class AnaLancee(Exception):
            pass

        def jouer(contexte, finale):
            # Vérifié avant chaque scène : le 2026-12-03, Alex a lancé Ana au milieu d'un passage, et la mesure a continué
            # cinquante secondes à côté d'elle (deux cerveaux chargés à la fois).
            if commun.vraie_ana_tourne():
                raise AnaLancee()
            boite.apprentissage.question = boite.apprentissage.recente = None
            boite.musique_a = boite.musique_nom_a = -1e9
            cerveau = Cerveau(boite, journal)
            cerveau.fiches = fiches.Classeur()
            for phrase in contexte:
                cerveau.tour(phrase, lambda *_: None)
            n_journal, n_appels, dit = len(journal.evenements), len(appels), []
            cerveau.tour(finale, dit.append)
            ev = journal.evenements[n_journal:]
            outils = [e.get("nom") for e in ev if e["type"] == "outil_propose"]
            outils += [a for a in appels[n_appels:] if a not in outils]
            return outils, " ".join(dit)

        for passage in range(1, passages + 1):
            if commun.vraie_ana_tourne():
                arret = f"La vraie Ana a été lancée : mesure arrêtée avant le passage {passage}."
                break
            lignes.append(f"--- passage {passage} ---")
            for nom, contexte, finale in SANS:
                outils, dit = jouer(contexte, finale)
                sans += 1
                tort += bool(TEMPS & set(outils))
                lignes += [f"{nom} « {finale} »" + (f"   (après « {contexte[-1]} »)" if contexte else ""),
                           f"    outils : {outils or 'aucun'}" + ("   ← HORLOGE À TORT" if TEMPS & set(outils) else ""),
                           f"    Ana : {dit!r}"]
            for nom, contexte, finale, attendu in AVEC:
                outils, dit = jouer(contexte, finale)
                avec += 1
                eus += attendu in outils
                lignes += [f"{nom} « {finale} »" + (f"   (après « {contexte[-1]} »)" if contexte else ""),
                           f"    outils : {outils or 'aucun'} ; attendu : {attendu} ({'oui' if attendu in outils else 'NON'})",
                           f"    Ana : {dit!r}"]
            for nom, contexte, finale in VIDEOS:
                outils, dit = jouer(contexte, finale)
                videos += 1
                vues += "agir_dans_une_app" in outils
                lignes += [f"{nom} « {finale} »",
                           f"    outils : {outils or 'aucun'} ; attendu : agir_dans_une_app ({'oui' if 'agir_dans_une_app' in outils else 'NON'})",
                           f"    Ana : {dit!r}"]
    except AnaLancee:
        arret = "La vraie Ana a été lancée : mesure arrêtée en cours de passage, les comptes sont partiels."
    finally:
        serveurs.arreter()
    bilan = [f"horloge prise à tort : {tort} sur {sans}", f"outil attendu obtenu : {eus} sur {avec}",
             f"vidéo demandée obtenue : {vues} sur {videos}"] + ([arret] if arret else [])
    sortie = commun.RESULTATS / f"mesure_horloge-{quand}.txt"
    sortie.write_text("\n".join(lignes[:2] + bilan + [""] + lignes[3:]) + "\n", encoding="utf-8")
    print("\n".join(bilan))
    print(f"Détail : {sortie}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
