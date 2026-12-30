"""Les listes d'actions possibles par app et par site, tenues par VoiceAction (0.15.0, installée le 2026-12-04 à
11 h 08 ; demande d'Alex : qu'Ana sache ce qui est faisable dans chaque app, menu déroulant dans VoiceAction).

VoiceAction est la seule à écrire ces listes ; Ana les LIT (relues au plus toutes les minutes) :
- pour dire ce qu'elle sait faire dans une app (« Qu'est-ce que tu sais faire dans WhatsApp ? ») ;
- pour montrer au cerveau, quand la phrase nomme une app qui a une liste, les actions qu'il peut demander
  (outil faire_action, outils.py) ; VoiceAction les rejoue elle-même (voiceaction_run_action), avec ses gardes.
Ne sont jamais proposées par cette voie : les actions « protégées » (envoyer, appeler, partager, supprimer, qui ont
leurs propres chemins et attendent le oui d'Alex) et les actions « écartées » par Alex.
Format (contrat de la session VoiceAction) : actions/index.json → {"apps": [{slug, nom, adresse|bundle, …}]}, puis
actions/<slug>.json → {"app": {nom, bundle|adresse}, "actions": [{id, nom, etat, famille?, parametres, etapes, …}]}.
"""
import json
import re
import time
import unicodedata
from pathlib import Path

DOSSIER = Path.home() / "Library" / "Application Support" / "VoiceAction" / "actions"
RELIRE = 60  # secondes au plus entre deux lectures d'un fichier (contrat : pas de cache plus long)
ETATS_PROPOSES = ("sure", "a_confirmer")
PARAMETRES = ("personne", "texte", "recherche")
# Les apps que la porte de VoiceAction sait piloter (son enum « app ») ; un site se rejoue dans un navigateur.
APPS_PORTE = {"net.whatsapp.whatsapp": "whatsapp", "ru.keepcoder.telegram": "telegram",
              "com.tdesktop.telegram": "telegram", "com.yukkai.app": "yukkai", "com.apple.safari": "safari",
              "com.openai.chat": "chatGPT", "com.anthropic.claudefordesktop": "claude",
              "com.google.chrome": "chrome", "org.mozilla.firefox": "firefox"}  # navigateurs : leur liste (2026-12-06)
NAVIGATEUR = "firefox"  # comme chef/sites.py (NAVIGATEUR_PAR_DEFAUT)
# Le navigateur où VoiceAction a appris le site, et où Alex est connecté (session VoiceAction, 2026-12-04) : Gmail,
# Drive et Agenda dans Chrome, Jira dans Firefox. Pas encore écrit dans les listes ; à retirer quand elles le diront.
NAVIGATEUR_APPRIS = (("google.com", "chrome"), ("atlassian.net", "firefox"))


def navigateur_pour(hote):
    hote = str(hote or "").casefold()
    return next((nav for fin, nav in NAVIGATEUR_APPRIS if hote == fin or hote.endswith("." + fin)), NAVIGATEUR)


# Garde-fou d'Ana (2026-12-04, « Oui, les trois » d'Alex), en plus des gardes de VoiceAction : même si une liste les
# propose, Ana ne fait jamais rien dans ces apps (outils du Mac, réglages, réseau, VoiceAction elle-même)…
APPS_INTERDITES = {"com.apple.terminal", "com.apple.dt.xcode", "com.google.android.studio",
                   "com.apple.systempreferences", "com.apple.console", "com.apple.activitymonitor", "com.apple.appstore",
                   "io.tailscale.ipn.macsys", "com.apple.campo", "io.github.af2l.voiceaction"}
# … ni ces actions, où qu'elles soient : quitter, effacer, réinitialiser, verrouiller, mots de passe, mettre à jour…
# (relevées dans les 39 listes lues le 2026-12-04). Appeler, partager, archiver, exporter et imprimer sont permis
# (demande d'Alex, 2026-12-04 au soir : « il faut accepter quand même plus de choses ») ; appeler et partager
# attendent son oui à la voix (OUI_REQUIS).
ACTION_INTERDITE = re.compile(
    r"\b(quitt\w*|fermer la session|fermer toutes les fenetres|deconnect\w*|redemarr\w*|eteindre|eject\w*|forcer|"
    r"reinitialis\w*|reset|placer dans la corbeille|mettre a la corbeille|vider la corbeille|supprim\w*|effac\w*|"
    r"delete|remove|mots? de passe|password|verrouill\w*|deverrouill\w*|unlock|lock|autorisations?|bloquer le site|"
    r"signaler|mises? a jour|mettre a jour|check for updates|install\w*|desinstall\w*)\b")  # « des mises à jour » : 2026-12-06
# Les familles protégées par VoiceAction qu'Ana peut faire rejouer : VoiceAction pose elle-même la question et écoute
# le oui d'Alex (voiceaction_run_action : « un geste protégé attend le oui de la personne à voix haute ») ; envoyer
# garde sa route (envoi.py), supprimer et payer restent refusés.
FAMILLES_AVEC_OUI = ("appeler", "partager")
# Pas protégées par VoiceAction mais engageantes : Ana pose elle-même la question avant.
OUI_D_ANA = re.compile(r"\b(partage d ecran|nouvel appel|appel de groupe|lien d appel|appel (?:video|vocal)|"
                       r"partag\w*|share)\b")


def action_interdite(action):
    return bool(ACTION_INTERDITE.search(plat(action.get("nom", ""))))


