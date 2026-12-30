"""Confier un travail à Claude (partie 5) : lancé à la voix, fait sans écran dans un projet d'Alex.

Choix d'Alex (2026-11-28) :
- le programme est le Claude Code de l'app « Claude », retrouvé à chaque fois dans son dossier (il change
  à chaque mise à jour de l'app) : rien à installer (D10, D11) ;
- la connexion est le jeton rangé par outils/claude/creer-jeton.command (lisible par Alex seul) ;
- Claude garde les réglages normaux d'Alex (~/.claude : ses règles, ses skills, la mémoire de ses projets),
  comme l'onglet Code de l'app ; seules les règles d'autorisation des projets sont ignorées (« user » seulement),
  pour qu'aucune ne laisse passer une commande sans le téléphone ;
- Claude travaille dans le projet nommé (un dossier de « Projets »), ou dans un dossier neuf de
  « Projets/Lia travaux » si aucun projet n'est dit ;
- il lit, cherche, écrit et modifie les fichiers DU PROJET et consulte le web sans demander ; CHAQUE commande
  (même celles que Claude Code laisse passer d'office, comme ls, cat ou wc : règle « ask » sur Bash), toute
  lecture hors du projet et tout autre outil passent par claude_autorisation.py, qui crée une demande de
  validation sur le téléphone, avec la commande en entier, et attend l'empreinte d'Alex ;
- il peut envoyer à Alex textes et fichiers (outil envoyer_a_alex) : ils arrivent dans la Boîte de l'app.
Jamais --dangerously-skip-permissions, jamais --bare. Un travail à la fois. À la fin, Lia le dit au Mac, et le
résumé de Claude arrive dans la Boîte.
"""
import json
import os
import re
import secrets
import subprocess
import sys
import tempfile
import threading
import time
import unicodedata
from pathlib import Path

import reglages

ICI = Path(__file__).resolve().parent
ACTION = "commande_claude"
# Garde-fou d'Alex (2026-11-29, 21 h 20) : un travail ne part chez Claude que si sa phrase nomme Claude. Sinon,
# Lia demande d'abord, et Alex confirme sur le téléphone ou à la voix. À 21 h 16, « Noncore, na vekinca » (« Korn »
# mal entendu) avait lancé un travail ; à 16 h 36, un sous-titre inventé sur du silence aussi.
PROPOSITION = "confier_a_claude"
MOT_CLAUDE = re.compile(r"\bcl(?:au|o|ô|oo)des?\b", re.IGNORECASE)
OUI = re.compile(r"^\W*(oui|ouais|ok|okay|d['’]accord|vas[- ]y|go|confirme|c['’]est bon)\b", re.IGNORECASE)
OUI_DELAI = 120  # secondes pendant lesquelles un « oui » à la voix vaut pour la dernière proposition
OUI_MOTS_MAX = 6  # « oui », « oui vas-y » : une confirmation est courte
# Outils de fichiers : permis sans le téléphone quand leur chemin est DANS le dossier du travail (ou le dossier
# temporaire). Les règles de Claude Code ne reconnaissent pas les chemins d'Alex (le dossier « Projets » finit
# par une espace) : chaque écriture partait au téléphone (vu le 2026-11-28). Notre relais compare lui-même.
OUTILS_FICHIERS = {"Read", "Write", "Edit", "MultiEdit", "NotebookEdit", "Glob", "Grep"}
CONSIGNE = (
    "Travail confié par Alex à la voix, par son assistante Ana. Il n'est pas devant l'écran. Travaille dans ce "
    "dossier. Tu peux lire, écrire et modifier les fichiers et consulter le web. Chaque commande du terminal "
    "sera validée par Alex sur son téléphone, une à une, avec ta description : n'en lance que si elle est "
    "vraiment utile, et décris-la en français simple. Pour lui envoyer un document (texte, capture, page HTML, "
    "audio, fichier), utilise l'outil envoyer_a_alex avec un titre clair ; le fichier doit être dans ce dossier "
    "ou dans le dossier temporaire. Ne pousse rien en ligne (pas de git push), ne supprime rien, n'envoie rien à "
    "personne d'autre. À la fin, résume en trois phrases simples, en français, sans jargon, ce que tu as fait et "
    "ce qui reste à faire.\n\nDemande d'Alex : "
)


