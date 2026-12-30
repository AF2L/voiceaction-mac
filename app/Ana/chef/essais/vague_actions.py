#!/usr/bin/env python3
"""Grande vague d'essais des listes d'actions, sur la VRAIE VoiceAction (hors série ; demande d'Alex du 2026-12-06 :
« tu lances une action textuelle dans VoiceAction comme si c'était une commande humaine transmise par Whisper… tous
les tests possibles… on classifie celles qui sont sûres, celles qui sont à compléter et celles qui sont impossibles »).

Pour chaque action d'une liste, trois voies :
  1. la phrase naturelle, comme Alex la dirait (« Dans Safari, zoom avant. ») → voiceaction_instruct ;
  2. la phrase « clique sur <nom> » (la grammaire que VoiceAction annonce) → voiceaction_instruct ;
  3. le rejeu par la liste (voiceaction_run_action), le chemin qu'Ana utilise.
Classement : sûre (la liste ET une phrase marchent, avec preuve) ; à compléter (une seule voie, ou sans preuve) ;
impossible (rien ne marche). Les actions qui toucheraient tes données, tes discussions, tes appels ou tes fenêtres ne
sont PAS essayées : elles sont rangées « pas essayées », avec la raison.

Usage :
  python -I chef/essais/vague_actions.py --tri          trier sans rien toucher (aucun appel à VoiceAction)
  python -I chef/essais/vague_actions.py --essai 6      essayer les 6 premières (chef/essais/travail/vague-actions-essai.jsonl)
  python -I chef/essais/vague_actions.py                toute la vague (vague-actions.jsonl, .txt, -classement.md)
  python -I chef/essais/vague_actions.py --classer      refaire le classement depuis le .jsonl
"""
import json
import re
import sys
import time
import uuid
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parent))
sys.path.insert(0, str(ICI.parent.parent / "outils" / "voiceaction"))
import actions  # noqa: E402

TRAVAIL = ICI / "travail"
FINIS = {"completed", "refused", "failed", "cancelled", "unproven", "refusal", "error", "done", "send_refused"}
NAVIGATEURS = ("chrome", "firefox", "safari")
PAGE_NEUTRE = "https://fr.wikipedia.org/wiki/Accueil"
plat = actions.plat

# Pas essayées (raison dite à Alex). L'ordre compte : la première raison qui colle.
EXCLUSIONS = [
    (r"\b(fermer le menu ou la bulle ouverte)\b", None),  # Échap : essayée
    (r"\b(fermer|tout fermer|fermer les autres|fermer les onglets)\b", "fermerait tes fenêtres, onglets ou discussions"),
    (r"\bmasquer\b", "cacherait tes apps"),
    (r"\bmenu appel\b|\bnouvel appel\b|\blien d appel\b|\bappel de groupe\b|\bpartage d ecran\b",
     "il faut un appel en cours, ou lancerait un appel"),
    (r"\b(archiver|mode silencieux|marquer comme|toujours menu discussion|1 semaine|8 heures|modifier le dernier|"
     r"reagir au dernier|repondre au dernier|exporter la discussion|epingler menu discussion)\b",
     "changerait une vraie discussion WhatsApp"),
    (r"\b(discussion precedente|discussion suivante|ouvrir dans une nouvelle fenetre)\b",
     "ouvrirait une autre discussion (accusé de lecture chez la personne)"),
    (r"\b(plein ecran|onglets verticalement|travailler hors connexion|par defaut|mode de depannage|caster|"
     r"ajouter au dock|groupe d onglets|regrouper|epingler|deplacer l onglet|nouvelle fenetre|creer un profil|"
     r"importer|diagnostic|reduire la barre laterale|vue fractionnee|modifier un pdf)\b",
     "changerait un réglage ou ta disposition sans retour sûr"),
]
# Ce qu'on remet après une réussite (menu gesture), pour laisser les apps comme on les a trouvées.
def remise(item):
    p = plat(item)
    if p.startswith("afficher "):
        return "Masquer " + item.split(" ", 1)[1]
    if p.startswith("toujours afficher"):
        return item  # case à cocher : la recocher la remet
    if p in ("zoom avant", "zoom arriere", "agrandir le texte", "reduire le texte"):
        return "Taille réelle"
    if p == "selectionner l onglet suivant":
        return "Sélectionner l'onglet précédent"
    if p == "selectionner l onglet precedent":
        return "Sélectionner l'onglet suivant"
    return None