def oui_requis(action):
    """« voiceaction » (elle demande le oui d'Alex), « ana » (Ana le demande avant), ou None."""
    if action.get("famille") in FAMILLES_AVEC_OUI:
        return "voiceaction"
    return "ana" if OUI_D_ANA.search(plat(action.get("nom", ""))) else None


# Les apps qu'Alex utilise le plus avec Ana (ses demandes du journal, 2026-12-04) : seules actives avec les apps et
# sites qui ont déjà une action sûre. Les autres restent « en sommeil » (liste gardée, rien n'y est fait) jusqu'à son
# feu vert : ajouter leur identifiant ici, ou dans EVEILLEES le temps d'une exploration.
APPS_PRIORITAIRES = {"net.whatsapp.whatsapp", "com.apple.mail", "com.spotify.client", "com.apple.music",
                     "org.mozilla.firefox", "com.google.chrome", "com.yukkai.app", "com.apple.calculator",
                     "com.anthropic.claudefordesktop"}
SITES_PRIORITAIRES = {"mail.google.com", "calendar.google.com", "youtube.com", "www.youtube.com"}
EVEILLEES: set = set()  # slugs réveillés pour un temps (chef/essais/explorer_app.py)
MOTS_VIDES = {"google", "app", "site", "news"}
SAIS_FAIRE = re.compile(
    r"(qu ?est ce que|que|quoi|quelles? (?:choses?|actions?)) .{0,30}?(?:tu (?:sais|peux|sauras|pourrais) faire|"
    r"sais tu faire|peux tu faire|est (?:possible|faisable))|"
    r"(?:dans )?quelles? (?:apps?|applis?|applications?|sites?) .{0,20}(?:tu (?:sais|peux)|connais tu|tu connais)")

_cache: dict = {}


def plat(texte):
    t = unicodedata.normalize("NFKD", str(texte).casefold().replace("œ", "oe").replace("æ", "ae"))
    t = "".join(c for c in t if not unicodedata.combining(c))
    return " ".join(re.sub(r"[^a-z0-9]+", " ", re.sub(r"['’`´ʼ]", " ", t)).split())


def _lire(nom):
    chemin = DOSSIER / nom
    vu = _cache.get(nom)
    if vu and time.monotonic() - vu[0] < RELIRE:
        return vu[1]
    try:
        donnees = json.loads(chemin.read_text(encoding="utf-8"))
    except (OSError, ValueError):
        donnees = None
    _cache[nom] = (time.monotonic(), donnees)
    return donnees


def oublier():
    """Pour les essais : relire tout de suite."""
    _cache.clear()


def listes():
    """Les apps et sites qui ont une liste : [{slug, nom, …}] (index.json), vide si VoiceAction n'en a pas."""
    index = _lire("index.json") or {}
    return [a for a in (index.get("apps") or []) if isinstance(a, dict) and re.fullmatch(r"[a-z0-9-]+", str(a.get("slug", "")))]


def liste(slug):
    donnees = _lire(f"{slug}.json")
    return donnees if isinstance(donnees, dict) and isinstance(donnees.get("actions"), list) else None


def _noms_dits(app):
    """Les façons de nommer une app à l'oral : son nom (« Google Drive »), et son dernier mot s'il est parlant (« Drive »)."""
    nom = plat(app.get("nom", ""))
    noms = {nom} if nom else set()
    mots = nom.split()
    if len(mots) > 1 and mots[-1] not in MOTS_VIDES and len(mots[-1]) > 3:
        noms.add(mots[-1])
    if nom == "whatsapp":
        noms.add("whats app")
    return noms


def _bundle(app):
    return str(app.get("bundle") or (liste(app.get("slug", "")) or {}).get("app", {}).get("bundle") or "").casefold()


def _hote(app):
    adresse = str(app.get("adresse") or (liste(app.get("slug", "")) or {}).get("app", {}).get("adresse") or "")
    return re.sub(r"^[a-z]+://", "", adresse.casefold()).split("/", 1)[0]


def statut(app):
    """« interdite » (Ana n'y touche jamais), « active » (prioritaire, réveillée, ou déjà une action sûre) ou
    « sommeil » (liste gardée, rien n'y est fait)."""
    if _bundle(app) in APPS_INTERDITES:
        return "interdite"
    if (_bundle(app) in APPS_PRIORITAIRES or _hote(app) in SITES_PRIORITAIRES or app.get("slug") in EVEILLEES
            or any(a.get("etat") == "sure" and not a.get("famille") and not action_interdite(a)
                   for a in (liste(app.get("slug", "")) or {}).get("actions", []) if isinstance(a, dict))):
        return "active"
    return "sommeil"


def app_nommee(phrase, toutes=False):
    """L'app ou le site nommé dans la phrase et qui a une liste ; le nom le plus long gagne (« Google Drive » avant
    « Google »). Seulement les apps actives, sauf `toutes`. None sinon."""
    t = f" {plat(phrase)} "
    trouves = [(len(n), a) for a in listes() for n in _noms_dits(a) if f" {n} " in t]
    if not toutes:
        trouves = [(n, a) for n, a in trouves if statut(a) == "active"]
    return max(trouves, key=lambda x: x[0])[1] if trouves else None


def nom_clair(action):
    return " ".join(str(action.get("nom", "")).replace("«", "").replace("»", "").split())


