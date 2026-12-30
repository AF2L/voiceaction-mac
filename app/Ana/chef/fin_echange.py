#!/usr/bin/env python3
"""Les phrases qui ne demandent rien : « Non, c'est bon. », « C'est tout ce que je voulais savoir. », « Merci. »
(session « écran », 2026-12-03 ; demande d'Alex : « Oui, corrige »).

Le défaut, lu dans le journal de la vraie Ana le 2026-12-03 : à « Non, c'est bon. » (0 h 29), le petit cerveau a
appelé l'horloge et donné la date et l'heure ; à « C'est tout ce que je voulais savoir. » (0 h 31), l'heure et les
jours avant Noël. Une phrase qui ne demande rien n'a pas à passer par lui : c'est le PROGRAMME qui la reconnaît et qui
répond, court, sans aucun outil (même partage que pour « non » et « oui » dits seuls, dans carnet.py).

Règles :
- la phrase ENTIÈRE doit être faite de formules de la liste fermée FORMULES. Un mot de plus, et elle n'est pas
  reconnue : « Non, c'est bon, donne-moi plutôt l'heure. » reste une demande, pour le cerveau ;
- une question (« C'est tout ? », « Ça va ? ») n'est jamais une fin d'échange ;
- deux familles. Le refus (« non… », « rien », « laisse tomber », « c'est tout », « pas besoin », « ça ira ») clôt
  toujours. Le merci et l'approbation (« merci », « parfait », « très bien ») ne closent que si Ana ne vient pas de
  poser une question : après « Tu veux que je … ? », « Très bien, merci » est un oui, et c'est au cerveau de le lire ;
- « ça va » tout seul n'est pas une fin d'échange (c'est aussi une façon de demander des nouvelles) : il faut un
  « non » ou un « merci » avec lui.
Ici, rien n'est exécuté : `lire` rend seulement la famille et la phrase à dire. Branché dans fiches.Classeur.traiter.
Usage : python3 -I chef/fin_echange.py --verifier
"""
import re
import sys
import time
import unicodedata

MOTS_MAX = 12          # une fin d'échange est courte
DELAI_QUESTION = 120   # secondes pendant lesquelles la question d'Ana attend encore sa réponse (comme carnet.py)
NOMS = {"ana", "anna", "lia"}
DIRE_REFUS, DIRE_MERCI = "D'accord.", "Avec plaisir."
# Formules écrites comme `simple` les rend : minuscules, sans accent ni ponctuation.
FORMULES = {
    "liaison": ["bon", "ben", "bah", "alors", "voila", "eh bien", "et bien", "ah", "oh", "euh", "bref", "ecoute",
                "enfin", "mais", "et"],
    "non": ["non", "nan", "no", "nope"],
    "refus": [r"c est (?:tout )?bon(?: comme ca| pour moi| pour l instant| pour le moment)?",
              r"ca ira(?: comme ca| tres bien| bien)?", "ca va aller", r"ca suffit(?: comme ca)?", "ca suffira",
              r"c est tout(?: ce que je voulais(?: savoir| dire| te dire| demander| te demander)?| ce qu il me fallait"
              r"| ce dont j avais besoin| pour (?:moi|l instant|le moment|aujourd hui|ce soir|ce matin|cette nuit"
              r"|cette fois|maintenant))?",
              r"rien(?: du tout| d autre| de plus| de special)?",
              r"laisse(?: tomber| ca)?",
              r"(?:c est |ce n est )?pas (?:besoin|la peine|necessaire)", "pas maintenant",
              r"pas pour (?:l instant|le moment)", "plus tard", "une autre fois",
              r"(?:je n ai|j ai) (?:plus )?besoin de rien(?: d autre)?", r"je (?:ne )?veux rien(?: d autre)?",
              r"(?:je n ai|j ai) pas besoin"],
    "cava": [r"ca va(?: bien| tres bien)?"],
    "merci": [r"merci(?: beaucoup| bien| a toi| pour tout| infiniment| encore)?", r"je te remercie(?: beaucoup)?",
              "c est gentil", r"(?:tu es|t es) gentille"],
    "bien": ["parfait", "c est parfait", "super", "genial", "nickel", "impeccable", "tres bien", "top", "cool", "ok",
             "okay", "d accord", "ca marche", "entendu", "bien recu", "c est note", "bien", "oui", "ouais"],
}
_FORMULES = [(famille, re.compile(rf"(?:{f})(?= |$)")) for famille, liste in FORMULES.items() for f in liste]


