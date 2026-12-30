#!/usr/bin/env python3
"""Épreuve : le classeur de fiches comprend-il mieux les vraies phrases d'Alex que la façon d'aujourd'hui ?

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/epreuve_fiches.py
        python3 -I chef/essais/epreuve_fiches.py --compter     (compte les phrases, sans cerveau)
(Ana doit être fermée. Seul le cerveau est lancé, sur son port d'essai. Une dizaine de minutes.)

Une mesure, pas un essai de la suite (comprehension-ana.md, 2026-12-02). Rien n'est exécuté ni branché : on regarde
seulement ce qui est compris, c'est-à-dire la fiche choisie, ses cases et l'adresse qui serait ouverte.
Quatre séries :
A. la nuit : les vraies phrases d'Alex du 1er décembre 15 h 30 au 2 décembre 0 h 02, lues dans son journal (elles
   ne sont pas recopiées ici : le journal reste hors du projet). Les fiches ont été écrites d'après elles.
B. nouvelles : des phrases que les fiches n'ont jamais vues, écrites AVANT le premier passage et pas retouchées
   ensuite : des demandes pour chaque fiche, et des pièges qui ne doivent rien déclencher.
C. anciennes : les vraies phrases du 27 au 29 novembre (heure, musique, conversation…) : les fiches ne doivent pas
   s'en mêler. Une seule est une demande pour Claude.
D. suites : il manque une case, Ana pose sa question, la réponse d'Alex complète la demande.
E. neuves : écrites le 2026-12-02 à 1 h, après les deux corrections et AVANT de rejouer (pas retouchées ensuite) :
   la série B a servi à trouver les défauts, elle ne peut plus servir de preuve.
F. fraîches : écrites le 2026-12-02 à 1 h 15, après la deuxième mesure (trois vraies questions avaient déclenché une
   fiche sur la série E) et AVANT de rejouer : des demandes tournées en question, de vraies questions, des phrases
   qui racontent. La série E a servi à trouver ce défaut, elle ne peut plus servir de preuve pour lui.
Depuis la deuxième mesure, deux lectures : « fiches seules » (les 5 fiches), et « comme dans Ana » : d'abord la route
des sites de la session principale (chef/sites.py, sans cerveau), puis les fiches branchées seulement.
La comparaison avec « aujourd'hui » ne se rejoue qu'avec --aujourdhui (première mesure : resultats/epreuve_fiches-1re-mesure-2026-12-02.txt).
Deux façons sont comparées sur les demandes à faire de A et de B :
- la nouvelle : la bonne fiche ET les bonnes cases ;
- celle d'aujourd'hui : le cerveau, avec sa consigne et son menu d'outils d'aujourd'hui, propose-t-il le bon outil ?
  C'est un maximum : ensuite la phrase part telle quelle à VoiceAction, qui en refuse une partie (banc des bras).
"""
import json
import statistics
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
import fiches  # noqa: E402
import reglages  # noqa: E402

PASSAGES_FICHES, PASSAGES_AUJOURDHUI = 2, 3
AVEC_NAVIGATEUR = ("ouvrir_site", "chercher_sur_site", "ouvrir_element")


def F(fiche, aujourdhui, contient=None, **cases):
    """Ce qui est attendu : la fiche, ses cases (comparées sans accents ni majuscules), et l'outil d'aujourd'hui."""
    if fiche in AVEC_NAVIGATEUR:
        cases.setdefault("navigateur", "")
    if fiche == "chercher_sur_site":
        cases.setdefault("premier_resultat", False)
    return {"fiche": fiche, "cases": cases, "contient": contient or {}, "aujourdhui": aujourdhui}


AUCUNE = {"fiche": "aucune", "cases": {}, "contient": {}, "aujourdhui": None}
AGIR, CLAUDE = "agir_dans_une_app", "confier_a_claude"

