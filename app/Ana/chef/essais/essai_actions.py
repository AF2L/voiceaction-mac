#!/usr/bin/env python3
"""Essai : Ana lit les listes d'actions de VoiceAction, dit ce qu'elle sait faire, et en fait rejouer une.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_actions.py

Demande d'Alex (2026-12-04) : qu'Ana sache ce qui est faisable dans chaque app et chaque site, d'après les listes que
VoiceAction remplit en explorant (menu déroulant dans VoiceAction, « Oui, branche-la »). Listes d'essai et porte de
VoiceAction en doublure : on vérifie ce que fait le PROGRAMME.
"""
import json
import sys
import tempfile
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
    import actions
    import voiceaction as va
    from outils import Boite, Minuteurs, Tour

    dossier = Path(tempfile.mkdtemp(prefix="essai-actions-"))
    (dossier / "index.json").write_text(json.dumps({"version": 1, "apps": [
        {"slug": "app-net-whatsapp-whatsapp", "nom": "WhatsApp", "bundle": "net.whatsapp.WhatsApp"},
        {"slug": "site-drive-google-com", "nom": "Google Drive", "adresse": "https://drive.google.com"},
        {"slug": "app-com-inconnue", "nom": "Inconnue", "bundle": "com.exemple.inconnue"},
        {"slug": "app-com-apple-safari", "nom": "Safari", "bundle": "com.apple.Safari"}]}), encoding="utf-8")
    (dossier / "app-com-apple-safari.json").write_text(json.dumps({"version": 1, "app": {
        "nom": "Safari", "bundle": "com.apple.Safari"}, "actions": [
        {"id": "menu-presentation-agrandir-le-texte", "nom": "Agrandir le texte (menu Présentation)", "etat": "a_confirmer",
         "source": "menu", "parametres": [],
         "etapes": [{"action": "menu", "menu": "Présentation", "cible": {"nom": "Agrandir le texte"}}]}]}), encoding="utf-8")
    (dossier / "app-net-whatsapp-whatsapp.json").write_text(json.dumps({"version": 1, "app": {
        "nom": "WhatsApp", "bundle": "net.whatsapp.WhatsApp"}, "actions": [
        {"id": "geste-actus", "nom": "aller dans « Actus »", "etat": "sure", "parametres": []},
        {"id": "chercher-discussion", "nom": "chercher une discussion", "etat": "a_confirmer",
         "parametres": ["recherche"]},
        {"id": "envoyer-message", "nom": "envoyer un message", "etat": "protegee", "famille": "envoyer",
         "parametres": ["texte"]},
        {"id": "geste-retire", "nom": "geste retiré", "etat": "ecartee", "parametres": []},
        {"id": "appel-vocal", "nom": "lancer un appel vocal", "etat": "protegee", "famille": "appeler",
         "parametres": ["personne"]},
        {"id": "menu-partage", "nom": "Commencer le partage d’écran (menu Appel)", "etat": "a_confirmer",
         "parametres": []},
        {"id": "menu-archiver", "nom": "Archiver (menu Discussion)", "etat": "a_confirmer", "parametres": []}]}),
        encoding="utf-8")
    (dossier / "site-drive-google-com.json").write_text(json.dumps({"version": 1, "app": {
        "nom": "Google Drive", "adresse": "https://drive.google.com"}, "actions": [
        {"id": "geste-recent", "nom": "aller dans « Récents »", "etat": "sure", "parametres": []}]}), encoding="utf-8")
    (dossier / "app-com-inconnue.json").write_text(json.dumps({"version": 1, "app": {
        "nom": "Inconnue", "bundle": "com.exemple.inconnue"}, "actions": [
        {"id": "geste-x", "nom": "geste x", "etat": "sure", "parametres": []}]}), encoding="utf-8")
    actions.DOSSIER = dossier
    actions.oublier()
    import reglages
    reglages.CONTACTS_AUTORISES = dossier / "contacts.txt"
    reglages.CONTACTS_AUTORISES.write_text("Marie Dupont\n", encoding="utf-8")
    # Safari est « en sommeil » depuis le 2026-12-04 (pas parmi les apps prioritaires d'Alex) : réveillé ici pour
    # essayer le chemin des commandes de menu ; le sommeil lui-même est contrôlé par actions.py --verifier.
    actions.EVEILLEES.add("app-com-apple-safari")

    appels, reponse = [], [{"state": "completed", "preuve": True}]
    affiche = {"chrome": False, "firefox": False}  # le site de la liste est-il affiché dans ce navigateur ?
    ouvre = [True]  # « navigate » réussit-il ?
    revue = [False]  # une revue humaine attend-elle encore après l'annulation ?
    rapport = [{"state": "completed", "preuve": True}]  # ce que rend mission_report après le oui (ou pas) d'Alex

    class FaussePorte:
        session = None

        def etat(self):
            self.session = "s"

        def appeler(self, nom, args=None):
            appels.append((nom, args))
            if nom == "voiceaction_status":
                return {"review_pending": revue[0]}, False
            if nom == "voiceaction_wait_for":
                return {"met": affiche.get(args["app"], False)}, False
            if nom == "voiceaction_act" and args["action"].get("action") == "navigate":
                affiche[args["action"]["app"]] = ouvre[0]
                return {"state": "completed"}, False
            if nom == "voiceaction_mission_report":
                return dict(rapport[0]), False
            if nom == "voiceaction_run_action":
                return dict(reponse[0]), reponse[0].get("state") == "failed" or isinstance(reponse[0].get("error"), dict)
            return {"state": "cancelled"}, False

        def fermer(self):
            pass

    va.PorteVoiceAction = FaussePorte
    va._ouvrir = lambda ident, pret: True
    devant, devant_ok = [], [True]  # jamais le vrai « open -b » pendant l'essai
    va._mettre_devant = lambda ident: (devant.append(ident), appels.append(("devant", ident)), devant_ok[0])[2]
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda p: None))
    c = []

    def dire(phrase):
        return boite.apprentissage.traiter(phrase, Tour(entendu=phrase))

    def menu(phrase):
        return {s["function"]["name"]: s for s in boite.schemas(entendu=phrase)}

    def faire(args, phrase):
        appels.clear()
        return boite.executer("faire_action", args, Tour(entendu=phrase))

    # 1. dire ce qu'elle sait faire
    r = dire("Qu'est-ce que tu sais faire dans WhatsApp ?")
    c.append(("1. « Qu'est-ce que tu sais faire dans WhatsApp ? » : réponse du programme, d'après la liste, sans les "
              "actions retirées", bool(r) and "Dans WhatsApp" in r[0] and "aller dans Actus" in r[0]
              and "envoyer un message" in r[0] and "geste retiré" not in r[0]))
    r = dire("Dans quelles apps tu sais faire des choses ?")
    c.append(("1. « Dans quelles apps… » : la liste des apps et sites", bool(r) and "WhatsApp" in r[0]
              and "Google Drive" in r[0]))

    # 2. le cerveau ne voit pas l'outil ; le programme lance une action dite par son libellé
    c.append(("2. faire_action n'est jamais montré au cerveau (il le prenait à la place d'autres outils, épreuve 120/126)",
              "faire_action" not in menu("Dans WhatsApp, va dans Actus.") and "faire_action" not in menu("Ouvre WhatsApp.")))
    appels.clear()
    r = dire("Dans WhatsApp, va dans Actus.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("2. « Dans WhatsApp, va dans Actus » : le programme reconnaît l'action par son libellé et la fait rejouer",
              len(run) == 1 and run[0]["id"] == "geste-actus" and r == ["C'est fait : aller dans Actus."]))
    for phrase in ("Ouvre WhatsApp.", "Dans WhatsApp, recherche Grégoire.", "Quelle heure est-il ?",
                   "Dans Inconnue, ouvre geste x.", "Dans WhatsApp, j'ai lu Actus hier.",
                   "Envoie un WhatsApp à Alex : va dans Actus ce soir.",  # relevé par la session écran
                   "Écris à Marie dans WhatsApp de passer aux Actus.",
                   "Dans WhatsApp, envoie un message pour aller dans Actus.",
                   "Passe un mot à Paul dans WhatsApp : va dans Actus."):
        appels.clear()
        dire(phrase)
        if any(n == "voiceaction_run_action" for n, _ in appels):
            break
    c.append(("2. sans libellé, sans ordre en tête de phrase, app non pilotée, ou demande d'envoi : aucune action rejouée",
              not any(n == "voiceaction_run_action" for n, _ in appels)))

    # 3. rejouer
    r = faire({"app": "WhatsApp", "action": "geste-actus"}, "Dans WhatsApp, va dans Actus.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("3. une action sûre est rejouée par VoiceAction (app whatsapp, son id), « C'est fait » avec preuve",
              len(run) == 1 and run[0]["app"] == "whatsapp" and run[0]["id"] == "geste-actus" and "liste" not in run[0]
              and r.phrase == "C'est fait : aller dans Actus."))
    reponse[0] = {"state": "completed", "preuve": False}
    r = faire({"app": "WhatsApp", "action": "geste-actus"}, "Dans WhatsApp, va dans Actus.")
    c.append(("3. sans preuve de VoiceAction : pas de « C'est fait »", "C'est fait" not in r.phrase))
    reponse[0] = {"state": "completed", "preuve": True}
    affiche["chrome"] = True
    r = faire({"app": "Google Drive", "action": "geste-recent"}, "Dans Google Drive, va dans Récents.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("3. un site déjà affiché dans Chrome : rejoué dans Chrome, avec le nom de sa liste, sans rouvrir la page",
              len(run) == 1 and run[0]["app"] == "chrome" and run[0]["liste"] == "site-drive-google-com"
              and not any(n == "voiceaction_act" for n, _ in appels)))
    affiche["chrome"] = False
    r = faire({"app": "Google Drive", "action": "geste-recent"}, "Dans Google Drive, va dans Récents.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    nav = [a for n, a in appels if n == "voiceaction_act"]
    c.append(("3. un site pas affiché : Ana l'ouvre d'abord (adresse de la liste) dans Chrome, où Drive a été appris, "
              "puis le fait rejouer", len(nav) >= 1 and nav[0]["action"]["url"] == "https://drive.google.com"
              and nav[0]["action"]["app"] == "chrome" and len(run) == 1 and run[0]["app"] == "chrome"))
    c.append(("3. Jira s'ouvre dans Firefox, un site inconnu dans le navigateur par défaut",
              actions.navigateur_pour("exemple.atlassian.net") == "firefox"
              and actions.navigateur_pour("exemple.org") == actions.NAVIGATEUR))
    affiche["chrome"], ouvre[0] = False, False
    r = faire({"app": "Google Drive", "action": "geste-recent"}, "Dans Google Drive, va dans Récents.")
    c.append(("3. le site n'a pas pu être affiché : rien n'est rejoué (un clic viserait un autre site)",
              not any(n == "voiceaction_run_action" for n, _ in appels) and "rien fait" in r.phrase))
    ouvre[0] = True

    # 4. ce qui est refusé
    r = faire({"app": "WhatsApp", "action": "envoyer-message", "texte": "salut"}, "Dans WhatsApp, envoie salut.")
    c.append(("4. une action protégée (envoyer) n'est jamais rejouée par cette voie",
              not any(n == "voiceaction_run_action" for n, _ in appels) and r.sorte != "fait"))
    r = faire({"app": "WhatsApp", "action": "geste-retire"}, "Dans WhatsApp, fais le geste retiré.")
    c.append(("4. une action retirée par Alex n'est jamais rejouée", not any(n == "voiceaction_run_action" for n, _ in appels)))
    r = faire({"app": "WhatsApp", "action": "chercher-discussion", "recherche": "Paul"}, "Dans WhatsApp, cherche Marie.")
    c.append(("4. un paramètre que la phrase ne contient pas (inventé) : refusé, rien n'est rejoué",
              not any(n == "voiceaction_run_action" for n, _ in appels) and r.sorte != "fait"))
    r = faire({"app": "WhatsApp", "action": "chercher-discussion", "recherche": "Marie"}, "Dans WhatsApp, cherche Marie.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("4. le même paramètre dit par Alex : rejoué avec ce mot exact", len(run) == 1
              and run[0].get("parametres") == {"recherche": "Marie"}))
    reponse[0] = {"requires_human": True, "request_id": "r1", "state": "waiting"}
    r = faire({"app": "WhatsApp", "action": "geste-actus"}, "Dans WhatsApp, va dans Actus.")
    c.append(("4. une pause demandée à Alex n'est jamais validée par Ana : annulée, pas de « C'est fait »",
              any(n == "voiceaction_cancel_mission" for n, _ in appels) and "C'est fait" not in r.phrase))
    revue[0] = True  # vu le 2026-12-04 à 11 h 25 : la pause restait ouverte et bloquait VoiceAction
    r = faire({"app": "WhatsApp", "action": "geste-actus"}, "Dans WhatsApp, va dans Actus.")
    revue[0] = False
    c.append(("4. si une revue attend encore après l'annulation, Ana dit « stop » à VoiceAction (rien n'est validé)",
              any(n == "voiceaction_instruct" and a.get("text") == "stop" for n, a in appels)))
    reponse[0] = {"state": "failed", "error": "La cible n'est plus à l'écran : rien n'a été fait."}
    r = faire({"app": "WhatsApp", "action": "geste-actus"}, "Dans WhatsApp, va dans Actus.")
    c.append(("4. un échec de VoiceAction : Ana redit sa raison", "La cible n'est plus à l'écran" in r.phrase))
    # 6. VoiceAction 0.16.0 : une commande de menu exige l'app devant ; ses refus ont un code
    reponse[0] = {"state": "completed", "preuve": True}
    appels.clear()
    r = dire("Dans Safari, agrandis le texte.")
    noms = [n for n, _ in appels]
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("6. une commande de menu (Safari) : Ana met l'app devant AVANT de la faire rejouer (app devant)",
              devant == ["com.apple.Safari"] and "devant" in noms and "voiceaction_run_action" in noms
              and noms.index("devant") < noms.index("voiceaction_run_action") and run[0]["app"] == "safari"
              and run[0].get("liste") == "app-com-apple-safari" and bool(r) and r[0].startswith("C'est fait")))
    devant.clear()
    dire("Dans WhatsApp, va dans Actus.")
    c.append(("6. une action sans menu : l'app n'est pas mise devant (Telegram marquerait une discussion comme lue)",
              devant == []))
    devant_ok[0] = False
    appels.clear()
    r = dire("Dans Safari, agrandis le texte.")
    devant_ok[0] = True
    c.append(("6. l'app n'a pas pu passer devant : rien n'est rejoué, Ana le dit",
              not any(n == "voiceaction_run_action" for n, _ in appels) and bool(r) and "pas passée devant" in r[0]))
    dits = []
    for rep_va in ({"error": {"code": "app_not_entrusted", "message": "Cette app n'a pas été confiée"}},
                   {"error": {"code": "menu_not_listed", "message": "Cette commande n'est pas dans la liste"}},
                   {"state": "unproven", "preuve": False, "summary": "rien n'a changé"}):
        reponse[0] = rep_va
        dits.append((dire("Dans Safari, agrandis le texte.") or [""])[0])
    reponse[0] = {"state": "completed", "preuve": True}
    c.append(("6. refus de VoiceAction dits en mots simples (app non confiée, menu non lu, geste sans changement), "
              "jamais l'objet brut ni « C'est fait »",
              "confiée" in dits[0] and "menus lus de Safari" in dits[1] and "aucun changement" in dits[2]
              and not any("{" in d or "C'est fait" in d for d in dits)))
    # 7. appeler, partager, archiver (demande d'Alex, 2026-12-04 au soir : « il faut accepter quand même plus de
    # choses ») : un appel attend le oui d'Alex que VoiceAction écoute, l'écoute d'Ana coupée ; partager, Ana demande.
    micro = []
    boite.gestes = {"micro": lambda on: (micro.append(on), appels.append(("micro", on))),
                    "micro_actif": lambda: True, "silence": lambda: appels.append(("silence", None))}
    reponse[0] = {"state": "requires_human", "requires_human": True, "request_id": "r-appel"}
    appels.clear()
    r = dire("Appelle Marie Dupont sur WhatsApp.")
    noms = [n for n, _ in appels]
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("7. « Appelle Marie Dupont sur WhatsApp » : l'appel protégé part chez VoiceAction avec la personne, "
              "l'écoute d'Ana coupée avant et rallumée après, Ana attend le oui (rapport) sans l'annuler",
              len(run) == 1 and run[0]["id"] == "appel-vocal" and run[0].get("parametres") == {"personne": "Marie Dupont"}
              and "micro" in noms and noms.index("micro") < noms.index("voiceaction_run_action") and micro == [False, True]
              and "voiceaction_mission_report" in noms and "voiceaction_cancel_mission" not in noms
              and r == ["C'est fait : lancer un appel vocal avec Marie Dupont."]))
    boite._attendre_voiceaction = lambda porte, demande, **k: ({"requires_human": True, "request_id": demande}, False)
    appels.clear()
    r = dire("Appelle Marie Dupont sur WhatsApp.")
    c.append(("7. pas de oui à temps : l'appel est annulé, Ana le dit, jamais « C'est fait »",
              any(n == "voiceaction_cancel_mission" for n, _ in appels) and bool(r) and "rien lancé" in r[0]
              and "C'est fait" not in r[0]))
    del boite._attendre_voiceaction
    reponse[0] = {"state": "completed", "preuve": True}
    appels.clear()
    r = dire("Appelle Paul Martin sur WhatsApp.")
    r2 = dire("Appelle Marie sur WhatsApp.")
    c.append(("7. une personne hors de la liste, ou nommée à moitié : aucun appel, Ana le dit",
              not any(n == "voiceaction_run_action" for n, _ in appels) and bool(r) and "contacts autorisés" in r[0]
              and bool(r2) and "contacts autorisés" in r2[0]))
    appels.clear()
    r = dire("Dans WhatsApp, commence le partage d'écran.")
    avant_oui = [n for n, _ in appels]
    r_oui = dire("Oui.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("7. partage d'écran : Ana demande d'abord, rien ne part avant le oui ; après le oui, il part",
              "voiceaction_run_action" not in avant_oui and bool(r) and r[0].endswith("Oui, ou non ?")
              and len(run) == 1 and run[0]["id"] == "menu-partage" and bool(r_oui) and r_oui[0].startswith("C'est fait")))
    appels.clear()
    dire("Dans WhatsApp, commence le partage d'écran.")
    r_non = dire("Non.")
    c.append(("7. partage d'écran, réponse non : rien ne part",
              not any(n == "voiceaction_run_action" for n, _ in appels) and bool(r_non) and "rien" in r_non[0]))
    appels.clear()
    r = dire("Dans WhatsApp, archive la discussion.")
    run = [a for n, a in appels if n == "voiceaction_run_action"]
    c.append(("7. archiver (ni appel ni partage) : fait tout de suite, sans question, l'écoute jamais coupée",
              len(run) == 1 and run[0]["id"] == "menu-archiver" and not any(n == "micro" for n, _ in appels)
              and r == ["C'est fait : Archiver (menu Discussion)."]))
    c.append(("5. le journal note chaque action rejouée et sa preuve",
              sum(e["type"] == "action_rejouee" for e in journal.evenements) >= 5))
    return commun.ecrire_resultat("essai_actions", c, "Pas essayé ici : un vrai run_action dans WhatsApp, et la voix.")


if __name__ == "__main__":
    sys.exit(main())
