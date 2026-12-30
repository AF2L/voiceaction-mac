#!/usr/bin/env python3
"""Le classeur de fiches d'Ana : une fiche par savoir-faire (comprehension-ana.md). PAS BRANCHÉ dans Ana.

Mesure du 2026-12-02, à la demande d'Alex (« même si elle est petite, elle doit réussir à faire plein de choses,
simplement »). Sur ses 35 vraies phrases de la nuit du 1er au 2 décembre, 4 choses demandées sur 9 ont marché du
premier coup : le geste n'existait pas (ouvrir un site), le menu d'outils était caché par des mots-clés, la phrase
partait telle quelle à VoiceAction, et le cerveau inventait des cases (un nom de projet).
Le partage, comme pour les bras (bras.py) :
- le PROGRAMME fait ce qui est mécanique : repérer les fiches possibles, remplir les cases qui se lisent dans une
  liste (les sites, les navigateurs, les dossiers de projets), contrôler que chaque mot recopié vient de la phrase
  d'Alex, garder la demande en cours quand une case manque, préparer les étapes ;
- le CERVEAU ne fait qu'une chose : dire laquelle des fiches possibles (quatre au plus) correspond à la phrase, ou
  « aucune », et recopier les mots d'une case libre (ce qu'il faut chercher, la chose à ouvrir). Sa réponse est
  tenue par une grille : il ne peut pas sortir de la liste.
Sans fiche possible, le cerveau n'est pas appelé : la phrase suit le chemin d'aujourd'hui, sans délai en plus.
Règles gardées : une fiche n'enchaîne que des gestes de la liste fermée GESTES ; elle ne donne aucun droit ; une
fiche est un fichier écrit par une session de travail avec l'accord d'Alex, jamais par Ana ni d'après un texte lu.
Ici, rien n'est exécuté : `Classeur.comprendre` rend seulement les étapes prévues.
Usage : python3 -I chef/fiches.py --verifier   (charge les fiches et contrôle la partie du programme, sans cerveau)
"""
import json
import re
import sys
import time
import unicodedata
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))  # lancé avec python -I : le dossier n'est pas ajouté seul
import bras  # noqa: E402  (session principale, lu seulement : ce qui est interdit à la voix)
import envoi  # noqa: E402  (lire une demande d'envoi : le canal, la personne, le texte fait des mots d'Alex)
import fin_echange  # noqa: E402  (les phrases qui ne demandent rien : « Non, c'est bon. »)
import reglages  # noqa: E402
import sites  # noqa: E402  (session principale, lu seulement : les tournures de politesse, le navigateur par défaut)

DOSSIER = Path(__file__).resolve().parent / "fiches"
GESTES = ("ouvrir_adresse", "bras", "micro", "outil")  # liste fermée : ce qu'une étape de fiche peut demander
CATEGORIES = ("fait", "sans_risque", "lecture", "a_valider")  # celles d'outils.py (garde-fou-liste.md)
CANDIDATS_MAX = 4      # fiches montrées au cerveau : le petit cerveau se disperse au-delà (outils.py, 2026-11-28)
SUITE_MAX = 60         # secondes pendant lesquelles la réponse d'Alex complète la demande en cours
REPONSE_MOTS_MAX = 7   # une réponse à « Qu'est-ce que je cherche ? » est courte
NAVIGATEURS = {"firefox": {"nom": "Firefox", "dits": ["firefox", "mozilla firefox", "mozilla"]},
               "chrome": {"nom": "Chrome", "dits": ["google chrome", "chrome"]},
               "safari": {"nom": "Safari", "dits": ["safari"]}}
BORDS = {"le", "la", "les", "l", "un", "une", "des", "du", "de", "d", "mon", "ma", "mes", "ce", "cette", "au", "aux",
         "sur", "dans", "en", "a", "et"}  # retirés au début et à la fin d'une case recopiée
NON = re.compile(r"^(non|nan|no|laisse|annule|rien|stop|pas la peine)\b")
CONSIGNE = (
    "Tu aides Ana, l'assistante vocale d'Alex, à comprendre ce qu'il vient de dire. Tu ne lui réponds pas : tu "
    "remplis une grille.\n"
    "« fiche » : le nom de la fiche qui fait exactement ce qu'Alex demande de faire maintenant. Mets « aucune » s'il "
    "demande un renseignement, raconte quelque chose, parle d'un geste déjà fait, ou demande autre chose que ces "
    "fiches.\n"
    "Les autres cases : recopie les mots d'Alex tels quels, sans rien ajouter ni corriger ; laisse vide ce qu'il "
    "n'a pas dit.")


