"""Un site nommé suffit : « mets une vidéo d'Amixem sur YouTube », « ouvre Gmail », sans dire « dans Firefox ».

Besoin vu dans le journal du 2026-12-02 à 0 h : Alex demande une vidéo sur YouTube, Ana répond qu'elle ne peut pas
et propose Claude. Ici, c'est le PROGRAMME qui lit la phrase (pas le petit cerveau) :
- le site vient d'une table fermée (chef/fiches/sites.json, tenue par la session « écran » : nom, dits, adresse,
  recherche, lecture) ; une adresse ne vient donc jamais d'un texte lu ni du cerveau ;
- le navigateur est celui que la phrase nomme, sinon Firefox ;
- ce qu'il faut chercher est fait des mots d'Alex, une fois ôtés la politesse, le verbe, le navigateur et le site ;
- sans verbe d'action (« c'est quoi YouTube ? »), ou avec deux sites nommés, rien n'est décidé ici : le cerveau répond.
`lire(phrase)` rend None, ou ce qu'il faut faire ; `chef/voiceaction.py` le fait avec ses preuves.
"""
import json
import re
import unicodedata
from pathlib import Path
from urllib.parse import quote_plus, urlsplit

TABLE = Path(__file__).resolve().parent / "fiches" / "sites.json"
# Secours si la table manque ou change de forme : les trois sites des essais.
SECOURS = {"youtube": {"nom": "YouTube", "dits": ["youtube", "you tube"], "adresse": "https://www.youtube.com/",
                       "recherche": "https://www.youtube.com/results?search_query={q}", "lecture": True},
           "gmail": {"nom": "Gmail", "dits": ["gmail", "g mail"], "adresse": "https://mail.google.com/"},
           "wikipedia": {"nom": "Wikipédia", "dits": ["wikipedia", "wiki"], "adresse": "https://fr.wikipedia.org/",
                         "recherche": "https://fr.wikipedia.org/w/index.php?search={q}"}}
# Ce que le programme sait de plus sur un site : à quoi ressemble un résultat qui se lit (une durée dans le nom du
# lien, vu sur la vraie page de YouTube le 2026-12-01), et la preuve qu'une vidéo est ouverte.
LECTURE = {"youtube": {"resultat": r"\d+:\d\d|\b\d+\s+(?:minutes?|heures?|secondes?)\b", "preuve": {"url_contains": "watch"}}}
NAVIGATEURS = (("chrome", r"google chrome|chrome"), ("firefox", r"mozilla firefox|firefox|mozilla"))
NAVIGATEUR_PAR_DEFAUT = "firefox"  # « ouvrir Firefox, YouTube… » : c'est celui qu'Alex nomme

POLITESSE_FIN = re.compile(r"[\s,]*(?:s['’ ]il te pla[iî]t|stp|merci)\b[\s,.!?]*", re.IGNORECASE)
POLITESSE_DEBUT = re.compile(
    r"^\W*(?:(?:non|oui|ok|alors|bon|et|mais)\b[\s,]*)*(?:est[- ]ce que\s+)?(?:(?:tu|je)\s+|j['’]\s*)?(?:peux|pourrais|veux|voudrais|sais|aimerais)"
    r"(?:[- ]tu)?\s+(?:bien\s+)?(?:le faire toi\b[\s,]*)?(?:me\s+|m['’])?", re.IGNORECASE)
VERBE = (r"(?:ouvre[sz]?|ouvrir|va|vas|aller|affiche[rz]?|montre[rz]?|mets?|mettre|remets?|(?:re)?joue[rz]?|(?:re)?lance[rz]?|"
         r"regarde[rz]?|passe[rz]?|voir|(?:re)?cherche[rz]?|trouve[rz]?)")
AGIR = re.compile(rf"\b{VERBE}\b", re.IGNORECASE)
# « Je regarde souvent Netflix le soir » raconte, ne demande rien : un verbe dont le sujet est je, on, il… n'est pas un
# ordre (« je voudrais regarder… » en reste un : le verbe d'action y est à l'infinitif, après « voudrais »).
RACONTE = re.compile(rf"\b(?:je|on|il|elle|nous|vous|ils|elles)\s+(?:(?:ne|me|le|la|les|y|en)\s+|[nmly]['’])*{VERBE}\b"
                     rf"|\bj['’]\s*(?:(?:y|en)\s+)?{VERBE}\b", re.IGNORECASE)
JOUER = re.compile(r"\b(?:mets?|mettre|remets?|(?:re)?joue[rz]?|(?:re)?lance[rz]?|regarde[rz]?|passe[rz]?|voir)\b|\bvid[ée]os?\b|\bclips?\b",
                   re.IGNORECASE)