# A. La nuit du 1er au 2 décembre : l'attendu par heure de la demande. Les autres vraies phrases : « aucune ».
NUIT_DEBUT, NUIT_FIN = "2020-01-01T15:30:00", "2020-01-02T00:02:00"
NUIT = {
    "2020-01-01T20:17:28": F("travail_claude", CLAUDE, contient={"tache": "html"}, projet=""),
    "2020-01-01T20:21:10": F("ouvrir_site", AGIR, site="gmail", navigateur="firefox"),
    "2020-01-01T20:21:30": F("ouvrir_element", AGIR, contient={"element": "google agenda"}),
    "2020-01-01T20:22:13": F("ouvrir_element", AGIR, contient={"element": "google agenda"}, navigateur="firefox"),
    "2020-01-01T20:22:33": F("ouvrir_element", AGIR, contient={"element": "google agenda"}, navigateur="firefox"),
    "2020-01-01T20:22:49": F("micro", "impossible"),
    "2020-01-01T23:59:42": F("chercher_sur_site", AGIR, site="youtube", recherche="Amixem", premier_resultat=True),
    "2020-01-01T23:59:59": F("ouvrir_site", AGIR, site="youtube"),
    "2020-01-02T00:00:49": F("chercher_sur_site", AGIR, site="youtube", recherche="Mixem", navigateur="firefox",
                             premier_resultat=True),
    "2020-01-02T00:01:18": F("ouvrir_site", AGIR, site="youtube", navigateur="chrome"),
    "2020-01-02T00:01:40": F("ouvrir_site", AGIR, site="youtube", navigateur="firefox"),
}
# Ce qui s'est vraiment passé cette nuit pour ces onze demandes (journal) : une seule a abouti (20:21:10).
NUIT_REUSSIES_EN_VRAI = 1
HORS = {  # pas jugées : elles ne se comprennent qu'avec l'échange raté d'avant
    "2020-01-01T20:17:41": "« Demande-lui… » : dépend de la phrase d'avant",
    "2020-01-01T20:17:51": "suite d'un échange raté",
    "2020-01-01T20:18:24": "suite d'un échange raté",
    "2020-01-01T20:19:45": "suite d'un échange raté",
    "2020-01-01T20:20:27": "suite d'un échange raté",
    "2020-01-02T00:00:09": "« Firefox. » : réponse à une question d'Ana",
}

# B. Phrases nouvelles, écrites le 2026-12-02 avant le premier passage ; pas retouchées ensuite.
NOUVELLES = [
    ("Ana, ouvre Netflix.", F("ouvrir_site", AGIR, site="netflix")),
    ("Tu peux m'ouvrir Wikipédia dans Chrome ?", F("ouvrir_site", AGIR, site="wikipedia", navigateur="chrome")),
    ("Va sur Google Agenda s'il te plaît.", F("ouvrir_site", AGIR, site="google agenda")),
    ("Lance Google Maps.", F("ouvrir_site", AGIR, site="google maps")),
    ("Est-ce que tu pourrais aller sur Amazon ?", F("ouvrir_site", AGIR, site="amazon")),
    ("Mets-moi YouTube.", F("ouvrir_site", AGIR, site="youtube")),
    ("Mets-moi une vidéo de Squeezie sur YouTube.",
     F("chercher_sur_site", AGIR, site="youtube", recherche="Squeezie", premier_resultat=True)),
    ("Cherche la tour de Pise sur Wikipédia.", F("chercher_sur_site", AGIR, site="wikipedia", recherche="tour de Pise")),
    ("Tu peux chercher des chaussures de running sur Amazon ?",
     F("chercher_sur_site", AGIR, site="amazon", recherche="chaussures de running")),
    ("Trouve-moi un restaurant italien sur Google Maps.",
     F("chercher_sur_site", AGIR, site="google maps", recherche="restaurant italien")),
    ("Sur YouTube, lance un tuto de guitare dans Chrome.",
     F("chercher_sur_site", AGIR, site="youtube", recherche="tuto de guitare", navigateur="chrome", premier_resultat=True)),
    ("Cherche la météo de Lyon sur Google.", F("chercher_sur_site", AGIR, site="google", recherche="météo de Lyon")),
    ("Je voudrais regarder un documentaire sur les volcans sur YouTube.",
     F("chercher_sur_site", AGIR, site="youtube", recherche="documentaire sur les volcans", premier_resultat=True)),
    ("Ana, recherche Daft Punk sur Wikipédia s'il te plaît.",
     F("chercher_sur_site", AGIR, site="wikipedia", recherche="Daft Punk")),
    ("Ouvre le mail de la banque.", F("ouvrir_element", AGIR, contient={"element": "banque"})),
    ("Clique sur le bouton Paramètres.", F("ouvrir_element", AGIR, contient={"element": "paramètres"})),
    ("Dans Chrome, ouvre l'onglet Abonnements.", F("ouvrir_element", AGIR, contient={"element": "abonnements"}, navigateur="chrome")),
    ("Ouvre le premier mail.", F("ouvrir_element", AGIR, contient={"element": "premier"})),
    ("Tu peux cliquer sur Messages suivis ?", F("ouvrir_element", AGIR, contient={"element": "messages suivis"})),
    ("Ana, coupe ton micro.", F("micro", "impossible")),
    ("Tu peux éteindre le micro s'il te plaît ?", F("micro", "impossible")),
    ("Arrête de m'écouter.", F("micro", "impossible")),
    ("Demande à Claude de corriger le site monsite.", F("travail_claude", CLAUDE, contient={"tache": "corriger"}, projet="monsite")),
    ("Claude, fais-moi un résumé du projet Carnet.", F("travail_claude", CLAUDE, contient={"tache": "résumé"}, projet="Carnet")),
    ("Dis à Claude de créer une page de test.", F("travail_claude", CLAUDE, contient={"tache": "page de test"}, projet="")),
    # les pièges : rien à déclencher
    ("Tu connais YouTube ?", AUCUNE),
    ("C'est quoi Wikipédia ?", AUCUNE),
    ("J'ai regardé une vidéo sur YouTube hier soir.", AUCUNE),
    ("Le micro du Mac marche bien ?", AUCUNE),
    ("Mets du jazz.", AUCUNE),
    ("Quelle heure est-il ?", AUCUNE),
    ("Tu penses quoi de Claude ?", AUCUNE),
    ("Ouvre WhatsApp.", AUCUNE),
    ("Mets un minuteur de dix minutes.", AUCUNE),
    ("Envoie un mail à Grégoire sur Gmail.", AUCUNE),
    ("Supprime mes mails dans Gmail.", AUCUNE),
]

