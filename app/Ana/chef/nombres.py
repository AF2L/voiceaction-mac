"""Les nombres, les heures et les dates comme on les dit à voix haute, en français."""
import re

UNITES = ["zéro", "un", "deux", "trois", "quatre", "cinq", "six", "sept", "huit", "neuf", "dix", "onze",
          "douze", "treize", "quatorze", "quinze", "seize"]
DIZAINES = {2: "vingt", 3: "trente", 4: "quarante", 5: "cinquante", 6: "soixante"}
JOURS = ["lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche"]
MOIS = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre",
        "novembre", "décembre"]


def _moins_de_cent(n):
    if n < 17:
        return UNITES[n]
    if n < 20:
        return "dix-" + UNITES[n - 10]
    if n < 70:
        d, u = divmod(n, 10)
        return DIZAINES[d] + ("" if u == 0 else " et un" if u == 1 else "-" + UNITES[u])
    if n < 80:
        return "soixante et onze" if n == 71 else "soixante-" + _moins_de_cent(n - 60)
    return "quatre-vingts" if n == 80 else "quatre-vingt-" + _moins_de_cent(n - 80)


def _sans_s(mot):
    """« deux cents » devient « deux cent » devant « mille » ; idem pour « quatre-vingts »."""
    return mot[:-1] if mot.endswith(("cents", "vingts")) else mot


def en_lettres(n, feminin=False):
    """Nombre entier en lettres. feminin=True : « vingt et une heures », « une minute »."""
    n = int(n)
    if n < 0:
        return "moins " + en_lettres(-n, feminin)
    if n < 100:
        mot = _moins_de_cent(n)
    elif n < 1000:
        c, r = divmod(n, 100)
        tete = "cent" if c == 1 else UNITES[c] + " cent" + ("s" if r == 0 else "")
        mot = tete if r == 0 else tete + " " + _moins_de_cent(r)
    elif n < 1_000_000:
        m, r = divmod(n, 1000)
        tete = "mille" if m == 1 else _sans_s(en_lettres(m)) + " mille"
        mot = tete if r == 0 else tete + " " + en_lettres(r)
    else:
        m, r = divmod(n, 1_000_000)
        tete = en_lettres(m) + (" million" if m == 1 else " millions")
        mot = tete if r == 0 else tete + " " + en_lettres(r)
    if feminin and (mot == "un" or mot.endswith((" un", "-un"))):
        mot = mot[:-2] + "une"
    return mot


def nombre_dit(x):
    """Entier ou nombre à virgule (arrondi à deux chiffres) en lettres."""
    if float(x).is_integer():
        return en_lettres(int(x))
    entier, decimales = f"{abs(float(x)):.2f}".split(".")
    decimales = decimales.rstrip("0")
    signe = "moins " if float(x) < 0 else ""
    apres = " ".join(en_lettres(int(c)) for c in decimales) if decimales.startswith("0") else en_lettres(int(decimales))
    return f"{signe}{en_lettres(int(entier))} virgule {apres}"


def heure_dite(h, m=0):
    if h == 0:
        tete = "minuit"
    elif h == 12:
        tete = "midi"
    else:
        tete = en_lettres(h, feminin=True) + (" heure" if h == 1 else " heures")
    return tete if m == 0 else f"{tete} {en_lettres(m, feminin=True)}"


def date_dite(d, avec_jour=True):
    jour = "premier" if d.day == 1 else en_lettres(d.day)
    texte = f"{jour} {MOIS[d.month - 1]} {en_lettres(d.year)}"
    return f"{JOURS[d.weekday()]} {texte}" if avec_jour else texte


def duree_dite(secondes):
    secondes = int(secondes)
    h, reste = divmod(secondes, 3600)
    m, s = divmod(reste, 60)
    morceaux = []
    if h:
        morceaux.append(en_lettres(h, feminin=True) + (" heure" if h == 1 else " heures"))
    if m:
        morceaux.append(en_lettres(m, feminin=True) + (" minute" if m == 1 else " minutes"))
    if s or not morceaux:
        morceaux.append(en_lettres(s, feminin=True) + (" seconde" if s == 1 else " secondes"))
    return " et ".join(morceaux)


VALEURS = {mot: i for i, mot in enumerate(UNITES)} | {"une": 1, "vingt": 20, "vingts": 20, "trente": 30,
                                                     "quarante": 40, "cinquante": 50, "soixante": 60}
MOTS_DE_NOMBRE = set(VALEURS) | {"cent", "cents", "mille", "million", "millions", "et"}

# L'Echo (TECHO5) écrit ses résultats d'outils en anglais (« started a ten minutes timer »).
ANGLAIS = {m: i for i, m in enumerate("zero one two three four five six seven eight nine ten eleven twelve thirteen "
                                       "fourteen fifteen sixteen seventeen eighteen nineteen".split())} | {
    "twenty": 20, "thirty": 30, "forty": 40, "fifty": 50, "sixty": 60, "seventy": 70, "eighty": 80, "ninety": 90}


