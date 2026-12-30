#!/usr/bin/env python3
"""Essai : un message WhatsApp se confirme par un oui à la voix, sans étape téléphone.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_oui_a_la_voix.py

Décision d'Alex (2026-12-04, écrite dans la session principale : « Oui, à la voix ») : plus d'étape téléphone pour un
message. Ana prépare le brouillon, le relit, demande « Je l'envoie ? », et un oui net suffit.
WhatsApp, VoiceAction et la voix sont des doublures : on vérifie ce que fait le PROGRAMME.
"""
import re
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def main():
    import outils
    import reglages
    import sortie_whatsapp
    import voiceaction as va
    from outils import Boite, Minuteurs, Tour, lire_oui_envoi

    dossier = Path(tempfile.mkdtemp(prefix="essai-oui-voix-"))
    contacts = dossier / "contacts.txt"
    contacts.write_text("Grégoire\n", encoding="utf-8")
    reglages.CONTACTS_AUTORISES = contacts
    prepares, cliques, pret = [], [], [True]

    def preparer(destinataire, texte, scene, ouvrir=None, journal=None, **_):
        prepares.append((destinataire, texte))
        if pret[0]:
            return {"pret": True, "a_dire": "prêt", "preuves": {}}
        return {"pret": False, "a_dire": f"Je ne vois pas la discussion de {destinataire} à l'écran. Regarde avant "
                                         "d'envoyer quoi que ce soit.", "preuves": {}}

    class FaussePorte:
        session = "s"

        def fermer(self):
            pass

    sortie_whatsapp.preparer = preparer
    va._ouvrir = lambda ident, pret_: True
    va.PorteVoiceAction = FaussePorte
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    boite.cliquer_envoyer = lambda d, t: (cliques.append((d, t)) or {"envoye": True})
    c = []
    texte = "J'arrive dans dix minutes."
    envoi = {"destinataire": "Grégoire", "texte": texte, "canal": "whatsapp"}

    def dire(phrase):
        return boite.apprentissage.traiter(phrase, Tour(entendu=phrase))

    # 1. le brouillon d'abord, puis la question
    r = boite.executer("envoyer_message", envoi, Tour())
    c.append(("1. sans téléphone : Ana prépare le brouillon tout de suite, avec exactement les mots dits",
              r.sorte == "fait" and prepares == [("Grégoire", texte)]))
    c.append(("1. elle relit le destinataire et le texte en entier, puis demande « Je l'envoie ? »",
              "Grégoire" in r.phrase and texte in r.phrase and r.phrase.endswith("Je l'envoie ?")))
    c.append(("1. rien n'est cliqué avant le oui, et aucune validation n'est demandée au téléphone",
              not cliques and not any(e["type"] == "validation_demandee" for e in journal.evenements)))

    # 2. sa vraie phrase de 0 h 29 vaut oui : un seul clic, pour ce texte
    rep = dire("Envoie le message à Grégoire, c'est bon.")
    c.append(("2. « Envoie le message à Grégoire, c'est bon. » (sa vraie phrase) est un oui : un clic, ce texte",
              cliques == [("Grégoire", texte)] and rep == ["C'est envoyé à Grégoire."]))
    c.append(("2. le journal note le oui à la voix et le clic",
              any(e["type"] == "envoi_confirme_voix" for e in journal.evenements)
              and any(e["type"] == "envoi_clique" and e["envoye"] for e in journal.evenements)))
    dire("Oui.")
    c.append(("3. le même oui ne sert pas deux fois", len(cliques) == 1))

    def nouvelle_question(t="Je suis en bas."):
        cliques.clear()
        boite.executer("envoyer_message", {**envoi, "texte": t}, Tour())

    # 4. ce qui n'est pas un oui net
    nouvelle_question()
    rep1 = dire("Oui mais change le texte.")
    rep2 = dire("Oui.")
    c.append(("4. « Oui mais change le texte » : Ana redemande, sans rien envoyer ; un oui net ensuite envoie",
              "tout seul" in rep1[0] and cliques == [("Grégoire", "Je suis en bas.")]))
    nouvelle_question()
    dire("Envoie-le à Paul.")
    rep = dire("Oui mais à Paul.")
    c.append(("4. un autre nom, deux fois : rien n'est envoyé, le brouillon reste", not cliques
              and rep == ["Je n'envoie rien. Le brouillon reste dans WhatsApp."]))
    nouvelle_question()
    rep = dire("Non, attends.")
    c.append(("4. « Non, attends » : rien n'est envoyé", not cliques and "je ne l'envoie pas" in rep[0]))
    nouvelle_question()
    dire("Mets de la musique.")
    dire("Oui.")
    c.append(("4. une autre demande fait tomber la question : un oui ensuite n'envoie rien",
              not cliques and boite.apprentissage.question is None))

    # 5. le délai
    nouvelle_question()
    boite.apprentissage.question["fin"] = time.time() - 1
    dire("Oui.")
    c.append(("5. un oui après le délai n'envoie rien", not cliques))
    nouvelle_question("Salut.")
    duree = boite.apprentissage.question["fin"] - time.time()
    c.append(("5. le délai : 30 secondes après qu'Ana a fini de relire, pas plus de 45 pour un texte court",
              30 < duree <= 45))

    # 6. pas de question sans brouillon prouvé, ni hors de la liste, ni par un autre canal
    pret[0] = False
    nouvelle_question("Pas prêt.")
    dire("Oui.")
    pret[0] = True
    c.append(("6. brouillon pas prouvé à l'écran : pas de question, un oui n'envoie rien", not cliques))
    avant = len(prepares)
    r = boite.executer("envoyer_message", {"destinataire": "Marc", "texte": "Salut.", "canal": "whatsapp"}, Tour())
    dire("Oui.")
    c.append(("6. un destinataire hors de la liste est refusé avant tout brouillon",
              r.sorte == "refus" and len(prepares) == avant and not cliques))
    r = boite.executer("envoyer_message", {**envoi, "canal": "mail"}, Tour())
    dire("Oui.")
    c.append(("6. par mail (pas branché) : rien n'est préparé ni envoyé", len(prepares) == avant and not cliques
              and "aucun moyen d'envoi" in r.phrase))
    tour = Tour(a_lu_exterieur=True)
    r = boite.executer("envoyer_message", envoi, tour)
    c.append(("6. règle de deux : après une lecture venue de l'extérieur, aucun brouillon", r.sorte == "refus"
              and len(prepares) == avant))

    # 7. plafond, et VoiceAction qui ne sait pas encore cliquer
    nouvelle_question("Plafond.")
    boite.actions.extend([time.monotonic()] * reglages.PLAFOND_ACTIONS_PAR_HEURE)
    rep = dire("Oui.")
    boite.actions.clear()
    c.append(("7. plafond d'actions atteint : le oui n'envoie rien", not cliques and "Je m'arrête là" in rep[0]))
    boite.cliquer_envoyer = None
    nouvelle_question("Sans clic.")
    rep = dire("Oui.")
    c.append(("7. tant que VoiceAction ne sait pas cliquer : Ana le dit et ne prétend pas avoir envoyé",
              "appuie toi-même sur Envoyer" in rep[0] and "C'est envoyé" not in rep[0]))

    # 8. les mots
    oui = ["Oui.", "Oui, vas-y.", "C'est bon.", "Envoie-le.", "Tu peux l'envoyer.", "D'accord.", "Oui oui."]
    non = ["Non.", "Non, attends.", "Ne l'envoie pas.", "Pas encore.", "Annule."]
    flou = ["Oui mais change le texte.", "Envoie-le à Paul.", "Moi.", "Merci."]
    autre = ["Mets de la musique.", "Quelle heure est-il ?", "Envoie un message à Marie : salut.",
             "Écris à Grégoire que je suis là."]
    c.append(("8. oui nets, non, réponses floues et autres demandes sont bien lus",
              all(lire_oui_envoi(p, "Grégoire") == "oui" for p in oui)
              and all(lire_oui_envoi(p, "Grégoire") == "non" for p in non)
              and all(lire_oui_envoi(p, "Grégoire") == "flou" for p in flou)
              and all(lire_oui_envoi(p, "Grégoire") is None for p in autre)))
    # 10. VoiceAction 0.10.0 : c'est elle qui lit le message, écoute le oui et clique ; Ana ne double pas la question
    actes, micro_etats, reponse_va, parti, pause_va = [], [], [{"state": "completed"}], [True], [None]
    Boite._attendre_voiceaction.__defaults__ = (0.6, 0.05)  # l'essai n'attend pas 75 s

    class FausseVA:
        session = None
        clique = False

        def etat(self):
            self.session = "s"

        def appeler(self, nom, args=None):
            if nom == "voiceaction_scene":
                apres = self.clique and parti[0]  # après le clic : champ vide, message visible dans la discussion
                return {"entries": [{"n": 3, "role": "zone de texte", "name": "Saisissez un message", "zone": "bas",
                                     "value": "" if apres else texte},
                                    {"n": 7, "role": "bouton", "name": "‎Envoyer", "zone": "bas droite"},
                                    {"n": 9, "role": "bouton", "name": "Envoyer", "zone": "haut gauche"}]
                        + ([{"n": 12, "role": "texte", "name": texte, "zone": "centre"}] if apres else [])}, False
            actes.append((nom, args))
            if pause_va[0] is not None and nom == "voiceaction_act":  # VoiceAction lit le message et attend Alex
                return {"requires_human": True, "request_id": "r1", "state": "waiting"}, False
            if nom == "voiceaction_mission_report":
                self.clique = pause_va[0].get("state") == "completed"
                return dict(pause_va[0]), False
            if nom == "voiceaction_cancel_mission":
                return {"state": "cancelled"}, False
            self.clique = reponse_va[0].get("state") == "completed"
            return dict(reponse_va[0]), reponse_va[0].get("state") != "completed"

        def fermer(self):
            pass

    va.PorteVoiceAction = FausseVA
    boite.gestes = {"micro": micro_etats.append}
    boite.cliquer_envoyer, boite.voiceaction_demande_oui = boite._cliquer_par_voiceaction, True
    boite.apprentissage.question = None
    r = boite.executer("envoyer_message", envoi, Tour())
    clic = [a for n, a in actes if n == "voiceaction_act"]
    c.append(("10. avec VoiceAction 0.10 : un seul clic demandé, sur le bouton Envoyer du bas, et Ana ne pose pas sa "
              "propre question", len(clic) == 1 and clic[0]["target"] == "#7" and clic[0]["action"]["action"] == "click"
              and boite.apprentissage.question is None and r.phrase == "C'est envoyé à Grégoire."))
    c.append(("10. l'écoute d'Ana est coupée pendant le clic, puis rallumée", micro_etats == [False, True]))
    micro_etats.clear()
    boite.gestes["micro_actif"] = lambda: False  # Alex avait coupé le micro lui-même
    boite.executer("envoyer_message", envoi, Tour())
    del boite.gestes["micro_actif"]
    c.append(("10. un micro coupé par Alex avant l'envoi reste coupé après", micro_etats == [False]))
    parti[0] = False
    r = boite.executer("envoyer_message", envoi, Tour())
    parti[0] = True
    c.append(("10. clic fait mais message pas vu dans la discussion : Ana ne dit pas « c'est envoyé »",
              "Regarde dans WhatsApp" in r.phrase and "C'est envoyé" not in r.phrase))
    actes.clear()
    reponse_va[0] = {"state": "failed", "reason": "protected_action"}
    r = boite.executer("envoyer_message", envoi, Tour())
    c.append(("10. interrupteur éteint : Ana le dit, ne prétend pas avoir envoyé", "interrupteur" in r.phrase
              and "envoyé à" not in r.phrase))
    reponse_va[0] = {"state": "failed", "error": "Je n'ai pas entendu ton « oui » : rien n'a été envoyé."}
    r = boite.executer("envoyer_message", envoi, Tour())
    c.append(("10. pas de oui entendu par VoiceAction : Ana redit sa phrase, rien n'est annoncé comme envoyé",
              r.phrase == "Je n'ai pas entendu ton « oui » : rien n'a été envoyé."))
    c.append(("10. pendant les essais, Ana ne se branche jamais sur la vraie VoiceAction",
              Boite(journal, Minuteurs(journal, lambda p: None)).cliquer_envoyer is None))
    # 11. la pause de VoiceAction (elle lit le message et écoute le oui d'Alex) : Ana attend, n'annule pas
    actes.clear()
    reponse_va[0], pause_va[0] = {"state": "completed"}, {"state": "completed"}
    r = boite.executer("envoyer_message", envoi, Tour())
    c.append(("11. VoiceAction attend le oui d'Alex : Ana attend la fin de sa pause sans l'annuler, puis vérifie l'envoi",
              r.phrase == "C'est envoyé à Grégoire." and not any(n == "voiceaction_cancel_mission" for n, _ in actes)))
    actes.clear()
    pause_va[0] = {"requires_human": True, "state": "waiting"}
    r = boite.executer("envoyer_message", envoi, Tour())
    c.append(("11. pas de réponse dans le délai : Ana annule la pause et dit que rien n'est parti",
              any(n == "voiceaction_cancel_mission" for n, _ in actes) and "rien n'a été envoyé" in r.phrase))
    # Vrai cas du 2026-12-04 à 1 h 33 : la pause est un refus (discussion avec soi-même, pas de bouton d'appel)
    actes.clear()
    pause_va[0] = None
    reponse_va[0] = {"requires_human": True, "request_id": "r2", "state": "waiting", "error": (
        "Je ne lis pas à qui part le message dans WhatsApp : je ne te demande pas de valider à l'aveugle. Rien n'a "
        "été envoyé. Tu peux dire reprends.")}
    debut = time.monotonic()
    r = boite.executer("envoyer_message", envoi, Tour())
    c.append(("11. une pause qui est un refus (vu à 1 h 33) : Ana annule tout de suite et redit la raison, sans "
              "attendre en silence", time.monotonic() - debut < 0.5 and any(n == "voiceaction_cancel_mission"
                                                                            for n, _ in actes)
              and "Je ne lis pas à qui part le message" in r.phrase and "reprends" not in r.phrase))
    reponse_va[0] = {"state": "completed"}

    def menu(phrase):
        return {s["function"]["name"] for s in boite.schemas(entendu=phrase)}
    c.append(("9. le cerveau ne voit jamais l'outil d'envoi : ni à une remarque (0 h 51), ni à « Envolta le message "
              "oui » (1 h 24), ni à une vraie demande (elle passe par la route du programme)",
              all("envoyer_message" not in menu(p) for p in (
                  "Elle n'arrive pas à écrire dans le champ s'il y a déjà quelque chose d'écrit.",
                  "Envolta le message « oui ».", "Envoie un message à Grégoire."))))
    corps_cerveau = (commun.CHEF / "cerveau.py").read_text(encoding="utf-8")
    c.append(("9. même hors menu, un envoi proposé par le cerveau est refusé par le programme",
              'if a["nom"] == "envoyer_message":' in corps_cerveau))
    corps = Path(str(outils.__file__)).read_text(encoding="utf-8")
    c.append(("8. Ana n'appuie jamais elle-même sur Envoyer ni sur Entrée (le clic revient à VoiceAction)",
              set(re.findall(r'"action": "(\w+)"', corps)) == {"click"} and "keystroke" not in corps
              and "key code 36" not in corps and '"key"' not in corps))
    return commun.ecrire_resultat("essai_oui_a_la_voix", c, "Pas essayé ici : la vraie voix, le vrai WhatsApp, et le "
                                  "clic de VoiceAction (pas encore construit par sa session).")


if __name__ == "__main__":
    sys.exit(main())