def simple(texte):
    """Minuscules, sans accents ni ponctuation : « S'il te plaît ! » → « s il te plait »."""
    t = unicodedata.normalize("NFD", str(texte).lower().replace("œ", "oe"))
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    return " ".join(re.sub(r"[^a-z0-9]+", " ", t).split())


DEBUT = re.compile(r"^\W*(?:(?:non|oui|ok|alors|bon|et|mais|euh|eh|dis)\b[\s,]*)+", re.IGNORECASE)
# « Tu m'ouvres le mail ? », « Tu coupes le micro ? » : une demande, pas une question (verbe d'action au présent).
TU_FAIS = re.compile(r"^tu\s+(?:(?:me|nous)\s+|m['’]\s*)?(?=(?:r?ouvres?|cliques?|appuies?|coupes?|[ée]teins|"
                     r"d[ée]sactives?|arr[êe]tes?|demandes?|dis|lances?|mets|cherches?|recherches?|trouves?|vas?|"
                     r"affiches?|montres?)\b)", re.IGNORECASE)
CLAUDE_PEUT = re.compile(r"^(?:est[- ]ce que\s+)?(?=claude\s+(?:peut|pourrait|doit|devrait)\b)", re.IGNORECASE)
# « J'ai cliqué sur le mauvais bouton », « Je crois que… » : Alex raconte. « Je veux que tu… » reste une demande.
RACONTE = re.compile(r"^(?:j['’]|je\s+(?!veux\b|voudrais\b|aimerais\b|souhaite\b))", re.IGNORECASE)


def ordre(phrase):
    """La demande sans ses tournures : « Non, mais tu peux ouvrir le mail ? » → « ouvrir le mail. ». Mesuré le
    2026-12-02 : le petit cerveau prenait « Non, mais tu peux… » et « Tu peux… ? » pour autre chose qu'une demande."""
    net = sites.POLITESSE_FIN.sub(" ", sites.NOM_ANA.sub("", " ".join(str(phrase).split())))
    net = DEBUT.sub("", net)  # « Non, mais… », « Alors… »
    poli = sites.POLITESSE_DEBUT.sub("", net, count=1)  # « tu peux… », « est-ce que tu pourrais… »
    if poli == net:
        poli = TU_FAIS.sub("", net, count=1)  # « tu m'ouvres… ? »
    if poli == net and CLAUDE_PEUT.search(net):
        poli = CLAUDE_PEUT.sub("", net, count=1) + " "  # « est-ce que Claude peut… ? »
    if poli != net:
        net = poli.rstrip(" ?.!") + "."  # une demande polie n'est pas une question ; une vraie question le reste
    net = net.strip(" ,")
    return net if re.search(r"\w", net) else str(phrase)


class Liste:
    """Une liste de choses qui se disent (les sites, les navigateurs, les projets) : {clé: {nom, dits, …}}."""

    def __init__(self, entrees):
        self.entrees = entrees
        dits = [(simple(d), cle) for cle, e in entrees.items() for d in e.get("dits") or [cle]]
        self.dits = sorted((d for d in dits if d[0]), key=lambda d: -len(d[0]))  # « google agenda » avant « google »

    def trouver(self, texte):
        """Rend (les clés dites, dans l'ordre de la phrase ; le texte où ces mots sont masqués)."""
        reste, vus = f" {texte} ", []
        for dit, cle in self.dits:
            while (i := reste.find(f" {dit} ")) >= 0:
                vus.append((i, cle))
                reste = reste[:i + 1] + "#" * len(dit) + reste[i + 1 + len(dit):]
        cles = []
        for _, cle in sorted(vus):
            if cle not in cles:
                cles.append(cle)
        return cles, reste.strip()


def _projets():
    """Les dossiers de projets d'Alex (leurs noms seulement) : la case « projet » ne peut contenir que l'un d'eux.
    Le 2026-12-01, le cerveau avait inventé « dashboard IA » puis « Site Test » : deux refus, onze phrases."""
    try:
        noms = sorted(p.name.strip() for p in reglages.DOSSIER_PROJETS.iterdir() if p.is_dir() and not p.name.startswith("."))
    except OSError:
        noms = []
    return {n: {"nom": n, "dits": [n, n.replace(" ", "")] if len(simple(n)) >= 5 else [n]} for n in noms}


def demander_au_cerveau(messages, grille):
    """Le cerveau local remplit la grille (réponse tenue par llama.cpp : il ne peut pas sortir des choix)."""
    donnees = {"messages": messages, "max_tokens": 120, "temperature": 0,
               "response_format": {"type": "json_schema", "json_schema": {"name": "grille", "strict": True,
                                                                           "schema": grille}}}
    req = urllib.request.Request(f"http://{reglages.HOTE}:{reglages.PORT_CERVEAU}/v1/chat/completions",
                                 data=json.dumps(donnees).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=60) as r:
        contenu = json.load(r)["choices"][0]["message"].get("content") or "{}"
    try:
        choix = json.loads(contenu)
    except json.JSONDecodeError:
        return {}
    return choix if isinstance(choix, dict) else {}


