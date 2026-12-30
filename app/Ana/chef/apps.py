"""Ouvrir une app du Mac à la voix (règle d'Alex du 2026-11-28 : Lia ouvre les apps elle-même, « omnipotence »).

Les apps sont celles des dossiers d'apps habituels, reconnues par leur nom de fichier (« Calculator ») et par
leur nom affiché en français par le Mac (« Calculatrice », lu par mdls). Quelques surnoms dits à voix haute
s'ajoutent (« Mozilla » pour Firefox, « Calculette »). L'app s'ouvre par son identifiant (`open -b`), pour ne
jamais confondre deux apps au nom proche (Yukkai et YukkaiDev).

Garde-fou : ouvrir une app ne fait rien d'autre que l'ouvrir. Jamais le gestionnaire de mots de passe
(skill garde-fou-assistant, partie 1), ni l'assistant de migration, qui ferme tout. L'outil est « sans risque »
dans Lia : il compte dans le plafond par heure et suit la règle de deux.
"""
import difflib
import re
import subprocess
import time
import unicodedata
from pathlib import Path

DOSSIERS = [Path("/Applications"), Path("/Applications/Utilities"), Path("/System/Applications"),
            Path("/System/Applications/Utilities"), Path.home() / "Applications"]
INTERDITES = {
    "com.apple.Passwords": "Je n'ouvre pas le gestionnaire de mots de passe : c'est une règle de sécurité.",
    "com.apple.MigrateAssistant":  # identifiant relevé sur ce Mac (pas « MigrationAssistant »)
        "Je n'ouvre pas l'assistant de migration : il fermerait toutes tes apps.",
}
SURNOMS = {"mozilla": "firefox", "mozillafirefox": "firefox", "chrome": "googlechrome", "calculette": "calculatrice",
           "watsapp": "whatsapp", "whatapp": "whatsapp", "whatsap": "whatsapp", "reglages": "reglagessysteme",
           "parametres": "reglagessysteme", "telegramme": "telegram", "claudeperso": "claudeperso"}
DEBUTS_INUTILES = ("lapplication", "lapp", "application", "app", "la", "le", "les", "l")
OUVERTURE_MAX = 20  # secondes


# Des sites, pas des apps du Mac : ils s'ouvrent dans un navigateur (« dans Firefox, va sur Gmail »).
SITES = {"gmail", "youtube", "google", "googleagenda", "googledrive", "outlook", "facebook", "instagram",
         "linkedin", "netflix", "amazon", "chatgpt", "twitter", "wikipedia"}


def _simple(texte):
    t = unicodedata.normalize("NFD", str(texte).lower())
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    return re.sub(r"[^a-z0-9]", "", t.replace(".app", ""))


def _sans_article(nom):
    mots = re.sub(r"[’']", " ", str(nom).lower()).split()
    while len(mots) > 1 and _simple(mots[0]) in DEBUTS_INUTILES:
        mots = mots[1:]
    return _simple(" ".join(mots))


class Apps:
    def __init__(self, journal, carnet=None):
        self.journal = journal
        self.carnet = carnet  # les surnoms appris (carnet.py)
        self._index = None  # clé simplifiée → (nom affiché, identifiant, chemin)

    def index(self):
        if self._index is None:
            chemins = [p for d in DOSSIERS if d.is_dir() for p in sorted(d.glob("*.app"))
                       if not p.name.startswith(".")]
            def lire(attribut):  # un appel par attribut : mdls les rend dans l'ordre alphabétique, pas demandé
                valeurs = subprocess.run(["mdls", "-raw", "-name", attribut, *map(str, chemins)],
                                         capture_output=True, text=True).stdout.split("\0")
                return [v if v != "(null)" else "" for v in valeurs] + [""] * len(chemins)

            affiches, idents = lire("kMDItemDisplayName"), lire("kMDItemCFBundleIdentifier")
            index = {}
            for i, p in enumerate(chemins):
                affiche = (affiches[i] or p.stem).removesuffix(".app")
                ident = idents[i]
                for cle in (_simple(p.stem), _simple(affiche)):
                    index.setdefault(cle, (affiche, ident, p))  # le premier dossier gagne
            self._index = index
        return self._index

    def connue(self, nom):
        """Pour apprendre un surnom : l'app qui porte exactement ce nom. Rend (nom affiché, clé) ou None."""
        cle = _sans_article(nom)
        cle = SURNOMS.get(cle, cle)
        return (self.index()[cle][0], cle) if cle in self.index() else None

    def trouver(self, nom):
        index = self.index()
        cle = _sans_article(nom)
        cle = SURNOMS.get(cle, cle)
        if cle in index:
            return index[cle]
        debuts = [k for k in index if len(cle) >= 4 and k.startswith(cle)]
        if len(debuts) == 1:
            return index[debuts[0]]
        if cle in SITES:  # « Gmail » ressemblait à « Mail » : Ana a ouvert l'app Mail (2026-12-01, 20 h 21)
            return None
        proches = difflib.get_close_matches(cle, list(index), n=1, cutoff=0.82)
        return index[proches[0]] if proches else None

    @staticmethod
    def _ouverte(ident, chemin):
        if ident:
            r = subprocess.run(["osascript", "-e", f'application id "{ident}" is running'],
                               capture_output=True, text=True)
            return r.stdout.strip() == "true"
        return subprocess.run(["pgrep", "-f", str(chemin)], capture_output=True).returncode == 0

    def ouvrir(self, args):
        demande = str(args.get("nom", "")).strip()
        lecon = self.carnet.trouver(demande, "app") if self.carnet else None
        trouve = (lecon and self.index().get(lecon[1]["cible"])) or self.trouver(demande)
        if trouve is None:
            self.journal.ecrire("app_introuvable", nom=demande)
            if _sans_article(demande) in SITES:
                return {"erreur": f"{demande} est un site web, pas une app : passe par agir_dans_une_app",
                        "a_dire": f"{demande} est un site, pas une app du Mac. Dis-moi par exemple : dans Firefox, "
                                  f"va sur {demande}."}
            return {"erreur": f"aucune app ne s'appelle « {demande} »",
                    "a_dire": f"Je ne trouve pas d'app qui s'appelle {demande} sur le Mac."}
        affiche, ident, chemin = trouve
        if ident in INTERDITES:
            self.journal.ecrire("app_interdite", nom=demande, app=affiche)
            return {"erreur": f"{affiche} : interdite", "a_dire": INTERDITES[ident]}
        deja = self._ouverte(ident, chemin)
        commande = ["open", "-b", ident] if ident else ["open", str(chemin)]
        r = subprocess.run(commande, capture_output=True, text=True)
        if r.returncode != 0:
            self.journal.ecrire("app_panne", app=affiche, erreur=r.stderr[-200:])
            return {"erreur": f"{affiche} ne s'est pas ouverte", "a_dire": f"Je n'ai pas réussi à ouvrir {affiche}."}
        fin = time.time() + OUVERTURE_MAX
        while not self._ouverte(ident, chemin) and time.time() < fin:
            time.sleep(0.5)
        self.journal.ecrire("app_ouverte", app=affiche, deja=deja)
        if lecon:
            self.carnet.compter(lecon[0], True)
        return {"app": affiche, "etait_deja_ouverte": deja}
