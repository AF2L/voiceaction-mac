"""Le carnet de leçons de Lia (memoire-de-lia.md, marche 1, 2026-11-29).

Lia ne change pas de cerveau : elle tient un carnet, et c'est le PROGRAMME qui l'applique, avant le cerveau
(mesuré le 2026-11-29 : plus le petit cerveau a de choses à lire, moins il est fiable).
Marche 1 : des noms. « Retiens que ma musique du matin, c'est Daft Punk », « retiens ça comme… » (la musique que
Lia vient de lancer), « oublie… », « qu'est-ce que tu as retenu ? ». Deux sortes de leçons : un nom de musique
(→ une adresse Spotify exacte) et un surnom d'app (→ une app du Mac).
Règles :
- une leçon ne vient que de la PHRASE ENTENDUE d'Alex, jamais d'un texte lu (page, mail, message) ni du cerveau ;
- Lia dit ce qu'elle a compris et demande avant de retenir ; « oui » à la voix suffit pour un nom (choix par
  défaut, à confirmer par Alex) ; toute autre phrase annule la question ;
- une leçon ne donne aucun droit : elle ne fait que nommer une musique ou une app que Lia sait déjà lancer ;
- le carnet est un fichier lisible, sur le Mac, lisible par Alex seul, avec une copie par jour ;
- chaque leçon compte ses réussites et ses ratés.
"""
import json
import os
import re
import shutil
import time
import unicodedata
from pathlib import Path

CHEMIN = Path(os.environ.get("LIA_CARNET") or Path.home() / ".local" / "share" / "echo-vocal" / "carnet" / "carnet.json")
ARTICLES = ("le", "la", "les", "l", "un", "une", "des", "du", "de", "d", "mon", "ma", "mes", "ce", "cette")
CLES_REFUSEES = {"", "ca", "cela", "tout", "rien", "oui", "non", "lia", "ana", "anna", "musique", "chanson", "morceau", "app",
                 "application", "truc", "chose"}
CLE_MIN = 3  # lettres au moins
QUESTION_DELAI = 120  # secondes pendant lesquelles « oui » ou « non » répond à la dernière question de Lia
RECENTE = 600  # secondes : « oublie ça » vise la leçon apprise ou servie depuis moins longtemps que ça
# L'écoute écrit parfois la réponse en anglais : « Non » a été écrit « No. », et le cerveau, qui a reçu la phrase,
# a lancé un minuteur de cinq minutes (2026-11-29, 23 h 39).
OUI = re.compile(r"^\W*(oui|ouais|ouai|ok|okay|yes|yeah|yep|d['’ ]accord|vas[- ]y|go|confirme|c['’ ]est bon|exact\w*|"
                 r"parfait|bien s[uû]r|absolument|carr[eé]ment|tout [aà] fait)\b", re.IGNORECASE)
NON = re.compile(r"^\W*(non|nan|no|nope|not|pas la peine|pas du tout|laisse|annule|surtout pas|stop|n[eé]gatif)\b",
                 re.IGNORECASE)
REPONSE_FLOUE_MOTS = 2  # une réponse d'un ou deux mots, ni oui ni non : Lia redemande une fois
# « Pourquoi tu as fait ça ? » : le programme répond avec les faits du journal (ce qu'il a entendu, ce qu'il a fait).
# Le cerveau, lui, ne sait pas pourquoi, et ses réponses honnêtes étaient retenues par le contrôle des annonces.
POURQUOI = re.compile(r"pourquoi (?:tu as|t['’ ]as|as[- ]tu) fait (?:[cç]a|cela)|pourquoi (?:ce|le|un|cette|la|une) \w+ ?\?|"
                      r"qu['’ ]?\s?est[- ]ce que (?:tu as|t['’ ]as) (?:compris|entendu|fait)|"
                      r"qu['’ ]as[- ]tu (?:compris|entendu|fait)|(?:tu as|t['’ ]as) (?:compris|entendu) quoi|"
                      r"qu['’ ]?\s?est[- ]ce que tu viens de faire|"
                      r"^\W*(?:est[- ]ce que )?(?:tu as|t['’ ]as) (?:bien |vraiment )?(?:lanc|mis |fait |ouvert|envoy|cr[eé][eé]|not[eé])",
                      re.IGNORECASE)
