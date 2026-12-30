#!/usr/bin/env python3
"""Essai : « arrête la vidéo », « reprends la vidéo » (chef/sites.py, chef/voiceaction.py, chef/carnet.py), sans le Mac.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_video.py

Bug dicté par Alex le 2026-12-02 : « elle n'est pas capable d'arrêter une vidéo ». Dans le journal, « Arrête la
vidéo. » recevait trois fois « La météo n'est pas encore branchée ». VoiceAction et la boîte sont des doublures.
A. Lire la phrase : pause, reprise, ou rien (un geste raconté, une question, le micro, la musique).
B. Agir : un clic sur le bouton du lecteur, prouvé par le bouton qui le remplace ; déjà en pause : aucun clic ; pas de
   lecteur ou clic sans effet : Ana le dit ; le navigateur est celui où elle a lancé la vidéo.
C. La route directe : « Arrête la vidéo. » n'attend pas le cerveau ; « Pause. » tout seul ne vaut que si la vidéo est
   la dernière chose lancée (sinon c'est la musique, ou le cerveau).
D. Le menu d'outils : « pas encore branché » n'est montré au cerveau que si la phrase parle de météo, d'agenda ou de rappel.
"""
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def e(n, role, name, zone="milieu"):
    return {"n": n, "role": role, "name": name, "states": [], "zone": zone}


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


class Lecteur:
    """Une page avec un lecteur vidéo de carton : le bouton « Pause (k) » devient « Lire (k) » quand on le clique."""
    dernier = None

    def __init__(self, joue=True, lecteur=True, bloque=False):
        self.session, self.appels, self.joue, self.lecteur, self.bloque = "s", [], joue, lecteur, bloque
        Lecteur.dernier = self

    def etat(self):
        return {"ready": True, "session": "s"}

    def _scene(self):
        page = [e(1, "champ", "Rechercher", "haut"), e(2, "lien", "Accueil", "haut"), e(4, "bouton", "Suivant (MAJ+n)"),
                e(5, "bouton", "Désactiver le son (m)"), e(6, "bouton", "S’abonner"), e(7, "lien", "Pause café : le podcast"),
                e(8, "bouton", "Lecture automatique activée")]
        return page + ([e(3, "bouton", "Pause Raccourci clavier k" if self.joue else "Lire Raccourci clavier k")]
                       if self.lecteur else [])

    def appeler(self, nom, a=None):
        a = a or {}
        self.appels.append((nom, a))
        if nom == "voiceaction_scene":
            return {"entries": self._scene()}, False
        if nom == "voiceaction_wait_for":
            return {"met": False}, False
        if nom == "voiceaction_act" and a["action"]["action"] == "click" and a.get("target") == "#3" and not self.bloque:
            self.joue = not self.joue
        return {"state": "completed"}, False

    def consigne(self, texte, app=None, request_id=None):
        self.appels.append(("voiceaction_instruct", {"text": texte}))
        return {"state": "completed"}, False

    def fermer(self):
        pass

    def clics(self):
        return [(a["action"]["app"], a.get("target")) for n, a in self.appels
                if n == "voiceaction_act" and a["action"]["action"] == "click"]

    def autres(self):
        return [n for n, a in self.appels if n == "voiceaction_instruct"
                or (n == "voiceaction_act" and a["action"]["action"] != "click")]


class FausseBoite:
    def __init__(self, agir):
        self.agir, self.appels, self.musique_a = agir, [], -1e9

    def executer(self, nom, args, tour=None, annoncer=None):
        self.appels.append((nom, args))

        class R:
            sorte, phrase, faits = "fait", "J'ai mis la vidéo en pause.", {}
        return R()