def _simple(texte):
    texte = unicodedata.normalize("NFKD", texte.casefold())
    return re.sub(r"[^a-z0-9]", "", "".join(c for c in texte if not unicodedata.combining(c)))


def programme():
    """Le Claude Code de l'app « Claude » le plus récent, ou None."""
    trouves = sorted(Path(reglages.CLAUDE_APP).glob("*/*/claude.app/Contents/MacOS/claude"),
                     key=lambda p: [int(x) if x.isdigit() else 0 for x in p.parts[-6].split(".")])
    return trouves[-1] if trouves else None


def dans_le_travail(entree, dossier):
    """Vrai si le chemin d'un outil de fichiers est dans le dossier du travail ou le dossier temporaire."""
    chemin = entree.get("file_path") or entree.get("notebook_path") or entree.get("path") or "."
    if not isinstance(chemin, str):
        return False
    p = Path(chemin).expanduser()
    p = (p if p.is_absolute() else Path(dossier) / p).resolve()
    for permis in (Path(dossier).resolve(), Path(tempfile.gettempdir()).resolve()):
        if p == permis or permis in p.parents:
            return True
    return False


def dossier_du_projet(nom, tache):
    """Le dossier du projet nommé, ou un dossier neuf de « Lia travaux » ; rend (dossier, problème)."""
    racine = Path(reglages.DOSSIER_PROJETS)
    if not nom:
        sujet = re.sub(r"[^\w]+", " ", tache).strip()[:40].strip() or "travail"
        dossier = racine / "Lia travaux" / f"{time.strftime('%Y-%m-%d %H%M')} {sujet}"
        dossier.mkdir(parents=True, exist_ok=True)
        return dossier, ""
    projets = [d for d in racine.iterdir() if d.is_dir() and not d.name.startswith(".")]
    cherche = _simple(nom)
    exacts = [d for d in projets if _simple(d.name) == cherche]
    proches = exacts or [d for d in projets if cherche and (cherche in _simple(d.name) or _simple(d.name) in cherche)]
    if len(proches) == 1:
        return proches[0], ""
    noms = ", ".join(sorted(d.name.strip() for d in (proches or projets)))
    if proches:
        return None, f"plusieurs projets ressemblent à « {nom} » : {noms}"
    return None, f"aucun projet « {nom} » dans Projets ; les projets sont : {noms}"


