"""Agir dans une app du Mac par VoiceAction (deuxième marche de « Lia omnipotente », 2026-11-28).

Le chemin et ses règles sont dans lia-et-voiceaction.md ; la porte et le garde-fou ont été écrits et essayés le
2026-11-28 au matin (outils/voiceaction/porte_voiceaction.py et garde_fou_apps.py, 17 cas de refus sur 17) :
- Lia transmet la PHRASE ENTENDUE d'Alex, mot pour mot ; le cerveau ne choisit que l'app. Un texte lu dans
  une page ou un message ne peut donc jamais devenir une consigne ;
- première barrière, ici : liste fermée d'apps, et envoyer, supprimer, payer, appeler, partager refusés ;
  jamais le robot de Yukkai sur Telegram ; rien après une lecture (règle de deux, aussi dans la boîte) ;
- seconde barrière : VoiceAction refuse de lui-même envoyer, supprimer, payer, appeler et partager ; une pause
  qui attend l'humain n'est jamais validée par Lia (elle l'annule, ce qui ne vaut pas validation) ;
- « completed » prouve le geste, pas le résultat : Lia dit « j'ai cherché », jamais « j'ai trouvé ».
Règle d'Alex : si VoiceAction ou l'app visée est fermée, Lia l'ouvre elle-même. VoiceAction rouvre sa porte
pour l'IA tout seul au lancement (réglage assistantBridgeEnabled de l'app).

Depuis le 2026-12-02 (accord d'Alex : « Oui, branche-la »), dans Firefox et Chrome, Lia passe d'abord par la
boucle « voir puis agir » (chef/bras.py : elle lit l'écran, fait un geste, vérifie), mesurée au vrai banc à 18
passages sur 20 contre 8 pour la phrase seule. La phrase part encore telle quelle à VoiceAction : pour WhatsApp et
Telegram (boucle non mesurée), pour « va sur… / le site… » (la boucle ne sait pas ouvrir une adresse), et quand la
boucle n'a fait aucun geste prouvé. Si elle s'arrête après un geste, on ne rejoue rien : Lia dit où elle s'est arrêtée.

Un site nommé suffit (chef/sites.py, 2026-12-02) : « mets une vidéo d'Amixem sur YouTube » ouvre la recherche du site
dans Firefox (ou Chrome si la phrase le dit), puis la boucle ouvre la première vidéo, prouvée par l'adresse. L'adresse
vient d'une table fermée et des mots d'Alex, jamais d'un texte lu. Une question polie (« est-ce que tu peux
ouvrir… ? ») devient un ordre (« ouvre… ») : VoiceAction refuse une question.
"""
import os
import re
import socket
import subprocess
import sys
import threading
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "outils" / "voiceaction"))
import bras  # noqa: E402
import garde_fou_apps  # noqa: E402
import sites  # noqa: E402
import services  # noqa: E402
from porte_voiceaction import ErreurPorte, PorteVoiceAction  # noqa: E402

VOICEACTION = "io.github.af2l.voiceaction"
PRISE = Path(f"/private/tmp/voiceaction-assistant-{os.getuid()}") / "bridge.sock"
APPS = {"whatsapp": ("WhatsApp", "net.whatsapp.WhatsApp"), "telegram": ("Telegram", "com.tdesktop.Telegram"),
        "chrome": ("Google Chrome", "com.google.Chrome"), "firefox": ("Firefox", "org.mozilla.firefox")}