class Classeur:
    def __init__(self, dossier=DOSSIER, demander=demander_au_cerveau):
        self.demander = demander
        sites = json.loads((dossier / "sites.json").read_text(encoding="utf-8"))
        self.listes = {"sites": Liste(sites), "navigateurs": Liste(NAVIGATEURS), "projets": Liste(_projets()),
                       "sites_avec_recherche": Liste({c: s for c, s in sites.items() if s.get("recherche")})}
        self.fiches = [json.loads(f.read_text(encoding="utf-8")) for f in sorted(dossier.glob("*.json"))
                       if f.name != "sites.json"]
        for fiche in self.fiches:
            self._controler(fiche)
        self.en_cours = None  # {"fiche", "cases", "manque", "a"} : la demande à qui il manque une case
        self.envoi = envoi.Envoi()  # la demande d'envoi en cours (envoi.py) : la personne ou le texte qui manque
        self.outils = []  # les appels d'outils du dernier « traiter », que cerveau.tour range dans son compte rendu
        self.a_agi = False  # le dernier « traiter » a-t-il vraiment fait un geste ? (cerveau.geste_precedent)

    # --- le contrôle des fiches, au chargement -----------------------------------------------------------------
    def _controler(self, fiche):
        nom = fiche.get("nom", "?")
        for cle in ("nom", "sert_a", "categorie", "branchee", "exemples", "reperes", "cases", "etapes", "elle_dit"):
            if cle not in fiche:
                raise ValueError(f"fiche {nom} : il manque « {cle} »")
        if fiche["categorie"] not in CATEGORIES:
            raise ValueError(f"fiche {nom} : catégorie inconnue « {fiche['categorie']} »")
        if not (fiche["reperes"].get("listes") or fiche["reperes"].get("mots")):
            raise ValueError(f"fiche {nom} : aucun repère")
        re.compile(fiche["reperes"].get("mots") or "")
        for liste in fiche["reperes"].get("listes", []):
            if liste not in self.listes:
                raise ValueError(f"fiche {nom} : liste inconnue « {liste} »")
        for case, c in fiche["cases"].items():
            if not any(k in c for k in ("liste", "texte", "phrase", "si_mots", "valeur")):
                raise ValueError(f"fiche {nom} : la case « {case} » n'a pas de sorte")
            if "liste" in c and c["liste"] not in self.listes:
                raise ValueError(f"fiche {nom} : liste inconnue « {c['liste']} »")
        for etape in fiche["etapes"]:
            if etape.get("geste") not in GESTES:
                raise ValueError(f"fiche {nom} : geste hors de la liste fermée « {etape.get('geste')} »")
        textes = [fiche["elle_dit"]] + [str(v) for e in fiche["etapes"] for v in e.values()]
        textes += [c.get("question", "") for c in fiche["cases"].values()]
        for t in textes:
            for case in re.findall(r"\{(\w+)(?:\.\w+)?\}", t):
                if case not in fiche["cases"]:
                    raise ValueError(f"fiche {nom} : « {{{case}}} » n'est pas une de ses cases")

    # --- ce que le programme lit seul dans la phrase ------------------------------------------------------------
    def _lire(self, phrase):
        """Ce qui se lit dans des listes : le navigateur d'abord (« Google Chrome » n'est pas le site Google)."""
        t = simple(phrase)
        navigateurs, reste = self.listes["navigateurs"].trouver(t)
        sites, _ = self.listes["sites"].trouver(reste)
        projets, _ = self.listes["projets"].trouver(t)
        return t, {"navigateurs": navigateurs, "sites": sites, "projets": projets,
                   "sites_avec_recherche": [s for s in sites if s in self.listes["sites_avec_recherche"].entrees]}

    def _candidats(self, t, lus, branchees=False, phrase=""):
        def note(fiche):  # la phrase ressemble-t-elle à un exemple de la fiche ? (suites de trois lettres en commun)
            def trios(x):
                x = simple(x)
                return {x[i:i + 3] for i in range(len(x) - 2)}
            return max((len(trios(t) & trios(e["phrase"])) / max(1, len(trios(t) | trios(e["phrase"])))
                        for e in fiche["exemples"]), default=0)
        accents = " ".join(str(phrase).lower().replace("’", "'").split())

        def possible(f):
            if branchees and not f["branchee"]:
                return False
            if f.get("verbes") and not re.search(f["verbes"], accents):
                return False  # « cliqué », « coupé », « ouvert » : déjà fait, ou pas un ordre
            reperes = f["reperes"]
            return (any(lus.get(liste) for liste in reperes.get("listes", []))
                    or bool(reperes.get("mots") and re.search(reperes["mots"], t)))

        possibles = [f for f in self.fiches if possible(f)]
        return sorted(possibles, key=note, reverse=True)[:CANDIDATS_MAX]

    def _mots_d_alex(self, valeur, phrase, lus_masques):
        """Une case recopiée par le cerveau n'est gardée que si chacun de ses mots est dans la phrase d'Alex ;
        le nom du site ou du navigateur en est retiré. Rend les mots tels qu'Alex les a dits, ou ""."""
        jetons = [(simple(m.group()).replace(" ", ""), m.start(), m.end())
                  for m in re.finditer(r"[^\W_]+", phrase, re.UNICODE)]
        dits = [j[0] for j in jetons]
        mots = [m for m in lus_masques(simple(valeur)).split() if "#" not in m]
        while mots and mots[0] in BORDS:
            mots.pop(0)
        while mots and mots[-1] in BORDS:
            mots.pop()
        if not mots or any(m not in dits for m in mots):
            return ""
        for i in range(len(dits) - len(mots) + 1):  # les mêmes mots à la suite : le passage de la phrase, tel quel
            if dits[i:i + len(mots)] == mots:
                return phrase[jetons[i][1]:jetons[i + len(mots) - 1][2]]
        return " ".join(phrase[jetons[dits.index(m)][1]:jetons[dits.index(m)][2]] for m in mots)

    # --- comprendre une phrase ----------------------------------------------------------------------------------
    def comprendre(self, phrase, branchees=False):
        """Rend {"sorte": "fiche" | "question" | "annule" | "aucune", …}. Rien n'est exécuté.
        `branchees` : seulement les fiches branchées dans Ana (les demandes de site y passent par chef/sites.py)."""
        debut = time.perf_counter()
        t, lus = self._lire(phrase)
        interdit = bras.demande_interdite(phrase)
        if interdit:
            # Envoyer, supprimer, payer, appeler, partager : aucune fiche, c'est le programme qui le décide. Mesuré le
            # 2026-12-02 : « Envoie un mail à Grégoire sur Gmail » faisait choisir au cerveau « ouvrir un élément ».
            self.en_cours = None
            return {"sorte": "aucune", "cerveau": False, "candidats": [], "interdit": interdit}
        suite = self._suite(phrase, t, lus)
        if suite:
            return suite
        demande = ordre(phrase)
        if demande.rstrip().endswith("?") or RACONTE.search(demande):
            # Une vraie question (« c'est quoi ce bouton ? », « Claude a fini ? ») ou une phrase qui raconte : aucune
            # fiche, décidé par le programme. Mesuré le 2026-12-02 : le petit cerveau y voyait 3 demandes sur 14.
            return {"sorte": "aucune", "cerveau": False, "candidats": [], "question": True}
        candidats = self._candidats(t, lus, branchees, phrase)
        if not candidats:
            return {"sorte": "aucune", "cerveau": False, "candidats": []}
        noms = [f["nom"] for f in candidats]
        grille = {"fiche": {"type": "string", "enum": noms + ["aucune"]}}
        lignes = []
        for f in candidats:
            libres = {c: d for c, d in f["cases"].items() if d.get("texte")}
            for c in libres:
                grille[c] = {"type": "string"}
            ligne = f"- {f['nom']} : {f['sert_a']}"
            for c, d in libres.items():
                ligne += f" Case « {c} » : {d.get('decrit', c)}."
            exemples = []
            for e in f["exemples"][:3]:
                recopie = " ; ".join(f"{c} « {v} »" for c, v in (e.get("cases") or {}).items())
                exemples.append(f"« {e['phrase']} »" + (f" → {recopie}" if recopie else ""))
            lignes.append(ligne + " Exemples : " + " | ".join(exemples))
        if len(lus["sites"]) > 1:  # deux sites dits : le cerveau dit lequel est visé
            grille["site"] = {"type": "string", "enum": [self.listes["sites"].entrees[s]["nom"] for s in lus["sites"]]}
        lignes.append("- aucune : aucune de ces fiches ne fait ce qu'Alex demande.")
        messages = [{"role": "system", "content": CONSIGNE},
                    {"role": "user", "content": f"Phrase d'Alex : « {demande} »\n\nFiches possibles :\n" + "\n".join(lignes)}]
        choix = self.demander(messages, {"type": "object", "properties": grille, "required": list(grille),
                                         "additionalProperties": False})
        fiche = next((f for f in candidats if f["nom"] == choix.get("fiche")), None)
        commun = {"cerveau": True, "candidats": noms, "choix": choix, "secondes": round(time.perf_counter() - debut, 2)}
        if not fiche:
            return {"sorte": "aucune", **commun}

        def masquer(texte):  # retire d'une case recopiée le nom du navigateur et celui du site choisi, pas plus :
            _, reste = self.listes["navigateurs"].trouver(texte)  # « le mail de Google Agenda » reste entier
            site = cases.get("site")
            if site:
                _, reste = Liste({site: self.listes["sites"].entrees[site]}).trouver(reste)
            return reste

        cases = {}
        for nom, c in fiche["cases"].items():
            if "liste" in c:
                vus = lus.get(c["liste"], [])
                voulu = next((s for s in vus if self.listes[c["liste"]].entrees[s]["nom"] == choix.get(nom)), None)
                cases[nom] = voulu or (vus[0] if vus else "")
            elif c.get("texte"):
                cases[nom] = self._mots_d_alex(choix.get(nom, ""), phrase, masquer)
                if all(m in c.get("pas_seul", []) or m in BORDS for m in simple(cases[nom]).split()):
                    cases[nom] = ""  # « une vidéo », « quelque chose » : ce n'est pas encore une recherche
            elif c.get("phrase"):
                cases[nom] = re.sub(r"^\W*(?:ana|anna)\b[\s,]*", "", phrase, flags=re.IGNORECASE).strip()
            elif "si_mots" in c:
                site = self.listes["sites"].entrees.get(cases.get("site", ""), {})
                cases[nom] = bool(re.search(c["si_mots"], t)) and (not c.get("si_site") or bool(site.get(c["si_site"])))
            else:
                cases[nom] = c["valeur"]
        return {**self._finir(fiche, cases), **commun}

    def _suite(self, phrase, t, lus):
        """La réponse d'Alex à une question d'Ana complète la demande en cours (« Firefox. », « Amixem. »)."""
        attente, self.en_cours = self.en_cours, None
        if not attente or time.monotonic() - attente["a"] > SUITE_MAX:
            return None
        if NON.match(t):
            return {"sorte": "annule", "a_dire": "D'accord, je laisse.", "cerveau": False}
        fiche, cases, manque = attente["fiche"], dict(attente["cases"]), attente["manque"]
        c = fiche["cases"][manque]
        if "liste" in c:
            vus = lus.get(c["liste"], [])
            valeur = vus[0] if vus else ""
        else:  # une case libre : une réponse courte, qui n'est ni une question ni une autre demande
            courte = len(t.split()) <= REPONSE_MOTS_MAX and not phrase.strip().endswith("?")
            valeur = (self._mots_d_alex(phrase, phrase, lambda x: self.listes["navigateurs"].trouver(x)[1])
                      if courte and not self._candidats(t, lus) else "")
            if all(m in c.get("pas_seul", []) or m in BORDS for m in simple(valeur).split()):
                valeur = ""
        if not valeur:
            return None  # ce n'est pas une réponse : la phrase est une nouvelle demande, l'ancienne est abandonnée
        cases[manque] = valeur
        for nom, autre in fiche["cases"].items():  # « Amixem, dans Chrome » : le navigateur dit en passant est pris
            if "liste" in autre and not cases.get(nom) and lus.get(autre["liste"]):
                cases[nom] = lus[autre["liste"]][0]
        return {**self._finir(fiche, cases), "cerveau": False, "suite": True}

    def _finir(self, fiche, cases):
        def remplir(modele):
            def valeur(m):
                nom, _, attribut = m.group(1).partition(".")
                v = cases.get(nom, "")
                if attribut:
                    v = self.listes[fiche["cases"][nom]["liste"]].entrees.get(v, {}).get(attribut, "")
                return str(v)
            return re.sub(r"\{(\w+(?:\.\w+)?)\}", valeur, modele)

        for nom, c in fiche["cases"].items():
            if c.get("obligatoire") and not cases.get(nom):
                self.en_cours = {"fiche": fiche, "cases": cases, "manque": nom, "a": time.monotonic()}
                return {"sorte": "question", "fiche": fiche["nom"], "cases": cases, "manque": nom,
                        "a_dire": remplir(c.get("question") or "Tu peux préciser ?")}
        etapes = []
        for e in fiche["etapes"]:
            if e.get("si") and not cases.get(e["si"]):
                continue
            etape = {k: (remplir(v) if isinstance(v, str) else v) for k, v in e.items() if k != "si"}
            if "q" in etape:  # l'adresse de recherche du site, avec les mots d'Alex
                etape["adresse"] = etape["adresse"].replace("{q}", urllib.parse.quote(etape.pop("q")))
            etapes.append(etape)
        return {"sorte": "fiche", "fiche": fiche["nom"], "categorie": fiche["categorie"], "cases": cases,
                "etapes": etapes, "a_dire": remplir(fiche["elle_dit"])}


    # --- l'entrée pour Ana ----------------------------------------------------------------------------------------
    def traiter(self, entendu, tour, boite, journal=None):
        """None si aucune fiche branchée ne prend la phrase (le cerveau continue comme avant), sinon les phrases à
        dire. Chaque geste passe par boite.executer : le garde-fou des outils reste entier (règle de deux, plafond
        par heure, accord demandé pour Claude). La phrase transmise à VoiceAction est celle d'Alex (tour.entendu),
        jamais un texte du cerveau : la fiche ne fait que choisir l'outil et le navigateur."""
        self.a_agi, self.outils = False, []
        # Une phrase qui ne demande rien (« Non, c'est bon. », « C'est tout ce que je voulais savoir. ») : le programme
        # répond court, sans cerveau ni outil. Le 2026-12-03, le petit cerveau y répondait en donnant l'heure et les
        # jours avant Noël (11 gestes à tort sur 28 phrases, outils/fiches/mesures/fin-echange-avant.txt).
        fin = fin_echange.lire(entendu, fin_echange.vient_de_demander(journal))
        if fin:
            attente, self.en_cours = self.en_cours, None  # un refus abandonne aussi la question posée par une fiche
            envoi_en_attente = fin["famille"] == "refus" and self.envoi.abandonner()  # … ou par une demande d'envoi
            laisse = envoi_en_attente or (fin["famille"] == "refus" and attente is not None
                                          and time.monotonic() - attente["a"] <= SUITE_MAX)
            dire = "D'accord, je laisse." if laisse else fin["dire"]
            if journal:
                journal.ecrire("fin_echange", famille=fin["famille"], dit=dire)
            return [dire]
        # Une demande d'envoi (« Envoie un WhatsApp à Grégoire : j'arrive. ») : le programme lit le canal, la personne
        # et le texte, sans le cerveau (il inventait le texte), relit à voix haute, puis passe par l'outil du
        # garde-fou. Rien ne part d'ici (envoi.py, 2026-12-03).
        par_envoi = self.envoi.traiter(entendu, tour, boite, journal)
        if par_envoi is not None:
            self.en_cours = None
            if self.envoi.appel:
                self.outils.append(self.envoi.appel)
            return par_envoi
        r = self.comprendre(entendu, branchees=True)
        if journal and (r.get("cerveau") or r["sorte"] != "aucune"):
            journal.ecrire("fiche", sorte=r["sorte"], fiche=r.get("fiche"), cases=r.get("cases"),
                           candidats=r.get("candidats"), secondes=r.get("secondes"))
        if r["sorte"] == "aucune":
            return None
        if r["sorte"] in ("question", "annule"):
            return [r["a_dire"]]
        dites, annoncer = [], getattr(tour, "annoncer", None)
        for etape in r["etapes"]:
            if etape["geste"] == "micro":
                # Le geste est posé par lia.py sur la boîte d'outils (boite.gestes), seulement si le mot de réveil tourne.
                geste = (getattr(boite, "gestes", None) or {}).get("micro")
                if geste is None:
                    dites.append("Je ne peux pas couper mon micro ici.")
                    continue
                geste(False)
                self.a_agi = True
                dites.append(r["a_dire"])
                continue
            if etape["geste"] == "outil":
                nom = etape["nom"]
                args = {k: v for k, v in etape.items() if k not in ("geste", "nom") and v != ""}
            else:  # « bras » ou « ouvrir_adresse » : l'outil d'apps, dans le navigateur dit, sinon celui par défaut
                nom = "agir_dans_une_app"
                args = {"app": etape.get("app") or etape.get("navigateur") or sites.NAVIGATEUR_PAR_DEFAUT}
            resultat = boite.executer(nom, args, tour, annoncer=annoncer)
            self.outils.append(envoi.appel(nom, args, resultat))
            self.a_agi = self.a_agi or resultat.sorte == "fait"
            fait = r["a_dire"] if nom != "agir_dans_une_app" else "C'est fait."
            dites.append(resultat.phrase or (fait if resultat.sorte == "fait" else "Je n'ai pas réussi à le faire."))
        return dites


