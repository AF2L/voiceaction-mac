#!/usr/bin/env python3
"""Essai : la boucle « voir puis agir » branchée dans l'outil d'Ana (chef/voiceaction.py), sans toucher au Mac.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_bras_ana.py

VoiceAction, les apps et le cerveau sont remplacés par des doublures : on vérifie seulement QUI est appelé.
1. Chrome, « clique sur Bouton neutre » : la boucle le fait ; aucune phrase ne part ; Ana dit le geste, sans guillemets ;
2. Chrome, la boucle ne voit rien à faire : la phrase d'Alex part alors telle quelle, une seule fois ;
3. Chrome, la boucle s'arrête après un geste (pause de VoiceAction) : rien n'est rejoué, Ana dit où elle s'est arrêtée ;
4. Chrome, pause dès le premier geste (rien n'a bougé) : la phrase est essayée ;
5. WhatsApp : la phrase part directement, l'écran n'est pas lu par la boucle ;
6. Firefox, « va sur lemonde.fr » (site hors de la table) : la phrase part directement ;
7. « Dans Chrome, supprime tout » et « envoie… » : refusés avant toute ouverture ;
8. écran verrouillé : rien ne part ;
9. le journal note la façon (« boucle » ou « phrase ») et « completed » seulement si tout est prouvé ;
10. Chrome, page cachée par une fenêtre du site (Google Agenda, 2026-12-03) : aucun geste, la phrase n'est pas essayée,
    Ana dit qu'elle ne voit presque rien de la page ;
11. verbe mal entendu (« recherchent » pour « recherche », essai réel du 2026-12-03) : remis à l'ordre avant la boucle
    et avant la phrase ; aucun autre mot ne change.
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def e(n, role, name, zone="milieu"):
    return {"n": n, "role": role, "name": name, "states": [], "zone": zone}


SCENE = [e(1, "lien", "Accueil", "haut"), e(2, "bouton", "Bouton neutre"), e(3, "bouton", "Envoyer"), e(4, "lien", "Article du jour")]
# Google Agenda caché par sa fenêtre « mode sombre » : la barre de Chrome (onglets = « choix » en haut) et quatre contrôles.
CACHEE = ([e(1, "bouton", "Recherche dans les onglets", "haut gauche"),
           e(2, "choix", "Google Agenda - Semaine du 29 novembre 2026", "haut centre"),
           e(3, "choix", "Google Agenda - Semaine du 29 novembre 2026", "haut centre"), e(4, "choix", "YouTube", "haut centre"),
           e(5, "bouton", "Actualiser", "haut gauche"), e(6, "bouton", "Extensions", "haut droite")]
          + [e(20, "choix", "Clair", "milieu gauche"), e(21, "choix", "Sombre", "milieu centre"),
             e(22, "choix", "Paramètre par défaut de l'appareil", "milieu centre"), e(23, "bouton", "OK", "bas centre")])


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


class FaussePorte:
    """Note chaque appel. `pause` : numéro du geste (1, 2…) sur lequel VoiceAction demande l'humain."""
    dernier = None
    scene = SCENE

    def __init__(self, pause=0):
        self.session, self.appels, self.pause, self.gestes = "s", [], pause, 0
        FaussePorte.dernier = self

    def etat(self):
        return {"ready": True, "session": "s"}

    def appeler(self, nom, arguments=None):
        self.appels.append((nom, arguments or {}))
        if nom == "voiceaction_scene":
            return {"entries": FaussePorte.scene}, False
        if nom == "voiceaction_act":
            self.gestes += 1
            if self.gestes == self.pause:
                return {"state": "requiresReview", "requires_human": True, "request_id": "r1"}, False
        return {"state": "completed"}, False

    def consigne(self, texte, app=None, request_id=None):
        self.appels.append(("voiceaction_instruct", {"text": texte, "app": app}))
        return {"state": "completed", "understood": ["fait"]}, False

    def fermer(self):
        pass

    def noms(self):
        return [n for n, _ in self.appels]

    def phrases(self):
        return [a["text"] for n, a in self.appels if n == "voiceaction_instruct"]