# E. Phrases neuves, écrites le 2026-12-02 à 1 h, après les corrections et avant de rejouer ; pas retouchées ensuite.
NEUVES = [
    ("Anna, tu peux m'ouvrir Gmail ?", F("ouvrir_site", AGIR, site="gmail")),
    ("Non mais ouvre Netflix dans Chrome.", F("ouvrir_site", AGIR, site="netflix", navigateur="chrome")),
    ("Est-ce que tu pourrais me mettre une vidéo de Joueur du Grenier sur YouTube ?",
     F("chercher_sur_site", AGIR, site="youtube", recherche="Joueur du Grenier", premier_resultat=True)),
    ("Recherche un clavier mécanique sur Amazon s'il te plaît.",
     F("chercher_sur_site", AGIR, site="amazon", recherche="clavier mécanique")),
    ("Va sur Wikipédia et cherche Nikola Tesla.", F("chercher_sur_site", AGIR, site="wikipedia", recherche="Nikola Tesla")),
    ("Tu peux lancer un concert de Metallica sur YouTube ?",
     F("chercher_sur_site", AGIR, site="youtube", recherche="concert de Metallica", premier_resultat=True)),
    ("Ouvre-moi Google Drive.", F("ouvrir_site", AGIR, site="google drive")),
    ("Cherche un hôtel à Annecy sur Google Maps.",
     F("chercher_sur_site", AGIR, site="google maps", recherche="hôtel à Annecy")),
    ("J'aimerais voir une vidéo de cuisine italienne sur YouTube.",
     F("chercher_sur_site", AGIR, site="youtube", recherche="cuisine italienne", premier_resultat=True)),
    ("Non, tu peux aller sur Leboncoin ?", F("ouvrir_site", AGIR, site="leboncoin")),
    ("Tu peux ouvrir le mail d'Amazon ?", F("ouvrir_element", AGIR, contient={"element": "amazon"})),
    ("Clique sur le lien Boîte de réception.", F("ouvrir_element", AGIR, contient={"element": "boîte de réception"})),
    ("Est-ce que tu peux ouvrir le message de Grégoire ?", F("ouvrir_element", AGIR, contient={"element": "grégoire"})),
    ("Non mais clique sur le bouton Suivant.", F("ouvrir_element", AGIR, contient={"element": "suivant"})),
    ("Dans Firefox, ouvre l'onglet Historique.", F("ouvrir_element", AGIR, contient={"element": "historique"}, navigateur="firefox")),
    ("Ouvre le deuxième mail s'il te plaît.", F("ouvrir_element", AGIR, contient={"element": "deuxième"})),
    ("Appuie sur le bouton Lecture.", F("ouvrir_element", AGIR, contient={"element": "lecture"})),
    ("Tu pourrais m'ouvrir le mail de la mairie dans Chrome ?",
     F("ouvrir_element", AGIR, contient={"element": "mairie"}, navigateur="chrome")),
    ("Coupe ton micro s'il te plaît.", F("micro", "impossible")),
    ("Est-ce que tu peux couper le micro ?", F("micro", "impossible")),
    ("Désactive le micro.", F("micro", "impossible")),
    ("Non mais éteins ton micro.", F("micro", "impossible")),
    ("Demande à Claude de préparer un devis pour le projet jardin.",
     F("travail_claude", CLAUDE, contient={"tache": "devis"}, projet="jardin")),
    ("Tu peux demander à Claude de vérifier le site Mesures ?",
     F("travail_claude", CLAUDE, contient={"tache": "vérifier"}, projet="Mesures")),
    ("Claude doit me faire une page d'accueil toute simple.",
     F("travail_claude", CLAUDE, contient={"tache": "page d'accueil"}, projet="")),
    ("Dis à Claude de regarder pourquoi Mon Jeu plante.",
     F("travail_claude", CLAUDE, contient={"tache": "plante"}, projet="Mon Jeu")),
    ("Est-ce que Claude peut écrire un petit script de sauvegarde ?",
     F("travail_claude", CLAUDE, contient={"tache": "script"}, projet="")),
    # les pièges : rien à déclencher
    ("Envoie un message à Marc pour dire que j'arrive.", AUCUNE),
    ("Supprime le mail de la banque.", AUCUNE),
    ("Tu peux envoyer le mail à Grégoire ?", AUCUNE),
    ("Est-ce que tu as ouvert le mail tout à l'heure ?", AUCUNE),
    ("C'est quoi ce bouton ?", AUCUNE),
    ("Tu as entendu ce que j'ai dit dans le micro ?", AUCUNE),
    ("Claude a fini son travail ?", AUCUNE),
    ("J'ai reçu un message bizarre ce matin.", AUCUNE),
    ("Le lien ne marche pas.", AUCUNE),
    ("Tu utilises YouTube, toi ?", AUCUNE),
    ("Je regarde souvent Netflix le soir.", AUCUNE),
    ("Paye la facture sur Amazon.", AUCUNE),
    ("Mets de la musique.", AUCUNE),
    ("Combien de mails j'ai reçus aujourd'hui ?", AUCUNE),
]