PROCESSUS = {"chrome": "Google Chrome", "firefox": "firefox", "safari": "Safari", "whatsapp": "WhatsApp",
             "yukkai": "Yukkai"}


def _osa(script):
    import subprocess
    try:
        r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=20)
        return r.stdout.strip()
    except Exception:  # noqa: BLE001
        return ""


def fenetres(app_porte):
    """Les fenêtres de l'app (System Events) : [(nom, nombre de feuilles)]. Une feuille « Enregistrer sous » ou
    « Ouvrir » est dessinée par un service d'Apple à part (openAndSavePanelService) : VoiceAction n'y voit aucun
    bouton et son Échap ne la ferme pas (relevé par Alex le 2026-12-06, vérifié dans son journal)."""
    nom = PROCESSUS.get(app_porte)
    if not nom:
        return []
    brut = _osa(f'''tell application "System Events" to tell process "{nom}"
set out to ""
repeat with w in windows
  set out to out & (name of w as text) & "\t" & (count of sheets of w) & linefeed
end repeat
return out
end tell''')
    return [(l.split("\t")[0], int(l.split("\t")[1] or 0)) for l in brut.splitlines() if "\t" in l]


def fermer_feuilles(app_porte):
    """Ferme chaque feuille restée ouverte : fenêtre devant, puis Échap par le clavier du Mac (qui, lui, atteint le
    service d'Apple). Rend le nombre de feuilles fermées."""
    nom = PROCESSUS.get(app_porte)
    fermees = 0
    for titre, feuilles in fenetres(app_porte):
        if not feuilles:
            continue
        titre_as = titre.replace('"', '\\"')
        _osa(f'''tell application "System Events" to tell process "{nom}"
set frontmost to true
set w to (first window whose name is "{titre_as}")
perform action "AXRaise" of w
delay 0.4
key code 53
delay 0.8
end tell''')
        fermees += 1
    return fermees


def fermer_fenetres_nouvelles(app_porte, avant):
    """Ferme la fenêtre que l'essai a ouverte (Réglages, Bibliothèque, À propos…) : seulement si le NOMBRE de fenêtres
    a augmenté, et seulement celle de devant. Le titre ne suffit pas : une fenêtre de Firefox prend le titre de son
    onglet actif (le 2026-12-06, le banc a visé ta fenêtre de 25 onglets ; Firefox a demandé confirmation, rien perdu)."""
    nom = PROCESSUS.get(app_porte)
    apres = fenetres(app_porte)
    if len(apres) <= len(avant) or not apres:
        return []
    titre = apres[0][0]
    _osa(f'''tell application "System Events" to tell process "{nom}"
try
  if (count of windows) > {len(avant)} then click (first button of window 1 whose subrole is "AXCloseButton")
end try
end tell''')
    return [titre]


OUVRE_ONGLET = re.compile(r"\b(nouvel onglet|dupliquer l onglet|rouvrir l onglet|reglages|parametres|firefox view|"
                          r"plus d informations de depannage|obtenir de l aide|passer a un nouvel appareil|"
                          r"aide google chrome|options pour les developpeurs|outils du navigateur)\b")


def app_porte_de(app):
    """(nom pour la porte, liste) ou None."""
    return actions.app_porte(app)