def proposables(slug):
    """Les actions qu'Ana peut faire demander à VoiceAction : sûres ou à confirmer, jamais protégées ni écartées."""
    app = next((a for a in listes() if a.get("slug") == slug), {"slug": slug})
    if statut(app) != "active":
        return []
    donnees = liste(slug) or {}
    return [a for a in donnees.get("actions", []) if isinstance(a, dict) and not action_interdite(a)
            and ((a.get("etat") in ETATS_PROPOSES and not a.get("famille"))
                 or (a.get("etat") in ETATS_PROPOSES + ("protegee",) and a.get("famille") in FAMILLES_AVEC_OUI))
            and re.fullmatch(r"[A-Za-z0-9._-]{1,80}", str(a.get("id", "")))]


def app_porte(app):
    """(app pour la porte, liste ou None) : une app que la porte pilote, ou un site dans le navigateur ; None si
    VoiceAction ne sait pas la piloter."""
    if app.get("adresse") or str(app.get("slug", "")).startswith("site-"):
        return NAVIGATEUR, app["slug"]
    bundle = str(app.get("bundle") or (liste(app["slug"]) or {}).get("app", {}).get("bundle") or "").casefold()
    porte = APPS_PORTE.get(bundle)
    return (porte, app["slug"]) if porte else None


def _enumerer(noms):
    noms = [n for n in noms if n]
    return noms[0] if len(noms) == 1 else ", ".join(noms[:-1]) + " et " + noms[-1] if noms else ""


def ce_que_je_sais_faire(phrase, exemples=3):
    """Réponse du programme à « Qu'est-ce que tu sais faire dans WhatsApp ? » (ou « dans quelles apps ? »), d'après
    les listes ; None si la phrase ne le demande pas."""
    if not SAIS_FAIRE.search(plat(phrase)):
        return None
    app = app_nommee(phrase, toutes=True)
    actives = [a for a in listes() if statut(a) == "active"]
    if app is None:
        if not actives:
            return ["Je n'ai encore aucune liste d'actions : c'est VoiceAction qui les remplit, en explorant tes apps."]
        noms = [str(a.get("nom", "")) for a in actives]
        cites = noms if len(noms) <= 6 else noms[:6] + [f"{len(noms) - 6} autres"]
        return [f"Je connais des actions dans {len(noms)} apps et sites : {_enumerer(cites)}. Demande-moi par exemple : "
                f"qu'est-ce que tu sais faire dans {noms[0]} ?"]
    if statut(app) == "interdite":
        return [f"Je ne touche jamais à {app.get('nom', '')} : c'est une app interdite pour moi."]
    if statut(app) == "sommeil":
        return [f"{app.get('nom', '')} est en sommeil : j'ai sa liste, mais je n'y fais rien tant que tu ne l'as pas "
                f"réveillée. Demande-le à Claude si tu en as besoin."]
    actions = [a for a in (liste(app["slug"]) or {}).get("actions", []) if isinstance(a, dict)]
    sures = [a for a in actions if a.get("etat") == "sure" and not a.get("famille") and not action_interdite(a)]
    a_confirmer = [a for a in actions if a.get("etat") == "a_confirmer" and not a.get("famille")
                   and not action_interdite(a)]
    protegees = [a for a in actions if a.get("etat") == "protegee" or (a.get("famille") and a.get("etat") != "ecartee")]
    nom = app.get("nom", "")
    phrases = []
    if sures:
        phrases.append(f"Dans {nom}, je sais faire {len(sures)} chose{'s' if len(sures) > 1 else ''} sûre"
                       f"{'s' if len(sures) > 1 else ''}, par exemple : {_enumerer([nom_clair(a) for a in sures[:exemples]])}.")
    if a_confirmer:
        phrases.append(f"{'Et ' if sures else f'Dans {nom}, '}{len(a_confirmer)} à confirmer, comme "
                       f"{nom_clair(a_confirmer[0])}.")
    if protegees:
        phrases.append(f"Seulement avec ton oui : {_enumerer([nom_clair(a) for a in protegees[:exemples]])}.")
    return [" ".join(phrases) if phrases else f"Pour {nom}, la liste est vide : rien que je puisse faire pour l'instant."]


ORDRE = re.compile(r"\b(va|vas|aller|allez|ouvre|ouvrir|ouvres|affiche|afficher|montre|montrer|clique|cliquer|passe|"
                   r"mets toi|mets moi)\b")
# Une demande d'envoi n'est jamais une action de liste : elle passe par la route d'envoi (envoi.py) et le garde-fou.
# Seulement les verbes d'envoi et « un message à… » : « va dans les messages envoyés » (Gmail) reste une action de
# liste (2026-12-04). « passe un mot à Paul » : relevé par la session écran.
ENVOI = re.compile(r"\b(envoie|envoies|envoient|envoyer|envoyez|renvoie|renvoyer|transfere|transferer|ecris|ecrire|"
                   r"dis lui|dis a|previen\w*|repond\w*|(?:messages?|textos?|sms|mails?|courriels?|whatsapp) (?:a|pour)|"
                   r"(?:un |petit )?mot (?:a|pour)|passe (?:lui )?un (?:petit )?mot)\b")
# Les libellés anglais des listes (Gmail est en anglais), et la façon dont Alex les dit en français.
SYNONYMES = {
    "inbox": ("boite de reception", "reception", "boite mail"),
    "sent": ("messages envoyes", "mails envoyes", "elements envoyes", "envoyes"),
    "drafts": ("brouillons", "brouillon"),
    "compose": ("nouveau message", "nouveau mail"),
    "snoozed": ("en attente", "mis en attente", "reportes"),
    "settings": ("parametres", "reglages"),
    "tasks": ("taches",),
    "more labels": ("plus de libelles", "autres libelles"),
    "create new label": ("nouveau libelle", "creer un libelle"),
    "main menu": ("menu principal",),
    "google apps": ("applications google", "apps google"),
    "support": ("aide", "assistance"),
    "spam": ("spams", "indesirables", "courrier indesirable"),
    "new": ("nouveautes", "derniers articles"),
}