def simple(texte):
    """Minuscules, sans accents ni ponctuation : « Non, c'est bon ! » → « non c est bon »."""
    t = unicodedata.normalize("NFD", str(texte).lower().replace("œ", "oe"))
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    return " ".join(re.sub(r"[^a-z0-9]+", " ", t).split())


def familles(phrase):
    """Les familles des formules qui composent TOUTE la phrase, dans l'ordre ; None s'il reste un seul autre mot."""
    mots = [m for m in simple(phrase).split() if m not in NOMS]
    if not mots or len(mots) > MOTS_MAX:
        return None
    texte, i, vues = " ".join(mots), 0, []
    while i < len(texte):
        trouvees = [(m.end(), famille) for famille, motif in _FORMULES if (m := motif.match(texte, i))]
        if not trouvees:
            return None
        fin, famille = max(trouvees)  # la formule la plus longue : « bien reçu » avant « bien »
        vues.append(famille)
        i = fin + 1
    return vues


def lire(phrase, apres_question=False):
    """{"famille": "refus" | "merci", "dire": …} si la phrase ne demande rien, sinon None.
    `apres_question` : Ana vient de poser une question (un merci ou une approbation est alors une réponse)."""
    if str(phrase).rstrip(" \"'»)").endswith("?"):
        return None
    vues = familles(phrase)
    if not vues or set(vues) <= {"liaison"}:
        return None
    if "cava" in vues and not {"non", "merci"} & set(vues):
        return None
    if {"non", "refus"} & set(vues):
        if apres_question and "bien" in vues and "non" not in vues:
            return None  # « Oui, c'est bon. » après une question d'Ana : c'est peut-être un oui
        return {"famille": "refus", "dire": DIRE_REFUS}
    if apres_question:
        return None
    return {"famille": "merci", "dire": DIRE_MERCI if "merci" in vues else DIRE_REFUS}


def vient_de_demander(journal, maintenant=None):
    """Ana vient-elle de poser une question ? Lu dans le journal de cette session : sa dernière réponse finit par
    « ? » et date de moins de deux minutes. (La demande en cours est déjà au journal, pas encore sa réponse.)"""
    for e in reversed(list(getattr(journal, "evenements", None) or [])):
        if e.get("type") != "reponse":
            continue
        if not str(e.get("texte", "")).rstrip(" \"'»)").endswith("?"):
            return False
        try:
            age = (maintenant or time.time()) - time.mktime(time.strptime(e.get("heure", ""), "%Y-%m-%dT%H:%M:%S"))
        except (ValueError, OverflowError):
            return True  # heure illisible : on garde la question pour bonne
        return age <= DELAI_QUESTION
    return False


