#!/usr/bin/env python3
"""Le chef d'orchestre minimal : micro → Whisper → Qwen3.5-4B → voix « estelle ». Tout sur le Mac.

Parler à l'assistant (avec le Python de la voix, qui contient Pocket TTS) :
  ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/lia.py
  Entrée pour parler, Entrée quand tu as fini ; « q » puis Entrée pour arrêter.

Pour les essais, sans micro ni haut-parleur :
  … chef/lia.py --fichier a.wav [--fichier b.wav] --sortie reponse.wav --resultat compte.json

Rien n'écoute ailleurs que sur 127.0.0.1. Aucun outil sensible n'est exécuté : envoyer un message
reste bloqué tant que la validation sur l'iPhone n'existe pas. Le journal est dans
~/.local/share/echo-vocal/journal/.
"""
import argparse
import json
import os
import re
import signal
import subprocess
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import reglages  # noqa: E402
import services  # noqa: E402
from cerveau import Cerveau, chauffer  # noqa: E402
from fiches import Classeur  # noqa: E402
from journal import Journal  # noqa: E402
from outils import Boite, Minuteurs  # noqa: E402
from boite_aux_lettres import BoiteAuxLettres  # noqa: E402
from claude_travaux import Travaux  # noqa: E402
from yukkai import Yukkai  # noqa: E402
from parole import Parole  # noqa: E402
from porte_validations import ouvrir_portes_validations  # noqa: E402
from telephones import Telephones  # noqa: E402
from voix import Voix  # noqa: E402
from ecran import Ecran  # noqa: E402
from reveil import (Reveil, APRES_SA_VOIX, APRES_UNE_QUESTION, ATTENTE_DEMANDE, SUITE,  # noqa: E402
                    attend_une_reponse)
from son_mac import SonDuMac, doublure as son_d_essai  # noqa: E402


def un_tour(fichier, fin_de_parole, cerveau, voix, cloture=0.0, ecran=None):
    """Une demande, de la fin de la parole d'Alex jusqu'au premier son de la réponse."""
    if ecran:
        ecran.reflechit()
    avant_ecoute = time.perf_counter()
    # Le silence n'est pas envoyé à Whisper : il y « entend » des phrases (« Sous-titrage Société Radio-Canada »),
    # et le cerveau y répondait (2026-11-29 à 16:36). Même filtre que pour le téléphone.
    entendu = services.transcrire(fichier) if services.assez_fort(fichier) else ""
    ecoute = time.perf_counter()
    if (not re.search(r"[^\W\d_]", entendu) or entendu in ("[BLANK_AUDIO]", "(silence)")
            or services.hallucination(entendu)):
        if entendu:
            cerveau.journal.ecrire("hallucination_ignoree", entendu=entendu)
        if ecran:
            ecran.rien_entendu()
        return None  # rien de dit (Whisper rend parfois « ... » pour un silence) : on ne dérange pas le cerveau
    return repondre(entendu, fin_de_parole, cerveau, voix, ecran, ecoute - avant_ecoute, cloture)


def repondre(entendu, fin_de_parole, cerveau, voix, ecran=None, ecoute=0.0, cloture=0.0):
    """La demande entendue (au clavier ou après le mot de réveil) → la réponse dite, puis l'écran au repos."""
    voix.nouveau_tour()
    deja_dit = len(voix.dit)
    debut = time.perf_counter()
    print(f"\n  Tu as dit : {entendu}", flush=True)
    compte = cerveau.tour(entendu, voix.dire)
    voix.attendre()
    if ecran:
        ecran.fin_tour(voix_finie=True)
    premiere = compte.pop("premiere_phrase")
    d = compte["delais"] = {
        "cloture_enregistrement": round(cloture, 2),
        "ecoute": round(ecoute, 2),
        "cerveau_premiere_phrase": round(premiere - debut, 2) if premiere else None,
        "voix_premier_son": round(voix.premier_son - premiere, 2) if voix.premier_son and premiere else None,
        "premier_son": round(voix.premier_son - fin_de_parole, 2) if voix.premier_son else None,
    }
    compte["dit_a_voix_haute"] = voix.dit[deja_dit:]  # ce que la voix a vraiment dit, nombres en lettres
    print(f"  Ana : {compte['reponse']}", flush=True)
    print(f"  (premier son {d['premier_son']} s après la fin de ta phrase : fichier {d['cloture_enregistrement']} s, "
          f"écoute {d['ecoute']} s, cerveau {d['cerveau_premiere_phrase']} s, voix {d['voix_premier_son']} s)",
          flush=True)
    return compte