class Travaux:
    def __init__(self, journal, validations, boite, annoncer):
        self.journal, self.validations, self.boite, self.annoncer = journal, validations, boite, annoncer
        self.liste_travaux: list[dict] = []
        self.en_cours: dict | None = None
        self._secret = ""
        self._verrou = threading.Lock()
        self.proposition: dict | None = None  # le travail proposé à Alex, qui attend son accord
        self.poser = None  # branché par lia.py : la question de Lia, à laquelle « oui » répond sans le cerveau

    # --- l'outil du cerveau -------------------------------------------------------------------------------
    def confier_a_la_voix(self, args):
        """L'outil « confier_a_claude » : lancé tout de suite si la phrase d'Alex nomme Claude ; sinon proposé, et
        lancé seulement après son accord (téléphone, ou « oui » à la voix dans les deux minutes)."""
        phrase = " ".join(str(args.get("phrase", "")).split())
        args = {k: v for k, v in args.items() if k != "phrase"}
        if MOT_CLAUDE.search(phrase):
            self._oublier_proposition()
            return self.confier(args)
        p = self.proposition
        if p and OUI.search(phrase) and len(phrase.split()) <= OUI_MOTS_MAX and time.time() - p["depuis"] < OUI_DELAI:
            self.journal.ecrire("claude_travail_accepte", par="voix", phrase=phrase, tache=p["args"].get("tache"))
            self._oublier_proposition()
            return self.confier(p["args"])
        tache = str(args.get("tache", "")).strip()
        if not tache:
            return {"erreur": "tâche vide", "a_dire": "Dis-moi ce que Claude doit faire."}
        montre = {"Travail pour Claude": tache, "Projet": str(args.get("projet") or "").strip() or "nouveau dossier"}
        self._oublier_proposition()
        jeton = self.validations.demander(PROPOSITION, montre)
        self.proposition = {"jeton": jeton, "args": args, "montre": montre, "depuis": time.time()}
        self.journal.ecrire("claude_travail_propose", tache=tache, phrase=phrase, jeton=jeton)
        threading.Thread(target=self._attendre_le_telephone, args=(jeton,), daemon=True).start()
        if self.poser:  # le « oui » d'Alex est reconnu par le programme : le cerveau n'avait aucune raison de
            # rappeler cet outil en entendant « oui » (défaut vu en relisant le code, 2026-11-29)
            self.poser(lambda: self._oui_a_la_voix(jeton), "D'accord, je ne confie rien à Claude.",
                       quoi=f"confier à Claude : {tache[:60]}")
        return {"erreur": "accord demandé : la phrase ne nomme pas Claude",
                "a_dire": f"Tu veux que je confie ça à Claude : « {tache[:120]} » ? Dis « oui », ou valide sur ton "
                          "téléphone."}

    def _oui_a_la_voix(self, jeton):
        p = self.proposition
        if not p or p["jeton"] != jeton:
            return "Cette demande n'est plus en attente."
        self.journal.ecrire("claude_travail_accepte", par="voix", tache=p["args"].get("tache"))
        self._oublier_proposition()
        r = self.confier(p["args"])
        return ("C'est parti, je confie ça à Claude." if "erreur" not in r
                else f"Claude n'a pas pu commencer : {r['erreur']}.")

    def _oublier_proposition(self):
        p, self.proposition = self.proposition, None
        if p:
            self.validations.refuser(p["jeton"])  # elle disparaît du téléphone : jamais lancée deux fois

    def _attendre_le_telephone(self, jeton):
        """Si Alex valide la proposition sur le téléphone, le travail part (et Lia le dit sur le Mac)."""
        while True:
            time.sleep(1.0)
            etat = self.validations.etat(jeton)
            if etat == "attente":
                continue
            p = self.proposition
            if etat != "accordee" or not p or p["jeton"] != jeton:
                return  # refusée, expirée, ou remplacée par une autre
            self.validations.utiliser(PROPOSITION, p["montre"])
            self.proposition = None
            self.journal.ecrire("claude_travail_accepte", par="téléphone", tache=p["args"].get("tache"))
            r = self.confier(p["args"])
            self.annoncer("C'est validé : Claude commence." if "erreur" not in r
                          else f"Claude n'a pas pu commencer : {r['erreur']}.")
            return

    def confier(self, args):
        tache = str(args.get("tache", "")).strip()
        nom = str(args.get("projet", "") or "").strip()
        with self._verrou:
            if self.en_cours:
                return {"erreur": f"Claude travaille déjà sur « {self.en_cours['tache'][:80]} » : "
                                  "un travail à la fois"}
        claude = programme()
        if not claude:
            return {"erreur": "le Claude Code de l'app « Claude » est introuvable"}
        jeton = Path(reglages.CLAUDE_JETON)
        if not jeton.exists() or not jeton.read_text(encoding="utf-8").strip():
            return {"erreur": "Claude n'a pas encore son jeton de connexion (outils/claude/creer-jeton.command)"}
        dossier, probleme = dossier_du_projet(nom, tache)
        if probleme:
            return {"erreur": probleme}
        travail = {"id": secrets.token_hex(4), "tache": tache, "projet": dossier.name.strip(), "dossier": dossier,
                   "etat": "en cours", "debut": time.time(), "resume": "", "commandes": 0}
        with self._verrou:
            if self.en_cours:
                return {"erreur": "Claude vient de commencer un autre travail : un travail à la fois"}
            self.en_cours, self._secret = travail, secrets.token_hex(16)
            self.liste_travaux = ([travail] + self.liste_travaux)[:10]
        self.journal.ecrire("claude_travail_confie", travail=travail["id"], projet=travail["projet"], tache=tache)
        threading.Thread(target=self._mener, args=(travail, claude), daemon=True).start()
        return {"travail": "confié à Claude, il travaille en fond", "projet": travail["projet"],
                "fin": "Ana préviendra quand Claude aura fini ; chaque commande se valide sur le téléphone"}

    # --- ce que le téléphone voit --------------------------------------------------------------------------
    def liste(self):
        with self._verrou:
            return [{"id": t["id"], "tache": t["tache"], "projet": t["projet"], "etat": t["etat"],
                     "resume": t["resume"], "commandes": t["commandes"], "depuis": int(time.time() - t["debut"])}
                    for t in self.liste_travaux]

    # --- ce que demande claude_autorisation.py (sur le Mac seulement, avec le secret du travail) ----------
    def _travail_du_secret(self, travail_id, secret):
        with self._verrou:
            t = self.en_cours
            if t and t["id"] == travail_id and secrets.compare_digest(self._secret, str(secret)):
                return t
        return None

    def autoriser(self, travail_id, secret, outil, entree):
        travail = self._travail_du_secret(travail_id, secret)
        if not travail:
            self.journal.ecrire("claude_autorisation_refusee", raison="travail ou secret inconnu", outil=outil)
            return {"decision": "deny", "message": "Demande d'autorisation inconnue."}
        entree = entree if isinstance(entree, dict) else {}
        if outil in OUTILS_FICHIERS and dans_le_travail(entree, travail["dossier"]):
            self.journal.ecrire("claude_fichier_permis", travail=travail_id, outil=outil,
                                chemin=str(entree.get("file_path") or entree.get("path") or "."))
            return {"decision": "allow"}
        commande = entree.get("command") if isinstance(entree.get("command"), str) else json.dumps(
            entree, ensure_ascii=False)
        arguments = {"projet": travail["projet"], "outil": outil, "commande": commande[:4000],
                     "pourquoi": str(entree.get("description", ""))[:500]}
        jeton = self.validations.demander(ACTION, arguments)
        self.journal.ecrire("claude_demande_commande", travail=travail_id, outil=outil, commande=commande[:4000])
        fin = time.monotonic() + reglages.CLAUDE_ATTENTE_VALIDATION
        while time.monotonic() < fin:
            if self.validations.utiliser(ACTION, arguments):
                with self._verrou:
                    travail["commandes"] += 1
                return {"decision": "allow"}
            if self.validations.etat(jeton) == "inconnue":
                return {"decision": "deny", "message": "Alex a refusé cette commande sur son téléphone. Ne la "
                                                       "relance pas ; continue sans elle, ou explique ce qui manque."}
            time.sleep(0.5)
        self.validations.refuser(jeton)
        return {"decision": "deny", "message": "Pas de réponse d'Alex à temps : commande refusée."}

    def envoyer(self, travail_id, secret, titre, texte="", chemin=""):
        travail = self._travail_du_secret(travail_id, secret)
        if not travail:
            return {"erreur": "envoi inconnu"}
        return self.boite.deposer(titre, texte, chemin, dossiers_permis=(travail["dossier"],),
                                  travail=travail_id, projet=travail["projet"])

    # --- le travail lui-même ----------------------------------------------------------------------------------
    def _mener(self, travail, claude):
        resume, etat = "", "échoué"
        # Les réglages normaux d'Alex (~/.claude) ; seule la connexion change : son jeton, pas celle de l'app.
        env = {k: v for k, v in os.environ.items() if not k.startswith(("CLAUDE", "ANTHROPIC"))}
        env["CLAUDE_CODE_OAUTH_TOKEN"] = Path(reglages.CLAUDE_JETON).read_text(encoding="utf-8").strip()
        debut = time.monotonic()
        with tempfile.TemporaryDirectory(prefix="lia-claude-") as d:
            mcp = Path(d) / "mcp.json"
            mcp.write_text(json.dumps({"mcpServers": {"lia": {
                "command": sys.executable, "args": ["-I", str(ICI / "claude_autorisation.py")],
                "env": {"LIA_PORTE": f"http://127.0.0.1:{reglages.PORT_PORTE_VALIDATIONS}",
                        "LIA_TRAVAIL": travail["id"], "LIA_SECRET": self._secret}}}}), encoding="utf-8")
            os.chmod(mcp, 0o600)
            # Le dossier du travail par « ./** » (relatif au dossier où Claude travaille) : un chemin complet avec
            # des espaces (« Projets/Lia travaux/… ») n'était pas reconnu, et chaque écriture partait au
            # téléphone (vu le 2026-11-28). Le dossier temporaire, lui, n'a pas d'espace.
            temporaire = str(Path(tempfile.gettempdir()).resolve())
            permis = ["Read(./**)", "Edit(./**)", f"Read(/{temporaire}/**)", f"Edit(/{temporaire}/**)"]
            permis += reglages.CLAUDE_OUTILS.split(",")
            # « ask » sur Bash : même les commandes dites en lecture seule passent par le téléphone.
            regles = json.dumps({"permissions": {"ask": ["Bash"]}})
            commande = [str(claude), "-p", CONSIGNE + travail["tache"], "--output-format", "stream-json",
                        "--verbose", "--allowedTools", ",".join(permis), "--mcp-config", str(mcp),
                        "--permission-prompt-tool", "mcp__lia__autoriser", "--setting-sources", "user",
                        "--settings", regles]
            try:
                p = subprocess.Popen(commande, cwd=travail["dossier"], env=env, stdout=subprocess.PIPE,
                                     stderr=subprocess.STDOUT, text=True)
                minuterie = threading.Timer(reglages.CLAUDE_DUREE_MAX, p.kill)
                minuterie.start()
                for ligne in p.stdout:  # type: ignore[union-attr]
                    try:
                        evenement = json.loads(ligne)
                    except json.JSONDecodeError:
                        continue
                    if evenement.get("type") == "result":
                        resume = str(evenement.get("result", ""))[:4000]
                        etat = "échoué" if evenement.get("is_error") else "fini"
                p.wait()
                minuterie.cancel()
                if time.monotonic() - debut >= reglages.CLAUDE_DUREE_MAX:
                    etat, resume = "échoué", "Arrêté : le travail a dépassé le temps permis."
            except OSError as e:
                resume = f"Claude n'a pas pu démarrer : {e}"
        with self._verrou:
            travail["etat"], travail["resume"] = etat, resume or "Claude n'a rien rendu."
            self.en_cours, self._secret = None, ""
        self.journal.ecrire("claude_travail_fini", travail=travail["id"], etat=etat, resume=travail["resume"][:500],
                            commandes=travail["commandes"], secondes=round(time.monotonic() - debut))
        self.boite.deposer(f"Claude, {travail['projet']} : {'fini' if etat == 'fini' else 'pas abouti'}",
                           texte=f"Demande : {travail['tache']}\n\n{travail['resume']}", travail=travail["id"],
                           projet=travail["projet"])
        phrase = (f"Claude a fini le travail sur {travail['projet']}. Le résumé est dans ta boîte."
                  if etat == "fini" else f"Le travail de Claude sur {travail['projet']} n'a pas abouti. "
                                          "Le détail est dans ta boîte.")
        try:
            self.annoncer(phrase)
        except Exception:  # noqa: BLE001 — l'annonce ne doit pas casser le travail
            pass