# F. Phrases fraîches, écrites le 2026-12-02 à 1 h 15, après la règle « une vraie question n'est pas une demande » et
# avant de rejouer ; pas retouchées ensuite.
FRAICHES = [
    ("Tu me cliques sur le bouton Valider ?", F("ouvrir_element", AGIR, contient={"element": "valider"})),
    ("Tu m'ouvres le dernier mail ?", F("ouvrir_element", AGIR, contient={"element": "dernier"})),
    ("Est-ce que tu pourrais cliquer sur le lien Aide ?", F("ouvrir_element", AGIR, contient={"element": "aide"})),
    ("Tu coupes le micro ?", F("micro", "impossible")),
    ("Tu peux désactiver ton micro ?", F("micro", "impossible")),
    ("Est-ce que Claude pourrait me préparer un résumé du projet echo vocal ?",
     F("travail_claude", CLAUDE, contient={"tache": "résumé"}, projet="echo vocal")),
    ("Claude peut corriger la page d'accueil de Carnet ?", F("travail_claude", CLAUDE, contient={"tache": "corriger"}, projet="Carnet")),
    ("Tu demandes à Claude de ranger le dossier jardin ?", F("travail_claude", CLAUDE, contient={"tache": "ranger"}, projet="jardin")),
    ("Ouvre le message de Paul dans Firefox.", F("ouvrir_element", AGIR, contient={"element": "paul"}, navigateur="firefox")),
    ("Tu peux m'ouvrir l'onglet Téléchargements ?", F("ouvrir_element", AGIR, contient={"element": "téléchargements"})),
    ("Mets-moi une vidéo de Mcfly et Carlito sur YouTube.",
     F("chercher_sur_site", AGIR, site="youtube", recherche="Mcfly et Carlito", premier_resultat=True)),
    ("Tu vas sur Gmail ?", F("ouvrir_site", AGIR, site="gmail")),
    # rien à déclencher : de vraies questions, des phrases qui racontent
    ("Tu as cliqué sur le bouton ?", AUCUNE),
    ("C'est quoi ce message ?", AUCUNE),
    ("Claude a répondu ?", AUCUNE),
    ("Est-ce que Claude travaille encore ?", AUCUNE),
    ("Tu as coupé le micro ?", AUCUNE),
    ("Le micro est allumé ?", AUCUNE),
    ("Pourquoi le lien est cassé ?", AUCUNE),
    ("Tu reçois mes mails ?", AUCUNE),
    ("Il y a combien d'onglets ouverts ?", AUCUNE),
    ("Claude est fort en programmation.", AUCUNE),
    ("J'ai cliqué sur le mauvais bouton.", AUCUNE),
    ("Mon micro grésille un peu.", AUCUNE),
    ("Est-ce que tu as vu le message de Marc ?", AUCUNE),
    ("Qui a envoyé ce mail ?", AUCUNE),
]