SEUL = 2  # « Non. », « Oui. » dits seuls, sans question de Lia : ce n'est pas une demande
# Un merci n'est pas un « oui » : « OK, merci Ana. » recevait « Je t'écoute. » (relevé par la session écran, 2026-12-03).
# Sans question en cours, le carnet le laisse passer : la route des fins d'échange (fin_echange.py) répond ensuite.
MERCI = re.compile(r"\bmerci\b|\bremercie\b", re.IGNORECASE)
GESTES_MUSIQUE = {"pause": "mis la musique en pause", "reprendre": "relancé la musique",
                  "suivant": "passé au morceau suivant", "precedent": "remis le morceau précédent",
                  "volume_plus": "monté le son", "volume_moins": "baissé le son", "quoi": "regardé ce qui jouait"}
REPONSE_MOTS_MAX = 6  # « oui », « non merci » : une réponse est courte
# Elle s'appelle Ana depuis le 2026-12-01 (décision d'Alex, rapportée par la session écran) ; « Lia » reste compris.
POLITESSE = r"(?:(?:ana|anna|lia)[,\s]+)?(?:s['’ ]il te pla[iî]t[,\s]+)?(?:est[- ]ce que tu peux |tu peux |peux[- ]tu |tu pourrais )?"
RETIENS = re.compile(rf"^\W*{POLITESSE}(?:retiens|retient|retenez|retenir|souviens[- ]toi)\b", re.IGNORECASE)
RETIENS_QUE = re.compile(
    rf"^\W*{POLITESSE}(?:retiens|retient|retenez|retenir|souviens[- ]toi)\s+(?:bien\s+)?que?\s*(?:quand je dis\s+)?"
    r"(.+?)\s*,?\s*(?:c['’ ]\s?est|ce sont|[cç]a veut dire|veut dire|signifie|je veux dire|je parle d[e'’ ])\s*(.+?)\W*$",
    re.IGNORECASE)
RETIENS_CA = re.compile(
    rf"^\W*{POLITESSE}(?:retiens|retient|retenez|retenir|note)[- ](?:[cç]a|le|la|cela)\s+(?:comme|pour|sous le nom(?: de)?)\s+(.+?)\W*$",
    re.IGNORECASE)
LISTER = re.compile(r"qu['’ ]?\s?est[- ]ce que tu as (retenu|appris)|qu['’ ]as[- ]tu (retenu|appris)|"
                    r"ce que tu as (retenu|appris)|(tes|les) le[cç]ons", re.IGNORECASE)
OUBLIE = re.compile(rf"^\W*{POLITESSE}oublie[sz]?\s+(.+?)\W*$", re.IGNORECASE)
OUBLIE_CA = re.compile(r"^(?:[cç]a|cela|la|le|la derni[eè]re le[cç]on|cette le[cç]on)$", re.IGNORECASE)
OUBLIE_TOUT = re.compile(r"^tout(es)?( ce que tu as (retenu|appris)| tes le[cç]ons| les le[cç]ons)?$", re.IGNORECASE)
OUBLIE_DEBUT = re.compile(r"^(?:ce que tu as (?:retenu|appris) (?:pour|sur|comme)|la le[cç]on (?:sur|pour|de|d['’])|"
                          r"que)\s*", re.IGNORECASE)
EPELE = re.compile(r"\s+avec (?:un|une|deux) \w{1,2}$", re.IGNORECASE)  # « Korn avec un K »
MOTS_DE_MUSIQUE = re.compile(r"\b(musique|chansons?|morceaux?|groupes?|artistes?|chanteu\w+|playlists?|titres?|sons?)\b")
JOUER = re.compile(rf"^\W*{POLITESSE}(?:mets?|mettre|remets?|joue[rz]?|lance[rz]?|balance|envoie|passe)\b", re.IGNORECASE)
OUVRIR = re.compile(rf"^\W*{POLITESSE}(?:ouvre[sz]?|ouvrir|lance[rz]?|d[eé]marre[rz]?)\b", re.IGNORECASE)
# Couper le micro : l'ordre en tête, « le / ton / mon micro » juste après, et rien d'autre dans la phrase.
_TETE_MICRO = r"^\W*(?:(?:non|oui|ok|alors|bon|et|mais|donc)\b[\s,]*)*(?:tu\s+)?"
COUPER_MICRO = re.compile(_TETE_MICRO + r"(?:coupe[sz]?|couper|[ée]teins|[ée]teindre|[ée]teignez|d[ée]sactive[rsz]?|ferme[rsz]?|"
                          r"arr[êe]te[rsz]?)\s+(?:le|ton|mon)\s+micro(?:phone)?(?:\s+du\s+mac)?\W*$", re.IGNORECASE)