COUPURES = re.compile(r"\s+et\s+(?:puis\s+)?|\s*,\s*(?:puis\s+)?|\s+puis\s+|\s*;\s*", re.IGNORECASE)
NOM_ANA = re.compile(r"^\W*(?:dis[- ]moi\s+)?(?:ana|anna|lia)\b[\s,]*|[\s,]*\b(?:ana|anna|lia)\W*$", re.IGNORECASE)
DEBUT_MORCEAU = re.compile(
    rf"^\W*(?:(?:non|oui|ok|alors|bon|et|mais|donc|puis)\b[\s,]*)*(?:tu\s+)?(?:me\s+|m['’]\s*)?(?:{VERBE}\b(?:[- ]moi)?\s*)?(?:(?:sur|dans|à|a)\s+)?(?:(?:une|un|la|le|les|des|ta|ma)\s+)?(?:derni[eè]re?s?\s+)?"
    r"(?:(?:vid[ée]os?|clips?|chansons?|musiques?|cha[iî]nes?|films?|pages?|articles?|sites?)\b\s*)?"
    r"(?:(?:de|du|des|dans|sur)\s+|d['’]\s*)?", re.IGNORECASE)


# « Arrête la vidéo. » (journal du 2026-12-02 à 12 h 13 : le cerveau répondait « la météo n'est pas encore branchée »).
# Les accents sont gardés pour lire les verbes : « arrête » est un ordre, « arrêté » raconte.
MOT_VIDEO = re.compile(r"\b(?:vid[ée]os?|youtube|you tube|films?|clips?|lecture|netflix|twitch)\b", re.IGNORECASE)
V_PAUSE = r"(?:arr[êe]te[rsz]?|stoppe[rsz]?|stop|coupe[rsz]?|suspend(?:s|re|ez)?|interromp(?:s|re|ez)?)"
V_REPRISE = r"(?:reprends?|reprendre|relance[rsz]?|remets?|remettre|continue[rsz]?|rejoue[rsz]?|red[ée]marre[rsz]?)"
PAUSE = re.compile(rf"\b{V_PAUSE}\b|\b(?:en|sur)\s+pause\b|\bmets?\s+pause\b|^\W*pause\W*$", re.IGNORECASE)
REPRISE = re.compile(rf"\b{V_REPRISE}\b|\benl[èe]ve[rsz]?\s+la\s+pause\b|\b(?:mets?|remets?)\s+(?:en\s+)?(?:lecture|play)\b|^\W*play\W*$",
                     re.IGNORECASE)
RACONTE_LECTURE = re.compile(rf"\b(?:je|on|il|elle|nous|vous|ils|elles)\s+(?:(?:ne|me|le|la|les|y|en)\s+|[nmly]['’])*(?:{V_PAUSE}|{V_REPRISE})\b"
                             rf"|\bj['’]\s*(?:{V_PAUSE}|{V_REPRISE})\b|\b(?:pourquoi|comment|quand)\b"
                             r"|\b(?:j['’]ai|j['’]avais|tu as|il a|elle a|on a|était|etait)\b|\best[- ]ce que (?:la|le|ma|cette|ce)\b"
                             r"|\best\s+(?:elle\s+|il\s+)?(?:en|sur)\s+pause\b", re.IGNORECASE)
# Seuls, « stop » arrête Ana elle-même et « continue » répond à son « je continue ? » : ils ne commandent pas la vidéo.
PAS_SEULS = re.compile(r"^\W*(?:stop|stoppe|continue[rsz]?)\W*$", re.IGNORECASE)
SEULE = re.compile(rf"^\W*(?:tu\s+(?:peux|pourrais)\s+)?(?:(?:{V_PAUSE}|{V_REPRISE})|mets?\s+(?:(?:en|sur)\s+)?pause|pause|play)"
                   r"(?:\s+(?:[çc]a|l[ae]|tout))?\W*$", re.IGNORECASE)


# Le 2026-12-02 à 12 h 17, Ana a pris pour des ordres la dictée d'Alex (« Les actions. Ce YouTube n'est pas capable
# d'arrêter une vidéo alors qu'il suffit… ») et sa propre voix (« Tu veux que je confie ça à Claude ? Trouvez… »), et a
# lancé deux recherches sur YouTube. Un ordre tient en UNE phrase courte et COMMENCE par son verbe.
MOTS_MAX, RECHERCHE_MAX = 18, 8
DEUX_PHRASES = re.compile(r"[.?!…]\s+\S")
TETE = r"^\W*(?:(?:non|oui|ok|alors|bon|et|mais|donc|puis)\b[\s,]*)*(?:tu\s+)?(?:me\s+|m['’]\s*)?"
COMMENCE_PAR_LE_VERBE = re.compile(TETE + rf"{VERBE}\b", re.IGNORECASE)
COMMENCE_PAR_LA_LECTURE = re.compile(
    TETE + rf"(?:(?:peux|pourrais)\s+)?(?:{V_PAUSE}|{V_REPRISE}|mets?|mettre|enl[èe]ve[rsz]?|pause|play)\b", re.IGNORECASE)