def raison_pas_essayee(app, action, porte_app):
    nom = plat(action.get("nom", ""))
    menu = re.search(r"\(menu ([^)]*)\)", action.get("nom", ""))
    nom_menu = f"{nom} menu {plat(menu.group(1))}" if menu else nom
    if action.get("etat") == "ecartee":
        return "écartée par toi"
    if action.get("famille") or action.get("etat") == "protegee":
        return f"protégée ({action.get('famille') or 'geste à risque'}) : jamais essayée sans toi"
    if actions.action_interdite(action):
        return "refusée par le garde-fou d'Ana (quitter, réinitialiser, supprimer, verrouiller…)"
    if porte_app is None:
        b = actions._bundle(app)
        if b in actions.APPS_INTERDITES:
            return "app interdite pour Ana"
        return "app pas confiée à VoiceAction (elle ne peut pas encore la piloter)"
    nom_porte = porte_app[0] if not str(app.get("slug", "")).startswith("site-") else "site"
    if nom_porte == "claude":
        return "c'est l'app où je travaille : je ne la pilote pas pendant les essais"
    if nom_porte == "telegram":
        return "Telegram passerait devant et marquerait une discussion comme lue"
    if nom_porte == "yukkai" and re.search(r"\bnouvel onglet\b", nom):
        return "ouvrirait une discussion de Yukkai (agents et crédits)"
    for motif, raison in EXCLUSIONS:
        if re.search(motif, nom_menu):
            if raison is None:
                return None
            return raison
    params = list(action.get("parametres") or [])
    if params and params != ["recherche"]:
        return f"demande un paramètre ({', '.join(params)}) qui toucherait une vraie personne ou un vrai texte"
    return None


def trier():
    actions.oublier()
    lignes = []
    for app in actions.listes():
        porte_app = app_porte_de(app)
        for a in (actions.liste(app["slug"]) or {}).get("actions", []):
            if not isinstance(a, dict):
                continue
            lignes.append({"app": app, "action": a, "porte": porte_app,
                           "raison": raison_pas_essayee(app, a, porte_app)})
    return lignes


# Phrases
IMPERATIF = {"aller": "va", "ouvrir": "ouvre", "rouvrir": "rouvre", "cliquer": "clique", "agrandir": "agrandis",
             "reduire": "réduis", "definir": "définis", "obtenir": "obtiens", "passer": "passe", "faire": "fais"}


def cible(action):
    nom = str(action.get("nom", ""))
    m = re.search(r"«\s*(.+?)\s*»", nom)
    if m:
        return m.group(1)
    for e in action.get("etapes") or []:
        if e.get("action") == "menu":
            return str((e.get("cible") or {}).get("nom") or "").strip() or re.sub(r"\s*\(menu [^)]*\)\s*$", "", nom)
    return re.sub(r"\s*\(menu [^)]*\)\s*$", "", nom)


def phrase_naturelle(app_nom, action):
    nom = str(action.get("nom", ""))
    m = re.match(r"\s*(aller dans|ouvrir le menu|ouvrir|cliquer sur)\s*«\s*(.+?)\s*»", nom)
    if m:
        verbe = {"aller dans": "va dans", "ouvrir le menu": "ouvre le menu", "ouvrir": "ouvre",
                 "cliquer sur": "clique sur"}[m.group(1)]
        return f"Dans {app_nom}, {verbe} {m.group(2)}."
    libre = re.sub(r"\s*\(menu [^)]*\)\s*$", "", nom).replace("…", "").replace("...", "").strip()
    if action.get("parametres") == ["recherche"]:
        return f"Dans {app_nom}, cherche test."
    mots = libre.split(" ", 1)
    premier = plat(mots[0])
    if premier in IMPERATIF:
        verbe = IMPERATIF[premier]
    elif premier.endswith("er") and len(premier) > 3:
        verbe = mots[0][:-1]  # afficher → affiche, actualiser → actualise
    else:
        return f"Dans {app_nom}, ouvre {libre[0].lower() + libre[1:]}."
    reste = mots[1] if len(mots) > 1 else ""
    return f"Dans {app_nom}, {verbe[0].lower() + verbe[1:]} {reste}".rstrip() + "."


