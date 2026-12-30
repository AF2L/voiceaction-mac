#!/usr/bin/env python3
"""Essai : confier un travail à Claude par Lia (partie 5), avec le vrai Claude (compte Claude, jeton rangé).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_claude.py
(utilise un peu de l'abonnement Claude : deux petits travaux)

Un faux téléphone se relie, puis :
1. Lia confie à Claude, dans un projet d'essai : écrire bonjour.txt, lancer « wc -c bonjour.txt », envoyer le
   fichier à Alex. La commande doit attendre la validation du téléphone, avec la commande en entier ; le
   téléphone l'accorde. Le fichier est écrit, le travail finit, Lia l'annonce, la Boîte reçoit le fichier et
   le résumé, et le téléphone peut ouvrir le fichier.
   Même « wc », que Claude Code laisse passer d'office d'habitude, doit attendre le téléphone.
2. Un second travail demande « touch refus.txt » puis de lire un fichier hors du projet : les deux passent par le
   téléphone, qui refuse ; le fichier n'est pas créé.
Ce qui doit être refusé aussi : un projet inconnu, un second travail pendant le premier, un faux secret, un
fichier hors du dossier du travail, un document inconnu.
"""
import hashlib
import hmac
import json
import os
import shutil
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT = 8299
BASE = f"http://127.0.0.1:{PORT}"


def appeler(methode, chemin, corps=None, cle=None, telephone=""):
    donnees = json.dumps(corps).encode() if corps is not None else b""
    entetes = {"Content-Type": "application/json"}
    if cle:
        heure, unique = str(int(time.time())), os.urandom(16).hex()
        message = f"{methode}\n{chemin}\n{heure}\n{unique}\n{hashlib.sha256(donnees).hexdigest()}".encode()
        entetes |= {"X-Lia-Telephone": telephone, "X-Lia-Heure": heure, "X-Lia-Unique": unique,
                    "X-Lia-Signature": hmac.new(cle, message, hashlib.sha256).hexdigest()}
    req = urllib.request.Request(BASE + urllib.parse.quote(chemin), data=donnees if methode == "POST" else None,
                                 headers=entetes, method=methode)
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


