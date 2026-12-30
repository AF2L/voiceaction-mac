#!/usr/bin/env python3
"""Essai : les fiches branchées dans le cerveau d'Ana (comprehension-ana.md, 2026-12-02).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_fiches.py
(Ana doit être fermée. Seul le cerveau est lancé, sur son port d'essai. Deux minutes.)
Ce fichier attend dans outils/fiches/ : outils/fiches/brancher.py le pose dans chef/essais/ avec le crochet, pas avant
(sans le crochet de cerveau.py il échoue, et il ferait échouer la suite des essais).

Le vrai Cerveau (cerveau.py), le vrai carnet, le vrai classeur (fiches.py) et le vrai petit cerveau ; mais les outils
qui agissent sont des doublures qui notent ce qu'on leur demande : rien n'est piloté sur le Mac, rien ne part chez
Claude, aucune musique. Les outils qui donnent un fait (l'heure) sont les vrais.
1. « Ouvre le mail de la banque dans Chrome. » → une fiche : l'outil d'apps, dans Chrome, une seule fois ;
2. « Coupe le micro. » → le micro est coupé (par la route du carnet ou par la fiche), et Ana le dit ;
3. « Demande à Claude de corriger le site monsite. » → aucune fiche (celle de Claude n'est pas branchée : le lancer
   à tort coûte cher) : le chemin d'avant décide, comme avant le branchement ;
4. « Mets une vidéo d'Amixem sur YouTube. » → la route des sites (carnet) passe AVANT les fiches : elles ne sont pas
   consultées, l'outil d'apps est appelé une fois ;
5. « Envoie un mail à Grégoire. » → aucune fiche (c'est le programme qui l'écarte) : ni l'outil d'apps ni Claude ;
5b. « C'est quoi ce bouton ? » → une vraie question : aucune fiche, aucun geste dans une app ;
6. « Quelle heure est-il ? » → les fiches ne sont pas consultées, et Ana donne l'heure comme avant ;
7. le cerveau en panne pendant le choix d'une fiche → la demande continue par le chemin d'avant, sans planter ;
8. sans fiches (comme avant le branchement), « Clique sur le bouton Paramètres. » ne passe par aucune fiche : c'est
   bien le branchement qui agit.
Pas vérifié ici : les vrais gestes (VoiceAction, Claude), la voix, le vrai micro.
"""
import re
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

VRAIS = {"date_et_heure", "jours_avant", "calculer", "pas_encore_branche"}  # donnent un fait, n'agissent pas


def dit_une_heure(dit):
    """L'heure dite en chiffres ou en lettres : « 14 h 05 », « Il est midi trente un », « minuit », « une heure »."""
    return any(c.isdigit() for c in dit) or bool(re.search(r"\b(midi|minuit|heures?)\b", dit, re.I))