# « Laisse tomber la musique, mets une vidéo de cuisine sur YouTube. » : le début renonce à la musique, la suite est
# l'ordre. Sans cela la route ne prenait pas la phrase (le verbe n'était pas en tête : aucun geste, 4 fois sur 4 dans la
# mesure de la session écran du 2026-12-03), et « Arrête la musique et mets une vidéo… » était pris pour « mets la
# vidéo en pause ». Le début n'est ôté que si la suite commence par un verbe d'action : « Arrête la musique et la
# vidéo. » reste une pause de la vidéo.
LAISSE_LA_MUSIQUE = re.compile(
    r"^\W*(?:(?:non|oui|ok|alors|bon|et|mais|donc|puis)\b[\s,]*)*"
    r"(?:laisse[sz]?\s+tomber|oublie[sz]?|arr[êe]te[rsz]?|coupe[rsz]?|stoppe[rsz]?|enl[èe]ve[rsz]?|[ée]tein[st]s?)\s+"
    r"(?:(?:la|ma|cette|le|ce)\s+)?(?:musique|chanson|morceau|spotify|son)\b\s*[,;:.!]?\s*(?:(?:et|puis)\s+)?"
    r"(?:[àa]\s+la\s+place\s*,?\s*)?", re.IGNORECASE)


def sans_la_musique(texte):
    """(la suite de la phrase, True) si elle commence par renoncer à la musique et continue par un ordre ; sinon
    (texte, False)."""
    m = LAISSE_LA_MUSIQUE.match(texte)
    if not m:
        return texte, False
    suite = texte[m.end():]
    return (suite, True) if COMMENCE_PAR_LE_VERBE.match(POLITESSE_DEBUT.sub("", suite, count=1)) else (texte, False)


# « On reprend la vidéo. » : c'est ce que l'écoute a écrit pour « reprends la vidéo » (essai d'Alex à la vraie voix, le
# 2026-12-02 à 16 h 20 : la route l'écartait comme un récit, et le cerveau a relancé Spotify). « On » suivi tout de suite
# du verbe, au présent, dans une phrase qui dit « vidéo », vaut l'ordre ; « on a arrêté la vidéo » reste un récit.
ON_ORDONNE = re.compile(
    rf"^(\W*(?:(?:non|oui|ok|alors|bon|et|mais|donc|puis)\b[\s,]*)*)on\s+(?=(?:{V_PAUSE}|{V_REPRISE}|mets?|enl[èe]ve)\b)",
    re.IGNORECASE)


def une_seule_phrase_courte(texte):
    return not DEUX_PHRASES.search(texte.strip()) and len(texte.split()) <= MOTS_MAX


def lecture(phrase, video_recente=False):
    """« pause », « reprise » ou None : ce qu'Alex demande au lecteur vidéo de la page. Sans le mot « vidéo » (« pause »,
    « arrête », « reprends »), la commande ne vaut que si une vidéo est la dernière chose qu'Ana a lancée."""
    texte = POLITESSE_FIN.sub(" ", NOM_ANA.sub("", " ".join(str(phrase).split()))).strip()
    texte, _ = sans_la_musique(texte)
    if MOT_VIDEO.search(texte):
        texte = ON_ORDONNE.sub(r"\1", texte, count=1)
    if RACONTE_LECTURE.search(texte) or not une_seule_phrase_courte(texte):
        return None
    if not COMMENCE_PAR_LA_LECTURE.match(POLITESSE_DEBUT.sub("", texte, count=1)):
        return None
    if not (MOT_VIDEO.search(texte) or (video_recente and SEULE.match(texte) and not PAS_SEULS.match(texte))):
        return None
    if re.search(r"\b(?:en|sur)\s+pause\b|\bmets?\s+pause\b|^\W*pause\W*$", texte, re.IGNORECASE) and not re.search(
            r"\benl[èe]ve", texte, re.IGNORECASE):
        return "pause"
    if REPRISE.search(texte):
        return "reprise"
    return "pause" if PAUSE.search(texte) else None