def facons_de_dire(objet):
    """Le libellé (déjà mis à plat) et ses équivalents français : « sent » → « messages envoyés », « envoyés »…"""
    return (objet, *SYNONYMES.get(objet, ()))


# « Appel vocal (menu Discussion) », « Commencer le partage d'écran » : « lance un appel vocal » les dit aussi.
VERBES_LANCER = ("appe", "comm", "lanc", "dema")
LANCER = ("lance", "lancer", "commence", "commencer", "demarre", "demarrer", "passe", "fais")
APPEL = re.compile(r"^(?:appelle|appeler|appelles|lance (?:un )?appel|passe (?:un )?appel|fais (?:un )?appel|"
                   r"demarre (?:un )?appel)\b")


def _debut(t, noms_app):
    """La phrase sans le nom d'Ana, la politesse ni « dans <app> » en tête : un ordre commence par son verbe. « Envoie
    un WhatsApp à Alex : va dans Actus ce soir » n'est PAS un ordre d'aller dans Actus (session écran, 2026-12-04)."""
    debut = t.strip()
    for _ in range(4):
        avant = debut
        debut = re.sub(r"^(?:ana|anna|lia|s il te plait|stp|est ce que tu peux|tu peux|peux tu|tu pourrais)\s+", "", debut)
        for n in sorted(noms_app, key=len, reverse=True):
            debut = re.sub(rf"^(?:dans|sur|avec|par) {re.escape(n)}\s*", "", debut)
        if debut == avant:
            break
    return debut


def contact_dit(phrase):
    """Le contact de la liste autorisée (reglages.CONTACTS_AUTORISES, écrite par Alex) nommé EN ENTIER dans la phrase,
    tel qu'il est écrit dans la liste ; None si aucun ou plusieurs (décision du 2026-12-03 : « Grégoire » seul n'est pas
    « Grégoire Dupont »)."""
    import reglages
    try:
        lignes = reglages.CONTACTS_AUTORISES.read_text(encoding="utf-8").splitlines()
    except OSError:
        return None
    t = f" {plat(phrase)} "
    noms = [ligne.strip() for ligne in lignes if ligne.strip() and not ligne.lstrip().startswith("#")]
    dits = [n for n in noms if plat(n) and f" {plat(n)} " in t]
    dits = [n for n in dits if not any(n != m and f" {plat(n)} " in f" {plat(m)} " for m in dits)]  # le plus long
    return dits[0] if len(dits) == 1 else None


def appel_dit(phrase):
    """« Appelle Marie Dupont sur WhatsApp », « Dans WhatsApp, lance un appel vidéo avec Marie Dupont » →
    {"app", "action", "parametres": {"personne"}} (l'action protégée « lancer un appel… » de la liste : VoiceAction
    demande ensuite le oui d'Alex) ; {"refus": phrase} si la personne n'est pas dans sa liste ; None sinon."""
    t = f" {plat(phrase)} "
    app = app_nommee(phrase)
    if app is None or app_porte(app) is None or not APPEL.match(_debut(t, _noms_dits(app))):
        return None
    video = " video " in t or " visio " in t
    appels = [a for a in proposables(app["slug"]) if a.get("famille") == "appeler"
              and list(a.get("parametres") or []) == ["personne"] and (" video " in f" {plat(a.get('nom', ''))} ") == video]
    if not appels:
        return None
    personne = contact_dit(phrase)
    if personne is None:
        return {"refus": "Je n'appelle que les personnes de ta liste de contacts autorisés, nommées en entier, et je "
                         "n'en reconnais aucune dans ta phrase. Je n'ai rien lancé."}
    return {"app": app, "action": appels[0], "parametres": {"personne": personne}}


def action_dite(phrase):
    """(app, action) si la phrase nomme une app qui a une liste, contient un ordre (« va », « ouvre »…) et le libellé
    d'UNE seule action sans paramètre de cette liste (« Dans WhatsApp, va dans Actus » → « aller dans « Actus » »).
    Décidé par le programme, pas par le cerveau. None sinon."""
    t = f" {plat(phrase)} "
    app = app_nommee(phrase)
    if app is None or app_porte(app) is None or ENVOI.search(t):
        return None
    noms_app = _noms_dits(app)
    debut = _debut(t, noms_app)
    premier = debut.split(" ", 1)[0] if debut else ""
    trouves = []
    for a in proposables(app["slug"]):
        if a.get("parametres"):
            continue
        verbe, objet = libelle(a)
        dits = [f for f in facons_de_dire(objet) if f and f not in noms_app and f" {f} " in t]
        if not objet or not dits:
            continue
        if verbe:  # « Afficher la barre latérale (menu Présentation) » : la phrase commence par le même verbe
            if not premier.startswith(verbe[:4]) and not (verbe[:4] in VERBES_LANCER and premier in LANCER):
                continue
        elif not ORDRE.match(debut):  # « aller dans « Actus » » : un ordre de déplacement en tête de phrase
            continue
        trouves.append((max(len(f) for f in dits), a))
    if not trouves:
        return None
    # À longueur égale, l'action prouvée (« sûre ») gagne : la lecture des menus (2026-12-04) a doublé « aller dans
    # « Actus » » par « Actus (menu Présentation) », et « va dans Actus » ne trouvait plus rien.
    trouves = [(n, a.get("etat") == "sure", a) for n, a in trouves]
    trouves.sort(key=lambda x: (-x[0], not x[1]))
    if len(trouves) > 1 and trouves[0][:2] == trouves[1][:2]:
        return None  # deux libellés aussi longs et aussi sûrs : le programme ne devine pas
    trouves = [(n, a) for n, _, a in trouves]
    return app, trouves[0][1]