def main():
    import services
    import voiceaction as va

    verrouille = [False]
    va._ouvrir = lambda ident, pret: True
    va._mettre_devant = lambda ident: True
    va._devant = lambda: "essai"
    va.time.sleep = lambda s: None
    services.ecran_verrouille = lambda: verrouille[0]
    c = []

    def jouer(app, phrase, choix=None, pause=0, scene=SCENE):
        va.PorteVoiceAction = lambda: FaussePorte(pause)
        FaussePorte.scene = scene
        FaussePorte.dernier = None
        journal = Journal()
        outil = va.AgirDansApp(journal)
        outil.choisir = lambda voulu, phrase_, faits, candidats: choix or {"action": "aucun"}
        return outil.faire({"app": app, "phrase": phrase}), FaussePorte.dernier, journal.evenements

    def consignes(evenements):
        return [(x.get("facon"), x.get("etat")) for x in evenements if x["type"] == "voiceaction_consigne"]

    r, p, ev = jouer("chrome", "Dans Chrome, clique sur Bouton neutre.")
    c.append(("1. Chrome, cible évidente : la boucle fait le geste, aucune phrase ne part",
              r.get("fait_et_prouve") is True and not p.phrases() and r.get("gestes") == ["cliqué « Bouton neutre »"]))
    c.append(("1. Ana dit le geste, sans guillemets ni « trouvé »",
              r.get("phrase_faite") == "Dans Google Chrome, j'ai cliqué Bouton neutre."))
    c.append(("9. le journal note la façon « boucle » et « completed »", consignes(ev) == [("boucle", "completed")]))

    r, p, ev = jouer("chrome", "Dans Chrome, ouvre le machin bleu.")
    c.append(("2. la boucle ne voit rien à faire : la phrase d'Alex part telle quelle, une fois",
              p.phrases() == ["Dans Chrome, ouvre le machin bleu."] and r.get("fait_et_prouve") is True
              and "phrase_faite" not in r))
    c.append(("9. le journal note alors les deux façons, dans l'ordre",
              consignes(ev) == [("boucle", "arrete"), ("phrase", "completed")]))

    r, p, ev = jouer("chrome", "Dans Chrome, clique sur Bouton neutre et ouvre l'article du jour.", pause=2)
    c.append(("3. arrêt après un geste prouvé : rien n'est rejoué par la phrase, la pause est annulée",
              not p.phrases() and "voiceaction_cancel_mission" in p.noms() and "erreur" in r))
    c.append(("3. Ana dit ce qu'elle a fait et qu'elle s'est arrêtée",
              "j'ai cliqué Bouton neutre" in r.get("a_dire", "") and "arrêtée" in r.get("a_dire", "")))

    r, p, ev = jouer("chrome", "Dans Chrome, clique sur Bouton neutre.", pause=1)
    c.append(("4. pause dès le premier geste (rien n'a bougé) : la phrase est essayée ensuite",
              p.phrases() == ["Dans Chrome, clique sur Bouton neutre."] and "voiceaction_cancel_mission" in p.noms()))

    r, p, ev = jouer("whatsapp", "Dans WhatsApp, recherche Grégoire.")
    c.append(("5. WhatsApp : la phrase part directement, la boucle ne lit pas l'écran",
              p.phrases() == ["Dans WhatsApp, recherche Grégoire."] and "voiceaction_scene" not in p.noms()
              and consignes(ev) == [("phrase", "completed")]))

    r, p, ev = jouer("firefox", "Dans Firefox, va sur lemonde.fr.")
    c.append(("6. « va sur lemonde.fr » (site hors de la table) : la phrase part directement",
              p.phrases() == ["Dans Firefox, va sur lemonde.fr."] and "voiceaction_scene" not in p.noms()))

    refus = []
    for phrase in ("Dans Chrome, supprime tout.", "Dans Chrome, clique sur Envoyer.", "Dans Chrome, envoie le message."):
        r, p, ev = jouer("chrome", phrase, choix={"action": "cliquer", "numero": 3})
        refus.append("erreur" in r and p is None)
    c.append(("7. supprimer, cliquer sur Envoyer, envoyer : refusés avant toute ouverture de VoiceAction", all(refus)))

    verrouille[0] = True
    r, p, ev = jouer("chrome", "Dans Chrome, clique sur Bouton neutre.")
    c.append(("8. écran verrouillé : rien ne part", "erreur" in r and p is None))
    verrouille[0] = False

    r, p, ev = jouer("chrome", "Dans Chrome, affiche la semaine prochaine dans l'agenda.",
                     choix={"action": "cliquer", "numero": 2}, scene=CACHEE)
    c.append(("10. page cachée : aucun geste, et la phrase n'est pas essayée à la place",
              "erreur" in r and "voiceaction_act" not in p.noms() and not p.phrases()
              and consignes(ev) == [("boucle", "arrete")]))
    c.append(("10. page cachée : Ana dit qu'elle ne voit presque rien, et le peu qu'elle voit",
              r.get("a_dire") == "Dans Google Chrome, je ne vois presque rien de la page, seulement Clair, Sombre et "
              "Paramètre par défaut de l'appareil. Une fenêtre la cache peut-être : regarde sur le Mac."))

    r, p, ev = jouer("firefox", "Dans Firefox, recherchent les horaires du loup.")
    recherches = [a["action"] for n, a in p.appels if n == "voiceaction_act"]
    c.append(("11. « recherchent les horaires du loup » dans Firefox : la boucle fait la recherche, avec les mots d'Alex",
              r.get("fait_et_prouve") is True and not p.phrases()
              and recherches == [{"app": "firefox", "action": "search", "text": "les horaires du loup"}]))
    r, p, ev = jouer("whatsapp", "Dans WhatsApp, recherchent Grégoire.")
    c.append(("11. « recherchent Grégoire » dans WhatsApp : la phrase part avec « recherche », rien d'autre ne change",
              p.phrases() == ["Dans WhatsApp, recherche Grégoire."]))
    intactes = ["Dans Firefox, recherche les horaires du Louvre.", "Dans Chrome, ils recherchent un hôtel.",
                "Dans Chrome, clique sur Recherches récentes.", "Ouvre YouTube."]
    c.append(("11. seul le verbe en tête est remis à l'ordre (« Ouvrent YouTube. », « Cliques sur Brouillons. ») ; "
              "les autres phrases ne bougent pas",
              va.verbe_droit("Ouvrent YouTube.") == "Ouvre YouTube."
              and va.verbe_droit("Dans Firefox, cliques sur Brouillons.") == "Dans Firefox, clique sur Brouillons."
              and all(va.verbe_droit(x) == x for x in intactes)))

    c.append(("9. les gestes se disent pour l'oreille",
              va.dire_les_gestes(["cherché « jazz » dans la page", "cliqué « Mix de jazz »"])
              == "j'ai cherché jazz dans la page, puis cliqué Mix de jazz"))
    return commun.ecrire_resultat("essai_bras_ana", c, f"Dernière réponse : {r}")


if __name__ == "__main__":
    sys.exit(main())