OUVERTURE_MAX = 25  # secondes
# Whisper ajoute parfois « on » ou « je » devant l'ordre (« Dans Firefox, on recherche… »), que VoiceAction ne
# comprend pas (essais du 2026-11-28). Seule retouche permise de la phrase d'Alex : ôter ce pronom, rien d'autre.
PRONOM = re.compile(r"^((?:dans|sur|avec)\s+[^,]{1,30},\s*)?(?:(?:je|on)\s+|j['’]\s*)(?=[a-zà-ÿ])", re.IGNORECASE)
# Le lecteur vidéo de la page : le bouton à cliquer, et celui qui prouve le résultat (YouTube : « Pause (k) », « Lire (k) »).
BOUTON_PAUSE = re.compile(r"^\W*(?:pause|mettre en pause|suspendre)\b", re.IGNORECASE)
# Vu sur le vrai lecteur le 2026-12-02 : « Pause (k) », puis « Lire Raccourci clavier k » / « Pause Raccourci clavier k » ;
# « Lecture automatique activée » est un autre bouton, à ne jamais cliquer.
BOUTON_LIRE = re.compile(r"^\W*(?:lire|play|reprendre|lecture(?!\s+automatique))\b", re.IGNORECASE)
VIDEO_RECENTE = 2 * 3600  # secondes : après, « pause » tout seul ne parle plus de la vidéo
BRAS_APPS = ("firefox", "chrome")  # la boucle n'a été mesurée que là (vrai banc du 2026-12-01)
ALLER = re.compile(r"\b(?:va|vas|aller|rends[- ]toi)\s+sur\b|\bsite\b|\b[\w-]+\.(?:com|fr|org|net|io|th)\b", re.IGNORECASE)
ATTENTION = ("« fait » veut dire que VoiceAction a fait le geste et l'a prouvé, pas qu'il a trouvé ce qui était "
             "cherché : dis « j'ai cherché », « j'ai ouvert », jamais « j'ai trouvé ».")


def _ouverte(ident):
    r = subprocess.run(["osascript", "-e", f'application id "{ident}" is running'], capture_output=True, text=True)
    return r.stdout.strip() == "true"


def _voiceaction_repond():
    """VoiceAction tourne ET sa porte répond. Le fichier de connexion seul ne suffit pas : il reste quand
    VoiceAction est fermé, et Lia croyait alors VoiceAction prêt (« Connection refused », 2026-11-28 22:18)."""
    if not _ouverte(VOICEACTION) or not PRISE.exists():
        return False
    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    s.settimeout(1.0)
    try:
        s.connect(str(PRISE))
        return True
    except OSError:
        return False
    finally:
        s.close()


def _devant():
    """L'identifiant de l'app au premier plan (pour le journal et pour vérifier la mise au premier plan)."""
    r = subprocess.run(["osascript", "-e", 'tell application "System Events" to get bundle identifier of first '
                        'application process whose frontmost is true'], capture_output=True, text=True)
    return r.stdout.strip()


def _mettre_devant(ident):
    """Met l'app visée devant avant la consigne. Le Mac peut refuser à VoiceAction, tout juste ouvert par un
    programme en arrière-plan, de faire passer une autre app devant : ses recherches attendaient alors en vain
    (« timedOut », 12 pauses le 2026-11-28 à 23:20, cause lue par la session VoiceAction). Rend True si c'est fait."""
    # `open -b` plutôt qu'« activate » : il met l'app devant ET lui fait ouvrir une fenêtre si elle n'en a plus
    # (Firefox tournait sans fenêtre : VoiceAction attendait en vain, cause trouvée le 2026-11-28 à 23:55).
    subprocess.run(["open", "-b", ident], capture_output=True)
    fin = time.time() + 3
    while time.time() < fin:
        if _devant() == ident:
            return True
        time.sleep(0.2)
    return False


def _ouvrir(ident, pret):
    """Ouvre l'app par son identifiant et attend que `pret()` soit vrai. Rend True si c'est prêt."""
    if pret():
        return True
    subprocess.run(["open", "-b", ident], capture_output=True)
    fin = time.time() + OUVERTURE_MAX
    while time.time() < fin:
        time.sleep(0.5)
        if pret():
            time.sleep(1.0)  # laisser finir l'affichage
            return True
    return False


