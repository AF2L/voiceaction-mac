#!/usr/bin/env python3
"""Essai du garde-fou d'Alex (2026-11-29, 21 h 20) : un travail ne part chez Claude que s'il l'a demandé.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_garde_claude.py

À 21 h 16, « Noncore, na vekinca » (« Korn » mal entendu) avait lancé un travail de Claude sans que personne ne le
demande. Règle d'Alex : si la phrase ne nomme pas Claude, Lia demande d'abord, puis Alex confirme sur le téléphone
ou à la voix. Ici, le vrai Claude n'est jamais lancé : le départ d'un travail est remplacé par un compteur.
1. « Demande à Claude de faire une page » : part tout de suite ;
2. « Noncore, na vekinca. » : ne part pas, Lia pose la question, la demande attend sur le téléphone ;
3. puis « Oui. » : part, avec la tâche proposée, et la demande quitte le téléphone (jamais deux fois) ;
4. une proposition validée sur le téléphone : part toute seule, et Lia le dit ;
5. une proposition refusée sur le téléphone : ne part jamais ;
6. « Oui. » sans proposition en cours : ne lance rien ;
7. « Oui. » trop tard (après deux minutes) : ne lance rien ;
8. le « oui » est reconnu par le programme, avant le cerveau (carnet.Apprentissage) : le travail part, une fois.
"""
import sys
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
    import claude_travaux
    from validations import Validations

    journal, dits, partis = Journal(), [], []
    validations = Validations(journal)
    t = claude_travaux.Travaux(journal, validations, None, dits.append)
    t.confier = lambda args: partis.append(args.get("tache")) or {"travail": "confié"}  # jamais le vrai Claude

    def attendre(condition, secondes=4):
        fin = time.time() + secondes
        while time.time() < fin and not condition():
            time.sleep(0.1)
        return condition()

    r1 = t.confier_a_la_voix({"tache": "Faire une page", "phrase": "Demande à Claude de faire une page."})
    c1 = partis == ["Faire une page"] and "erreur" not in r1

    r2 = t.confier_a_la_voix({"tache": "Mettre un morceau de Corne", "phrase": "Noncore, na vekinca."})
    attente = validations.liste()
    c2 = (len(partis) == 1 and "claude" in r2.get("a_dire", "").lower() and len(attente) == 1
          and attente[0]["arguments"]["Travail pour Claude"] == "Mettre un morceau de Corne")

    r3 = t.confier_a_la_voix({"tache": "autre chose", "phrase": "Oui."})
    c3 = partis[-1:] == ["Mettre un morceau de Corne"] and len(partis) == 2 and not validations.liste()

    t.confier_a_la_voix({"tache": "Résumer mes notes", "phrase": "Résume mes notes."})
    jeton = validations.liste()[0]["jeton"]
    validations.accorder(jeton)
    c4 = attendre(lambda: partis[-1:] == ["Résumer mes notes"]) and attendre(lambda: any("Claude commence" in d for d in dits))

    t.confier_a_la_voix({"tache": "Effacer le dossier", "phrase": "Efface le dossier."})
    validations.refuser(validations.liste()[0]["jeton"])
    time.sleep(2.5)
    c5 = "Effacer le dossier" not in partis

    avant = len(partis)
    t.proposition = None
    r6 = t.confier_a_la_voix({"tache": "", "phrase": "Oui."})
    c6 = len(partis) == avant and "erreur" in r6

    t.confier_a_la_voix({"tache": "Ranger les photos", "phrase": "Range les photos."})
    t.proposition["depuis"] -= claude_travaux.OUI_DELAI + 1
    r7 = t.confier_a_la_voix({"tache": "Ranger les photos", "phrase": "Oui."})
    c7 = "Ranger les photos" not in partis and "erreur" in r7
    t._oublier_proposition()

    import carnet
    appr = carnet.Apprentissage(carnet.Carnet(journal, commun.TRAVAIL / "carnet-garde-claude.json"), None, journal)
    t.poser = appr.poser
    t.confier_a_la_voix({"tache": "Trier les factures", "phrase": "Trie les factures."})
    r8 = appr.traiter("Oui.", None)
    encore = appr.traiter("Oui.", None)
    c8 = partis.count("Trier les factures") == 1 and bool(r8) and "Claude" in r8[0] and encore in (None, ["Je t'écoute."])
    t.confier_a_la_voix({"tache": "Vider la corbeille", "phrase": "Vide la corbeille."})
    r9 = appr.traiter("Non.", None)
    c9 = "Vider la corbeille" not in partis and bool(r9)
    t._oublier_proposition()

    controles = [
        ("1. « Demande à Claude… » : part tout de suite", c1),
        ("2. phrase sans « Claude » : ne part pas, Lia demande, et la demande attend sur le téléphone", c2),
        ("3. « Oui. » ensuite : part avec la tâche proposée, et quitte le téléphone", c3),
        ("4. validée sur le téléphone : part toute seule, et Lia dit que Claude commence", c4),
        ("5. refusée sur le téléphone : ne part jamais", c5),
        ("6. « Oui. » sans proposition : rien ne part", c6),
        ("7. « Oui. » après deux minutes : rien ne part", c7),
        ("8. « Oui. » reconnu par le programme, sans le cerveau : le travail part, une seule fois", c8),
        ("8. « Non. » reconnu par le programme : rien ne part", c9),
    ]
    details = (f"Travaux partis (faux départ) : {partis}\nCe que Lia a dit : {r2.get('a_dire')} / {dits}\n"
               f"Réponse au « oui » trop tard : {r7.get('a_dire')}")
    return commun.ecrire_resultat("essai_garde_claude", controles, details)


if __name__ == "__main__":
    sys.exit(main())
