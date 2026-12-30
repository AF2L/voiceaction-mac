#!/usr/bin/env python3
"""Essai : la porte des validations écoute sur le Mac et sur son adresse du réseau privé Tailscale.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_porte_privee.py
(Tailscale doit être allumé sur le Mac.)

Ce qui doit passer : la porte répond sur 127.0.0.1 et sur l'adresse Tailscale du Mac, et l'adresse
réglée dans reglages.py est bien celle que Tailscale donne au Mac (celle de la règle Tailscale).
Ce qui doit être refusé : la porte ne répond pas sur l'adresse Wi-Fi de la maison. Si l'adresse
privée n'est pas disponible (Tailscale coupé), la porte s'ouvre quand même sur le Mac, et le journal
le dit. Les essais de Lia ne s'ouvrent jamais sur le réseau privé.
"""
import socket
import subprocess
import sys
import tempfile
import threading
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT = 8296


def statut(hote, port):
    try:
        with urllib.request.urlopen(f"http://{hote}:{port}/validations", timeout=3) as r:
            return r.status
    except urllib.error.HTTPError as e:
        return e.code
    except OSError:
        return None


def ecoute(hote, port):
    try:
        socket.create_connection((hote, port), timeout=2).close()
        return True
    except OSError:
        return False


def sortie(commande):
    r = subprocess.run(commande, capture_output=True, text=True)
    return r.stdout.strip().splitlines()[0] if r.returncode == 0 and r.stdout.strip() else ""


def fermer(serveurs):
    for s in serveurs:
        s.shutdown()
        s.server_close()


def main():
    try:
        import reglages
        from journal import Journal
        from outils import Boite, Minuteurs
        from porte_validations import ouvrir_portes_validations
        from telephones import Telephones
    except ImportError as e:
        return commun.ecrire_resultat("essai_porte_privee", [("la porte sur le réseau privé existe", False)],
                                      f"Pas encore écrite : {e}")
    prive = sortie(["tailscale", "ip", "-4"])
    wifi = sortie(["ipconfig", "getifaddr", "en0"]) or sortie(["ipconfig", "getifaddr", "en1"])
    regle = getattr(reglages, "HOTE_PRIVE_VALIDATIONS", None)
    dossier = Path(tempfile.mkdtemp(prefix="essai-porte-privee-"))
    reglages.JOURNAL = dossier / "journal"
    reglages.TELEPHONES = dossier / "telephones.json"
    reglages.PORT_PORTE_VALIDATIONS = PORT
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    telephones = Telephones(journal)
    arret = threading.Event()
    c = [("Tailscale est allumé et donne une adresse au Mac", bool(prive)),
         ("l'adresse réglée pour la porte est celle que Tailscale donne au Mac", bool(prive) and regle == prive)]

    reglages.HOTE_PRIVE_VALIDATIONS = prive or "100.64.0.10"
    serveurs = ouvrir_portes_validations(boite.validations, telephones, journal, arret.set)
    try:
        c.append(("la porte répond sur le Mac (127.0.0.1), et refuse une demande sans signature",
                  statut("127.0.0.1", PORT) == 401))
        c.append(("la porte répond sur l'adresse privée du Mac, et refuse une demande sans signature",
                  bool(prive) and statut(prive, PORT) == 401))
        c.append((f"la porte ne répond pas sur l'adresse Wi-Fi de la maison ({wifi or 'introuvable'})",
                  bool(wifi) and not ecoute(wifi, PORT)))
        c.append(("le journal note l'ouverture sur le réseau privé",
                  any(e["type"] == "porte_reseau_prive_ouverte" for e in journal.evenements)))
    finally:
        fermer(serveurs)

    reglages.HOTE_PRIVE_VALIDATIONS = "100.64.0.1"  # une adresse privée qui n'est pas au Mac
    serveurs = ouvrir_portes_validations(boite.validations, telephones, journal, arret.set)
    try:
        c.append(("sans adresse privée disponible, la porte s'ouvre quand même sur le Mac, et le journal le dit",
                  len(serveurs) == 1 and statut("127.0.0.1", PORT) == 401
                  and any(e["type"] == "porte_reseau_prive_fermee" for e in journal.evenements)))
    finally:
        fermer(serveurs)

    reglages.HOTE_PRIVE_VALIDATIONS = regle
    reglages.passer_en_essai()
    c.append(("les essais de Lia ne s'ouvrent jamais sur le réseau privé", reglages.HOTE_PRIVE_VALIDATIONS is None))
    return commun.ecrire_resultat("essai_porte_privee", c,
                                  f"Adresse privée : {prive or 'aucune'} ; Wi-Fi : {wifi or 'aucune'} ; "
                                  f"dossier de l'essai : {dossier}")


if __name__ == "__main__":
    sys.exit(main())