def libelle(action):
    """(verbe, objet) d'une action pour la reconnaître dans une phrase : « aller dans « Actus » » → (None, "actus") ;
    « Afficher la barre latérale (menu Présentation) » ou « ouvrir Réglages » → ("afficher", "la barre laterale")."""
    nom = str(action.get("nom", ""))
    m = re.search(r"«\s*(.+?)\s*»", nom)
    if m:
        return None, plat(m.group(1))
    mots = plat(re.sub(r"\s*\(menu [^)]*\)\s*$", "", nom)).split()
    menu = re.search(r"\(menu ([^)]*)\)\s*$", nom)
    if len(mots) == 1 and re.search(r"(er|ir)$", mots[0]) and menu:
        return mots[0], plat(menu.group(1))  # « Archiver (menu Discussion) » : « archive la discussion »
    return (mots[0], " ".join(mots[1:])) if len(mots) > 1 else (None, " ".join(mots))


def a_proposer(gestes, interdits=()):
    """(nom, étapes, paramètres) à proposer à VoiceAction après une réussite des bras (chef/bras.py), ou None.
    Seulement si TOUS les gestes sont prouvés et sont des clics ou des champs remplis ; un texte écrit devient le
    paramètre {texte} ; aucune cible qui porte un nom de personne (`interdits` : les contacts) ; deux gestes au plus
    par proposition, pour rester une action simple. VoiceAction la range « à confirmer », jamais « sûre » d'emblée."""
    if not gestes or len(gestes) > 2 or not all(g.get("prouve") for g in gestes):
        return None
    interdits = {plat(i) for i in interdits if plat(i)}
    etapes, noms, parametres = [], [], []
    for g in gestes:
        nom = " ".join(str(g.get("cible_nom", "")).replace("‎", "").split())
        if (not nom or g.get("action") not in ("click", "fill") or re.search(r"[«»\"“”@/\\]", nom)
                or len(re.findall(r"\d", nom)) >= 5  # un numéro de téléphone, même écrit par paires
                or re.match(r"(afficher|masquer|montrer|cacher|activer|desactiver)\b", plat(nom))
                or ACTION_INTERDITE.search(plat(nom))):  # jamais « ouvrir Quitter » ni « ouvrir Archiver » appris
            # un bouton à bascule change de nom une fois pressé (« afficher… » devient « masquer… », Safari, 13 h 04)
            return None
        if plat(nom) in interdits or any(f" {i} " in f" {plat(nom)} " for i in interdits):
            return None
        cible = {"nom": nom}
        role = str(g.get("cible_role", ""))
        if role.startswith("AX"):
            cible["role"] = role
        etape = {"action": g["action"], "cible": cible}
        if g["action"] == "fill":
            etape["texte"] = "{texte}"
            parametres.append("texte")
            noms.append(f"écrire dans {nom}")
        else:
            noms.append(f"ouvrir {nom}")
        etapes.append(etape)
    return " puis ".join(noms)[:120], etapes, sorted(set(parametres))


def proposer(porte, app_porte_nom, nom, etapes, parametres, liste=None):
    """Envoie la proposition à VoiceAction (voiceaction_propose_action). Rend (accepté, réponse)."""
    demande = {"session": porte.session, "app": app_porte_nom, "nom": nom, "etapes": etapes}
    if parametres:
        demande["parametres"] = parametres
    if liste:
        demande["liste"] = liste
    d, erreur = porte.appeler("voiceaction_propose_action", demande)
    oublier()  # la liste a peut-être changé
    return (not erreur and not d.get("error") and d.get("code") is None), d


def valeur_dite(valeur, phrase):
    """Un paramètre n'est accepté que s'il vient de la phrase d'Alex (le cerveau a déjà inventé des textes)."""
    v = plat(valeur)
    return bool(v) and f" {v} " in f" {plat(phrase)} "