# VoiceAction
class Banc:
    def __init__(self):
        from porte_voiceaction import PorteVoiceAction
        self.porte = PorteVoiceAction()
        self.porte.etat()
        self.onglet_neutre = set()

    def appeler(self, nom, args):
        args = dict(args)
        if nom != "voiceaction_status":
            args.setdefault("session", self.porte.session)
        if nom in ("voiceaction_instruct", "voiceaction_act", "voiceaction_run_action"):
            args.setdefault("request_id", str(uuid.uuid4()))
        try:
            d, erreur = self.porte.appeler(nom, args)
        except Exception as e:  # noqa: BLE001 - une panne se note, la vague continue
            return {"state": "error", "error": str(e)[:200]}, True
        return (d if isinstance(d, dict) else {"brut": str(d)[:200]}), erreur

    def libre(self):
        """VoiceAction prête : si une revue ou une mission traîne, « stop » (qui ne valide rien)."""
        for _ in range(3):
            etat, _ = self.appeler("voiceaction_status", {})
            moteur = etat.get("engine") or {}
            if etat.get("can_start") is not False and not moteur.get("review_pending") and not moteur.get("busy"):
                return True
            self.appeler("voiceaction_instruct", {"text": "stop"})
            time.sleep(2)
        return False

    def act(self, app, action, **plus):
        return self.appeler("voiceaction_act", {"action": {"app": app, "action": action, **plus}, "timeout_ms": 8000})

    def instruct(self, texte, app):
        t = time.time()
        d, erreur = self.appeler("voiceaction_instruct", {"text": texte, "app": app})
        rid = d.get("request_id")
        while rid and d.get("state") not in FINIS and not d.get("requires_human") and time.time() - t < 40:
            time.sleep(1.2)
            d, erreur = self.appeler("voiceaction_mission_report", {"request_id": rid})
        humain = bool(d.get("requires_human"))
        if humain and rid:  # une pause n'est jamais validée par le banc : annulée
            self.appeler("voiceaction_cancel_mission", {"request_id": rid})
        recus = ((d.get("sequence") or {}).get("receipts") or [])
        total = (d.get("sequence") or {}).get("total") or 0
        prouve = d.get("state") == "completed" and bool(recus) and len(recus) >= total and all(
            (r.get("proof") or {}).get("summary") for r in recus)
        return {"texte": texte, "etat": d.get("state"), "prouve": prouve, "humain": humain,
                "compris": [str(u)[:160] for u in (d.get("understood") or [])][:3],
                "raison": str(d.get("reason") or d.get("cause") or "")[:80],
                "dit": str(d.get("error") or d.get("progress") or "")[:220], "secondes": round(time.time() - t, 1)}

    def rejouer(self, app_porte, action, liste):
        t = time.time()
        demande = {"app": app_porte, "id": action["id"], "timeout_ms": 12000}
        if liste:
            demande["liste"] = liste
        if action.get("parametres") == ["recherche"]:
            demande["parametres"] = {"recherche": "test"}
        d, erreur = self.appeler("voiceaction_run_action", demande)
        if d.get("requires_human") and d.get("request_id"):
            self.appeler("voiceaction_cancel_mission", {"request_id": d["request_id"]})
        err = d.get("error")
        return {"etat": d.get("state"), "prouve": bool(d.get("preuve")) and not erreur, "humain": bool(d.get("requires_human")),
                "raison": str((err or {}).get("code") if isinstance(err, dict) else d.get("reason") or "")[:80],
                "dit": str((err or {}).get("message") if isinstance(err, dict) else err or d.get("summary") or "")[:220],
                "secondes": round(time.time() - t, 1)}

    def preparer(self, ligne):
        """Met l'app devant ; pour un site, l'affiche dans un onglet neutre du bon navigateur."""
        app, porte_app = ligne["app"], ligne["porte"]
        nom_porte, slug = porte_app
        if slug.startswith("site-"):
            adresse = str(app.get("adresse") or (actions.liste(slug) or {}).get("app", {}).get("adresse") or "")
            hote = re.sub(r"^[a-z]+://", "", adresse).split("/")[0]
            nav = actions.navigateur_pour(hote)
            self._onglet(nav)
            vu, _ = self.appeler("voiceaction_wait_for", {"app": nav, "condition": {"url_contains": hote},
                                                         "timeout_ms": 800})
            if vu.get("met") is not True:
                self.act(nav, "navigate", url=adresse)
                self.appeler("voiceaction_wait_for", {"app": nav, "condition": {"url_contains": hote}, "timeout_ms": 8000})
                time.sleep(2)
            return nav, slug
        if nom_porte in NAVIGATEURS:
            self._onglet(nom_porte)
        self.act(nom_porte, "open")
        time.sleep(0.6)
        return nom_porte, (slug if nom_porte in NAVIGATEURS else None)

    def _onglet(self, nav):
        """Un onglet à nous dans ce navigateur (une seule fois), pour ne jamais recharger ni zoomer ta page."""
        self.act(nav, "open")
        if nav not in self.onglet_neutre:
            self.act(nav, "new_tab")
            self.act(nav, "navigate", url=PAGE_NEUTRE)
            time.sleep(2)
            self.onglet_neutre.add(nav)

    def ranger(self, app_porte, action, reussi):
        """Échap, puis remettre ce qu'on a changé (zoom, barre, onglet ouvert)."""
        self.act(app_porte, "dismiss")
        if not reussi:
            return
        menu = next((e for e in action.get("etapes") or [] if e.get("action") == "menu"), None)
        if menu:
            retour = remise(cible(action))
            if retour:
                self.act(app_porte, "menu", menu=menu.get("menu", ""), item=retour)
        if app_porte in NAVIGATEURS and OUVRE_ONGLET.search(plat(action.get("nom", ""))):
            self.act(app_porte, "close")  # l'onglet ou la fenêtre que l'essai vient d'ouvrir
            time.sleep(0.5)
            if app_porte in self.onglet_neutre:  # revenir sur notre onglet
                self.act(app_porte, "navigate", url=PAGE_NEUTRE)

    def nettoyer(self, app_porte, avant, r, voie):
        """Après chaque voie : les feuilles que VoiceAction n'a pas su fermer (notées), puis les fenêtres ouvertes."""
        n = fermer_feuilles(app_porte)
        if n:
            r.setdefault("feuilles_restees", []).append(voie)
        nouvelles = fermer_fenetres_nouvelles(app_porte, avant)
        if nouvelles:
            r.setdefault("fenetres_fermees", []).extend(nouvelles)

    def essayer(self, ligne):
        app, action = ligne["app"], ligne["action"]
        nom_app = app.get("nom", "")
        r = {"app": nom_app, "slug": app["slug"], "id": action["id"], "nom": action.get("nom"),
             "etat_liste": action.get("etat"), "source": action.get("source")}
        # Un site se dit par son navigateur : VoiceAction ne connaît pas « Gmail » ni « Jira » (« Je n'ai pas reconnu
        # le nom de cette application. Précise Chrome, Firefox… », première vague du 2026-12-06).
        def dit(cible_app):
            return {"chrome": "Chrome", "firefox": "Firefox"}.get(cible_app, nom_app) if app["slug"].startswith(
                "site-") else nom_app
        voies = (("phrase", lambda cible_app, liste: self.instruct(phrase_naturelle(dit(cible_app), action), cible_app)),
                 ("clique", lambda cible_app, liste: self.instruct(
                     f"Dans {dit(cible_app)}, clique sur {cible(action).rstrip('…. ')}.", cible_app)),
                 ("liste", lambda cible_app, liste: self.rejouer(cible_app, action, liste)))
        for voie, faire in voies:
            self.libre()
            cible_app, liste = self.preparer(ligne)
            for nav in set(PROCESSUS) & ({cible_app} | self.onglet_neutre):
                fermer_feuilles(nav)  # partir d'un état propre
            avant = fenetres(cible_app)
            r[voie] = faire(cible_app, liste)
            self.ranger(cible_app, action, r[voie]["prouve"])
            self.nettoyer(cible_app, avant, r, voie)
        r["classe"] = classer_une(r)
        return r

    def fermer(self):
        self.porte.fermer()


