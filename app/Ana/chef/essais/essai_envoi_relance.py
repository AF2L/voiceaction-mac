#!/usr/bin/env python3
"""Essai : après la validation du téléphone, l'envoi repart seul, et un message WhatsApp est préparé sans être envoyé.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_envoi_relance.py

Demande d'Alex (2026-12-03, relayée par la session écran) : construire l'envoi réel par WhatsApp ; dernier clic :
« Je clique, Touch ID » — Ana prépare tout (discussion ouverte, texte écrit) et n'appuie jamais sur Envoyer.
Le 3 décembre au soir, il avait fallu dire « J'ai validé sur le téléphone » pour que le cerveau relance l'envoi.
WhatsApp, VoiceAction et la voix sont des doublures : on vérifie ce que fait le PROGRAMME.
1. sans validation : rien n'est préparé ;
2. le téléphone valide : l'envoi repart seul, une fois, avec exactement les mots validés, et Ana dit la phrase de la
   sortie WhatsApp (« … est écrit dans WhatsApp. Pour l'envoyer, dis à VoiceAction : clique sur Envoyer… ») ;
3. la même validation ne sert pas deux fois ; un refus ne relance rien ; une validation d'autre chose (une commande de
   Claude) ne relance rien ici ;
4. la sortie n'a pas pu préparer le message : Ana dit ce qui manque, jamais « c'est envoyé » ;
5. sans canal, ou un autre canal que WhatsApp : rien n'est préparé, Ana dit qu'aucun moyen d'envoi n'est branché.
"""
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


def attendre(condition, secondes=3):
    fin = time.monotonic() + secondes
    while time.monotonic() < fin:
        if condition():
            return True
        time.sleep(0.05)
    return condition()


def main():
    import outils
    import reglages
    import sortie_whatsapp
    import voiceaction as va
    from outils import Boite, Minuteurs, Tour

    dossier = Path(tempfile.mkdtemp(prefix="essai-envoi-relance-"))
    contacts = dossier / "contacts.txt"
    contacts.write_text("Grégoire\n", encoding="utf-8")
    reglages.CONTACTS_AUTORISES = contacts
    prepares, dits, pret = [], [], [True]

    def preparer(destinataire, texte, scene, ouvrir=None, journal=None, **_):
        prepares.append((destinataire, texte))
        if pret[0]:
            return {"pret": True, "a_dire": sortie_whatsapp.A_ALEX.format(nom=destinataire), "preuves": {}}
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
    boite = Boite(journal, Minuteurs(journal, dits.append))
    # Depuis le 2026-12-04, un message se confirme par un oui à la voix (essai_oui_a_la_voix). Ici on garde
    # l'essai du mécanisme de validation au téléphone, qui sert encore aux commandes de Claude.
    boite.outils["envoyer_message"].confirmation = "telephone"
    c = []
    envoi = {"destinataire": "Grégoire", "texte": "J'arrive dans dix minutes.", "canal": "whatsapp"}

    r = boite.executer("envoyer_message", envoi, Tour())
    jeton = [e["jeton"] for e in journal.evenements if e["type"] == "validation_demandee"][-1]
    c.append(("1. sans validation : refusé, rien n'est préparé dans WhatsApp", r.sorte == "refus" and not prepares))

    boite.validations.accorder(jeton)
    attendre(lambda: dits)
    c.append(("2. le téléphone valide : l'envoi repart seul, une fois, avec exactement les mots validés",
              prepares == [("Grégoire", "J'arrive dans dix minutes.")]))
    # Depuis le 2026-12-04, le brouillon prêt est suivi de la question « Je l'envoie ? » (essai_oui_a_la_voix).
    c.append(("2. Ana dit que le message est prêt dans WhatsApp et demande avant d'envoyer, jamais « c'est envoyé »",
              len(dits) == 1 and "prêt dans WhatsApp" in dits[0] and dits[0].endswith("Je l'envoie ?")
              and "envoyé" not in dits[0]))
    c.append(("2. le journal note la relance et l'outil exécuté",
              any(e["type"] == "validation_relancee" for e in journal.evenements)
              and any(e["type"] == "outil_execute" and e["nom"] == "envoyer_message" for e in journal.evenements)))

    deja = len(prepares)
    redonnee = boite.validations.accorder(jeton)
    time.sleep(0.4)
    c.append(("3. la même validation ne sert pas deux fois", not redonnee and len(prepares) == deja))
    boite.executer("envoyer_message", {**envoi, "texte": "Autre texte."}, Tour())
    j2 = [e["jeton"] for e in journal.evenements if e["type"] == "validation_demandee"][-1]
    boite.validations.refuser(j2)
    time.sleep(0.4)
    c.append(("3. un refus du téléphone ne relance rien", len(prepares) == deja))
    autre = boite.validations.demander("commande_claude", {"commande": "ls", "projet": "essai"})
    boite.validations.accorder(autre)
    time.sleep(0.4)
    c.append(("3. une validation d'autre chose (une commande de Claude) ne relance aucun envoi", len(prepares) == deja))

    pret[0], dits[:] = False, []
    envoi2 = {**envoi, "texte": "Je suis en retard."}
    boite.executer("envoyer_message", envoi2, Tour())
    boite.validations.accorder([e["jeton"] for e in journal.evenements if e["type"] == "validation_demandee"][-1])
    attendre(lambda: dits)
    c.append(("4. la sortie n'a pas pu préparer le message : Ana dit ce qui manque, sans dire que c'est prêt ni envoyé",
              len(dits) == 1 and "Regarde avant" in dits[0] and "écrit dans WhatsApp" not in dits[0]))

    pret[0], dits[:] = True, []
    avant = len(prepares)
    for canal in (None, "mail"):
        e = {k: v for k, v in {**envoi, "texte": f"Essai {canal}", "canal": canal}.items() if v is not None}
        boite.executer("envoyer_message", e, Tour())
        boite.validations.accorder([x["jeton"] for x in journal.evenements if x["type"] == "validation_demandee"][-1])
        attendre(lambda n=len(dits): len(dits) > n)
    c.append(("5. sans canal, ou par mail : rien n'est préparé, Ana dit qu'aucun moyen d'envoi n'est branché",
              len(prepares) == avant and len(dits) == 2 and all("aucun moyen d'envoi" in d for d in dits)))
    # Depuis le 2026-12-04 (0 h 53), la sortie peut remplacer un ancien brouillon par le geste « replace_draft » de
    # VoiceAction (écrit et relit, n'envoie jamais) : c'est le seul geste permis, jamais Envoyer ni Entrée.
    import re
    corps = Path(str(sortie_whatsapp.__file__)).read_text(encoding="utf-8").split("def verifier")[0]
    c.append(("la sortie WhatsApp n'appuie jamais sur Envoyer : son seul geste est « replace_draft »",
              set(re.findall(r'"action": "(\w+)"', corps)) <= {"replace_draft"} and "Envoyer" not in re.findall(
                  r'"label": "(\w+)"', corps) and set(re.findall(r'"action": "(\w+)"', Path(str(outils.__file__)).read_text(
                  encoding="utf-8"))) == {"click"}))  # outils.py : seul le clic de VoiceAction sur Envoyer (après son oui)
    return commun.ecrire_resultat("essai_envoi_relance", c, "Pas essayé ici : le vrai WhatsApp (accord d'Alex demandé par la session écran).")


if __name__ == "__main__":
    sys.exit(main())