def nombres_anglais(texte):
    """Les nombres d'un texte anglais (mots ou chiffres), et les heures « 11:45 PM » aussi en 24 heures."""
    trouves = {int(n) for n in re.findall(r"\d+", texte)}
    for h, m, moment in re.findall(r"\b(\d{1,2}):(\d{2})\s*([AaPp])\.?[Mm]\b", texte):
        h = int(h) % 12 + (12 if moment.lower() == "p" else 0)
        trouves |= {h, int(m)}
    total, courant, dans = 0, 0, False
    for mot in re.sub(r"[^a-z]+", " ", texte.lower()).split() + [""]:
        if mot in ANGLAIS:
            courant += ANGLAIS[mot]
            dans = True
        elif mot == "hundred" and dans:
            courant *= 100
        elif mot in ("thousand", "million") and dans:
            total, courant = total + courant * (1000 if mot == "thousand" else 1_000_000), 0
        elif mot == "and" and dans:
            continue
        else:
            if dans and (total + courant) != 1:
                trouves.add(total + courant)
            total, courant, dans = 0, 0, False
    return trouves


def _valeur(mots):
    """« deux mille quatre cents » → 2400 ; « quatre vingt dix » → 90."""
    total, courant, precedent = 0, 0, ""
    for mot in mots:
        if mot == "et":
            continue
        if mot in ("vingt", "vingts") and precedent == "quatre":
            courant += 80 - 4
        elif mot in VALEURS:
            courant += VALEURS[mot]
        elif mot in ("cent", "cents"):
            courant = (courant or 1) * 100
        elif mot == "mille":
            total, courant = total + (courant or 1) * 1000, 0
        elif mot in ("million", "millions"):
            total, courant = total + (courant or 1) * 1_000_000, 0
        precedent = mot
    return total + courant


# « un », « une » devant ces mots sont un nombre, pas un article : « il reste un jour avant Noël » était passé
# sans contrôle (essai du 2026-11-29). Pas « minute », « seconde » ni « fois » : « une minute », « une seconde »,
# « une fois » sont des tournures courantes.
UNITES_COMPTEES = {"jour", "jours", "heure", "heures", "semaine", "semaines", "mois", "an", "ans",
                   "annee", "année", "annees", "années", "euro", "euros", "degre", "degré", "degres", "degrés"}


def nombres_dits(texte):
    """Tous les nombres qu'une phrase fait entendre (en chiffres ou en lettres), sauf « un » et « une » quand ce
    sont des articles (ils comptent devant une unité : « un jour », « une heure »)."""
    mots = re.sub(r"[^\w']+", " ", pour_l_oreille(texte).lower().replace("-", " ")).split()
    trouves, suite = set(), []

    def clore(apres=""):
        if suite and (suite not in (["un"], ["une"]) or apres in UNITES_COMPTEES):  # seuls : des articles
            trouves.add(_valeur(suite))
        suite.clear()

    for i, mot in enumerate(mots):
        if mot in ("cent", "cents") and i and mots[i - 1] == "pour":
            mot = "%"  # « pour cent » n'est pas le nombre cent
        suivant = mots[i + 1] if i + 1 < len(mots) else ""
        if mot == "et":  # « vingt et un », « soixante et onze » ; ailleurs, « et » sépare deux nombres
            if suite and suivant in ("un", "une", "onze"):
                suite.append(mot)
            else:
                clore()
            continue
        if mot in MOTS_DE_NOMBRE:
            suite.append(mot)
        else:
            clore(mot)
    clore()
    return trouves


def prononcer(texte):
    """Juste avant la voix : les noms qu'elle dit mal reçoivent une écriture qu'elle dit bien (reglages.PRONONCIATIONS).
    Jamais dans le texte montré à l'écran ni dans le journal."""
    import reglages
    for mot, ecrit in reglages.PRONONCIATIONS.items():
        texte = re.sub(rf"\b{re.escape(mot)}\b", ecrit, texte)
    return texte


def pour_l_oreille(texte):
    """Contrôle de forme avant la voix : chiffres en lettres, symboles retirés."""
    texte = re.sub(r"[*#`_•]", "", texte)
    texte = re.sub(r"\b(\d{1,2}) ?[h:] ?(\d{2})\b", lambda m: heure_dite(int(m.group(1)), int(m.group(2))), texte)
    texte = re.sub(r"\b(\d{1,2}) ?h\b", lambda m: heure_dite(int(m.group(1))), texte)
    texte = re.sub(r"(\d+),(\d+)", lambda m: nombre_dit(float(f"{m.group(1)}.{m.group(2)}")), texte)
    texte = re.sub(r"(\d) (?=\d{3}\b)", r"\1", texte)  # « 3 830 » devient 3830
    texte = re.sub(r"\d+", lambda m: en_lettres(int(m.group())), texte)
    texte = texte.replace("%", " pour cent").replace("€", " euros")
    return " ".join(texte.split())