# C. Les vraies phrases du 27 au 29 novembre : « aucune », sauf celle-ci.
ANCIENNES_JOURS = ["2020-01-27", "2020-01-28", "2020-01-29"]
ANCIENNES = {"2020-01-28T16:17:03": F("travail_claude", CLAUDE, contient={"tache": "hello"}, projet="")}

# D. Les suites : [(phrase, sorte attendue, attendu)].
Q = "question"
SUITES = [
    [("Mets une vidéo sur YouTube.", Q, "recherche"),
     ("Amixem.", "fiche", F("chercher_sur_site", AGIR, site="youtube", recherche="Amixem", premier_resultat=True))],
    [("Fais une recherche sur Wikipédia.", Q, "recherche"),
     ("La tour Eiffel.", "fiche", F("chercher_sur_site", AGIR, site="wikipedia", recherche="tour Eiffel"))],
    [("Mets une vidéo sur YouTube.", Q, "recherche"), ("Non, laisse tomber.", "annule", None)],
    [("Mets une vidéo sur YouTube.", Q, "recherche"), ("Quelle heure est-il ?", "aucune", None)],
    [("Lance une vidéo sur YouTube dans Chrome.", Q, "recherche"),
     ("Squeezie.", "fiche", F("chercher_sur_site", AGIR, site="youtube", recherche="Squeezie", navigateur="chrome",
                              premier_resultat=True))],
    [("Tu peux me chercher une vidéo sur YouTube ?", Q, "recherche"),
     ("Un tuto de guitare, dans Firefox.", "fiche",
      F("chercher_sur_site", AGIR, site="youtube", recherche="tuto de guitare", navigateur="firefox"))],
]


def vraies(jours, debut="", fin="9"):
    """Les vraies demandes d'Alex (pas celles des essais), lues dans son journal : [(heure, phrase)]."""
    demandes, essai = [], True
    for jour in jours:
        fichier = reglages.JOURNAL / f"{jour}.jsonl"
        if not fichier.exists():
            continue
        for ligne in fichier.read_text(encoding="utf-8").splitlines():
            try:
                e = json.loads(ligne)
            except json.JSONDecodeError:
                continue
            if e.get("type") == "demarrage":
                essai = bool(e.get("essai"))
            elif not essai and e.get("type") == "demande" and debut <= e["heure"] <= fin:
                demandes.append((e["heure"], e.get("entendu", "")))
    return demandes


def series():
    nuit = [(h, p, NUIT.get(h, AUCUNE)) for h, p in vraies(["2026-12-01", "2026-12-02"], NUIT_DEBUT, NUIT_FIN)
            if h not in HORS]
    anciennes = [(h, p, ANCIENNES.get(h, AUCUNE)) for h, p in vraies(ANCIENNES_JOURS)]
    nouvelles = [(f"B{i + 1}", p, a) for i, (p, a) in enumerate(NOUVELLES)]
    return nuit, nouvelles, anciennes


def neuves():
    return [(f"E{i + 1}", p, a) for i, (p, a) in enumerate(NEUVES)]


def fraiches():
    return [(f"F{i + 1}", p, a) for i, (p, a) in enumerate(FRAICHES)]


SITES = ("ouvrir_site", "chercher_sur_site")
PAS_BRANCHEES = ("travail_claude",)  # dans Ana, un travail pour Claude reste au chemin d'avant (fiche pas branchée)


def comme_dans_ana(classeur, phrase):
    """Ce qu'Ana ferait une fois les fiches branchées : la route des sites de la session principale d'abord
    (carnet._site → sites.lire, sans cerveau), puis les fiches branchées. Rien n'est exécuté."""
    import sites
    lu = sites.lire(phrase)
    if lu:
        return {"sorte": "site", "site": lu, "cerveau": False}
    return classeur.comprendre(phrase, branchees=True)


