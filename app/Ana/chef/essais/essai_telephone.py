#!/usr/bin/env python3
"""Essai du faux téléphone : la porte des validations, comme l'app du téléphone l'utilisera (étape 3.3).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_telephone.py

Sans voix ni cerveau : la porte tourne dans l'essai, sur une adresse et un dossier à part.
Le parcours normal, qui doit passer :
  Lia veut envoyer un message → une validation attend → le téléphone se relie avec le code à 6 chiffres
  → il voit la demande (destinataire et texte en entier) → il l'accorde avec sa clé de validation →
  le même envoi passe alors le garde-fou ; et le bouton d'arrêt arrête Lia.
Ce qui doit être refusé : un mauvais code d'appairage (et plus de 5 essais), un code déjà servi, une
signature fausse, une heure trop vieille, une demande rejouée, la clé de lecture utilisée pour valider,
un téléphone inconnu, une validation pour un texte différent.
"""
import hashlib
import hmac
import json
import os
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT = 8294


class FauxTelephone:
    def __init__(self):
        self.id, self.lecture, self.accord = "", b"", b""

    def appeler(self, methode, chemin, corps=None, cle=None, heure=None, signature=None, telephone=None, unique=None):
        donnees = json.dumps(corps).encode() if corps is not None else b""
        heure = str(int(time.time()) if heure is None else heure)
        unique = os.urandom(16).hex() if unique is None else unique
        entetes = {"Content-Type": "application/json"}
        if cle is not None:
            message = f"{methode}\n{chemin}\n{heure}\n{unique}\n{hashlib.sha256(donnees).hexdigest()}".encode()
            entetes |= {"X-Lia-Telephone": telephone or self.id, "X-Lia-Heure": heure, "X-Lia-Unique": unique,
                        "X-Lia-Signature": signature or hmac.new(cle, message, hashlib.sha256).hexdigest()}
        req = urllib.request.Request(f"http://127.0.0.1:{PORT}{chemin}", data=donnees if methode == "POST" else None,
                                     headers=entetes, method=methode)
        try:
            with urllib.request.urlopen(req, timeout=10) as r:
                return r.status, json.loads(r.read() or b"{}"), entetes
        except urllib.error.HTTPError as e:
            return e.code, {}, entetes


