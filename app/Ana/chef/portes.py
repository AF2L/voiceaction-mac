#!/usr/bin/env python3
"""Les trois portes que l'Echo Show attendra sur le Mac (étape 2.17), pour TECHO5 en mode
« Voice without Home Assistant » :
  1. l'écoute, au protocole Wyoming (port 10300) : le son de l'Echo → notre Whisper ;
  2. la voix, au protocole Wyoming (port 10200) : le texte → notre voix « estelle » ;
  3. le cerveau, au format OpenAI (port 8193, /v1) : notre Qwen3.5-4B, nos outils et notre garde-fou,
     avec une clé.

Lancement (avec le Python de la voix) :
  ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/portes.py
Ne pas lancer Lia en même temps : les deux démarrent la même écoute et le même cerveau.
Les trois portes de l'Echo n'écoutent que sur 127.0.0.1 : le jour où l'Echo arrive, on passera à l'adresse
du réseau privé Tailscale, avec l'accord d'Alex. La porte de l'app du téléphone écoute aussi sur le réseau
privé (accord du 2026-11-28) ; « --local » la garde sur le Mac seul (essais).
"""
import os
import secrets
import signal
import sys
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import reglages  # noqa: E402
import services  # noqa: E402
import wyoming  # noqa: E402
from cerveau import chauffer  # noqa: E402
from journal import Journal  # noqa: E402
from outils import Boite, Minuteurs  # noqa: E402
from porte_cerveau import porte_cerveau  # noqa: E402
from porte_validations import ouvrir_portes_validations  # noqa: E402
from telephones import Telephones  # noqa: E402
from ecran import Ecran  # noqa: E402
from pocket_tts import TTSModel  # noqa: E402


def cle_de_la_porte():
    """La clé que l'Echo devra donner. Créée une fois, rangée hors du projet, lisible par Alex seul."""
    fichier = reglages.CLE_PORTE_CERVEAU
    fichier.parent.mkdir(parents=True, exist_ok=True)
    os.chmod(fichier.parent, 0o700)
    if not fichier.exists():
        fichier.write_text(secrets.token_urlsafe(32) + "\n", encoding="utf-8")
    os.chmod(fichier, 0o600)
    return fichier.read_text(encoding="utf-8").strip()


def _arreter(*_):
    raise KeyboardInterrupt


def main():
    if "--local" in sys.argv[1:]:  # essais : rien sur le réseau privé, même pas la porte de l'app
        reglages.HOTE_PRIVE_VALIDATIONS = None
    signal.signal(signal.SIGTERM, _arreter)
    signal.signal(signal.SIGHUP, _arreter)
    print("Ouverture des trois portes pour l'Echo…", flush=True)
    debut = time.perf_counter()
    serveurs, portes, journal = services.Services(), [], None
    try:
        serveurs.demarrer()
        journal = Journal()
        modele = TTSModel.load_model(language=reglages.LANGUE_VOIX)
        etat = modele.get_state_for_audio_prompt(reglages.VOIX)
        modele.generate_audio(etat, "Bonjour.")
        # Les minuteurs de l'Echo sont les siens : les nôtres ne parleraient que par le Mac.
        boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
        services.chauffer_whisper()
        chauffer(boite)
        portes = [wyoming.porte_ecoute(journal), wyoming.porte_voix(journal, modele, etat),
                  porte_cerveau(boite, journal, cle_de_la_porte())]
        for p in portes:
            threading.Thread(target=p.serve_forever, daemon=True).start()
        # l'app du téléphone : valider ce que l'Echo demande, et le bouton d'arrêt (aussi sur le réseau privé)
        validations = ouvrir_portes_validations(boite.validations, Telephones(journal), journal,
                                                lambda: os.kill(os.getpid(), signal.SIGTERM))
        portes += validations
        # L'écran de Lia (ecran.py, 2026-12-01) : ce qu'elle fait, d'après le journal (entendu, outils, dit).
        ecran = Ecran()
        journal.ecouteurs.append(ecran.evenement)
        portes.append(ecran.ouvrir())
        journal.ecrire("portes_ouvertes", hote=reglages.HOTE_PORTES, secondes=round(time.perf_counter() - debut, 1))
        h = reglages.HOTE_PORTES
        print(f"Portes ouvertes en {time.perf_counter() - debut:.0f} secondes, sur {h} seulement :\n"
              f"  écoute (Wyoming)  {h}:{reglages.PORT_PORTE_ECOUTE}\n"
              f"  voix (Wyoming)    {h}:{reglages.PORT_PORTE_VOIX}   voix « {reglages.NOM_VOIX_WYOMING} »\n"
              f"  cerveau (OpenAI)  http://{h}:{reglages.PORT_PORTE_CERVEAU}/v1   "
              f"clé dans {reglages.CLE_PORTE_CERVEAU}\n"
              f"  app du téléphone  {', '.join(f'{v.server_address[0]}:{v.server_address[1]}' for v in validations)}\n"
              "Pour fermer : Ctrl et C.", flush=True)
        while True:
            time.sleep(3600)
    except KeyboardInterrupt:
        pass
    finally:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)
        signal.signal(signal.SIGHUP, signal.SIG_IGN)
        for p in portes:
            p.shutdown()
            p.server_close()
        if journal:
            journal.ecrire("portes_fermees")
        serveurs.arreter()
    print("Portes fermées.", flush=True)


if __name__ == "__main__":
    main()