PLUS_ECOUTER = re.compile(_TETE_MICRO + r"(?:arr[êe]te[rsz]?\s+de\s+m['’ ]\s*[ée]couter|ne\s+m['’ ]\s*[ée]coute[sz]?\s+plus)\W*$",
                          re.IGNORECASE)
# « Tu peux ajouter Grégoire dans ma liste de contacts autorisés ? » (essai d'Alex à la vraie voix, 2026-12-02 à
# 16 h 15) : le cerveau proposait un message inventé pour Grégoire, refusé par le garde-fou, et la réponse était à côté.
# Cette liste est une clé du garde-fou : elle ne se change pas à la voix (une voix s'imite). Réponse fixe du programme.
CHANGER_CONTACTS = re.compile(
    _TETE_MICRO + r"(?:r?ajoute[rsz]?|mets?|mettre|inscri[st]\w*|enl[èe]ve[rsz]?|retire[rsz]?|supprime[rsz]?|efface[rsz]?|sors)\b",
    re.IGNORECASE)
LISTE_CONTACTS = re.compile(r"\bcontacts?\s+(?:autoris[ée]e?s?|de\s+confiance)\b|\bliste\s+(?:de\s+|des\s+|de\s+mes\s+)?"
                            r"(?:contacts?|confiance|personnes\s+autoris[ée]e?s?)\b", re.IGNORECASE)
# Depuis VoiceAction 0.8.1 (2026-12-03), la liste se règle à la main dans l'app, rubrique Envois (demande d'Alex).
CONTACTS_A_LA_MAIN = ("Je ne change pas ta liste de contacts autorisés à la voix. C'est toi qui l'écris, à la main, "
                      "dans l'app VoiceAction, rubrique Envois.")
COMME = re.compile(r"\b(comme|style|genre|proches?|ressembl\w*|similaires?|dans la veine)\b")
AIDE = ("Pour l'instant, je retiens des noms de musique et d'apps. Dis par exemple : retiens que ma musique du "
        "matin, c'est Daft Punk.")


def simple(texte):
    t = unicodedata.normalize("NFD", str(texte).lower())
    t = "".join(c for c in t if unicodedata.category(c) != "Mn").replace("’", " ").replace("'", " ")
    return " ".join(re.sub(r"[^a-z0-9 ]", " ", t).split())


def cle(texte):
    """La clé d'une leçon : sans accents, sans ponctuation, sans article ni possessif au début."""
    mots = simple(texte).split()
    while len(mots) > 1 and mots[0] in ARTICLES:
        mots = mots[1:]
    return " ".join(mots)


def _net(texte):
    return " ".join(str(texte).replace("«", " ").replace("»", " ").replace('"', " ").split()).strip(" ,.;:!?")


# Son nom peut être dit ailleurs qu'en tête : « Dis-moi Anna, retiens que… », « Oui, Ana. », « …, Anna ? » (le mot de
# réveil l'accepte depuis le 2026-12-01). Le carnet lit la phrase sans ce nom.
NOM_DEVANT = re.compile(r"^\W*(?:dis[- ]moi[,\s]+|dis[,\s]+|salut[,\s]+|bonjour[,\s]+|coucou[,\s]+)?(?:ana|anna|lia)\b[\s,;:!.]*",
                        re.IGNORECASE)
NOM_DERRIERE = re.compile(r"[\s,;]+(?:ana|anna|lia)\s*([?.!…]*)\s*$", re.IGNORECASE)


def sans_nom(phrase):
    sans = NOM_DERRIERE.sub(r"\1", NOM_DEVANT.sub("", phrase, count=1), count=1).strip()
    return sans if re.search(r"[^\W\d_]", sans) else phrase  # « Ana ? » tout seul reste tel quel