# « Est-ce que tu peux ouvrir YouTube sur Chrome ? » : VoiceAction répond « c'est une question, pas une consigne »
# (journal du 2026-12-02). Le programme ôte la politesse et met le verbe à l'ordre ; aucun autre mot ne change.
INFINITIFS = {"ouvrir": "ouvre", "aller": "va", "chercher": "cherche", "rechercher": "recherche", "cliquer": "clique",
              "mettre": "mets", "écrire": "écris", "ecrire": "écris", "afficher": "affiche", "lancer": "lance",
              "fermer": "ferme", "taper": "tape", "montrer": "montre"}
TETE_APP = re.compile(r"^((?:dans|sur|avec)\s+[^,]{1,30},\s*)?(.*)$", re.IGNORECASE | re.DOTALL)


def ordre(phrase):
    """La phrase d'Alex sans sa politesse, verbe à l'ordre. Inchangée si elle n'était pas une question polie."""
    m = TETE_APP.match(phrase)
    tete, reste = m.group(1) or "", sites.NOM_ANA.sub("", m.group(2)).strip()
    net = sites.POLITESSE_DEBUT.sub("", reste, count=1)
    if net == reste:
        return tete + sites.POLITESSE_FIN.sub(" ", reste).strip() if sites.POLITESSE_FIN.search(reste) else phrase
    mots = sites.POLITESSE_FIN.sub(" ", net).strip(" ?").split(" ", 1)
    mots[0] = INFINITIFS.get(mots[0].lower(), mots[0])
    return tete + " ".join(mots)


def verbe_droit(phrase):
    """Le verbe en tête de la consigne, remis à l'ordre quand l'écoute l'a écrit au pluriel ou à la deuxième personne
    (« Dans Firefox, recherchent les horaires… » : VoiceAction répondait « Commande non disponible », essai réel du
    2026-12-03). Seul ce mot change, et seulement s'il est le premier après le nom de l'app."""
    m = TETE_APP.match(phrase)
    tete, reste = m.group(1) or "", m.group(2)
    mots = reste.split(" ", 1)
    droit = bras.MAL_ENTENDUS.get(mots[0].lower()) if mots and mots[0] else None
    if not droit:
        return phrase
    mots[0] = droit.capitalize() if mots[0][:1].isupper() else droit
    return tete + " ".join(mots)


def enumerer(noms):
    """« Clair, Sombre et OK » : une courte liste pour l'oreille."""
    noms = [re.sub(r"[«»]", "", str(n)).strip() for n in noms if str(n).strip()]
    return ", ".join(noms[:-1]) + (" et " if len(noms) > 1 else "") + noms[-1] if noms else ""


def titre_court(nom):
    """Le titre d'une vidéo pour l'oreille : sans la chaîne, le nombre de vues ni la durée."""
    return re.split(r"\s+·\s+|\s+par\s+|\s+\d[\d\s,.]*\s*(?:k|m|md)?\s+(?:de\s+)?vues|\s+\d+\s+(?:minutes?|heures?|secondes?)\b",
                    nom, maxsplit=1)[0].strip()[:70]


def dire_les_gestes(gestes):
    """Les gestes faits, pour l'oreille : « j'ai cherché jazz dans la page, puis cliqué Mix de jazz »."""
    dits = [re.sub(r"[«»]", "", g).replace("  ", " ").strip() for g in gestes]
    dits = [re.sub(r"\s+", " ", d)[:70].rstrip(" :") for d in dits]
    return "j'ai " + ", puis ".join(dits)