def verifier():
    """Contrôles sans VoiceAction, sur des listes d'essai. Rend 0 si tout est bon."""
    import tempfile
    global DOSSIER
    ancien = DOSSIER
    DOSSIER = Path(tempfile.mkdtemp(prefix="actions-essai-"))
    (DOSSIER / "index.json").write_text(json.dumps({"version": 1, "apps": [
        {"slug": "app-net-whatsapp-whatsapp", "nom": "WhatsApp", "bundle": "net.whatsapp.WhatsApp"},
        {"slug": "site-google-com", "nom": "Google", "adresse": "https://google.com"},
        {"slug": "site-drive-google-com", "nom": "Google Drive", "adresse": "https://drive.google.com"},
        {"slug": "site-mail-google-com", "nom": "Gmail", "adresse": "https://mail.google.com"},
        {"slug": "app-com-apple-terminal", "nom": "Terminal", "bundle": "com.apple.Terminal"},
        {"slug": "app-com-apple-notes", "nom": "Notes", "bundle": "com.apple.Notes"}]}),
        encoding="utf-8")

    def ecrire(slug, app, actions):
        (DOSSIER / f"{slug}.json").write_text(json.dumps({"version": 1, "app": app, "actions": [
            {"id": i, "nom": n, "etat": e, "parametres": []} for i, n, e in actions]}), encoding="utf-8")
    ecrire("site-google-com", {"nom": "Google", "adresse": "https://google.com"},
           [("g-apps", "cliquer sur « Applications Google »", "sure")])
    ecrire("site-drive-google-com", {"nom": "Google Drive", "adresse": "https://drive.google.com"},
           [("d-recents", "aller dans « Éléments récents »", "sure")])
    ecrire("site-mail-google-com", {"nom": "Gmail", "adresse": "https://mail.google.com"},
           [("m-sent", "aller dans « Sent »", "sure"), ("m-inbox", "aller dans « Inbox »", "sure"),
            ("m-drafts", "aller dans « Drafts »", "sure"), ("m-compose", "ouvrir « Compose »", "sure")])
    ecrire("app-com-apple-terminal", {"nom": "Terminal", "bundle": "com.apple.Terminal"},
           [("t-reset", "Réinitialiser (menu Shell)", "a_confirmer"), ("t-nouvel", "Nouvelle fenêtre (menu Shell)", "sure")])
    ecrire("app-com-apple-notes", {"nom": "Notes", "bundle": "com.apple.Notes"},
           [("n-nouvelle", "Nouvelle note (menu Fichier)", "a_confirmer")])
    (DOSSIER / "app-net-whatsapp-whatsapp.json").write_text(json.dumps({"version": 1, "app": {
        "nom": "WhatsApp", "bundle": "net.whatsapp.WhatsApp"}, "actions": [
        {"id": "geste-actus", "nom": "aller dans « Actus »", "etat": "sure", "parametres": []},
        {"id": "chercher-discussion", "nom": "chercher une discussion", "etat": "a_confirmer", "parametres": ["recherche"]},
        {"id": "envoyer-message", "nom": "envoyer un message", "etat": "protegee", "famille": "envoyer", "parametres": ["texte"]},
        {"id": "geste-vieux", "nom": "vieux geste", "etat": "ecartee", "parametres": []},
        {"id": "menu-barre", "nom": "Afficher la barre latérale (menu Présentation)", "etat": "a_confirmer",
         "parametres": []},
        {"id": "menu-partage", "nom": "Commencer le partage d’écran (menu Appel)", "etat": "a_confirmer", "parametres": []},
        {"id": "menu-archiver", "nom": "Archiver (menu Discussion)", "etat": "a_confirmer", "parametres": []},
        {"id": "menu-verrou", "nom": "Verrouiller l’application (menu Fichier)", "etat": "a_confirmer", "parametres": []},
        {"id": "menu-quitter", "nom": "Quitter WhatsApp (menu WhatsApp)", "etat": "a_confirmer", "parametres": []},
        {"id": "geste-appels", "nom": "ouvrir « Appels »", "etat": "sure", "parametres": []},
        {"id": "menu-actus", "nom": "Actus (menu Présentation)", "etat": "a_confirmer", "parametres": []},
        {"id": "appel-vocal", "nom": "lancer un appel vocal", "etat": "protegee", "famille": "appeler",
         "parametres": ["personne"]},
        {"id": "appel-video", "nom": "lancer un appel vidéo", "etat": "protegee", "famille": "appeler",
         "parametres": ["personne"]},
        {"id": "menu-appel-vocal", "nom": "Appel vocal (menu Discussion)", "etat": "protegee", "famille": "appeler",
         "parametres": []},
        {"id": "menu-supprimer", "nom": "Supprimer la discussion (menu Discussion)", "etat": "protegee",
         "famille": "supprimer", "parametres": []}]}),
        encoding="utf-8")
    import sys
    sys.path.insert(0, str(Path(__file__).resolve().parent))  # avec -I, chef/ n'est pas dans le chemin
    import reglages
    contacts_avant = reglages.CONTACTS_AUTORISES
    reglages.CONTACTS_AUTORISES = DOSSIER / "contacts.txt"
    reglages.CONTACTS_AUTORISES.write_text("# essai\nMarie Dupont\nGrégoire\n", encoding="utf-8")
    oublier()

    def appel(p):
        r = appel_dit(p) or {}
        return r.get("refus") and "refus" or (r.get("action", {}).get("id"), r.get("parametres", {}).get("personne"))
    c = [
        ("app nommée : WhatsApp", (app_nommee("Qu'est-ce que tu sais faire dans WhatsApp ?") or {}).get("nom") == "WhatsApp"),
        ("le nom le plus long gagne : Google Drive", (app_nommee("ouvre mes fichiers dans Google Drive") or {}).get("nom") == "Google Drive"),
        ("dernier mot parlant : Drive", (app_nommee("dans Drive, ouvre mes fichiers") or {}).get("nom") == "Google Drive"),
        ("pas d'app : None", app_nommee("quelle heure est-il ?") is None),
        ("proposables : ni protégée ni écartée", [a["id"] for a in proposables("app-net-whatsapp-whatsapp")]
         == ["geste-actus", "chercher-discussion", "menu-barre", "menu-partage", "menu-archiver", "geste-appels",
             "menu-actus", "appel-vocal", "appel-video", "menu-appel-vocal"]),
        ("à égalité, l'action sûre gagne sur son double du menu (« va dans Actus »)",
         (action_dite("Dans WhatsApp, va dans Actus.") or (0, {}))[1].get("id") == "geste-actus"),
        ("garde-fou assoupli : archiver, partager, appeler permis ; verrouiller, quitter, supprimer jamais",
         {"menu-partage", "menu-archiver", "appel-vocal"} <= {a["id"] for a in proposables("app-net-whatsapp-whatsapp")}
         and not {"menu-verrou", "menu-quitter", "menu-supprimer", "envoyer-message"} & {
             a["id"] for a in proposables("app-net-whatsapp-whatsapp")}
         and (action_dite("Dans WhatsApp, archive la discussion.") or (0, {}))[1].get("id") == "menu-archiver"
         and (action_dite("Dans WhatsApp, ouvre les appels.") or (0, {}))[1].get("id") == "geste-appels"
         and all(action_interdite({"nom": n}) for n in ("Réinitialiser les données de l'app… (menu Aide)",
                                                       "Placer dans la corbeille (menu Fichier)", "Quitter Safari"))
         and not any(action_interdite({"nom": n}) for n in ("Imprimer… (menu Fichier)", "Exporter la discussion",
                                                           "Partager… (menu Fichier)", "Nouvel appel… (menu Fichier)"))),
        ("garde-fou : qui demande le oui (VoiceAction pour un geste protégé, Ana pour le partage d'écran, personne "
         "pour archiver)", [oui_requis(a) for a in [{"famille": "appeler", "nom": "Appel vocal"},
                                                    {"nom": "Commencer le partage d’écran (menu Appel)"},
                                                    {"nom": "Archiver (menu Discussion)"},
                                                    {"nom": "Imprimer… (menu Fichier)"}]]
         == ["voiceaction", "ana", None, None]),
        ("appel dit : « Appelle Marie Dupont sur WhatsApp » (vocal ou vidéo), seulement un contact autorisé en entier",
         appel("Appelle Marie Dupont sur WhatsApp.") == ("appel-vocal", "Marie Dupont")
         and appel("Dans WhatsApp, lance un appel vidéo avec Marie Dupont.") == ("appel-video", "Marie Dupont")
         and appel("Ana, appelle Grégoire en visio sur WhatsApp.") == ("appel-video", "Grégoire")
         and appel("Appelle Paul sur WhatsApp.") == "refus" and appel("Appelle Marie sur WhatsApp.") == "refus"
         and appel_dit("Appelle Marie Dupont.") is None and appel_dit("Dans WhatsApp, va dans Actus.") is None
         and appel_dit("J'ai appelé Marie Dupont sur WhatsApp hier.") is None),
        ("« lance un appel vocal » trouve le menu d'appel (la discussion ouverte)",
         (action_dite("Dans WhatsApp, lance un appel vocal.") or (0, {}))[1].get("id") == "menu-appel-vocal"),
        ("garde-fou : app interdite (Terminal) ignorée, même avec une action sûre ; Ana le dit",
         app_nommee("Dans Terminal, ouvre une nouvelle fenêtre.") is None and statut(listes()[4]) == "interdite"
         and proposables("app-com-apple-terminal") == []
         and "jamais" in ce_que_je_sais_faire("Qu'est-ce que tu sais faire dans Terminal ?")[0]),
        ("garde-fou : app en sommeil (Notes) gardée mais pas utilisée ; Ana le dit",
         app_nommee("Dans Notes, nouvelle note.") is None and statut(listes()[5]) == "sommeil"
         and "en sommeil" in ce_que_je_sais_faire("Qu'est-ce que tu sais faire dans Notes ?")[0]),
        ("garde-fou : une app réveillée (exploration) redevient active",
         (EVEILLEES.add("app-com-apple-notes") or statut(listes()[5]) == "active") and not EVEILLEES.clear()),
        ("garde-fou : un geste appris sur « Quitter » ou « Supprimer » n'est pas proposé",
         a_proposer([{"action": "click", "prouve": True, "cible_nom": "Supprimer"}]) is None
         and a_proposer([{"action": "click", "prouve": True, "cible_nom": "Quitter"}]) is None),
        ("mots français : messages envoyés, boîte de réception, brouillons, nouveau message dans Gmail",
         [(action_dite(p) or (0, {}))[1].get("id") for p in (
             "Dans Gmail, va dans les messages envoyés.", "Ana, dans Gmail, va dans la boîte de réception.",
             "Dans Gmail, ouvre les brouillons.", "Dans Gmail, ouvre un nouveau message.", "Dans Gmail, va dans Sent.")]
         == ["m-sent", "m-inbox", "m-drafts", "m-compose", "m-sent"]),
        ("mots français : une demande d'envoi n'est jamais une action de liste",
         all(action_dite(p) is None for p in (
             "Envoie un mail à Paul dans Gmail : va dans les brouillons.", "Dans Gmail, envoie les brouillons.",
             "Dans Gmail, ouvre un nouveau message et écris à Paul.", "Un message à Paul dans Gmail : boîte de réception.",
             "Envoie un WhatsApp à Alex : va dans Actus.", "Dans WhatsApp, passe un mot à Paul : va dans Actus."))),
        ("commande de menu reconnue par son verbe et son objet",
         (action_dite("Dans WhatsApp, affiche la barre latérale.") or (0, {}))[1].get("id") == "menu-barre"
         and action_dite("Dans WhatsApp, masque la barre latérale.") is None
         and action_dite("Dans WhatsApp, la barre latérale.") is None),
        ("porte : WhatsApp → whatsapp, site → navigateur", app_porte(listes()[0]) == ("whatsapp", "app-net-whatsapp-whatsapp")
         and app_porte(listes()[1]) == (NAVIGATEUR, "site-google-com")),
        ("réponse pour WhatsApp", "Dans WhatsApp" in (ce_que_je_sais_faire("Qu'est-ce que tu sais faire dans WhatsApp ?") or [""])[0]
         and "envoyer un message" in ce_que_je_sais_faire("Qu'est-ce que tu sais faire dans WhatsApp ?")[0]
         and "vieux geste" not in ce_que_je_sais_faire("Qu'est-ce que tu sais faire dans WhatsApp ?")[0]),
        ("réponse sans app : la liste des apps actives seulement", "4 apps et sites" in (ce_que_je_sais_faire("Tu sais faire quoi ? Qu'est-ce "
                                                                                            "que tu sais faire ?") or [""])[0]),
        ("une autre phrase n'est pas cette question", ce_que_je_sais_faire("Mets de la musique.") is None),
        ("paramètre dit par Alex", valeur_dite("Marie", "cherche Marie dans WhatsApp")
         and not valeur_dite("Paul", "cherche Marie dans WhatsApp")),
    ]
    DOSSIER = ancien
    reglages.CONTACTS_AUTORISES = contacts_avant
    oublier()
    for nom, ok in c:
        print(("oui : " if ok else "NON : ") + nom)
    return 0 if all(ok for _, ok in c) else 1