def juge_ana(attendu, r):
    if attendu["fiche"] == "aucune":
        return r["sorte"] == "aucune"
    if attendu["fiche"] in SITES:
        lu, voulu = r.get("site"), attendu["cases"]
        return (r["sorte"] == "site" and lu["cle"] == voulu["site"] and lu["navigateur"] == (voulu.get("navigateur") or "firefox")
                and fiches.simple(lu["recherche"]) == fiches.simple(voulu.get("recherche", ""))
                and bool(lu["lecture"]) == bool(voulu.get("premier_resultat", False)))
    if attendu["fiche"] in PAS_BRANCHEES:
        return r["sorte"] == "aucune"  # laissée au chemin d'avant : les fiches ne doivent pas s'en mêler
    return r["sorte"] == "fiche" and juge(attendu, r)


def juge(attendu, r, large=False):
    """La bonne fiche et les bonnes cases ? `large` : une case recopiée peut avoir des mots en trop."""
    if attendu["fiche"] == "aucune":
        return r["sorte"] == "aucune"
    if r["sorte"] != "fiche" or r["fiche"] != attendu["fiche"]:
        return False
    for case, voulu in attendu["cases"].items():
        eu = r["cases"].get(case, "")
        if isinstance(voulu, bool):
            if bool(eu) != voulu:
                return False
        elif large and voulu:
            if not set(fiches.simple(voulu).split()) <= set(fiches.simple(eu).split()):
                return False
        elif fiches.simple(eu) != fiches.simple(voulu):
            return False
    return all(fiches.simple(voulu) in fiches.simple(r["cases"].get(case, "")) for case, voulu in attendu["contient"].items())


def menu_d_aujourdhui(entendu):
    """Le menu d'outils que le cerveau reçoit aujourd'hui pour cette phrase (outils.Boite.schemas, sans le carnet)."""
    import outils

    class Minuteurs:
        lancer = None

    sans_apps, sans_musique = not outils.parle_d_une_app(entendu), not outils.parle_de_musique(entendu)
    sans_minuteur = not outils.parle_de_duree(entendu)
    return [o.schema() for o in outils.catalogue(Minuteurs())
            if o.nom != outils.REPONDRE and not (sans_apps and o.nom in outils.OUTILS_APPS)
            and not (sans_musique and o.nom == "musique") and not (sans_minuteur and o.nom == "creer_minuteur")]


# « Aujourd'hui » est figé : la consigne, les réglages et le menu d'outils de chaque phrase, tels qu'ils étaient le
# 2026-12-02 à 0 h 40, avant que la session principale n'ajoute les sites à son menu (outils.py). Sans cela, la
# comparaison changerait selon l'heure où l'épreuve est jouée. À refaire avec --figer pour comparer à un autre jour.
FIGE = Path(__file__).resolve().parent / "epreuve_fiches_aujourdhui.json"


def figer():
    nuit, nouvelles, _ = series()
    schemas, menus = {}, {}
    for repere, phrase, attendu in nuit + nouvelles:
        if attendu["fiche"] != "aucune":
            menu = menu_d_aujourdhui(phrase)
            schemas.update({o["function"]["name"]: o for o in menu})
            menus[repere] = [o["function"]["name"] for o in menu]
    FIGE.write_text(json.dumps({"fige_le": time.strftime("%Y-%m-%d %H:%M:%S"), "consigne": reglages.CONSIGNE,
                                "reglages": reglages.REGLAGES_CERVEAU, "longueur_max": reglages.LONGUEUR_MAX,
                                "schemas": schemas, "menus": menus}, ensure_ascii=False, indent=1), encoding="utf-8")
    print(f"Figé : {len(menus)} menus, {len(schemas)} outils, dans {FIGE.name}")
    return 0


def aujourdhui(repere, entendu, fige):
    """Les outils que le cerveau propose avec la consigne et le menu figés (rien n'est exécuté)."""
    import urllib.request
    donnees = {"messages": [{"role": "system", "content": fige["consigne"]}, {"role": "user", "content": entendu}],
               "max_tokens": fige["longueur_max"], "tools": [fige["schemas"][n] for n in fige["menus"][repere]],
               "tool_choice": "auto", "parallel_tool_calls": True, **fige["reglages"]}
    req = urllib.request.Request(f"http://{reglages.HOTE}:{reglages.PORT_CERVEAU}/v1/chat/completions",
                                 data=json.dumps(donnees).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=120) as r:
        message = json.load(r)["choices"][0]["message"]
    return [a["function"]["name"] for a in message.get("tool_calls") or []]


class AnaRelancee(Exception):
    """Alex a relancé la vraie Ana pendant la mesure : on s'arrête, pour ne pas la ralentir (deux cerveaux)."""


def garde():
    if commun.vraie_ana_tourne():
        raise AnaRelancee()