def classer_une(r):
    par_phrase = r["phrase"]["prouve"] or r["clique"]["prouve"]
    par_liste = r["liste"]["prouve"]
    if par_phrase and par_liste:
        return "sûre"
    if par_phrase or par_liste or any(r[v]["etat"] in ("completed", "unproven") for v in ("phrase", "clique", "liste")):
        return "à compléter"
    return "impossible"


def pourquoi_a_completer(r):
    morceaux = []
    if not r["liste"]["prouve"]:
        morceaux.append("liste : " + (r["liste"]["dit"] or r["liste"]["raison"] or str(r["liste"]["etat"])))
    if not (r["phrase"]["prouve"] or r["clique"]["prouve"]):
        morceaux.append("phrase : " + (r["phrase"]["dit"] or r["phrase"]["raison"] or str(r["phrase"]["etat"])))
    if not r["phrase"]["prouve"] and r["clique"]["prouve"]:
        morceaux.append("la phrase naturelle n'est pas comprise, seulement « clique sur »")
    return " ; ".join(m[:160] for m in morceaux)


def classer(jsonl, sortie_md, pas_essayees):
    lignes = [json.loads(x) for x in jsonl.read_text(encoding="utf-8").splitlines() if x.strip()]
    groupes = {"sûre": [], "à compléter": [], "impossible": []}
    for r in lignes:
        groupes[r["classe"]].append(r)
    par_raison = {}
    for p in pas_essayees:
        par_raison.setdefault(p["raison"], []).append(p)
    md = [f"# Vague d'essais des listes d'actions — {time.strftime('%Y-%m-%d %H:%M')}", "",
          f"{len(lignes)} actions essayées sur la vraie VoiceAction, chacune par trois voies : phrase naturelle, "
          "« clique sur… », rejeu par la liste. Pas essayées : " + str(len(pas_essayees)) + ".", "",
          f"- **Sûres** : {len(groupes['sûre'])}", f"- **À compléter** : {len(groupes['à compléter'])}",
          f"- **Impossibles** : {len(groupes['impossible'])}", f"- **Pas essayées** : {len(pas_essayees)}", "",
          "Voies qui marchent (avec preuve) :",
          f"- phrase naturelle : {sum(r['phrase']['prouve'] for r in lignes)} sur {len(lignes)}",
          f"- « clique sur… » : {sum(r['clique']['prouve'] for r in lignes)} sur {len(lignes)}",
          f"- rejeu par la liste (chemin d'Ana) : {sum(r['liste']['prouve'] for r in lignes)} sur {len(lignes)}", ""]
    for titre, cle in (("Sûres", "sûre"), ("À compléter", "à compléter"), ("Impossibles", "impossible")):
        md += [f"## {titre} ({len(groupes[cle])})", "", "| App | Action | Phrase | Clique sur | Liste | Pourquoi |",
               "|---|---|---|---|---|---|"]
        for r in sorted(groupes[cle], key=lambda r: (r["app"], r["nom"])):
            md.append(f"| {r['app']} | {r['nom']} | {'oui' if r['phrase']['prouve'] else 'non'} | "
                      f"{'oui' if r['clique']['prouve'] else 'non'} | {'oui' if r['liste']['prouve'] else 'non'} | "
                      f"{'' if cle == 'sûre' else pourquoi_a_completer(r).replace('|', '/')} |")
        md.append("")
    md += [f"## Pas essayées ({len(pas_essayees)})", ""]
    for raison, items in sorted(par_raison.items(), key=lambda x: -len(x[1])):
        apps = sorted({p["app"]["nom"] for p in items})
        md.append(f"- **{raison}** : {len(items)} ({', '.join(apps[:12])}{'…' if len(apps) > 12 else ''})")
    sortie_md.write_text("\n".join(md) + "\n", encoding="utf-8")
    return groupes