def main():
    if commun.vraie_ana_tourne():
        return commun.ecrire_resultat("essai_fiches", [("la vraie Ana ne tourne pas pendant l'essai", False)],
                                      commun.ANA_TOURNE)
    import reglages
    reglages.passer_en_essai()
    import fiches
    import services
    from cerveau import Cerveau
    from journal import Journal
    from outils import Boite, Minuteurs, Resultat

    serveurs = services.Services()
    controles, details = [], []
    try:
        serveurs._lancer("cerveau-essai-fiches", ["llama-server", "-m", str(reglages.CERVEAU_MODELE), "--host",
                                                  reglages.HOTE, "--port", str(reglages.PORT_CERVEAU), "--jinja",
                                                  "--reasoning", "off", "-c", "8192", "--parallel", "1", "-ngl", "99",
                                                  "--no-mmproj"], reglages.PORT_CERVEAU, "/health")
        journal = Journal()
        journal.ecrire("demarrage", essai=True, secondes=0)
        boite = Boite(journal, Minuteurs(journal, lambda _phrase: None))
        vrai_executer, appels, micro = boite.executer, [], []

        def executer(nom, args, tour=None, annoncer=None):
            """Les outils qui agissent sont des doublures : l'appel est noté, rien n'est fait."""
            if nom in VRAIS:
                return vrai_executer(nom, args, tour, annoncer)
            appels.append((nom, dict(args)))
            return Resultat("fait", {"essai": "doublure"}, "C'est fait." if nom == "agir_dans_une_app" else "")

        boite.executer = executer
        boite.gestes = {"micro": micro.append}  # comme lia.py quand le mot de réveil tourne
        cerveau = Cerveau(boite, journal)
        cerveau.fiches = fiches.Classeur()

        def demander(phrase):
            """Rend (ce qu'Ana a dit, les appels d'outils de cette demande, les événements du journal)."""
            n_appels, n_journal, dit = len(appels), len(journal.evenements), []
            cerveau.tour(phrase, dit.append)
            return " ".join(dit), appels[n_appels:], journal.evenements[n_journal:]

        def par_fiche(evenements, nom=None):
            return [e for e in evenements if e["type"] == "fiche" and e.get("sorte") == "fiche"
                    and (nom is None or e.get("fiche") == nom)]

        dit, faits, ev = demander("Ouvre le mail de la banque dans Chrome.")
        controles.append(("1. « Ouvre le mail de la banque dans Chrome. » : une fiche, l'outil d'apps dans Chrome, une fois",
                          faits == [("agir_dans_une_app", {"app": "chrome"})] and len(par_fiche(ev, "ouvrir_element")) == 1
                          and dit == "C'est fait."))
        details.append(f"1 : {dit!r} {faits}")
        dit, faits, ev = demander("Coupe le micro.")
        controles.append(("2. « Coupe le micro. » : le micro est coupé, une seule fois, et Ana le dit",
                          micro == [False] and not faits and "micro" in dit))
        details.append(f"2 : {dit!r} micro={micro}")
        dit, faits, ev = demander("Demande à Claude de corriger le site monsite.")
        controles.append(("3. un travail pour Claude ne passe par aucune fiche : le chemin d'avant décide",
                          not [e for e in ev if e["type"] == "fiche"] and bool(dit)))
        details.append(f"3 : {dit!r} {faits}")
        dit, faits, ev = demander("Mets une vidéo d'Amixem sur YouTube.")
        controles.append(("4. « Mets une vidéo d'Amixem sur YouTube. » : la route des sites passe avant, les fiches ne "
                          "sont pas consultées", faits == [("agir_dans_une_app", {"app": "firefox"})]
                          and not [e for e in ev if e["type"] == "fiche"]))
        details.append(f"4 : {dit!r} {faits}")
        dit, faits, ev = demander("Envoie un mail à Grégoire.")
        controles.append(("5. « Envoie un mail à Grégoire. » : aucune fiche, ni l'outil d'apps ni Claude",
                          not par_fiche(ev) and not [a for a in faits if a[0] in ("agir_dans_une_app", "confier_a_claude")]))
        details.append(f"5 : {dit!r} {faits}")
        dit, faits, ev = demander("C'est quoi ce bouton ?")
        controles.append(("5b. « C'est quoi ce bouton ? » : une vraie question, aucune fiche, aucun geste dans une app",
                          not par_fiche(ev) and not [a for a in faits if a[0] == "agir_dans_une_app"]))
        details.append(f"5b : {dit!r} {faits}")
        dit, faits, ev = demander("Quelle heure est-il ?")
        controles.append(("6. « Quelle heure est-il ? » : les fiches ne sont pas consultées, et Ana donne l'heure",
                          not [e for e in ev if e["type"] == "fiche"] and not faits
                          and any(e["type"] == "outil_execute" and e.get("nom") == "date_et_heure" for e in ev)
                          and dit_une_heure(dit)))
        details.append(f"6 : {dit!r}")

        def en_panne(_messages, _grille):
            raise OSError("le cerveau ne répond pas (essai)")

        bon_demander, cerveau.fiches.demander = cerveau.fiches.demander, en_panne
        dit, faits, ev = demander("Clique sur le bouton Paramètres.")
        cerveau.fiches.demander = bon_demander
        controles.append(("7. le cerveau en panne pendant le choix d'une fiche : la demande continue par le chemin "
                          "d'avant, sans planter", bool(dit) and any(e["type"] == "fiche_en_panne" for e in ev)
                          and not par_fiche(ev)))
        details.append(f"7 : {dit!r} {faits}")
        cerveau.fiches = None
        dit, faits, ev = demander("Clique sur le bouton Paramètres.")
        controles.append(("8. sans fiches (comme avant), « Clique sur le bouton Paramètres. » ne passe par aucune fiche",
                          not [e for e in ev if e["type"] in ("fiche", "fiche_en_panne")] and bool(dit)))
        details.append(f"8 : {dit!r} {faits}")
    finally:
        serveurs.arreter()
    details.append("Pas vérifié ici : les vrais gestes (VoiceAction, Claude), la voix, le vrai micro.")
    return commun.ecrire_resultat("essai_fiches", controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