def verifier():
    """Les listes de contrôle, sans cerveau ni journal. Rend 0 si tout est bon."""
    refus = ["Non, c'est bon.", "C'est tout ce que je voulais savoir.", "Non, rien, laisse tomber.", "Non, ça ira.",
             "C'est tout pour ce soir.", "Non, pas besoin.", "Non non, c'est bon, merci.", "Rien d'autre, merci Ana.",
             "C'est tout, merci.", "C'est bon, merci.", "Non merci, ça va.", "Ana, laisse tomber.", "Rien.",
             "Bon, c'est tout pour moi.", "Non, ce n'est pas la peine."]
    mercis = ["Merci.", "Très bien, merci beaucoup.", "Parfait, merci.", "Merci Ana.", "Super, merci beaucoup.",
              "Ça va, merci."]
    pieges = ["Non, c'est bon, donne-moi plutôt l'heure.", "Merci, et il est quelle heure ?", "C'est tout ?", "Ça va ?",
              "C'est tout ce que je voulais savoir sur Noël, il reste combien de jours ?", "Ça va.", "Ça va bien.",
              "Non, mets plutôt un minuteur de cinq minutes.", "C'est bon, tu peux couper le micro.",
              "Rien ne marche sur YouTube.", "Merci de me dire quel jour on est.", "Bon alors.", "Ana ?", "",
              "Laisse tomber la musique, mets une vidéo de cuisine sur YouTube.", "Non, pas ça.",
              "C'est bon pour moi, lance un minuteur de trois minutes.", "Mets la musique.", "Quelle heure est-il ?",
              "Merci pour la musique.", "Laisse la musique.", "Rien que pour voir, ouvre YouTube."]
    controles = [
        ("chaque refus est reconnu, même après une question d'Ana",
         all((lire(p, q) or {}).get("famille") == "refus" for p in refus for q in (False, True))),
        ("chaque merci est reconnu quand Ana n'a rien demandé", all((lire(p) or {}).get("famille") == "merci" for p in mercis)),
        ("après une question d'Ana, un merci ou une approbation reste pour le cerveau",
         all(lire(p, True) is None for p in mercis if "non" not in simple(p).split())),
        ("aucune phrase piège n'est prise", all(lire(p, q) is None for p in pieges for q in (False, True))),
        ("elle dit « D'accord. » à un refus et « Avec plaisir. » à un merci",
         [(lire(p) or {}).get("dire") for p in ("Non, c'est bon.", "Merci.", "Parfait.")]
         == ["D'accord.", "Avec plaisir.", "D'accord."]),
        ("« Oui, c'est bon. » clôt l'échange, sauf après une question d'Ana (c'est peut-être un oui)",
         (lire("Oui, c'est bon.") or {}).get("famille") == "refus" and lire("Oui, c'est bon.", True) is None),
        ("la formule la plus longue gagne (« bien reçu », « c'est tout ce que je voulais savoir »)",
         familles("Bien reçu.") == ["bien"] and familles("C'est tout ce que je voulais savoir.") == ["refus"]),
    ]

    class Journal:
        def __init__(self, *evenements):
            self.evenements = list(evenements)

    maintenant = time.time()
    heure = time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(maintenant - 5))
    vieille = time.strftime("%Y-%m-%dT%H:%M:%S", time.localtime(maintenant - 600))
    controles += [
        ("une question d'Ana, posée à l'instant, est vue dans le journal",
         vient_de_demander(Journal({"type": "reponse", "texte": "Tu veux que je te donne l'heure ?", "heure": heure},
                                   {"type": "demande", "entendu": "Très bien, merci."}), maintenant)),
        ("une réponse d'Ana qui n'est pas une question, ou une question vieille de dix minutes, ne compte pas",
         not vient_de_demander(Journal({"type": "reponse", "texte": "Il est midi.", "heure": heure}), maintenant)
         and not vient_de_demander(Journal({"type": "reponse", "texte": "Je retiens ?", "heure": vieille}), maintenant)
         and not vient_de_demander(Journal(), maintenant) and not vient_de_demander(None, maintenant)),
    ]
    for nom, vrai in controles:
        print(f"- {'oui' if vrai else 'NON'} : {nom}")
    rates = [p for p in refus if (lire(p) or {}).get("famille") != "refus"] + [p for p in pieges if lire(p)]
    if rates:
        print("Phrases mal lues :", rates)
    return 0 if all(v for _, v in controles) else 1


if __name__ == "__main__":
    if "--verifier" in sys.argv:
        sys.exit(verifier())
    print(__doc__)
