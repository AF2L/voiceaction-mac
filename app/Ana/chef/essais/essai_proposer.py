#!/usr/bin/env python3
"""Essai : bras et apprentissage réunis. Une réussite prouvée des bras est proposée à VoiceAction (à confirmer).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_proposer.py

Demande d'Alex (2026-12-04) : qu'Ana apprenne en faisant, et que ce qu'elle apprend aille dans la liste d'actions de
l'app (tenue par VoiceAction). Porte de VoiceAction en doublure : on vérifie ce que fait le PROGRAMME.
"""
import os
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
    import reglages
    import voiceaction as va

    dossier = Path(tempfile.mkdtemp(prefix="essai-proposer-"))
    contacts = dossier / "contacts.txt"
    contacts.write_text("Marie Dupont\nGrégoire\n", encoding="utf-8")
    reglages.CONTACTS_AUTORISES = contacts
    actions.DOSSIER = dossier  # pas de vraie liste relue
    envoyes = []

    class FaussePorte:
        session = "s"

        def appeler(self, nom, args=None):
            envoyes.append((nom, args))
            return {"etat": "a_confirmer"}, False

    def clic(nom, role="AXButton", prouve=True):
        return {"dit": f"cliqué « {nom} »", "action": "click", "prouve": prouve, "cible_nom": nom, "cible_role": role}

    c = []
    p = actions.a_proposer([clic("‎Réglages")])
    c.append(("1. un clic prouvé devient une action « ouvrir Réglages », cible par nom et rôle, sans caractère invisible",
              p == ("ouvrir Réglages", [{"action": "click", "cible": {"nom": "Réglages", "role": "AXButton"}}], [])))
    p = actions.a_proposer([clic("Contacts"), {"dit": "écrit", "action": "fill", "prouve": True,
                                               "cible_nom": "Rechercher", "cible_role": "champ"}])
    c.append(("1. un champ rempli : le texte devient le paramètre {texte}, jamais le mot écrit ; un rôle non AX est omis",
              p is not None and p[1][1] == {"action": "fill", "cible": {"nom": "Rechercher"}, "texte": "{texte}"}
              and p[2] == ["texte"]))
    c.append(("2. un geste pas prouvé : rien n'est proposé", actions.a_proposer([clic("Réglages", prouve=False)]) is None))
    c.append(("2. plus de deux gestes : rien n'est proposé (action simple seulement)",
              actions.a_proposer([clic("A"), clic("B"), clic("C")]) is None))
    c.append(("2. une cible qui porte un nom de contact : rien n'est proposé",
              actions.a_proposer([clic("Marie Dupont")], interdits=["Marie Dupont"]) is None
              and actions.a_proposer([clic("Grégoire, 2 messages non lus")], interdits=["Grégoire"]) is None))
    c.append(("2. une cible avec guillemets, adresse ou numéro : rien n'est proposé",
              all(actions.a_proposer([clic(n)]) is None for n in ("« Salut »", "alex@exemple.fr", "+33 6 12 34 56 78"))))
    c.append(("2. un bouton à bascule (« afficher la barre latérale ») n'est pas proposé : son nom change une fois pressé",
              actions.a_proposer([clic("afficher la barre latérale")]) is None))
    c.append(("2. une recherche (geste « search ») n'est pas proposée", actions.a_proposer(
        [{"dit": "cherché", "action": "search", "prouve": True, "cible_nom": "x"}]) is None))

    agir = va.AgirDansApp(Journal())
    os.environ.pop("LIA_ESSAI_PROPOSER", None)
    agir.proposer(FaussePorte(), "telegram", [clic("Réglages")])
    c.append(("3. pendant les essais ordinaires, rien n'est proposé à la vraie VoiceAction", not envoyes))
    os.environ["LIA_ESSAI_PROPOSER"] = "1"
    ok = agir.proposer(FaussePorte(), "telegram", [clic("Réglages")])
    nom, args = envoyes[-1] if envoyes else ("", {})
    c.append(("3. l'exploration (qui le demande) : propose_action part avec l'app, le nom et les étapes",
              ok and nom == "voiceaction_propose_action" and args["app"] == "telegram" and args["nom"] == "ouvrir Réglages"
              and args["etapes"][0]["cible"]["nom"] == "Réglages"))
    envoyes.clear()
    agir.proposer(FaussePorte(), "telegram", [clic("Grégoire")])
    c.append(("3. un nom de la liste des contacts n'est jamais envoyé", not envoyes))
    os.environ.pop("LIA_ESSAI_PROPOSER", None)
    c.append(("3. le journal note chaque proposition", any(e["type"] == "action_proposee" for e in agir.journal.evenements)))
    return commun.ecrire_resultat("essai_proposer", c, "Pas essayé ici : la vraie VoiceAction (voir l'exploration de "
                                  "Telegram).")


if __name__ == "__main__":
    sys.exit(main())