class AgirDansApp:
    """L'outil « agir_dans_une_app » : une consigne à la fois (un seul pilote du Mac)."""

    def __init__(self, journal):
        self.journal = journal
        self.verrou = threading.Lock()
        self.choisir = bras.choix_du_cerveau  # qui désigne un contrôle quand le programme n'est pas sûr
        self.video_a, self.video_dans = -1e9, None  # quand et dans quel navigateur Ana a touché une vidéo

    def video_recente(self):
        return time.monotonic() - self.video_a < VIDEO_RECENTE

    def _lecture(self, porte, app, nom, commande, debut):
        """« Arrête la vidéo », « reprends la vidéo » : un clic sur le bouton du lecteur, prouvé par le bouton qui le
        remplace. Si la vidéo est déjà dans l'état demandé, rien n'est cliqué et Ana le dit."""
        veut, autre = (BOUTON_PAUSE, BOUTON_LIRE) if commande == "pause" else (BOUTON_LIRE, BOUTON_PAUSE)
        fait, deja = (("mis la vidéo en pause", "La vidéo est déjà en pause.") if commande == "pause"
                      else ("relancé la vidéo", "La vidéo joue déjà."))
        outil = bras.Bras(porte, self.journal, self.choisir)

        def boutons(motif):
            return [e for e in outil._scene(app) if e["role"] == "bouton" and motif.search(e["name"])]

        def noter(etat, raison=""):
            self.journal.ecrire("voiceaction_consigne", app=app, facon="video", commande=commande, etat=etat,
                                secondes=round(time.time() - debut, 1), raison=raison[:200])

        try:
            cibles = boutons(veut)
            if not cibles:
                if boutons(autre):
                    noter("completed", "déjà dans cet état")
                    return {"app": nom, "fait_et_prouve": True, "deja": True, "phrase_faite": deja}
                noter("failed", "bouton du lecteur introuvable")
                return self._panne("bouton du lecteur introuvable", f"Je ne vois pas de vidéo à commander dans {nom}.")
            # Sans « expect », VoiceAction ne voit aucun changement, attend 13 s et demande une vérification humaine
            # alors que la vidéo s'est bien arrêtée (vrai essai du 2026-12-02). Avec, il rend « completed ».
            d, _ = porte.appeler("voiceaction_act", {
                "session": porte.session, "request_id": str(uuid.uuid4()), "action": {"app": app, "action": "click"},
                "target": f"#{cibles[0]['n']}", "expect": {"control_visible": "Lire" if commande == "pause" else "Pause"}})
            if d.get("requires_human") and d.get("request_id"):  # jamais validée : annulée, puis on regarde nous-mêmes
                porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": d["request_id"]})
            time.sleep(0.5)
            prouve = bool(boutons(autre)) and not boutons(veut)
            self.journal.ecrire("bras_geste", app=app, dit=f"cliqué « {cibles[0]['name'][:40]} »", action="click",
                                numero=cibles[0]["n"], etat=d.get("state"), prouve=prouve)
        except bras.Arret as e:
            noter("arrete", str(e))
            return self._panne(f"lecteur : {str(e)[:120]}", f"Je n'ai pas réussi à commander la vidéo dans {nom}.")
        self.video_a, self.video_dans = time.monotonic(), app
        if not prouve:
            noter("arrete", "effet non prouvé")
            return self._panne("effet non prouvé", f"J'ai cliqué sur le bouton du lecteur dans {nom}, mais je ne suis pas "
                               "sûre que ça ait marché.")
        noter("completed")
        return {"app": nom, "fait_et_prouve": True, "phrase_faite": f"J'ai {fait}."}

    def _boucle(self, porte, app, nom, consigne, debut):
        """Dans un navigateur : la boucle « voir puis agir ». Rend la réponse de l'outil, ou None s'il faut encore
        essayer la phrase (aucun geste prouvé : rien n'a bougé à l'écran)."""
        r = bras.Bras(porte, self.journal, self.choisir).faire(app, consigne)
        gestes = [g["dit"] for g in r["gestes"] if g.get("prouve")]
        fini = r["etat"] == "fini" and bool(gestes) and len(gestes) == len(r["gestes"])
        self.journal.ecrire("voiceaction_consigne", app=app, facon="boucle", etat="completed" if fini else r["etat"],
                            secondes=round(time.time() - debut, 1), gestes=[g["dit"] for g in r["gestes"]],
                            raison=str(r["raison"])[:200])
        if fini:
            self.proposer(porte, app, r["gestes"])
            return {"app": nom, "fait_et_prouve": True, "gestes": gestes, "attention": ATTENTION,
                    "phrase_faite": f"Dans {nom}, {dire_les_gestes(gestes)}."}
        if r["etat"] == "refuse":
            self.journal.ecrire("voiceaction_refus", app=app, raison=r["raison"])
            return {"erreur": f"refusé : {r['raison']}", "a_dire": "Ça, je ne le fais pas : c'est à toi de le faire."}
        if r.get("page_cachee") and not gestes:
            # La page est presque vide sous la barre du navigateur (une fenêtre du site la cache, vu sur Google Agenda
            # le 2026-12-03) : la phrase n'est pas essayée à la place, elle viserait la même page cachée.
            vus = enumerer(r.get("vus") or [])
            return self._panne(f"page cachée : {str(r['raison'])[:150]}",
                               f"Dans {nom}, je ne vois presque rien de la page" + (f", seulement {vus}" if vus else "")
                               + ". Une fenêtre la cache peut-être : regarde sur le Mac.")
        if not gestes:
            return None
        return self._panne(f"boucle arrêtée : {str(r['raison'])[:150]}",
                           f"Dans {nom}, {dire_les_gestes(gestes)}, puis je me suis arrêtée : je n'ai pas vu la suite. "
                           f"Regarde sur le Mac.", gestes=gestes)

    def proposer(self, porte, app, gestes, liste=None):
        """Bras et apprentissage réunis (demande d'Alex, 2026-12-04) : une réussite prouvée des bras est proposée à
        VoiceAction, qui la range « à confirmer » dans la liste de l'app ; seule sa propre preuve la rendra « sûre ».
        Rien n'est proposé s'il y a un nom de personne, un texte ou plus de deux gestes (actions.a_proposer)."""
        if os.environ.get("LIA_ESSAI_SANS_WHATSAPP") and not os.environ.get("LIA_ESSAI_PROPOSER"):
            return False  # les essais ne remplissent pas les vraies listes (sauf l'exploration, qui le demande)
        try:
            import actions
            import reglages
            contacts = []
            fichier = getattr(reglages, "CONTACTS_AUTORISES", None)
            if fichier and Path(fichier).exists():
                contacts = [ligne.strip() for ligne in Path(fichier).read_text(encoding="utf-8").splitlines()
                            if ligne.strip() and not ligne.lstrip().startswith("#")]
            proposition = actions.a_proposer(gestes, interdits=contacts)
            if proposition is None:
                return False
            nom, etapes, parametres = proposition
            accepte, d = actions.proposer(porte, app, nom, etapes, parametres, liste=liste)
            self.journal.ecrire("action_proposee", app=app, nom=nom, accepte=accepte,
                                code=str(d.get("code") or d.get("error") or "")[:120])
            return accepte
        except Exception as e:  # noqa: BLE001 - une proposition ratée ne gâche pas le geste réussi
            self.journal.ecrire("action_proposee", app=app, accepte=False, code=f"panne : {str(e)[:100]}")
            return False

    def _panne(self, raison, a_dire, **faits):
        self.journal.ecrire("voiceaction_panne", raison=raison)
        return {"erreur": raison, "a_dire": a_dire, **faits}

    def _aller(self, porte, app, adresse, hote):
        """Ouvre une adresse dans le navigateur, par VoiceAction. Vrai si le site est bien affiché ensuite. Une pause
        (premier geste après le lancement, adresse qui renvoie ailleurs) est annulée, jamais validée."""
        for essai in (1, 2):
            d, _ = porte.appeler("voiceaction_act", {"session": porte.session, "request_id": str(uuid.uuid4()),
                                                     "action": {"app": app, "action": "navigate", "url": adresse}})
            if d.get("requires_human") and d.get("request_id"):
                porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": d["request_id"]})
                self.journal.ecrire("voiceaction_pause_annulee", essai=essai, etat=d.get("state"), raison=d.get("reason"))
            time.sleep(1.5)
            vu, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": app,
                                                           "condition": {"url_contains": hote}, "timeout_ms": 6000})
            if vu.get("met") is True:
                return True
        return False

    def _site(self, porte, app, nom, demande, debut):
        """Un site nommé. Rend la réponse de l'outil, ou None si la phrase demande autre chose en plus : la boucle
        continue alors sur le site ouvert."""
        site, recherche = demande["site"], demande["recherche"]
        cherche = bool(recherche) and demande["simple"]
        gestes = []

        def noter(etat, raison=""):
            self.journal.ecrire("voiceaction_consigne", app=app, facon="site", site=demande["cle"], etat=etat,
                                secondes=round(time.time() - debut, 1), gestes=gestes, raison=raison[:200])

        deja, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": app,
                                                         "condition": {"url_contains": demande["hote"]}, "timeout_ms": 800})
        if cherche or deja.get("met") is not True:
            if not self._aller(porte, app, demande["adresse"], demande["hote"]):
                noter("failed", "site non ouvert")
                return self._panne(f"{site} ne s'est pas ouvert dans {nom}", f"Je n'ai pas réussi à ouvrir {site} dans {nom}.")
            gestes.append(f"cherché {recherche} sur {site}" if cherche else f"ouvert {site}")
        if not demande["simple"]:
            return None
        if not gestes:
            gestes.append(f"mis {site} devant, il était déjà ouvert")
        if demande["lecture"]:
            indice = sites.LECTURE[demande["cle"]]
            r = bras.Bras(porte, self.journal, self.choisir).faire(
                app, "ouvre le premier résultat", contexte=recherche, prefere=re.compile(indice["resultat"]), page_neuve=True)
            clics = [g for g in r["gestes"] if g.get("prouve") and g.get("action") == "click"]
            preuve = {}
            if clics:
                preuve, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": app,
                                                                   "condition": indice["preuve"], "timeout_ms": 6000})
            if not clics or preuve.get("met") is not True:
                noter("arrete", str(r["raison"]) or "vidéo non prouvée")
                return self._panne(f"vidéo non ouverte : {str(r['raison'])[:120]}",
                                   f"Dans {nom}, j'ai {gestes[0]}, mais je n'ai pas réussi à lancer une vidéo. "
                                   f"Les résultats sont à l'écran.", gestes=gestes)
            self.video_a, self.video_dans = time.monotonic(), app
            titre = titre_court(re.sub(r"^cliqué «\s*|\s*»$", "", clics[-1]["dit"]))
            gestes.append(f"ouvert la vidéo {titre}")
        noter("completed")
        return {"app": nom, "site": site, "fait_et_prouve": True, "gestes": gestes, "attention": ATTENTION,
                "phrase_faite": f"Dans {nom}, j'ai {', puis '.join(gestes)}."}

    def faire(self, args):
        app = str(args.get("app", "")).lower()
        phrase = " ".join(str(args.get("phrase", "")).split())
        if not phrase:
            return self._panne("phrase entendue absente", "Je n'ai pas ta phrase : redis-la-moi.")
        demande = sites.lire(phrase)
        commande = None if (demande and demande["recherche"]) else sites.lecture(phrase, self.video_recente())
        if commande:  # le navigateur dit dans la phrase, sinon celui où Ana a lancé la vidéo, sinon celui du cerveau
            demande = None
            dit = next((n for n, motif in sites.NAVIGATEURS if re.search(rf"\b(?:{motif})\b", phrase, re.IGNORECASE)), None)
            app = dit or self.video_dans or (app if app in BRAS_APPS else sites.NAVIGATEUR_PAR_DEFAUT)
        elif demande:  # le navigateur est celui que dit la phrase (sinon Firefox), pas celui que devine le cerveau
            app = demande["navigateur"]
        permis, raison = garde_fou_apps.verifier(app, phrase, phrase)
        if not permis or app not in APPS:
            raison = raison or f"l'app {app} n'est pas prévue"
            self.journal.ecrire("voiceaction_refus", app=app, raison=raison)
            return {"erreur": f"refusé : {raison}", "a_dire": raison}
        nom, ident = APPS[app]
        if services.ecran_verrouille():
            return self._panne("écran verrouillé", services.VERROUILLE)
        # Le garde-fou a vu la phrase entière ; ensuite seuls le pronom ajouté, la politesse et le verbe mal entendu changent.
        consigne = verbe_droit(ordre(PRONOM.sub(lambda m: m.group(1) or "", phrase, count=1)))
        with self.verrou:
            if not _ouvrir(VOICEACTION, _voiceaction_repond):
                return self._panne("VoiceAction ne s'est pas ouvert", "Je n'ai pas réussi à ouvrir VoiceAction sur le Mac.")
            if not _ouvrir(ident, lambda: _ouverte(ident)):
                return self._panne(f"{nom} ne s'est pas ouvert", f"Je n'ai pas réussi à ouvrir {nom}.")
            depart = _devant()
            debut = time.time()
            porte, donnees, erreur = None, {}, True
            try:
                porte = PorteVoiceAction()
                etat_va = porte.etat()
                fin_pret = time.time() + 6  # juste après le lancement, VoiceAction répond « ready: false » 2,5 s
                while etat_va.get("ready") is False and time.time() < fin_pret:
                    time.sleep(0.5)
                    etat_va = porte.etat()
                time.sleep(0.5)
                if commande:
                    return self._lecture(porte, app, nom, commande, debut)
                if demande:
                    _mettre_devant(ident)
                    reponse = self._site(porte, app, nom, demande, debut)
                    if reponse is not None:
                        return reponse
                if app in BRAS_APPS and (demande or not ALLER.search(consigne)):
                    _mettre_devant(ident)
                    reponse = self._boucle(porte, app, nom, consigne, debut)
                    if reponse is not None:
                        return reponse
                for essai in (1, 2):
                    devant_ok = _mettre_devant(ident)
                    donnees, erreur = porte.consigne(consigne, app=app)
                    if donnees.get("requires_human") and donnees.get("request_id"):
                        # Lia ne valide jamais une pause humaine : elle l'annule (ce n'est pas une validation).
                        porte.appeler("voiceaction_cancel_mission", {"session": porte.session,
                                                                     "request_id": donnees["request_id"]})
                        self.journal.ecrire("voiceaction_pause_annulee", essai=essai, etat=donnees.get("state"),
                                            raison=donnees.get("reason"), erreur=str(donnees.get("error", ""))[:300],
                                            compris=donnees.get("understood"), devant_avant=devant_ok,
                                            devant_maintenant=_devant(), devant_au_depart=depart)
                        if essai == 1:
                            # Ratés connus : juste après le lancement de VoiceAction, et la lecture d'adresse dans
                            # Chrome. Un seul nouvel essai : une vraie pause revient, et elle est alors annulée.
                            time.sleep(1.0)
                            continue
                        return self._panne("pause humaine annulée", f"VoiceAction voulait que tu vérifies sur le "
                                           f"Mac, alors j'ai annulé. Fais-le toi-même dans {nom}.",
                                           compris=donnees.get("understood"))
                    break
            except ErreurPorte as e:
                return self._panne(f"porte de VoiceAction : {str(e)[:150]}", "VoiceAction ne répond pas : je n'ai "
                                   "rien pu faire.")
            finally:
                if porte:
                    porte.fermer()
            secondes = round(time.time() - debut, 1)
            etat = donnees.get("state")
            self.journal.ecrire("voiceaction_consigne", app=app, facon="phrase", etat=etat, secondes=secondes,
                                compris=donnees.get("understood"))
            if erreur or etat != "completed":
                return self._panne(f"pas fait : {str(donnees.get('error', etat))[:150]}",
                                   f"VoiceAction n'a pas pu le faire dans {nom}. Essaie de le dire autrement, par "
                                   f"exemple : dans {nom}, recherche…", compris=donnees.get("understood"))
            return {"app": nom, "fait_et_prouve": True, "compris_par_voiceaction": donnees.get("understood"),
                    "attention": ATTENTION}