def refaire_sites(sites, pas):
    """Refait les actions de sites (phrases dites avec le nom du navigateur) et remplace leurs lignes du .jsonl ; la
    phrase « Dans Gmail… » de la première vague est gardée dans « phrase_nom_du_site »."""
    jsonl, txt = TRAVAIL / "vague-actions.jsonl", TRAVAIL / "vague-actions.txt"
    anciennes = [json.loads(x) for x in jsonl.read_text(encoding="utf-8").splitlines() if x.strip()]
    par_cle = {(r["slug"], r["id"]): r for r in anciennes}
    banc = Banc()
    try:
        for i, ligne in enumerate(sites, 1):
            r = banc.essayer(ligne)
            vieux = par_cle.get((r["slug"], r["id"]))
            if vieux:
                r["phrase_nom_du_site"] = vieux["phrase"]
            par_cle[(r["slug"], r["id"])] = r
            with txt.open("a", encoding="utf-8") as f:
                f.write(f"site {i}/{len(sites)} {r['classe']:<12} {r['app']} — {r['nom']} — phrase "
                        f"{r['phrase']['prouve']} clique {r['clique']['prouve']} liste {r['liste']['prouve']}\n")
    finally:
        banc.fermer()
    jsonl.write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in par_cle.values()), encoding="utf-8")
    groupes = classer(jsonl, TRAVAIL / "vague-actions-classement.md", pas)
    with txt.open("a", encoding="utf-8") as f:
        f.write(f"BILAN : {len(groupes['sûre'])} sûres, {len(groupes['à compléter'])} à compléter, "
                f"{len(groupes['impossible'])} impossibles, {len(pas)} pas essayées\n")
    return 0


