#!/usr/bin/env python3
"""Essai : une phrase qui ne demande rien reçoit une réponse courte, sans cerveau ni outil (fin_echange.py, 2026-12-03).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_fin_echange.py
(Ana doit être fermée. Sans serveur : quelques secondes.)

Le défaut, lu dans le journal de la vraie Ana le 2026-12-03 : à « Non, c'est bon. », elle a donné la date et l'heure ;
à « C'est tout ce que je voulais savoir. », l'heure et les jours avant Noël (le petit cerveau appelait l'horloge).

Le vrai Cerveau.tour, le vrai carnet, le vrai classeur de fiches et la vraie route. Le petit cerveau est une doublure
qui note chaque appel et rend une phrase reconnaissable ; les outils sont notés, jamais exécutés.
1. la liste de contrôle de fin_echange.py (refus, mercis, pièges) ;
2. « Non, c'est bon. » → « D'accord. », le cerveau n'est pas appelé, aucun outil ;
3. « C'est tout ce que je voulais savoir. » → pareil ;
4. « Merci Ana. » → « Avec plaisir. », sans cerveau ni outil ;
4b. « OK, merci Ana. » et « Parfait, merci. » → pareil : jusqu'au 2026-12-03 à 11 h 49, le carnet les prenait pour un
   « oui » dit seul et répondait « Je t'écoute. » (corrigé dans carnet.py par la session principale) ;
5. piège : « Non, c'est bon, donne-moi plutôt l'heure. » reste une demande : le cerveau est appelé ;
6. après une question d'Ana, « Très bien, merci beaucoup. » est une réponse : le cerveau est appelé ; « Non, c'est
   bon. » clôt quand même, sans cerveau ;
7. une question posée par une fiche (« Qu'est-ce que j'ouvre dans la page ? ») : « Non, c'est bon. » l'abandonne,
   « D'accord, je laisse. », aucun outil ;
8. une question du carnet en attente garde la main : « Non, c'est bon. » y répond non, la route ne joue pas ;
9. témoin : sans les fiches (comme avant), « Non, c'est bon. » part au cerveau : c'est bien la route qui répond.
Pas vérifié ici : le vrai petit cerveau (outils/fiches/mesure_fin_echange.py), l'écoute et la voix.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

NOM = "essai_fin_echange"
DU_CERVEAU = "Réponse du cerveau."
QUESTION_D_ANA = "Tu veux que je te donne l'heure ?"


def main():
    if commun.vraie_ana_tourne():
        return commun.ecrire_resultat(NOM, [("la vraie Ana ne tourne pas pendant l'essai", False)], commun.ANA_TOURNE)
    import reglages
    reglages.passer_en_essai()
    import cerveau as module_cerveau
    import fiches
    import fin_echange
    from journal import Journal
    from outils import Boite, Minuteurs, Resultat

    journal = Journal()
    journal.ecrire("demarrage", essai=True, secondes=0)
    boite = Boite(journal, Minuteurs(journal, lambda _phrase: None))
    outils, au_cerveau, dira = [], [], [DU_CERVEAU]

    def executer(nom, args, tour=None, annoncer=None):
        outils.append(nom)
        return Resultat("fait", {"essai": "doublure"}, "")

    def faux_cerveau(messages, _outils, _obliger, sur_contenu=None, sur_texte=None):
        au_cerveau.append(messages[-1]["content"])
        if sur_contenu:
            sur_contenu(dira[0] + " ")
        return dira[0], []

    def fiche_sans_case(_messages, _grille):
        return {"fiche": "ouvrir_element", "element": ""}

    boite.executer = executer
    boite.gestes = {}
    module_cerveau._flux = faux_cerveau
    controles, details = [], []

    def neuve(avec_fiches=True):
        """Une conversation neuve, comme Ana qu'on vient de lancer."""
        boite.apprentissage.question = boite.apprentissage.recente = None
        c = module_cerveau.Cerveau(boite, journal)
        c.fiches = fiches.Classeur(demander=fiche_sans_case) if avec_fiches else None
        return c

    def demander(c, phrase, cerveau_dira=DU_CERVEAU):
        """Rend (ce qu'Ana dit, le cerveau a-t-il été appelé, les outils demandés, la route a-t-elle joué)."""
        dira[0] = cerveau_dira
        n_cerveau, n_outils, n_journal, dit = len(au_cerveau), len(outils), len(journal.evenements), []
        c.tour(phrase, dit.append)
        route = any(e["type"] == "fin_echange" for e in journal.evenements[n_journal:])
        return " ".join(dit), len(au_cerveau) > n_cerveau, outils[n_outils:], route

    def controle(nom, vrai, *vu):
        controles.append((nom, bool(vrai)))
        details.append(f"{nom.split('.')[0]} : {vu}")

    controle("1. la liste de contrôle de fin_echange.py passe (refus, mercis, pièges)", fin_echange.verifier() == 0)

    c = neuve()
    r = demander(c, "Non, c'est bon.")
    controle("2. « Non, c'est bon. » : « D'accord. », sans cerveau ni outil", r == ("D'accord.", False, [], True), r)
    r = demander(c, "C'est tout ce que je voulais savoir.")
    controle("3. « C'est tout ce que je voulais savoir. » : « D'accord. », sans cerveau ni outil",
             r == ("D'accord.", False, [], True), r)
    r = demander(c, "Merci Ana.")
    controle("4. « Merci Ana. » : « Avec plaisir. », sans cerveau ni outil", r == ("Avec plaisir.", False, [], True), r)
    r1, r2 = demander(c, "OK, merci Ana."), demander(c, "Parfait, merci.")
    controle("4b. « OK, merci Ana. » et « Parfait, merci. » : « Avec plaisir. », sans cerveau (le carnet les laisse passer)",
             r1 == r2 == ("Avec plaisir.", False, [], True), r1, r2)
    r = demander(c, "Non, c'est bon, donne-moi plutôt l'heure.")
    controle("5. piège : « Non, c'est bon, donne-moi plutôt l'heure. » reste une demande, le cerveau est appelé",
             r == (DU_CERVEAU, True, [], False), r)

    c = neuve()
    q1 = demander(c, "Dis-moi quelque chose.", QUESTION_D_ANA)
    r1 = demander(c, "Très bien, merci beaucoup.")
    q2 = demander(c, "Dis-moi quelque chose.", QUESTION_D_ANA)
    r2 = demander(c, "Non, c'est bon.")
    controle("6. après une question d'Ana : « Très bien, merci beaucoup. » part au cerveau ; « Non, c'est bon. » clôt",
             q1[0] == QUESTION_D_ANA and r1 == (DU_CERVEAU, True, [], False) and q2[0] == QUESTION_D_ANA
             and r2 == ("D'accord.", False, [], True), r1, r2)

    c = neuve()
    q = demander(c, "Ouvre le mail.")
    en_attente = c.fiches.en_cours is not None
    r = demander(c, "Non, c'est bon.")
    controle("7. une question posée par une fiche : « Non, c'est bon. » l'abandonne, « D'accord, je laisse. », aucun outil",
             q[0] == "Qu'est-ce que j'ouvre dans la page ?" and en_attente and r == ("D'accord, je laisse.", False, [], True)
             and c.fiches.en_cours is None, q, r)

    c = neuve()
    boite.apprentissage.poser(lambda: "C'est retenu.", "D'accord, je ne retiens rien.", quoi="essai")
    r = demander(c, "Non, c'est bon.")
    controle("8. une question du carnet en attente garde la main : la route ne joue pas",
             r == ("D'accord, je ne retiens rien.", False, [], False), r)

    c = neuve(avec_fiches=False)
    r = demander(c, "Non, c'est bon.")
    controle("9. témoin : sans les fiches (comme avant), « Non, c'est bon. » part au cerveau",
             r == (DU_CERVEAU, True, [], False), r)

    details.append("Pas vérifié ici : le vrai petit cerveau (outils/fiches/mesure_fin_echange.py), l'écoute et la voix.")
    return commun.ecrire_resultat(NOM, controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