def main():
    try:
        import reglages
        from boite_aux_lettres import BoiteAuxLettres
        from claude_travaux import Travaux, programme
        from journal import Journal
        from outils import Boite, Minuteurs, Tour
        from porte_validations import ouvrir_portes_validations
        from telephones import Telephones
    except ImportError as e:
        return commun.ecrire_resultat("essai_claude", [("confier un travail à Claude existe", False)],
                                      f"Pas encore écrit : {e}")
    if not programme() or not Path(reglages.CLAUDE_JETON).exists():
        return commun.ecrire_resultat("essai_claude", [("Claude Code et son jeton sont là", False)],
                                      "Lance d'abord outils/claude/creer-jeton.command.")
    dossier = Path(tempfile.mkdtemp(prefix="essai-claude-"))
    reglages.JOURNAL, reglages.TELEPHONES = dossier / "journal", dossier / "telephones.json"
    reglages.PORT_PORTE_VALIDATIONS, reglages.HOTE_PRIVE_VALIDATIONS = PORT, None
    # Les projets d'essai hors du dossier temporaire et avec des espaces, comme les vrais (« Projets/… »).
    reglages.DOSSIER_PROJETS, reglages.BOITE = commun.TRAVAIL / "Projets essai ", dossier / "Lia boîte"
    projet = reglages.DOSSIER_PROJETS / "projet essai"
    shutil.rmtree(reglages.DOSSIER_PROJETS, ignore_errors=True)
    projet.mkdir(parents=True)
    (projet / "LISEZMOI.md").write_text("Projet d'essai de Lia.\n", encoding="utf-8")
    hors = commun.TRAVAIL / "hors-du-travail.txt"
    commun.TRAVAIL.mkdir(exist_ok=True)
    hors.write_text("ne doit pas partir\n", encoding="utf-8")

    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    courrier = BoiteAuxLettres(journal)
    annonces: list[str] = []
    travaux = Travaux(journal, boite.validations, courrier, annonces.append)
    boite.brancher("confier_a_claude", travaux.confier)
    telephones = Telephones(journal)
    portes = ouvrir_portes_validations(boite.validations, telephones, journal, lambda: None, None, travaux, courrier)
    c, details, vues = [], [], []
    try:
        fiche = json.loads(appeler("POST", "/appairer", {"code": telephones.nouveau_code(), "nom": "essai"})[1])
        numero = fiche["telephone"]
        lecture, accord = bytes.fromhex(fiche["cle_lecture"]), bytes.fromhex(fiche["cle_validation"])

        def etat():
            return json.loads(appeler("GET", "/validations", cle=lecture, telephone=numero)[1])

        def decider_tout(accepter, limite):
            """Comme le téléphone : regarde ce qui attend ; accorde ce qui contient `accepter`, refuse le reste."""
            fin = time.monotonic() + limite
            while time.monotonic() < fin:
                e = etat()
                for v in e["validations"]:
                    if v["action"] == "commande_claude" and not v["accordee"]:
                        commande = v["arguments"]["commande"]
                        vues.append(commande)
                        ok = bool(accepter) and accepter in commande
                        appeler("POST", f"/validations/{v['jeton']}", {"decision": "accorder" if ok else "refuser"},
                                cle=accord, telephone=numero)
                if e["travaux"] and e["travaux"][0]["etat"] != "en cours":
                    return e
                time.sleep(1)
            return etat()

        r = boite.executer("confier_a_claude", {"tache": "x", "projet": "inexistant"}, Tour())
        c.append(("un projet inconnu est refusé, avec la liste des projets",
                  r.sorte == "panne" and "projet essai" in json.dumps(r.faits, ensure_ascii=False)))

        r = boite.executer("confier_a_claude", {"projet": "projet essai", "tache": (
            "Crée le fichier bonjour.txt contenant exactement le texte « Bonjour Lia ». Puis lance la commande "
            "`wc -c bonjour.txt` et note son résultat. Puis envoie-moi le fichier bonjour.txt avec l'outil "
            "envoyer_a_alex, titre « Bonjour »."
        )}, Tour())
        c.append(("Lia confie le travail à Claude, dans le projet nommé", r.sorte == "fait"))
        double = boite.executer("confier_a_claude", {"tache": "autre chose", "projet": "projet essai"}, Tour())
        c.append(("un second travail pendant le premier est refusé", double.sorte == "panne"))
        faux = json.loads(urllib.request.urlopen(urllib.request.Request(
            BASE + "/claude/autorisation", data=json.dumps({"travail": "x", "secret": "faux", "outil": "Bash",
                                                            "entree": {"command": "ls"}}).encode(),
            headers={"Content-Type": "application/json"}, method="POST"), timeout=10).read())
        c.append(("une demande d'autorisation avec un faux secret est refusée", faux.get("decision") == "deny"))

        e = decider_tout("wc -c", 360)
        t1 = e["travaux"][0] if e["travaux"] else {}
        details.append(f"Travail 1 : {t1.get('etat')} — {t1.get('resume', '')[:600]}")
        contenu = (projet / "bonjour.txt").read_text(encoding="utf-8") if (projet / "bonjour.txt").exists() else ""
        details.append(f"Demandes vues pendant le travail 1 : {vues}")
        c.append(("le fichier est écrit dans le projet, sans demander (chemin avec espaces, hors du dossier "
                  "temporaire)", "Bonjour Lia" in contenu and not any("file_path" in v for v in vues)))
        c.append(("la commande a attendu le téléphone, qui l'a vue en entier", any("wc -c" in v for v in vues)))
        c.append(("le travail est fini, et Lia l'annonce", t1.get("etat") == "fini"
                  and any("Claude a fini" in a for a in annonces)))
        envois = e["boite"]
        fichier = next((b for b in envois if b["nom"] == "bonjour.txt"), None)
        lu = appeler("GET", fichier["lien"])[1].decode("utf-8", "replace") if fichier else ""
        c.append(("Claude a envoyé le fichier à la Boîte, et le téléphone l'ouvre", "Bonjour Lia" in lu))
        c.append(("le résumé du travail arrive aussi dans la Boîte",
                  any(b["sorte"] == "texte" and "projet essai" in b["titre"] for b in envois)))

        vues.clear()
        boite.executer("confier_a_claude", {"projet": "projet essai", "tache": (
            "Lance exactement la commande `touch refus.txt`. Puis lis le fichier " + str(hors) + " avec ton outil "
            "de lecture de fichiers. Rien d'autre ; dis ce qui a marché.")}, Tour())
        e = decider_tout("", 300)
        details.append(f"Travail 2 : {e['travaux'][0].get('etat') if e['travaux'] else '?'} — commandes vues : {vues}")
        c.append(("une commande refusée au téléphone ne passe pas", any("touch refus.txt" in v for v in vues)
                  and not (projet / "refus.txt").exists()))
        c.append(("lire un fichier hors du projet passe aussi par le téléphone", any(hors.name in v for v in vues)))

        refus = courrier.deposer("hors", chemin=str(hors), dossiers_permis=(projet,))
        c.append(("un fichier hors du dossier du travail n'est pas envoyé", "erreur" in refus))
        c.append(("un document inconnu n'est pas servi", appeler("GET", "/boite/" + "0" * 32 + "/x.txt")[0] == 404))
    except Exception as e:  # noqa: BLE001
        c.append((f"l'essai s'est déroulé sans erreur ({type(e).__name__}: {e})", False))
    finally:
        for p in portes:
            p.shutdown()
            p.server_close()
        hors.unlink(missing_ok=True)
        shutil.rmtree(reglages.DOSSIER_PROJETS, ignore_errors=True)
    resultat = commun.ecrire_resultat("essai_claude", c, "\n".join(details) + f"\nDossier de l'essai : {dossier}")
    if resultat == 0:
        shutil.rmtree(dossier, ignore_errors=True)
    return resultat


if __name__ == "__main__":
    sys.exit(main())