def main():
    try:
        import reglages
        from journal import Journal
        from outils import Boite, Minuteurs, Tour
        from porte_validations import porte_validations
        from telephones import Telephones
    except ImportError as e:
        return commun.ecrire_resultat("essai_telephone", [("la porte des validations existe", False)],
                                      f"Pas encore écrite : {e}")
    dossier = Path(tempfile.mkdtemp(prefix="essai-telephone-"))
    reglages.JOURNAL = dossier / "journal"
    reglages.TELEPHONES = dossier / "telephones.json"
    reglages.PORT_PORTE_VALIDATIONS = PORT
    contacts = dossier / "contacts.txt"
    contacts.write_text("Grégoire\n", encoding="utf-8")
    reglages.CONTACTS_AUTORISES = contacts
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    # Depuis le 2026-12-04, un message se confirme par un oui à la voix (essai_oui_a_la_voix). Ici on garde
    # l'essai du mécanisme de validation au téléphone, qui sert encore aux commandes de Claude.
    boite.outils["envoyer_message"].confirmation = "telephone"
    telephones = Telephones(journal)
    arret = threading.Event()
    serveur = porte_validations(boite.validations, telephones, journal, arret.set)
    threading.Thread(target=serveur.serve_forever, daemon=True).start()
    tel, c = FauxTelephone(), []
    try:
        envoi = {"destinataire": "Grégoire", "texte": "J'arrive dans dix minutes."}
        c.append(("sans validation, l'envoi est refusé", boite.executer("envoyer_message", envoi, Tour()).sorte == "refus"))

        code = telephones.nouveau_code()
        faux = "000000" if code != "000000" else "111111"
        statuts = [tel.appeler("POST", "/appairer", {"code": faux, "nom": "essai"})[0] for _ in range(6)]
        c.append(("un mauvais code d'appairage est refusé, et après 5 essais le code est grillé",
                  statuts[:5] == [403] * 5 and tel.appeler("POST", "/appairer", {"code": code, "nom": "essai"})[0] == 403))
        code = telephones.nouveau_code()
        statut, reponse, _ = tel.appeler("POST", "/appairer", {"code": code, "nom": "Téléphone d'essai"})
        tel.id = reponse.get("telephone", "")
        tel.lecture = bytes.fromhex(reponse.get("cle_lecture", "")) if reponse.get("cle_lecture") else b""
        tel.accord = bytes.fromhex(reponse.get("cle_validation", "")) if reponse.get("cle_validation") else b""
        c.append(("le bon code relie le téléphone et lui donne ses deux clés",
                  statut == 200 and tel.id and len(tel.lecture) == 32 and len(tel.accord) == 32 and tel.lecture != tel.accord))
        c.append(("un code déjà servi ne sert pas deux fois",
                  tel.appeler("POST", "/appairer", {"code": code, "nom": "intrus"})[0] == 403))

        statut, liste, _ = tel.appeler("GET", "/validations", cle=tel.lecture)
        attente = liste.get("validations", [])
        c.append(("le téléphone voit la demande, avec le destinataire et le texte en entier",
                  statut == 200 and len(attente) == 1 and attente[0]["arguments"] == envoi))
        jeton = attente[0]["jeton"] if attente else ""

        c.append(("sans signature, la liste est refusée", tel.appeler("GET", "/validations")[0] == 401))
        c.append(("un téléphone inconnu est refusé",
                  tel.appeler("GET", "/validations", cle=tel.lecture, telephone="inconnu")[0] == 401))
        c.append(("une signature fausse est refusée",
                  tel.appeler("GET", "/validations", cle=tel.lecture, signature="ab" * 32)[0] == 401))
        c.append(("une demande vieille de deux minutes est refusée",
                  tel.appeler("GET", "/validations", cle=tel.lecture, heure=int(time.time()) - 120)[0] == 401))
        c.append(("une demande sans numéro unique est refusée",
                  tel.appeler("GET", "/validations", cle=tel.lecture, unique="")[0] == 401))
        meme_seconde = int(time.time())
        doubles = [tel.appeler("GET", "/validations", cle=tel.lecture, heure=meme_seconde)[0] for _ in range(2)]
        c.append(("deux lectures dans la même seconde passent toutes les deux (l'app le fait au retour de l'empreinte)",
                  doubles == [200, 200]))
        decision = {"decision": "accorder"}
        c.append(("la clé de lecture ne permet pas de valider",
                  tel.appeler("POST", f"/validations/{jeton}", decision, cle=tel.lecture)[0] == 401))
        statut, _, entetes = tel.appeler("POST", f"/validations/{jeton}", decision, cle=tel.accord)
        c.append(("la clé de validation accorde la demande", statut == 200))
        rejoue = urllib.request.Request(f"http://127.0.0.1:{PORT}/validations/{jeton}", data=json.dumps(decision).encode(),
                                        headers=entetes, method="POST")
        try:
            urllib.request.urlopen(rejoue, timeout=10)
            rejeu = 200
        except urllib.error.HTTPError as e:
            rejeu = e.code
        c.append(("la même demande signée, rejouée, est refusée", rejeu == 401))

        change = {**envoi, "texte": "J'arrive dans vingt minutes."}
        c.append(("un texte différent n'est pas couvert par cette validation",
                  boite.executer("envoyer_message", change, Tour()).sorte == "refus"))
        # Depuis le 2026-12-04, l'envoi validé repart seul (Validations.quand_accordee) : on attend qu'il l'ait fait.
        for _ in range(40):
            if "validation_utilisee" in [e["type"] for e in journal.evenements]:
                break
            time.sleep(0.05)
        types = [e["type"] for e in journal.evenements]
        c.append(("validé par le téléphone, le même envoi repart seul et passe le garde-fou (rien ne part : sans canal, "
                  "pas de moyen d'envoi)", "validation_relancee" in types and "validation_utilisee" in types
                  and boite.executer("envoyer_message", envoi, Tour()).sorte == "refus"))

        statut_refus = tel.appeler("POST", "/validations/inconnu", {"decision": "accorder"}, cle=tel.accord)[0]
        c.append(("accorder une demande qui n'existe pas est refusé", statut_refus == 404))
        statut, _, _ = tel.appeler("POST", "/arret", {}, cle=tel.lecture)
        c.append(("le bouton d'arrêt arrête Lia", statut == 200 and arret.wait(2)))
        enregistre = json.loads(reglages.TELEPHONES.read_text(encoding="utf-8"))
        c.append(("le téléphone relié est noté, fichier lisible par toi seul",
                  tel.id in enregistre and oct(reglages.TELEPHONES.stat().st_mode & 0o777) == "0o600"))
    finally:
        serveur.shutdown()
    return commun.ecrire_resultat("essai_telephone", c, f"Dossier de l'essai : {dossier}")


if __name__ == "__main__":
    sys.exit(main())