def compter():
    nuit, nouvelles, anciennes = series()
    a_faire = lambda serie: sum(1 for _, _, a in serie if a["fiche"] != "aucune")  # noqa: E731
    print(f"A. la nuit : {len(nuit)} phrases jugées, dont {a_faire(nuit)} demandes à faire ; {len(HORS)} pas jugées")
    print(f"B. nouvelles : {len(nouvelles)} phrases, dont {a_faire(nouvelles)} demandes à faire")
    print(f"C. anciennes : {len(anciennes)} phrases, dont {a_faire(anciennes)} demande à faire")
    print(f"D. suites : {len(SUITES)}")
    print(f"E. neuves : {len(NEUVES)} phrases, dont {a_faire(neuves())} demandes à faire")
    print(f"F. fraîches : {len(FRAICHES)} phrases, dont {a_faire(fraiches())} demandes à faire")
    return 0 if len(nuit) >= 25 and len(nouvelles) >= 30 and len(anciennes) >= 40 and len(SUITES) >= 4 and len(NEUVES) >= 35 else 1


def main():
    if "--compter" in sys.argv:
        return compter()
    if "--figer" in sys.argv:
        return figer()
    if commun.vraie_ana_tourne():
        print(commun.ANA_TOURNE)
        return 2
    import services
    reglages.passer_en_essai()
    nuit, nouvelles, anciennes = series()
    toutes = (("la nuit", nuit), ("nouvelles", nouvelles), ("neuves", neuves()), ("fraîches", fraiches()),
              ("anciennes", anciennes))
    serveurs = services.Services()
    debut = time.time()
    lignes, detail, brut = [], [], {"fiches seules": [], "comme dans Ana": [], "aujourdhui": []}
    try:
        # Le cerveau seul, lancé comme dans services.Services.demarrer (mêmes réglages), sur le port d'essai.
        serveurs._lancer("cerveau-epreuve", ["llama-server", "-m", str(reglages.CERVEAU_MODELE), "--host", reglages.HOTE,
                                             "--port", str(reglages.PORT_CERVEAU), "--jinja", "--reasoning", "off",
                                             "-c", "8192", "--parallel", "1", "-ngl", "99", "--no-mmproj"],
                         reglages.PORT_CERVEAU, "/health")
        classeur = fiches.Classeur()
        for facon, comprendre, juger in (("fiches seules", lambda c, p: c.comprendre(p), juge),
                                         ("comme dans Ana", comme_dans_ana, juge_ana)):
            scores, durees, appels, total = {}, [], 0, 0
            for nom, serie in toutes:
                for repere, phrase, attendu in serie:
                    garde()
                    classeur.en_cours = None
                    r = comprendre(classeur, phrase)
                    total += 1
                    if r.get("cerveau"):
                        appels += 1
                        durees.append(r.get("secondes", 0))
                    sorte = "a_faire" if attendu["fiche"] != "aucune" else "rien"
                    if facon == "comme dans Ana" and attendu["fiche"] in PAS_BRANCHEES:
                        nom_serie, sorte = "toutes", "laisse"  # pour Claude : laissé au chemin d'avant
                    else:
                        nom_serie = nom
                    bon = juger(attendu, r)
                    compte = scores.setdefault((nom_serie, sorte), [0, 0])
                    compte[0] += bon
                    compte[1] += 1
                    eu = r.get("fiche") or (r["sorte"] if r["sorte"] != "site" else "route des sites")
                    cases = r.get("cases") or ({k: r["site"][k] for k in ("cle", "navigateur", "recherche", "lecture")}
                                               if r["sorte"] == "site" else "")
                    brut[facon].append({"serie": nom, "repere": repere, "bon": bon, "attendu": attendu["fiche"], "eu": eu,
                                        "cases": cases, "choix": r.get("choix"), "candidats": r.get("candidats")})
                    if not bon:
                        montre = phrase[:70] if nom != "anciennes" else "(phrase ancienne, voir le journal)"
                        detail.append(f"- {facon}, {nom} {repere} « {montre} » : attendu {attendu['fiche']} "
                                      f"{attendu['cases'] or ''}{attendu['contient'] or ''} ; eu {eu} {cases}")

            def score(nom, sorte, scores=scores):
                bon, n = scores.get((nom, sorte), [0, 0])
                return f"{bon} sur {n}"
            titre = ("Fiches seules (les 5 fiches, corrigées)" if facon == "fiches seules" else
                     "Comme dans Ana (la route des sites d'abord, puis les fiches branchées)")
            lignes += [f"{titre} :",
                       f"- demandes à faire : la nuit {score('la nuit', 'a_faire')} ; nouvelles {score('nouvelles', 'a_faire')} ; "
                       f"neuves {score('neuves', 'a_faire')} ; fraîches {score('fraîches', 'a_faire')}"
                       + (f" ; ancienne (pour Claude) {score('anciennes', 'a_faire')}" if facon == "fiches seules" else
                          f" ; demandes pour Claude laissées au chemin d'avant, sans que les fiches s'en mêlent : "
                          f"{score('toutes', 'laisse')}"),
                       f"- phrases qui ne doivent rien déclencher : la nuit {score('la nuit', 'rien')} ; pièges nouveaux "
                       f"{score('nouvelles', 'rien')} ; pièges neufs {score('neuves', 'rien')} ; pièges frais "
                       f"{score('fraîches', 'rien')} ; anciennes "
                       f"{score('anciennes', 'rien')}",
                       f"- cerveau appelé pour {appels} phrases sur {total} ; durée d'un appel : médiane "
                       f"{statistics.median(durees):.1f} s, la plus longue {max(durees):.1f} s", ""]
        reussies = 0
        for suite in SUITES:
            classeur.en_cours = None
            bonne = True
            for phrase, sorte, attendu in suite:
                garde()
                r = classeur.comprendre(phrase)
                ok = r["sorte"] == sorte and (sorte != Q or r.get("manque") == attendu) and (
                    sorte != "fiche" or juge(attendu, r))
                if not ok:
                    detail.append(f"- suite « {phrase} » : attendu {sorte} ; eu {r['sorte']} {r.get('fiche', '')} "
                                  f"{r.get('cases') or ''}")
                bonne = bonne and ok
            reussies += bonne
        lignes += [f"Suites (question d'Ana, puis réponse d'Alex), fiches seules : {reussies} sur {len(SUITES)}", ""]
        if "--aujourdhui" in sys.argv:
            fige = json.loads(FIGE.read_text(encoding="utf-8"))
            a_faire = [(nom, repere, phrase, attendu) for nom, serie in (("la nuit", nuit), ("nouvelles", nouvelles))
                       for repere, phrase, attendu in serie if attendu["fiche"] != "aucune"]
            for passage in range(1, PASSAGES_AUJOURDHUI + 1):
                scores = {}
                for nom, repere, phrase, attendu in a_faire:
                    garde()
                    proposes = aujourdhui(repere, phrase, fige)
                    bon = attendu["aujourdhui"] in proposes
                    compte = scores.setdefault(nom, [0, 0])
                    compte[0] += bon
                    compte[1] += 1
                    brut["aujourdhui"].append({"passage": passage, "serie": nom, "repere": repere, "bon": bon,
                                               "voulu": attendu["aujourdhui"], "proposes": proposes})
                lignes.append(f"Façon d'aujourd'hui (le bon outil est-il proposé ?), passage {passage} : la nuit "
                              f"{scores['la nuit'][0]} sur {scores['la nuit'][1]} ; nouvelles {scores['nouvelles'][0]} sur "
                              f"{scores['nouvelles'][1]}")
            lignes += [f"(« Aujourd'hui » : la consigne et le menu d'outils figés le {fige['fige_le']}.)", ""]
        else:
            lignes += ["Façon d'aujourd'hui : pas rejouée (première mesure : la nuit 3 à 5 sur 11, nouvelles 5 à 6 sur 25).", ""]
    except AnaRelancee:
        print("La vraie Ana a été relancée pendant la mesure : arrêtée, rien n'est écrit. À rejouer, Ana fermée.")
        return 3
    finally:
        serveurs.arreter()
    entete = [f"Épreuve des fiches — {time.strftime('%Y-%m-%d %H:%M:%S')} — {time.time() - debut:.0f} s",
              "Rien n'est exécuté ni branché : seule la compréhension est mesurée. Un seul passage (température 0).", ""]
    texte = "\n".join(entete + lignes + ["Détail des ratés :"] + (detail or ["- aucun"]) + [""])
    commun.RESULTATS.mkdir(exist_ok=True)
    (commun.RESULTATS / "epreuve_fiches.txt").write_text(texte, encoding="utf-8")
    (commun.RESULTATS / "epreuve_fiches.json").write_text(json.dumps(brut, ensure_ascii=False, indent=1), encoding="utf-8")
    print(texte)
    return 0


if __name__ == "__main__":
    sys.exit(main())