class Carnet:
    """Le fichier des leçons : clé → leçon."""

    def __init__(self, journal, chemin=None):
        self.journal, self.chemin = journal, Path(chemin or CHEMIN)
        self.lecons: dict[str, dict] = {}
        if self.chemin.exists():
            try:
                self.lecons = json.loads(self.chemin.read_text(encoding="utf-8")).get("lecons", {})
            except (ValueError, OSError) as e:  # un carnet illisible ne doit pas empêcher Lia de démarrer
                journal.ecrire("carnet_illisible", erreur=str(e)[:120])

    def _ecrire(self):
        self.chemin.parent.mkdir(parents=True, exist_ok=True)
        os.chmod(self.chemin.parent, 0o700)
        if self.chemin.exists():  # une copie par jour, faite avant le premier changement du jour
            copie = self.chemin.parent / "copies" / f"{time.strftime('%Y-%m-%d')}.json"
            if not copie.exists():
                copie.parent.mkdir(exist_ok=True)
                shutil.copy2(self.chemin, copie)
        provisoire = self.chemin.with_suffix(".tmp")
        fd = os.open(provisoire, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump({"lecons": self.lecons}, f, ensure_ascii=False, indent=1)
        os.replace(provisoire, self.chemin)

    @staticmethod
    def cle_valable(c):
        return c not in CLES_REFUSEES and len(c.replace(" ", "")) >= CLE_MIN

    def retenir(self, dit, sorte, nom, cible, **plus):
        c = cle(dit)
        if not self.cle_valable(c):
            return None
        self.lecons[c] = {"dit": _net(dit), "sorte": sorte, "nom": nom, "cible": cible, **plus,
                          "apprise": time.strftime("%Y-%m-%d %H:%M"), "reussites": 0, "rates": 0}
        self._ecrire()
        self.journal.ecrire("lecon_retenue", cle=c, sorte=sorte, nom=nom)
        return self.lecons[c]

    def oublier(self, c):
        lecon = self.lecons.pop(c, None)
        if lecon:
            self._ecrire()
            self.journal.ecrire("lecon_oubliee", cle=c, nom=lecon["nom"])
        return lecon

    def tout_oublier(self):
        combien = len(self.lecons)
        if combien:
            self.lecons = {}
            self._ecrire()
            self.journal.ecrire("lecons_toutes_oubliees", combien=combien)
        return combien

    def trouver(self, texte, sorte=None):
        """La leçon dont la clé est exactement ce texte. Rend (clé, leçon) ou None."""
        c = cle(texte)
        lecon = self.lecons.get(c)
        return (c, lecon) if lecon and sorte in (None, lecon["sorte"]) else None

    def dans(self, phrase, sorte=None):
        """La leçon dont la clé est dite, en mots entiers, dans la phrase (la plus longue d'abord)."""
        p = f" {simple(phrase)} "
        for c in sorted(self.lecons, key=len, reverse=True):
            if f" {c} " in p and sorte in (None, self.lecons[c]["sorte"]):
                return c, self.lecons[c]
        return None

    def compter(self, c, reussi):
        lecon = self.lecons.get(c)
        if lecon:
            lecon["reussites" if reussi else "rates"] += 1
            lecon["servie"] = time.strftime("%Y-%m-%d %H:%M")
            self._ecrire()
            self.journal.ecrire("lecon_servie", cle=c, nom=lecon["nom"], reussi=reussi)


class Apprentissage:
    """Ce que le programme fait d'une phrase AVANT le cerveau : répondre à une question en cours (oui ou non),
    apprendre, oublier, lister, et lancer directement une chose apprise. Rend les phrases à dire, ou None si la
    phrase est pour le cerveau."""

    def __init__(self, carnet, boite, journal, musique=None, apps=None):
        self.carnet, self.boite, self.journal = carnet, boite, journal
        self.musique, self.apps = musique, apps
        self.question = None  # la question posée par Lia, qui attend « oui » ou « non »
        self.recente = None  # (clé, instant) de la leçon apprise ou servie en dernier
        self.vient_d_oublier = False  # le cerveau doit alors oublier aussi ses derniers échanges

    # --- les questions de Lia ------------------------------------------------------------------------------
    def poser(self, sur_oui, sur_non="D'accord, je ne fais rien.", quoi="", delai: float = QUESTION_DELAI, lire=None,
              redemande="Je n'ai pas compris ta réponse. Oui, ou non ?", abandon=None):
        """Lia vient de poser une question : `sur_oui()` rend la phrase à dire si Alex répond oui.
        `lire(entendu)`, s'il est donné, remplace la lecture ordinaire : il rend « oui », « non », « flou » (une réponse
        qui n'est ni l'un ni l'autre : Ana redemande une fois, puis dit `abandon`) ou None (une autre demande : la
        question tombe). Sert à l'envoi d'un message, où seul un oui net compte (décision d'Alex, 2026-12-04)."""
        self.question = {"sur_oui": sur_oui, "sur_non": sur_non, "fin": time.time() + delai, "quoi": quoi,
                         "lire": lire, "redemande": redemande, "abandon": abandon or sur_non}

    def _repondre(self, entendu):
        q, self.question = self.question, None  # une question ne vaut que pour la phrase suivante
        if not q or time.time() > q["fin"]:
            if q and q.get("lire"):
                self.journal.ecrire("question_expiree", quoi=q["quoi"], entendu=entendu)
            return None
        if q.get("lire"):
            sens = q["lire"](entendu)
            if sens in ("oui", "non"):
                self.journal.ecrire("question_reponse", quoi=q["quoi"], reponse=sens, entendu=entendu)
                return [q["sur_oui"]()] if sens == "oui" else [q["sur_non"]]
            if sens == "flou":
                self.journal.ecrire("question_abandonnee" if q.get("redemandee") else "question_redemandee",
                                    quoi=q["quoi"], entendu=entendu)
                if q.get("redemandee"):
                    return [q["abandon"]]
                self.question = dict(q, redemandee=True)
                return [q["redemande"]]
            self.journal.ecrire("question_laissee", quoi=q["quoi"], entendu=entendu)
            return None
        if len(entendu.split()) > REPONSE_MOTS_MAX:
            return None
        if (not OUI.search(entendu) and not NON.search(entendu) and len(entendu.split()) <= REPONSE_FLOUE_MOTS
                and not q.get("redemandee")):
            # Un ou deux mots, ni oui ni non : ce n'est pas une nouvelle demande. Lia redemande, une seule fois.
            self.question = dict(q, redemandee=True)
            self.journal.ecrire("question_redemandee", quoi=q["quoi"], entendu=entendu)
            return ["Je n'ai pas compris ta réponse. Oui, ou non ?"]
        if OUI.search(entendu):
            self.journal.ecrire("question_reponse", quoi=q["quoi"], reponse="oui", entendu=entendu)
            return [q["sur_oui"]()]
        if NON.search(entendu):
            self.journal.ecrire("question_reponse", quoi=q["quoi"], reponse="non", entendu=entendu)
            return [q["sur_non"]]
        return None

    # --- apprendre -----------------------------------------------------------------------------------------
    def _proposer(self, dit, sorte, nom, cible, phrase, **plus):
        c = cle(dit)
        if not self.carnet.cle_valable(c):
            return [f"« {_net(dit)} » est trop court ou trop courant pour que je le retienne. Choisis un autre nom."]

        def retenir():
            self.carnet.retenir(dit, sorte, nom, cible, **plus)
            self.recente = (c, time.time())
            return "C'est retenu."

        self.journal.ecrire("lecon_proposee", cle=c, sorte=sorte, nom=nom)
        self.poser(retenir, "D'accord, je ne retiens rien.", quoi=f"retenir {c} = {nom}")
        return [phrase + " Je retiens ?"]

    def _apprendre(self, dit, valeur):
        dit, valeur = _net(dit), EPELE.sub("", _net(valeur))
        if not dit or not valeur:
            return [AIDE]
        parle_musique = bool(MOTS_DE_MUSIQUE.search(simple(f"{dit} {valeur}")))
        app = self.apps.connue(valeur) if self.apps and not parle_musique else None
        if app:
            affiche, cible = app
            return self._proposer(dit, "app", affiche, cible,
                                  f"Quand tu diras « {dit} », j'ouvrirai {affiche}.")
        if not self.musique:
            return [AIDE]
        trouve = self.musique.trouver_pour_lecon(valeur)
        if "a_dire" in trouve:
            return [trouve["a_dire"]]
        return self._proposer_musique(dit, trouve)

    def _proposer_musique(self, dit, m):
        titre = m["adresse"].startswith("spotify:track:")
        quoi = f"{m['nom']}, de {m['artiste']}" if titre and m.get("artiste") else m["nom"]
        return self._proposer(dit, "musique", m["nom"], m["adresse"], f"Quand tu diras « {dit} », je mettrai {quoi}.",
                              artiste=m.get("artiste", ""))

    # --- oublier, lister -----------------------------------------------------------------------------------
    def _oublier(self, reste, entendu):
        reste = _net(reste)
        if OUBLIE_CA.match(reste):
            if not self.recente or time.time() - self.recente[1] > RECENTE:
                return None  # « oublie ça » sans leçon récente : c'est une phrase pour le cerveau
            trouve = self.carnet.lecons.get(self.recente[0]) and (self.recente[0], self.carnet.lecons[self.recente[0]])
        elif OUBLIE_TOUT.match(reste):
            if not self.carnet.lecons:
                return ["Je n'ai rien retenu pour l'instant."]

            def tout():
                self.carnet.tout_oublier()
                self.vient_d_oublier = True
                return "C'est fait, j'ai tout oublié. La copie d'hier reste sur le Mac."

            self.poser(tout, "D'accord, je garde tout.", quoi="tout oublier")
            return ["Tu veux que j'oublie toutes mes leçons ?"]
        else:
            nom = OUBLIE_DEBUT.sub("", reste)
            trouve = self.carnet.trouver(nom) or next(
                ((c, l) for c, l in self.carnet.lecons.items() if simple(l["nom"]) == simple(nom)), None)
            if not trouve:
                parle_de_lecon = re.search(r"retenu|appris|le[cç]on", entendu, re.IGNORECASE)
                return ["Je n'ai rien retenu sous ce nom."] if parle_de_lecon else None
        if not trouve:
            return None
        c, lecon = trouve
        self.carnet.oublier(c)
        self.recente, self.vient_d_oublier = None, True
        return [f"C'est oublié : « {lecon['dit']} » ne veut plus dire {lecon['nom']}."]

    def _lister(self):
        lecons = list(self.carnet.lecons.values())
        if not lecons:
            return ["Je n'ai encore rien retenu."]
        dites = [f"« {l['dit']} », c'est {l['nom']}" for l in lecons[-5:]]
        suite = " Les plus anciennes sont dans le carnet." if len(lecons) > 5 else ""
        return ["J'ai retenu : " + " ; ".join(dites) + "." + suite]

    # --- se servir d'une leçon, sans le cerveau ------------------------------------------------------------
    def _servir(self, entendu, tour):
        trouve = self.carnet.dans(entendu)
        if not trouve:
            return None
        c, lecon = trouve
        if lecon["sorte"] == "musique" and JOUER.search(entendu):
            action = "jouer_similaire" if COMME.search(simple(entendu)) else "jouer_artiste"
            r = self.boite.executer("musique", {"action": action, "recherche": lecon["dit"]}, tour)
        elif lecon["sorte"] == "app" and OUVRIR.search(entendu):
            r = self.boite.executer("ouvrir_app", {"nom": lecon["dit"]}, tour)
            if r.sorte == "fait" and not r.phrase:
                r.phrase = f"J'ouvre {r.faits.get('app', lecon['nom'])}."
        else:
            return None  # la leçon est dite, mais pas dans un ordre simple : le cerveau s'en occupe
        self.recente = (c, time.time())
        return [r.phrase or "C'est fait."]

    # --- dire ce qu'elle a entendu et fait -----------------------------------------------------------------
    @staticmethod
    def _geste(e):
        nom, args, r = e.get("nom"), e.get("arguments") or {}, e.get("resultat") or {}
        if "erreur" in r:
            return None
        if nom == "creer_minuteur":
            return f"lancé un minuteur de {r.get('duree', 'quelques minutes')}"
        if nom == "musique":
            return f"mis {r['lance']}" if r.get("lance") else GESTES_MUSIQUE.get(args.get("action"), "commandé la musique")
        if nom == "ouvrir_app":
            return f"ouvert {r.get('app', 'une app')}"
        if nom == "agir_dans_une_app":
            return f"fait un geste dans {r.get('app', 'une app')}"
        return {"demander_yukkai": "posé ta question à Yukkai", "confier_a_claude": "confié un travail à Claude",
                "date_et_heure": "regardé l'heure", "jours_avant": "compté les jours",
                "calculer": "fait le calcul"}.get(nom)

    def _expliquer(self):
        """Les faits de la demande d'avant, lus dans le journal de cette session : la phrase entendue, les gestes."""
        evenements = list(getattr(self.journal, "evenements", []))
        demandes = [i for i, e in enumerate(evenements) if e.get("type") in ("demande", "echo_demande")]
        if len(demandes) < 2:
            return ["Je n'ai encore rien fait depuis que tu m'as lancée."]
        avant = evenements[demandes[-2]:demandes[-1]]
        entendu = _net(avant[0].get("entendu", ""))
        gestes = [g for g in (self._geste(e) for e in avant if e.get("type") == "outil_execute") if g]
        self.journal.ecrire("explication", entendu=entendu, gestes=gestes)
        if not gestes:
            return [f"J'avais entendu « {entendu} », et je n'ai rien fait d'autre que te répondre."]
        fait = " et ".join(gestes)
        return [f"J'avais entendu « {entendu} », et j'ai {fait}. Si ce n'est pas ce que tu voulais, c'est que j'ai "
                "mal compris."]

    # --- l'entrée ------------------------------------------------------------------------------------------
    def traiter(self, entendu, tour):
        entendu = sans_nom(" ".join(str(entendu).split()))
        en_attente = self.question is not None
        reponse = self._repondre(entendu)
        if reponse:
            return reponse
        if not en_attente and len(entendu.split()) <= SEUL and not re.search(r"stop", entendu, re.IGNORECASE):
            # Un « non » ou un « oui » tout seul n'est pas une demande : le cerveau y répondait par un geste au
            # hasard (un minuteur, puis la musique, 2026-11-29). Lia ne fait rien.
            if NON.search(entendu):
                return ["D'accord."]
            if OUI.search(entendu) and not MERCI.search(entendu):
                return ["Je t'écoute."]
        micro = self._micro(entendu) or self._contacts(entendu)
        if micro:
            return micro
        try:  # « Qu'est-ce que tu sais faire dans WhatsApp ? » : les listes d'actions de VoiceAction (chef/actions.py)
            import actions
            sait = actions.ce_que_je_sais_faire(entendu)
        except Exception:  # noqa: BLE001 - une liste illisible ne rend pas Ana muette
            sait = None
        if sait:
            self.journal.ecrire("actions_listees", entendu=entendu)
            return sait
        try:  # « Appelle Marie Dupont sur WhatsApp » : l'appel protégé de la liste ; VoiceAction demande le oui d'Alex
            appel = actions.appel_dit(entendu)
        except Exception:  # noqa: BLE001
            appel = None
        if appel and appel.get("refus"):
            self.journal.ecrire("appel_refuse", entendu=entendu)
            return [appel["refus"]]
        if appel and "faire_action" in getattr(self.boite, "outils", {}):
            r = self.boite.executer("faire_action", {"app": appel["app"]["nom"], "action": appel["action"]["id"],
                                                     **appel["parametres"]}, tour)
            return [r.phrase or "C'est fait."]
        try:  # « Dans WhatsApp, va dans Actus » : une action de la liste, dite par son libellé (actions.action_dite)
            dite = actions.action_dite(entendu)
        except Exception:  # noqa: BLE001
            dite = None
        if dite and "faire_action" in getattr(self.boite, "outils", {}):
            app, action = dite
            r = self.boite.executer("faire_action", {"app": app["nom"], "action": action["id"]}, tour)
            return [r.phrase or "C'est fait."]
        if POURQUOI.search(entendu):
            return self._expliquer()
        m = RETIENS_CA.match(entendu)
        if m:
            dernier = self.musique and self.musique.dernier
            if not dernier:
                return ["Je n'ai rien lancé que je puisse retenir. Mets d'abord la musique, puis redis-le-moi."]
            return self._proposer_musique(_net(m.group(1)), dernier)
        m = RETIENS_QUE.match(entendu)
        if m:
            return self._apprendre(m.group(1), m.group(2))
        if RETIENS.match(entendu):
            return [AIDE]
        m = OUBLIE.match(entendu)
        if m:  # avant « lister » : « oublie tout ce que tu as retenu »
            reponse = self._oublier(m.group(1), entendu)
            if reponse:
                return reponse
        elif LISTER.search(entendu):
            return self._lister()
        return self._servir(entendu, tour) or self._site(entendu, tour)

    def _micro(self, entendu):
        """« Coupe le micro. » (bug dicté par Alex le 2026-12-02) : commande fermée, décidée par le programme. Le geste
        est posé par lia.py dans boite.gestes["micro"] ; il n'existe que si le mot de réveil tourne. Seul le menu de la
        silhouette rallume le micro. Une phrase qui parle du micro sans commencer par l'ordre ne fait rien."""
        import sites  # ici seulement : le carnet se charge avant les outils
        net = sites.POLITESSE_DEBUT.sub("", sites.POLITESSE_FIN.sub(" ", entendu).strip(), count=1)
        if not (COUPER_MICRO.match(net) or PLUS_ECOUTER.match(net)):
            return None
        geste = (getattr(self.boite, "gestes", None) or {}).get("micro")
        if geste is None:
            self.journal.ecrire("micro_a_la_voix", fait=False)
            return ["Je ne peux pas couper mon micro ici."]
        geste(False)
        self.journal.ecrire("micro_a_la_voix", fait=True)
        return ["Je coupe mon micro. Pour le rallumer, passe par le menu de la silhouette."]

    def _contacts(self, entendu):
        """« Ajoute Grégoire à ma liste de contacts autorisés » : jamais à la voix, et le programme le dit lui-même."""
        import sites  # ici seulement : le carnet se charge avant les outils
        net = sites.POLITESSE_DEBUT.sub("", sites.POLITESSE_FIN.sub(" ", entendu).strip(), count=1)
        if not (CHANGER_CONTACTS.match(net) and LISTE_CONTACTS.search(net) and sites.une_seule_phrase_courte(net)):
            return None
        self.journal.ecrire("contacts_a_la_voix", entendu=entendu, fait=False)
        return [CONTACTS_A_LA_MAIN]

    def _site(self, entendu, tour):
        """Un site nommé et un ordre (« mets une vidéo d'Amixem sur YouTube ») : le programme agit, sans demander au
        cerveau quel outil prendre (il répondait « je ne peux pas », 2026-12-02). Le garde-fou de l'outil reste."""
        import sites  # ici seulement : le carnet se charge avant les outils
        demande = sites.lire(entendu)
        agir = getattr(self.boite, "agir", None)
        commande = None if (demande and demande["recherche"]) else sites.lecture(
            entendu, bool(agir and agir.video_recente() and agir.video_a > getattr(self.boite, "musique_a", -1e9)))
        if self.boite is None or not (demande or commande):
            return None
        if commande:  # « arrête la vidéo » : le navigateur est choisi par l'outil (celui où la vidéo a été lancée)
            demande = {"navigateur": (agir and agir.video_dans) or sites.NAVIGATEUR_PAR_DEFAUT}
        if tour is None:
            from outils import Tour
            tour = Tour(entendu=entendu)
        # « Laisse tomber la musique, mets une vidéo… » : si la musique joue, elle est mise en pause d'abord (sinon la
        # vidéo partirait par-dessus). Spotify fermé ou déjà en pause n'est pas touché.
        avant = ""
        joue = getattr(self.musique, "joue", None)
        if sites.sans_la_musique(sites.NOM_ANA.sub("", " ".join(str(entendu).split())))[1] and joue and joue():
            pause = self.boite.executer("musique", {"action": "pause"}, tour)
            avant = "J'ai mis la musique en pause. " if pause.sorte == "fait" else ""
        r = self.boite.executer("agir_dans_une_app", {"app": demande["navigateur"]}, tour,
                                annoncer=getattr(tour, "annoncer", None))
        return [avant + (r.phrase or ("C'est fait." if r.sorte == "fait" else "Je n'ai pas réussi à le faire."))]