def simple(texte):
    t = unicodedata.normalize("NFD", str(texte).lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn").replace("’", "'")


def table():
    """La table des sites, relue à chaque fois (elle peut changer sans relancer Ana). Secours si elle est illisible."""
    try:
        lue = json.loads(TABLE.read_text(encoding="utf-8"))
        bons = {c: s for c, s in lue.items() if isinstance(s, dict) and s.get("nom") and s.get("dits")
                and str(s.get("adresse", "")).startswith("https://")}
        return bons or SECOURS
    except (OSError, ValueError):
        return SECOURS


def mots_des_sites():
    """Tous les noms dits de sites, pour montrer les outils d'app au cerveau quand la phrase en nomme un."""
    return sorted({d for s in table().values() for d in s["dits"]}, key=len, reverse=True)


def _sans_accents_meme_longueur(texte):
    """Minuscules sans accents, lettre pour lettre : les positions restent celles de la phrase d'Alex."""
    sortie = []
    for c in str(texte):
        d = "".join(x for x in unicodedata.normalize("NFD", c.lower()) if unicodedata.category(x) != "Mn")
        sortie.append(d if len(d) == 1 else c.lower() if len(c.lower()) == 1 else " ")
    return "".join(sortie).replace("’", "'")


def _oter(phrase, motif):
    """Ôte de la phrase (avec ses accents et ses majuscules) ce que le motif trouve dans sa forme sans accents."""
    plat = _sans_accents_meme_longueur(phrase)
    morceaux, fin = [], 0
    for m in re.finditer(motif, plat):
        morceaux.append(phrase[fin:m.start()])
        fin = m.end()
    return " ".join(x for x in morceaux + [phrase[fin:]] if x.strip()), bool(morceaux)


def _morceaux(reste):
    """La phrase coupée en demandes. On ne coupe sur « et », « puis » ou une virgule que si la suite commence par un
    verbe d'action : « une vidéo de Mcfly et Carlito » reste entier (raté relevé par la session écran, 2026-12-02)."""
    parts = re.split(f"({COUPURES.pattern})", reste, flags=re.IGNORECASE)
    morceaux = [parts[0]]
    for separateur, suite in zip(parts[1::2], parts[2::2]):
        if COMMENCE_PAR_LE_VERBE.match(suite) or not morceaux[-1].strip(" ,"):
            morceaux.append(suite)
        else:
            morceaux[-1] += separateur + suite
    return morceaux


def lire(phrase):
    """None, ou {"cle", "site", "navigateur", "recherche", "lecture", "simple", "adresse", "hote"}.
    simple=True : la phrase ne demande rien d'autre qu'ouvrir le site, ou y chercher une chose."""
    texte, couper = sans_la_musique(NOM_ANA.sub("", " ".join(str(phrase).split())))
    if not AGIR.search(texte) or RACONTE.search(texte) or not une_seule_phrase_courte(texte):
        return None
    navigateur = None
    for nom, motif in NAVIGATEURS:
        texte, vu = _oter(texte, rf"\b(?:(?:dans|sur|avec)\s+)?(?:{motif})\b")
        navigateur = navigateur or (nom if vu else None)
    sites, trouves, reste = table(), [], texte
    tous = "|".join(re.escape(simple(d)) for s in sites.values() for d in sorted(s["dits"], key=len, reverse=True))
    if re.search(rf"\b(?:mails?|messages?|courriels?|notifications?)\s+(?:de\s+|du\s+|d')?(?:{tous})\b",
                 _sans_accents_meme_longueur(texte)):
        return None  # « le mail de Google Agenda » : un mail à ouvrir dans la page, pas le site Google Agenda
    for cle, site in sorted(sites.items(), key=lambda cs: -max(len(d) for d in cs[1]["dits"])):
        dits = "|".join(re.escape(simple(d)) for d in sorted(site["dits"], key=len, reverse=True))
        reste, vu = _oter(reste, rf"\b(?:(?:sur|dans|de|à|a)\s+)?(?:le site (?:de\s+)?)?(?:{dits})(?:\.[a-z]{{2,4}})?\b")
        if vu:
            trouves.append(cle)
    if len(trouves) != 1:
        return None
    cle, site = trouves[0], sites[trouves[0]]
    reste = POLITESSE_DEBUT.sub("", POLITESSE_FIN.sub(" ", reste), count=1).strip(" .?!,")
    if not COMMENCE_PAR_LE_VERBE.match(reste):
        return None  # le verbe d'action n'est pas en tête : c'est une phrase qui parle du site, pas un ordre
    restes = [DEBUT_MORCEAU.sub("", m, count=1).strip(" .?!,'’") for m in _morceaux(reste)]
    restes = [r for r in restes if len(r) >= 2]
    recherche = restes[0] if len(restes) == 1 else ""
    if len(recherche.split()) > RECHERCHE_MAX:
        return None
    adresse = site["adresse"]
    if recherche and site.get("recherche"):
        adresse = site["recherche"].replace("{q}", quote_plus(recherche))
    return {"cle": cle, "site": site["nom"], "navigateur": navigateur or NAVIGATEUR_PAR_DEFAUT, "recherche": recherche,
            "lecture": bool(recherche and site.get("lecture") and JOUER.search(texte) and cle in LECTURE),
            "simple": len(restes) <= 1 and (not recherche or bool(site.get("recherche"))),
            "adresse": adresse, "hote": urlsplit(site["adresse"]).netloc.removeprefix("www."),
            "couper_musique": couper}