def main():
    import carnet
    import services
    import sites
    import voiceaction as va
    from outils import Boite, Minuteurs

    va._ouvrir = lambda ident, pret: True
    va._mettre_devant = lambda ident: True
    va._devant = lambda: "essai"
    va.time.sleep = lambda s: None
    services.ecran_verrouille = lambda: False
    c = []

    # A. Lire la phrase
    sans = {"Arrête la vidéo.": "pause", "Tu peux arrêter la vidéo ?": "pause", "Tu peux arrêter la vidéo de YouTube.": "pause",
            "Mets la vidéo en pause.": "pause", "Coupe la vidéo": "pause", "Reprends la vidéo.": "reprise",
            "Relance la vidéo": "reprise", "Remets la vidéo, Ana": "reprise", "Enlève la pause de la vidéo": "reprise",
            "Tu as arrêté la vidéo ?": None, "Pourquoi tu as arrêté la vidéo ?": None, "J'ai mis la vidéo en pause.": None,
            "Est-ce que la vidéo est en pause ?": None, "Mets une vidéo de cuisine.": None, "C'est quoi cette vidéo ?": None,
            "Coupe le micro.": None, "Arrête la musique.": None, "Mets pause.": None, "Pause.": None, "Stop.": None,
            # la dictée d'Alex du 2026-12-02 à 12 h 17, entendue par Ana
            "Les actions. Ce YouTube n'est pas capable d'arrêter une vidéo alors qu'il suffit juste de cliquer sur la "
            "vidéo pour la mettre en pause.": None,
            "Elle n'est pas capable d'arrêter une vidéo.": None,
            "Il suffit de cliquer sur la vidéo pour la mettre en pause.": None,
            # l'essai d'Alex à la vraie voix du 2026-12-02 à 16 h 20 : « reprends la vidéo » écrit « On reprend la vidéo. »
            "On reprend la vidéo.": "reprise", "On arrête la vidéo.": "pause", "Bon, on met la vidéo en pause.": "pause",
            "On remet la vidéo ?": "reprise", "On a arrêté la vidéo.": None, "On reprend.": None,
            "On arrête la vidéo quand il parle trop longtemps de ses vacances en Italie avec toute sa grande famille.": None,
            "Hier on a repris la vidéo.": None, "On reprend la musique.": None}
    avec = {"Pause.": "pause", "Mets pause.": "pause", "Arrête.": "pause", "Arrête ça": "pause", "Reprends.": "reprise",
            "Tu peux arrêter ?": "pause", "Stop.": None, "Continue.": None, "Coupe le micro.": None,
            "Arrête la musique.": None, "Oui.": None, "Arrête de m'écouter.": None}
    r1 = [p for p, a in sans.items() if sites.lecture(p) != a]
    r2 = [p for p, a in avec.items() if sites.lecture(p, True) != a]
    c += [(f"A. {len(sans)} phrases : pause, reprise, ou rien (geste raconté, question, micro, musique)"
           + (f" — ratées : {r1}" if r1 else ""), not r1),
          (f"A. {len(avec)} phrases courtes juste après une vidéo : « Pause. », « Arrête. », « Reprends. » ; pas « Stop. » "
           "ni « Continue. »" + (f" — ratées : {r2}" if r2 else ""), not r2),
          ("A. « Relance une vidéo d'Amixem sur YouTube » reste une recherche, pas une reprise",
           (sites.lire("Relance une vidéo d'Amixem sur YouTube.") or {}).get("recherche") == "Amixem")]

    # B. Agir
    outil = va.AgirDansApp(Journal())

    def jouer(phrase, app="firefox", **lecteur):
        va.PorteVoiceAction = lambda: Lecteur(**lecteur)
        Lecteur.dernier = None
        return outil.faire({"app": app, "phrase": phrase}), Lecteur.dernier

    r, p = jouer("Arrête la vidéo.")
    c += [("B. « Arrête la vidéo. » : un clic sur le bouton Pause du lecteur, rien d'autre",
           p.clics() == [("firefox", "#3")] and not p.autres()),
          ("B. prouvé par le bouton Lire qui le remplace ; Ana dit « J'ai mis la vidéo en pause. »",
           r.get("fait_et_prouve") is True and r.get("phrase_faite") == "J'ai mis la vidéo en pause." and not p.joue)]
    r, p = jouer("Tu peux arrêter la vidéo ?", joue=False)
    c.append(("B. déjà en pause : aucun clic, Ana dit qu'elle l'est déjà",
              not p.clics() and r.get("phrase_faite") == "La vidéo est déjà en pause."))
    r, p = jouer("Reprends la vidéo.", joue=False)
    c.append(("B. « Reprends la vidéo. » : un clic sur Lire, prouvé, « J'ai relancé la vidéo. »",
              p.clics() == [("firefox", "#3")] and p.joue and r.get("phrase_faite") == "J'ai relancé la vidéo."))
    r, p = jouer("Reprends la vidéo.")
    c.append(("B. « Reprends la vidéo. » alors qu'elle joue : aucun clic (surtout pas « Lecture automatique »)",
              not p.clics() and r.get("phrase_faite") == "La vidéo joue déjà."))
    r, p = jouer("Arrête la vidéo.", lecteur=False)
    c.append(("B. pas de lecteur dans la page : Ana le dit, sans cliquer (« Pause café » n'est pas un bouton)",
              "erreur" in r and not p.clics() and "Je ne vois pas de vidéo" in r.get("a_dire", "")))
    r, p = jouer("Arrête la vidéo.", bloque=True)
    c.append(("B. le clic ne change rien : Ana dit qu'elle n'est pas sûre, pas « c'est fait »",
              "erreur" in r and "pas sûre" in r.get("a_dire", "") and "phrase_faite" not in r))
    outil.video_dans = "chrome"
    r, p = jouer("Arrête la vidéo.", app="whatsapp")
    c.append(("B. le navigateur est celui où Ana a lancé la vidéo (Chrome), pas celui que dit le cerveau",
              p.clics() == [("chrome", "#3")]))
    r, p = jouer("Arrête la vidéo dans Firefox.")
    c.append(("B. sauf si la phrase nomme le navigateur", p.clics() == [("firefox", "#3")]))
    journal = outil.journal.evenements
    c.append(("B. le journal note la façon « video » et la commande",
              any(x["type"] == "voiceaction_consigne" and x.get("facon") == "video" and x.get("commande") == "pause"
                  and x.get("etat") == "completed" for x in journal)))

    # C. La route directe
    agir = va.AgirDansApp(Journal())
    boite = FausseBoite(agir)
    appr = carnet.Apprentissage(carnet.Carnet(Journal(), commun.TRAVAIL / "carnet-video-essai.json"), boite, Journal(), None, None)
    r = appr.traiter("Ana, arrête la vidéo.", None)
    c.append(("C. « Arrête la vidéo. » part droit vers l'outil, sans attendre le cerveau",
              boite.appels == [("agir_dans_une_app", {"app": "firefox"})] and r == ["J'ai mis la vidéo en pause."]))
    boite.appels.clear()
    r2 = appr.traiter("On reprend la vidéo.", None)
    c.append(("C. « On reprend la vidéo. » (écrit ainsi par l'écoute) part aussi droit vers l'outil",
              boite.appels == [("agir_dans_une_app", {"app": "firefox"})] and bool(r2)))
    boite.appels.clear()
    c.append(("C. « Pause. » tout seul, sans vidéo lancée : rien ici (le cerveau ou la musique s'en occupe)",
              appr.traiter("Pause.", None) in (None, ["Je t'écoute."], ["D'accord."]) and not boite.appels))
    agir.video_a, agir.video_dans = time.monotonic(), "chrome"
    appr.traiter("Mets pause.", None)
    c.append(("C. « Mets pause. » juste après une vidéo lancée dans Chrome : vers l'outil, dans Chrome",
              boite.appels == [("agir_dans_une_app", {"app": "chrome"})]))
    boite.appels.clear()
    boite.musique_a = time.monotonic() + 1
    c.append(("C. si la musique a été lancée après la vidéo, « Mets pause. » n'est plus pour la vidéo",
              appr.traiter("Mets pause.", None) is None and not boite.appels))

    # D. Le menu d'outils
    vraie = Boite(Journal(), Minuteurs(Journal(), lambda *_: None))

    def montre(phrase):
        return "pas_encore_branche" in [o["function"]["name"] for o in vraie.schemas(entendu=phrase)]

    c += [("D. « Arrête la vidéo. », « Ouvre Gmail. », « Ovois gemelis » : « pas encore branché » n'est pas montré",
           not montre("Arrête la vidéo.") and not montre("Ouvre Gmail.") and not montre("Ovois gemelis, s'il te plé.")),
          ("D. météo, agenda, rappel : il est montré",
           all(montre(p) for p in ("Quel temps fait-il demain ?", "Ajoute un rendez-vous demain à dix heures.",
                                   "Rappelle-moi d'appeler Marc.", "Il va pleuvoir ?", "Qu'est-ce que j'ai dans mon agenda ?",
                                   "C'est quoi la météo ?")))]
    return commun.ecrire_resultat("essai_video", c, f"Dernière réponse : {r}")


if __name__ == "__main__":
    sys.exit(main())