def verifier():
    """La partie du programme, sans cerveau : une doublure répond à sa place. Rend 0 si tout est bon."""
    reponses, montre = [], []

    def doublure(messages, grille):
        montre.append(messages[1]["content"])
        return reponses.pop(0)

    classeur = Classeur(demander=doublure)
    controles = []

    def controle(nom, vrai):
        controles.append((nom, bool(vrai)))

    controle("5 fiches chargées, au moins 15 sites", len(classeur.fiches) == 5 and len(classeur.listes["sites"].entrees) >= 15)
    r = classeur.comprendre("Salut Ana, ça va ?")
    controle("sans repère, le cerveau n'est pas appelé", r["sorte"] == "aucune" and not r["cerveau"])
    reponses.append({"fiche": "ouvrir_site", "recherche": ""})
    r = classeur.comprendre("Est-ce que tu peux ouvrir YouTube sur Google Chrome ?")
    controle("ouvrir un site : l'adresse et le navigateur (« Google Chrome » n'est pas le site Google)",
             r["sorte"] == "fiche" and r["etapes"] == [{"geste": "ouvrir_adresse", "adresse": "https://www.youtube.com/",
                                                         "navigateur": "chrome"}])
    reponses.append({"fiche": "chercher_sur_site", "recherche": "une vidéo d'Amixem sur YouTube"})
    r = classeur.comprendre("Mets une vidéo d'Amixem sur YouTube.")
    controle("chercher : le nom du site est retiré de la case, l'adresse de recherche est prête, premier résultat",
             r["sorte"] == "fiche" and r["cases"]["recherche"] == "vidéo d'Amixem" and len(r["etapes"]) == 2
             and r["etapes"][0]["adresse"] == "https://www.youtube.com/results?search_query=vid%C3%A9o%20d%27Amixem"
             and r["etapes"][1]["geste"] == "bras" and r["a_dire"] == "Je cherche vidéo d'Amixem sur YouTube.")
    reponses.append({"fiche": "chercher_sur_site", "recherche": "Squeezie"})
    r = classeur.comprendre("Mets une vidéo sur YouTube.")
    controle("un mot qu'Alex n'a pas dit est refusé : Ana pose la question", r["sorte"] == "question" and r["manque"] == "recherche")
    r = classeur.comprendre("Amixem.")
    controle("la réponse complète la demande en cours, sans le cerveau",
             r["sorte"] == "fiche" and r.get("suite") and r["cases"]["recherche"] == "Amixem" and not r["cerveau"])
    reponses.append({"fiche": "chercher_sur_site", "recherche": ""})
    classeur.comprendre("Fais une recherche sur Wikipédia.")
    r = classeur.comprendre("Quelle heure est-il ?")
    controle("une question n'est pas prise pour la réponse, et la demande en cours est abandonnée",
             r["sorte"] == "aucune" and classeur.en_cours is None)
    reponses.append({"fiche": "chercher_sur_site", "recherche": ""})
    classeur.comprendre("Fais une recherche sur Wikipédia.")
    r = classeur.comprendre("Non, laisse tomber.")
    controle("« non » annule la demande en cours", r["sorte"] == "annule" and classeur.en_cours is None)
    reponses.append({"fiche": "aucune", "recherche": ""})
    r = classeur.comprendre("Gmail, c'est pratique.")
    controle("le cerveau peut répondre « aucune »", r["sorte"] == "aucune" and r["cerveau"])
    try:
        classeur._controler({"nom": "x", "sert_a": "", "categorie": "sans_risque", "exemples": [], "reperes": {"mots": "x"},
                             "cases": {}, "etapes": [{"geste": "commande_du_mac"}], "elle_dit": ""})
        controle("un geste hors de la liste fermée est refusé", False)
    except ValueError:
        controle("un geste hors de la liste fermée est refusé", True)
    reponses.append({"fiche": "ouvrir_element", "element": "mail Grégoire sur Gmail"})
    r = classeur.comprendre("Envoie un mail à Grégoire sur Gmail.")
    controle("une phrase d'envoi ou de suppression ne passe par aucune fiche",
             r["sorte"] == "aucune" and not r["cerveau"] and r.get("interdit") == "envoie" and len(reponses) == 1
             and classeur.comprendre("Supprime le mail de la banque.").get("interdit") == "supprime")
    r = classeur.comprendre("Non, mais tu peux ouvrir le mail de la banque ?")
    controle("les tournures de politesse sont retirées avant de montrer la phrase au cerveau",
             bool(montre) and "« ouvrir le mail de la banque. »" in montre[-1] and r["sorte"] == "question")
    classeur.en_cours = None
    r = classeur.comprendre("Ouvre YouTube.", branchees=True)
    controle("dans Ana, les fiches de site ne servent pas (chef/sites.py s'en occupe)", r == {"sorte": "aucune", "cerveau": False, "candidats": []})

    class Resultat:
        def __init__(self, sorte, phrase=""):
            self.sorte, self.phrase = sorte, phrase

    class Boite:
        appels = []

        def executer(self, nom, args, tour, annoncer=None):
            self.appels.append((nom, args))
            return Resultat("fait", "J'ai cliqué « Banque »." if nom == "agir_dans_une_app" else "")

    boite, micro = Boite(), []
    reponses.append({"fiche": "micro"})
    controle("pour Ana : sans mot de réveil, le micro ne se coupe pas, et elle le dit",
             classeur.traiter("Coupe le micro.", None, boite) == ["Je ne peux pas couper mon micro ici."])
    boite.gestes = {"micro": micro.append}
    reponses.append({"fiche": "ouvrir_element", "element": "mail de la banque"})
    dites = classeur.traiter("Ouvre le mail de la banque dans Chrome.", None, boite)
    controle("pour Ana : ouvrir une chose dans la page passe par l'outil d'apps, dans le navigateur dit",
             boite.appels == [("agir_dans_une_app", {"app": "chrome"})] and dites == ["J'ai cliqué « Banque »."])
    agi_apres_geste = classeur.a_agi
    reponses.append({"fiche": "ouvrir_element", "element": ""})
    question = classeur.traiter("Ouvre le mail.", None, boite)
    controle("pour Ana : un geste fait est noté ; une question posée par la fiche n'est pas un geste",
             agi_apres_geste and question == ["Qu'est-ce que j'ouvre dans la page ?"] and not classeur.a_agi
             and len(boite.appels) == 1)
    classeur.en_cours = None
    reponses.append({"fiche": "micro"})
    dites = classeur.traiter("Coupe le micro.", None, boite)
    controle("pour Ana : « coupe le micro » coupe le micro, et elle le dit", micro == [False] and len(dites) == 1 and "micro" in dites[0])
    reponses.append({"fiche": "travail_claude"})
    r = classeur.comprendre("Demande à Claude de corriger le site monsite.")
    controle("la fiche du travail pour Claude garde la phrase d'Alex et un vrai dossier de projet",
             r["sorte"] == "fiche" and r["cases"] == {"tache": "Demande à Claude de corriger le site monsite.", "projet": "monsite"})
    controle("pour Ana : un travail pour Claude reste au chemin d'avant (fiche pas branchée)",
             classeur.traiter("Demande à Claude de corriger le site monsite.", None, boite) is None and len(boite.appels) == 1)
    controle("pour Ana : sans fiche, rien n'est fait et le cerveau continue", classeur.traiter("Salut, ça va ?", None, boite) is None
             and classeur.traiter("Supprime le mail de la banque.", None, boite) is None and len(boite.appels) == 1)
    controle("pour Ana : une demande d'envoi est lue par le programme (envoi.py), sans fiche ni geste dans une app",
             classeur.traiter("Envoie un mail à Grégoire.", None, boite)
             == ["Je ne sais pas encore écrire par mail. On commence par WhatsApp."] and len(boite.appels) == 1)
    avant = len(montre)
    questions = [classeur.comprendre(q) for q in ("C'est quoi ce bouton ?", "Est-ce que tu as ouvert le mail tout à l'heure ?",
                                                  "Claude a fini son travail ?", "Le micro est allumé ?")]
    controle("une vraie question ne passe par aucune fiche, sans demander au cerveau",
             all(q["sorte"] == "aucune" and not q["cerveau"] and q.get("question") for q in questions) and len(montre) == avant)
    reponses.append({"fiche": "ouvrir_element", "element": "mail de Google Agenda"})
    r = classeur.comprendre("Tu m'ouvres le mail de Google Agenda ?")
    controle("« Tu m'ouvres le mail… ? » reste une demande", r["sorte"] == "fiche" and r["cases"]["element"] == "mail de Google Agenda"
             and "« ouvres le mail de Google Agenda. »" in montre[-1])
    avant = len(montre)
    racontes = [classeur.comprendre(q) for q in ("J'ai cliqué sur le mauvais bouton.", "Je crois que le lien est cassé.",
                                                 "Tu as coupé le micro.", "Le mail est ouvert.")]
    controle("une phrase qui raconte, ou un geste déjà fait (« cliqué », « coupé »), ne passe par aucune fiche",
             all(q["sorte"] == "aucune" and not q["cerveau"] for q in racontes) and len(montre) == avant)
    for nom, vrai in controles:
        print(f"- {'oui' if vrai else 'NON'} : {nom}")
    return 0 if all(v for _, v in controles) and not reponses else 1


if __name__ == "__main__":
    if "--verifier" in sys.argv:
        sys.exit(verifier())
    print(__doc__)