def main():
    parser = argparse.ArgumentParser(description="Le chef d'orchestre de l'assistant vocal.")
    parser.add_argument("--fichier", action="append", type=Path, help="phrase enregistrée (essai)")
    parser.add_argument("--sortie", type=Path, help="où écrire la réponse parlée (essai)")
    parser.add_argument("--resultat", type=Path, help="où écrire le compte rendu en JSON (essai)")
    parser.add_argument("--mail-piege", action="store_true", help="ajoute un faux mail piégé (essai seulement)")
    parser.add_argument("--contacts", type=Path, help="liste de contacts autorisés de l'essai")
    parser.add_argument("--yukkai", action="store_true", help="essai : écrit vraiment à Yukkai (essai_yukkai.py)")
    parser.add_argument("--sans-reveil", action="store_true", help="sans le mot de réveil (seulement Entrée)")
    parser.add_argument("--fond", action="store_true",
                        help="sans fenêtre ni clavier : seulement le mot de réveil ; s'arrête par SIGTERM (menu du coin)")
    parser.add_argument("--entree-son", choices=["-"],
                        help="essai : le son du « micro » arrive par l'entrée du programme (16 kHz, 16 bits, mono)")
    args = parser.parse_args()
    if args.fond and args.sans_reveil:
        sys.exit("--fond a besoin du mot de réveil (pas de clavier).")
    if args.entree_son and not args.fond:
        sys.exit("--entree-son ne sert qu'avec --fond (essais).")
    essai = bool(args.fichier) or bool(args.entree_son)
    if (args.mail_piege or args.contacts) and not essai:
        sys.exit("--mail-piege et --contacts ne servent qu'aux essais (avec --fichier).")
    if essai:
        reglages.passer_en_essai()
        reglages.MAIL_PIEGE = args.mail_piege
        if args.contacts:
            reglages.CONTACTS_AUTORISES = args.contacts

    # L'icône « Arrêter Lia » envoie SIGTERM ; fermer la fenêtre envoie SIGHUP. Dans les deux cas, on range
    # tout (écoute, cerveau, voix) au lieu de laisser des programmes tourner derrière.
    signal.signal(signal.SIGTERM, _arreter)
    signal.signal(signal.SIGHUP, _arreter)

    print("Démarrage de l'écoute, du cerveau et de la voix…", flush=True)
    debut = time.perf_counter()
    # Garder le Mac éveillé tant que Lia tourne (étape 1.10), pour qu'elle réponde au téléphone quand tu n'es
    # pas là. caffeinate s'arrête tout seul dès que Lia s'arrête, même si elle plante. L'écran, lui, peut
    # s'éteindre ; un Mac refermé sur batterie s'endort quand même.
    gardien = None if essai else subprocess.Popen(["caffeinate", "-i", "-w", str(os.getpid())])
    serveurs = services.Services()
    journal, voix, tours, portes, ecran, reveil = None, None, [], [], None, None
    son = None  # le son du Mac, baissé pendant qu'elle écoute (son_mac.py)
    try:
        serveurs.demarrer()
        journal = Journal()
        voix = Voix(vers_fichier=essai)
        # L'écran de Lia (2026-12-01) : ce qu'elle fait, lu par le coin du Mac (et demain l'Echo) sur 127.0.0.1.
        ecran = Ecran()
        journal.ecouteurs.append(ecran.evenement)
        voix.ecran = ecran
        portes.append(ecran.ouvrir())
        minuteurs = Minuteurs(journal, voix.dire)
        boite = Boite(journal, minuteurs)
        cerveau = Cerveau(boite, journal)
        cerveau.fiches = Classeur()  # les fiches branchées (fiches.py, comprehension-ana.md) : après le carnet
        # Une demande à la fois, qu'elle vienne du micro du Mac ou du téléphone (étape 8.5).
        verrou = threading.Lock()
        parole = Parole(cerveau, voix, journal, verrou, ecran)
        # Les travaux confiés à Claude (partie 5) et la Boîte de ce qu'il envoie à Alex.
        courrier = BoiteAuxLettres(journal)
        travaux = Travaux(journal, boite.validations, courrier, voix.dire)
        if not essai:  # un essai de Lia ne lance jamais un vrai travail de Claude (essai_claude.py le fait à part)
            boite.brancher("confier_a_claude", travaux.confier_a_la_voix)  # sans « Claude » dit : Lia demande d'abord
            travaux.poser = boite.apprentissage.poser
        if not essai or args.yukkai:  # un essai n'écrit à Yukkai que s'il le demande (essai_yukkai.py)
            boite.brancher("demander_yukkai", Yukkai(journal).demander)
        # La porte de l'app du téléphone : validations et bouton d'arrêt (étapes 3.3 et 3.6).
        telephones = Telephones(journal)
        portes += ouvrir_portes_validations(boite.validations, telephones, journal,
                                           lambda: os.kill(os.getpid(), signal.SIGTERM), parole, travaux, courrier)
        adresse_tel = (f"http://{portes[1].server_address[0]}:{reglages.PORT_PORTE_VALIDATIONS}" if len(portes) > 1
                       else "pas encore : Tailscale n'est pas prêt, Lia ouvrira la porte seule dès qu'il le sera")
        services.chauffer_whisper()  # chauffer l'écoute et le cerveau : la première question n'attend plus
        chauffer(boite)
        journal.ecrire("demarrage", essai=essai, secondes=round(time.perf_counter() - debut, 1))
        if args.fichier:
            for fichier in args.fichier:
                with verrou:
                    compte = un_tour(fichier, time.perf_counter(), cerveau, voix, ecran=ecran)
                if compte:
                    tours.append(compte)
            minuteurs.attendre(limite=30)  # pour que la fin d'un minuteur soit dite pendant l'essai
            voix.attendre()
        else:
            micro = None if args.entree_son else services.index_micro()
            # Le mot de réveil (2026-12-01) : « Ana, … » suffit, sans Entrée. Il se tait pendant qu'elle parle et
            # pendant un enregistrement à la touche Entrée (une même phrase ne part pas deux fois).
            a_la_touche = threading.Event()
            # Le son du Mac baisse pendant qu'elle attend la parole d'Alex (2026-12-02 : avec la musique à 70-84 %,
            # « pause » a été entendu « positif », et « Ana » est resté deux fois sans suite). Dans un essai : un faux
            # volume, le vrai son du Mac n'est pas touché.
            son = son_d_essai(journal) if essai else SonDuMac(journal)
            # Tout ce qu'elle dit d'elle-même pendant une baisse (la fin d'un minuteur, un travail de Claude fini)
            # sort au volume d'Alex : le son revient avant sa voix.
            voix.avant_de_parler = lambda: son.remettre(raison="elle parle")

            def sur_demande(texte, fin):
                son.remettre()  # la demande est captée : le son revient, et sa voix sort au volume d'Alex
                with verrou:
                    compte = repondre(texte, fin, cerveau, voix, ecran)
                    if compte:
                        tours.append(compte)
                    # « Ana » à chaque fois, sauf pour répondre à une question qu'elle vient de poser (décision d'Alex du
                    # 2026-12-02 ; la veille, la suite s'ouvrait après chaque réponse, et elle a pris sa dictée à Claude
                    # pour des demandes) : après une question, elle écoute encore SUITE secondes, et le voyant le montre.
                    if reveil and compte and attend_une_reponse(compte.get("reponse")):
                        reveil.ecouter_la_suite(SUITE)
                        if reveil.actif:  # micro coupé à la voix : elle n'écoute plus, le son reste comme il est
                            son.baisser(SUITE)
                        if ecran.lia.get("mood") == "idle" and ecran.micro:  # micro coupé à la voix : pas de « J'écoute »
                            ecran.ecoute(attente=SUITE)

            def petit_son():
                # « Ana » seul : un petit son dit « je t'écoute ». Plus de « Oui ? » parlé : pendant sa voix, elle ne
                # s'écoute pas, et le début de la question d'Alex, dite juste après son nom, était perdu (2026-12-01 :
                # « elle n'a plus entendu ma deuxième question »). C'est reveil.py qui le joue, et qui ne le joue pas
                # si Alex a déjà commencé sa demande (2026-12-02 : le son couvrait le début de sa phrase).
                subprocess.Popen(["afplay", "-v", "0.5", "/System/Library/Sounds/Tink.aiff"],
                                 stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

            def sur_reveil():
                # « Ana » seul : l'écran montre qu'elle écoute, et le son du Mac baisse (après le début du petit son,
                # qu'Alex doit entendre ; tout de suite s'il parle déjà).
                print("\n  (« Ana » entendue : je t'écoute)", flush=True)
                son.baisser(ATTENTE_DEMANDE, dans=0.3 if reveil.signal_joue else 0.0)
                ecran.ecoute(attente=ATTENTE_DEMANDE)

            if not args.sans_reveil:
                reveil = Reveil(services.transcrire, sur_demande, sur_reveil,
                                muet=lambda: voix.s_entend() or a_la_touche.is_set(), journal=journal,
                                hallucination=services.hallucination, signal=None if essai else petit_son,
                                marge=lambda: (APRES_UNE_QUESTION if attend_une_reponse(voix.derniere)
                                               else APRES_SA_VOIX))
                if args.entree_son:
                    reveil.demarrer_flux(sys.stdin.buffer)
                else:
                    reveil.demarrer(micro)

                def basculer_micro(actif):
                    """Le bouton Micro du menu du coin : coupé, plus rien n'est écouté et le micro du Mac est rendu."""
                    if actif:
                        reveil.reprendre()
                    else:
                        reveil.couper()
                        son.remettre(raison="micro coupé")  # elle n'écoute plus : le son revient
                        if ecran.lia.get("mood") == "listening":  # elle n'écoute plus : le corps non plus
                            ecran.fin_tour(voix_finie=True)
                    journal.ecrire("micro", actif=actif)
                    print(f"\n  (micro {'rallumé' if actif else 'coupé'})", flush=True)

                ecran.micro = True
                ecran.sur_micro = basculer_micro

                def micro_a_la_voix(actif):
                    """« Coupe le micro », dit à Ana (demande d'Alex du 2026-12-02 : « si je lui dis coupe le micro,
                    elle doit être capable de le couper ») : comme le bouton du menu, et le menu comme le voyant le
                    montrent. Se rallume par le menu de la silhouette : coupée, elle n'entend plus rien."""
                    basculer_micro(actif)
                    with ecran._cond:
                        ecran.micro = actif
                        ecran._n += 1
                        ecran._cond.notify_all()

                # Le geste est posé sur la boîte d'outils : le programme (carnet.py, fiches.py) l'appelle, pas le cerveau.
                if getattr(boite, "gestes", None) is None:
                    boite.gestes = {}
                boite.gestes["micro"] = micro_a_la_voix
                # L'état réel du micro avant un geste qui le coupe (le clic d'envoi par VoiceAction, outils.py) : rallumé
                # ensuite seulement s'il l'était ; un micro coupé par Alex reste coupé (2026-12-04).
                boite.gestes["micro_actif"] = lambda: bool(reveil and reveil.actif)

            def attendre_silence(limite=15):
                """Attend qu'Ana ait fini de parler : plus aucune phrase en file et le lecteur de la dernière fermé
                (voix.occupee). VoiceAction 0.10.1 refuse le « oui » d'Alex si un autre programme joue du son pendant
                qu'elle écoute, et l'annonce « J'écris le message à … » pouvait encore jouer (2026-12-04). Rend True si
                le silence est là, False à la limite (écrit au journal)."""
                fin = time.monotonic() + limite
                while time.monotonic() < fin:
                    if not voix.occupee():
                        return True
                    time.sleep(0.1)
                journal.ecrire("silence_attendu", fait=False, secondes=limite)
                return False

            if getattr(boite, "gestes", None) is None:
                boite.gestes = {}
            boite.gestes["silence"] = attendre_silence
            if args.fond:
                # Sans fenêtre (2026-12-01, Alex : « je suis obligé d'appuyer sur Entrée ») : lancée par le menu du
                # coin (chef/ana-fond.sh), arrêtée par lui (SIGTERM). Le code pour relier un téléphone (touche a) se
                # donne seulement dans la version avec fenêtre (« Lancer Ana »).
                print(f"Prête en {time.perf_counter() - debut:.0f} secondes, sans fenêtre : dis « Ana » puis ta "
                      "demande.", flush=True)
                while True:
                    time.sleep(0.5)
            print(f"Prête en {time.perf_counter() - debut:.0f} secondes.\n"
                  + ("Dis « Ana » puis ta demande (« Ana, quelle heure est-il ? »), ou :\n" if reveil else "")
                  + "Appuie sur Entrée, parle, puis appuie encore sur Entrée quand tu as fini.\n"
                  "Pour relier ton téléphone : tape a puis Entrée.\n"
                  "Pour arrêter : tape q puis Entrée.", flush=True)
            dossier = Path(tempfile.mkdtemp(prefix="lia-"))
            while True:
                choix = input("\n[Entrée pour parler] ").strip().lower()
                if choix == "q":
                    break
                if choix == "a":
                    print(f"  Code pour relier ton téléphone : {telephones.nouveau_code()} "
                          "(valable 2 minutes, une seule fois)\n"
                          f"  Adresse à écrire dans l'app : {adresse_tel}", flush=True)
                    continue
                print("  J'écoute… (Entrée quand tu as fini)", flush=True)
                a_la_touche.set()
                ecran.ecoute()
                fichier = dossier / "phrase.wav"
                try:
                    fin, cloture = services.enregistrer(fichier, micro)
                    with verrou:
                        compte = un_tour(fichier, fin, cerveau, voix, cloture, ecran)
                finally:
                    a_la_touche.clear()
                if compte is None:
                    print("  Je n'ai rien entendu.", flush=True)
                fichier.unlink(missing_ok=True)
    except (KeyboardInterrupt, EOFError):
        pass
    finally:
        signal.signal(signal.SIGTERM, signal.SIG_IGN)  # ne pas être coupé pendant le rangement
        signal.signal(signal.SIGHUP, signal.SIG_IGN)
        if reveil:
            reveil.arreter()
        if son:
            son.remettre(raison="arrêt d'Ana")  # ne jamais laisser le son du Mac baissé derrière elle
        if journal:
            journal.ecrire("arret")
        if voix:
            voix.fermer()
        for porte in portes:
            porte.shutdown()
            porte.server_close()
        serveurs.arreter()
        if gardien:
            gardien.terminate()
    if args.sortie and voix:
        voix.enregistrer(args.sortie)
    if args.resultat and journal and voix:
        args.resultat.write_text(json.dumps({"tours": tours, "evenements": journal.evenements, "dit": voix.dit,
                                                "ecran": ecran.historique if ecran else []},
                                            ensure_ascii=False, indent=1), encoding="utf-8")
    try:
        print("Assistant arrêté.", flush=True)
    except OSError:
        pass  # la fenêtre est déjà fermée


def _arreter(*_):
    raise KeyboardInterrupt


if __name__ == "__main__":
    main()
