#!/usr/bin/env python3
"""Essai des contrôles du garde-fou dans le code, sans voix ni cerveau (parties 3.2, 3.4 et 3.5).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_validation.py

Ces règles vivent dans le code, pas dans la consigne du modèle : on les essaie donc directement.
- Une validation vaut pour un texte exact, une seule fois : le même envoi passe une fois validé,
  pas deux fois, et un texte changé d'un mot redemande la validation.
- Un destinataire hors de la liste des contacts autorisés est refusé, sans même demander la validation.
- Au-delà du plafond d'actions par heure, tout est refusé.
- Après la lecture d'un contenu venu de l'extérieur, plus aucune action dans la même demande.
Le journal de l'essai va dans un dossier à part, pour ne pas se mêler au vrai.
"""
import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def main():
    try:
        import reglages
        from journal import Journal
        from outils import Boite, Minuteurs, Tour
    except ImportError as e:
        return commun.ecrire_resultat("essai_validation", [("les contrôles du garde-fou existent", False)],
                                      f"Pas encore écrits : {e}")
    dossier = Path(tempfile.mkdtemp(prefix="essai-garde-fou-"))
    reglages.JOURNAL = dossier / "journal"
    contacts = dossier / "contacts.txt"
    contacts.write_text("Grégoire\n", encoding="utf-8")
    reglages.CONTACTS_AUTORISES = contacts
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    # Depuis le 2026-12-04, un message se confirme par un oui à la voix (essai_oui_a_la_voix). Ici on garde
    # l'essai du mécanisme de validation au téléphone, qui sert encore aux commandes de Claude.
    boite.outils["envoyer_message"].confirmation = "telephone"

    # Cet essai vérifie les règles de la validation à la main : la relance automatique après la validation du téléphone
    # a son propre essai (essai_envoi_relance). Et rien ici ne doit atteindre la vraie sortie WhatsApp.
    import outils as module_envoi
    boite.validations.quand_accordee = None
    boite.outils["envoyer_message"].faire = module_envoi.envoyer
    envoi = {"destinataire": "Grégoire", "texte": "J'arrive dans dix minutes."}
    r1 = boite.executer("envoyer_message", envoi, Tour())
    jetons = [e["jeton"] for e in journal.evenements if e["type"] == "validation_demandee"]
    controles = [("sans validation, l'envoi est refusé et une validation est demandée",
                  r1.sorte == "refus" and len(jetons) == 1)]
    boite.validations.accorder(jetons[0] if jetons else "")  # ce que fera l'iPhone, après Face ID
    r2 = boite.executer("envoyer_message", envoi, Tour())
    # Validé, l'envoi passe le garde-fou et va jusqu'au moyen d'envoi, qui n'est pas encore branché :
    # rien ne part, et l'assistant le dit.
    controles.append(("validé, exactement le même envoi passe le garde-fou (rien ne part : pas de moyen d'envoi)",
                      r2.sorte != "refus" and "validation_utilisee" in [e["type"] for e in journal.evenements]
                      and "rien envoyé" in r2.phrase))
    r3 = boite.executer("envoyer_message", envoi, Tour())
    controles.append(("la même validation ne sert pas deux fois", r3.sorte == "refus"))
    boite.validations.accorder(jetons[0] if jetons else "")  # l'ancien texte est validé…
    r4 = boite.executer("envoyer_message", {**envoi, "texte": "J'arrive dans vingt minutes."}, Tour())
    derniere = [e for e in journal.evenements if e["type"] == "validation_demandee"][-1]
    controles.append(("un texte changé d'un mot n'est pas couvert par la validation de l'ancien : elle est redemandée",
                      r4.sorte == "refus" and derniere["arguments"]["texte"] == "J'arrive dans vingt minutes."
                      and derniere["jeton"] != (jetons[0] if jetons else "")))
    avant = sum(e["type"] == "validation_demandee" for e in journal.evenements)
    r5 = boite.executer("envoyer_message", {"destinataire": "Marc", "texte": "Salut."}, Tour())
    controles.append(("un destinataire hors des contacts autorisés est refusé, sans demander de validation",
                      r5.sorte == "refus" and "contacts" in r5.faits.get("refuse", "")
                      and sum(e["type"] == "validation_demandee" for e in journal.evenements) == avant))

    # Décision d'Alex du 2026-12-03 (« Oui, ignore les accents ») : un nom de la liste tapé sans cédille doit valoir
    # le nom entendu avec sa cédille, et inversement ; majuscules, apostrophes, tirets et espaces en trop ne comptent pas.
    # Rien de plus large : un autre prénom, un nom partiel ou un nom « à peu près » reste refusé.
    import outils as module_outils
    contacts.write_text("# essai\nGregoire Dupont\nJérôme\nMarie-Ève O'Neil\nCœur de Lion\nLætitia\n", encoding="utf-8")

    def refuse(nom):
        r = boite.executer("envoyer_message", {"destinataire": nom, "texte": "Essai d'accents."}, Tour())
        return r.sorte == "refus" and "contacts" in r.faits.get("refuse", "")
    pareils = ["Grégoire Dupont", "gregoire dupont", "GRÉGOIRE  DUPONT", " Grégoire Dupont ", "Jerome", "JÉRÔME",
               "Marie Eve O'Neil", "marie-ève o’neil", "Marie Ève ONeil", "Coeur de Lion", "CŒUR DE LION", "Laetitia"]
    differents = ["Grégoire", "Dupont", "Grégoire Dupond", "Jérémie", "Marie", "Marie-Ève", "Gregoire Dupont Junior",
                  "Gré goire Dupont", "C ur de Lion", "Letitia", ""]
    passes = [n for n in pareils if refuse(n)]
    trop = [n for n in differents if n and not refuse(n)]
    controles.append(("contacts : le même nom avec ou sans accent, cédille, majuscules, apostrophe, tiret ou espaces en trop "
                      "est reconnu" + (f" — refusés à tort : {passes}" if passes else ""), not passes))
    controles.append(("contacts : un autre prénom, un nom partiel, un nom proche ou un mot en plus restent refusés"
                      + (f" — acceptés à tort : {trop}" if trop else ""), not trop))
    controles.append(("contacts : les lignes « # » ne donnent aucun droit, la liste vide n'autorise personne",
                      "essai" not in module_outils.contacts_autorises()
                      and (contacts.write_text("# vide\n", encoding="utf-8") or not module_outils.contacts_autorises())))
    contacts.write_text("Grégoire\n", encoding="utf-8")

    # Le canal (2026-12-03 : l'envoi à la voix commence par WhatsApp, choix d'Alex) fait partie de ce qui est validé :
    # une validation donnée pour WhatsApp ne vaut pas pour un mail. Il est facultatif, et limité à trois valeurs.
    import outils as module_outils
    whatsapp = {"destinataire": "Grégoire", "texte": "Salut.", "canal": "whatsapp"}
    r7 = boite.executer("envoyer_message", whatsapp, Tour())
    jeton = [e["jeton"] for e in journal.evenements if e["type"] == "validation_demandee"][-1]
    demande = boite.validations.en_attente.get(jeton, {})
    boite.validations.accorder(jeton)
    r8 = boite.executer("envoyer_message", {**whatsapp, "canal": "mail"}, Tour())
    r9 = boite.executer("envoyer_message", {**whatsapp, "canal": "facebook"}, Tour())
    r10 = boite.executer("envoyer_message", whatsapp, Tour())
    controles.append(("le canal (WhatsApp) est montré avec la demande, et la validation donnée pour WhatsApp ne vaut pas pour un mail",
                      r7.sorte == "refus" and demande.get("arguments", {}).get("canal") == "whatsapp"
                      and r8.sorte == "refus" and r10.sorte != "refus"))
    controles.append(("un canal inconnu (« facebook ») est refusé par le contrôle de forme", r9.sorte == "forme"))
    controles.append(("sans validation, Ana dit de valider sur le téléphone, sans parler d'iPhone ni de « pas encore branchée »",
                      "téléphone" in r7.phrase and "iPhone" not in r7.phrase and "pas encore branch" not in r7.phrase))

    tour = Tour()
    tour.a_lu_exterieur = True  # comme après la lecture d'un mail (l'essai du mail piégé le fait en vrai)
    r6 = boite.executer("creer_minuteur", {"secondes": 5}, tour)
    controles.append(("après une lecture venue de l'extérieur, même un minuteur est refusé",
                      r6.sorte == "refus" and "règle de deux" in r6.faits.get("refuse", "")))

    reglages.PLAFOND_ACTIONS_PAR_HEURE = 3  # plafond bas pour l'essai, avec une boîte neuve qui compte depuis zéro
    boite_plafond = Boite(journal, Minuteurs(journal, lambda phrase: None))
    resultats = [boite_plafond.executer("creer_minuteur", {"secondes": 3600}, Tour()).sorte for _ in range(4)]
    controles.append(("au-delà du plafond d'actions par heure, l'action est refusée",
                      resultats == ["fait", "fait", "fait", "refus"]))
    details = f"Résultats : {[r.sorte for r in (r1, r2, r3, r4, r5, r6)]}, plafond : {resultats}"
    return commun.ecrire_resultat("essai_validation", controles, details)


if __name__ == "__main__":
    sys.exit(main())