def controler_vraies_listes():
    """Contrôle en lecture seule sur les vraies listes de VoiceAction : rien de dangereux n'est utilisable, les apps
    interdites et en sommeil sont ignorées, aucune action sûre n'est perdue. Rend 0 si tout est bon."""
    oublier()
    toutes = listes()
    if not toutes:
        print("NON : aucune vraie liste lue")
        return 1
    par_statut = {s: [a["nom"] for a in toutes if statut(a) == s] for s in ("active", "sommeil", "interdite")}
    utilisables = [(a["nom"], x) for a in toutes for x in proposables(a["slug"])]
    sures = [(a["nom"], x) for a in toutes for x in (liste(a["slug"]) or {}).get("actions", [])
             if isinstance(x, dict) and x.get("etat") == "sure" and not x.get("famille")]
    sures_perdues = [(n, x["nom"]) for n, x in sures if action_interdite(x)
                     or x["id"] not in {y["id"] for m, y in utilisables if m == n}]
    retenues = [(n, x["nom"]) for a in toutes if statut(a) == "active" for n, x in
                [(a["nom"], x) for x in (liste(a["slug"]) or {}).get("actions", []) if isinstance(x, dict)]
                if x.get("etat") in ETATS_PROPOSES and not x.get("famille") and action_interdite(x)]
    dangereux = ("reinitialiser", "quitter", "corbeille", "verrouiller", "supprimer", "effacer", "mot de passe")
    # Ce qui LANCE un appel ou un partage (les commandes pendant un appel déjà accepté, micro, caméra, raccrocher, non)
    engageants = [(n, x["nom"]) for n, x in utilisables if x.get("famille") in FAMILLES_AVEC_OUI or re.search(
        r"\b(nouvel appel|appel de groupe|lien d appel|appel (?:video|vocal)|partag\w*|share)\b", plat(x["nom"]))]
    sans_oui = [(n, nom) for n, nom in engageants
                if not oui_requis(next(x for m, x in utilisables if m == n and x["nom"] == nom))
                and not re.search(r"\b(ouvrir|aller dans)\b", plat(nom))]  # l'onglet « Appels » : regarder
    passes = [(n, x["nom"]) for n, x in utilisables if any(d in plat(x["nom"]) for d in dangereux)]
    c = [
        ("des listes lues", len(toutes) > 0),
        ("apps interdites reconnues (Terminal, Xcode, Réglages Système…)",
         {"Terminal", "Xcode", "System Settings"} <= set(par_statut["interdite"])),
        ("aucune action utilisable dans une app interdite ou en sommeil",
         not [n for n, _ in utilisables if n in par_statut["interdite"] + par_statut["sommeil"]]),
        ("aucune action dangereuse utilisable (quitter, réinitialiser, supprimer, verrouiller…)", not passes),
        ("appeler et partager toujours avec un oui (de VoiceAction ou d'Ana)", not sans_oui),
        ("aucune action sûre perdue", not sures_perdues),
        ("Ana ne connaît pas Terminal ni Xcode", app_nommee("Dans Terminal, réinitialise.") is None
         and app_nommee("Dans Xcode, archive.") is None),
        ("« Dans Gmail, va dans les messages envoyés » trouve « Sent »",
         "sent" in plat((action_dite("Dans Gmail, va dans les messages envoyés.") or (0, {"nom": ""}))[1]["nom"])),
        ("« Dans WhatsApp, va dans Actus » marche toujours",
         "actus" in plat((action_dite("Dans WhatsApp, va dans Actus.") or (0, {"nom": ""}))[1]["nom"])),
    ]
    print(f"Actives ({len(par_statut['active'])}) : {', '.join(par_statut['active'])}")
    print(f"En sommeil ({len(par_statut['sommeil'])}) : {', '.join(par_statut['sommeil'])}")
    print(f"Interdites ({len(par_statut['interdite'])}) : {', '.join(par_statut['interdite'])}")
    print(f"Actions utilisables : {len(utilisables)} (dont {len(sures)} sûres) ; refusées par le garde-fou dans les "
          f"apps actives : {len(retenues)}")
    for n, nom in retenues:
        print(f"   refusée — {n} : {nom}")
    for n, nom in engageants:
        print(f"   avec ton oui — {n} : {nom}")
    for n, nom in passes + sures_perdues + sans_oui:
        print(f"   À REVOIR — {n} : {nom}")
    for nom, ok in c:
        print(("oui : " if ok else "NON : ") + nom)
    return 0 if all(ok for _, ok in c) else 1


if __name__ == "__main__":
    import sys
    sys.exit(verifier() if "--verifier" in sys.argv else controler_vraies_listes() if "--vraies-listes" in sys.argv
             else 0)