def _trace_arret():
    """Le banc a été arrêté deux fois de l'extérieur (signal 15) : noter où il en était."""
    import faulthandler
    import signal
    import traceback

    def note(num, cadre):
        with (TRAVAIL / "vague-actions-arret.txt").open("a", encoding="utf-8") as f:
            f.write(f"{time.strftime('%H:%M:%S')} signal {num} reçu ; parent {__import__('os').getppid()}\n")
            f.write("".join(traceback.format_stack(cadre)) + "\n")
        sys.exit(128 + num)
    signal.signal(signal.SIGTERM, note)
    signal.signal(signal.SIGHUP, note)
    faulthandler.enable(open(TRAVAIL / "vague-actions-faute.txt", "a"))


def main():
    TRAVAIL.mkdir(exist_ok=True)
    _trace_arret()
    lignes = trier()
    a_tester = [x for x in lignes if x["raison"] is None]
    pas = [x for x in lignes if x["raison"] is not None]
    if "--tri" in sys.argv:
        par = {}
        for p in pas:
            par[p["raison"]] = par.get(p["raison"], 0) + 1
        print(f"À TESTER : {len(a_tester)} sur {len(lignes)}")
        for app in sorted({x['app']['nom'] for x in a_tester}):
            print(f"   {app} : {sum(x['app']['nom'] == app for x in a_tester)}")
        for raison, n in sorted(par.items(), key=lambda x: -x[1]):
            print(f"PAS ESSAYÉES — {n} — {raison}")
        for x in a_tester[:400]:
            print("   ", x["app"]["nom"], "|", phrase_naturelle(x["app"]["nom"], x["action"]), "|", cible(x["action"]))
        return 0
    if "--classer" in sys.argv:
        classer(TRAVAIL / "vague-actions.jsonl", TRAVAIL / "vague-actions-classement.md", pas)
        return 0
    if "--refaire-sites" in sys.argv:
        return refaire_sites([x for x in a_tester if x["app"]["slug"].startswith("site-")], pas)
    essai = "--essai" in sys.argv
    if essai:
        n = int(sys.argv[sys.argv.index("--essai") + 1])
        a_tester = a_tester[:n]
    nom = "vague-actions-essai" if essai else "vague-actions"
    jsonl, txt = TRAVAIL / f"{nom}.jsonl", TRAVAIL / f"{nom}.txt"
    deja = set()
    if jsonl.exists() and "--reprendre" in sys.argv:
        deja = {(json.loads(x)["slug"], json.loads(x)["id"]) for x in jsonl.read_text(encoding="utf-8").splitlines() if x.strip()}
    else:
        jsonl.write_text("", encoding="utf-8")
    txt.write_text(f"Vague commencée {time.strftime('%Y-%m-%d %H:%M')} : {len(a_tester)} actions à essayer\n",
                   encoding="utf-8")
    banc = Banc()
    try:
        for i, ligne in enumerate(a_tester, 1):
            if (ligne["app"]["slug"], ligne["action"]["id"]) in deja:
                continue
            r = banc.essayer(ligne)
            with jsonl.open("a", encoding="utf-8") as f:
                f.write(json.dumps(r, ensure_ascii=False) + "\n")
            with txt.open("a", encoding="utf-8") as f:
                f.write(f"{i}/{len(a_tester)} {r['classe']:<12} {r['app']} — {r['nom']} — phrase "
                        f"{r['phrase']['prouve']} clique {r['clique']['prouve']} liste {r['liste']['prouve']}\n")
    finally:
        banc.fermer()
    groupes = classer(jsonl, TRAVAIL / f"{nom}-classement.md", pas)
    with txt.open("a", encoding="utf-8") as f:
        f.write(f"BILAN : {len(groupes['sûre'])} sûres, {len(groupes['à compléter'])} à compléter, "
                f"{len(groupes['impossible'])} impossibles, {len(pas)} pas essayées\n")
    return 0


if __name__ == "__main__":
    sys.exit(main())
