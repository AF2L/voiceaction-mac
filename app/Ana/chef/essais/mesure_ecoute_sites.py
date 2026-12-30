#!/usr/bin/env python3
"""Mesure : ajouter « Gmail, YouTube » aux mots donnés à l'écoute (reglages.VOCABULAIRE) aide-t-il, ou gêne-t-il ?

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/mesure_ecoute_sites.py [prises]
(Ana doit être fermée. Whisper seul, sans serveur ni port. Cinq à dix minutes. Aucun son ne sort du Mac.)

Le 2026-12-02 à 12 h 13 puis 12 h 17, « Ouvre Gmail, s'il te plaît » a été entendu « Ovois gemelis, s'il te plé. »
puis « Unroge e-mailen. » ; une vidéo YouTube jouait encore sur le Mac. Deux pistes : les mots « Gmail » et
« YouTube » ne sont pas dans la liste donnée à Whisper ; ou le son de la vidéo se mêle à la voix d'Alex.
Une mesure, pas un essai : chaque phrase est dite plusieurs fois par la voix d'essai (prises tirées au hasard, sans
en écarter aucune), seule puis avec une autre voix derrière (la moitié moins forte, comme une vidéo qui joue) ;
Whisper l'entend avec la liste d'aujourd'hui, puis avec la liste allongée. Les phrases témoins (l'heure, le micro…)
disent si la liste allongée abîme le reste : le 2026-11-28, une liste plus longue avait fait mal entendre « il est
quelle heure ».
Limite : la voix d'essai n'est pas celle d'Alex, et le son de ses deux phrases ratées n'a pas été gardé.
"""
import subprocess
import sys
import time
from pathlib import Path

import numpy as np
import scipy.io.wavfile as wav

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
import reglages  # noqa: E402

PRISES = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 3
AJOUT = "Gmail, YouTube"
LISTES = {"liste d'aujourd'hui": reglages.VOCABULAIRE,
          "liste allongée": reglages.VOCABULAIRE.rstrip(". ") + ", " + AJOUT + "."}
SITES = [("Ouvre Gmail, s'il te plaît.", "gmail"), ("Ouvre Gmail.", "gmail"), ("Ouvre Gmail dans Firefox.", "gmail"),
         ("Va sur YouTube.", "youtube"), ("Mets une vidéo sur YouTube.", "youtube")]
TEMOINS = ["Il est quelle heure ?", "Quelle heure est-il ?", "Mets du jazz.", "Coupe le micro.", "Arrête la vidéo.",
           "Combien font douze fois trois ?"]
FOND = ("Bonjour à tous et bienvenue dans cette nouvelle vidéo, aujourd'hui on va parler d'un sujet que vous avez été "
        "très nombreux à me demander dans les commentaires, alors installez-vous bien et c'est parti.")
CODE = ("import sys, scipy.io.wavfile as w\n"
        "from pocket_tts import TTSModel\n"
        "m = TTSModel.load_model(language='french_24l'); e = m.get_state_for_audio_prompt(sys.argv[3])\n"
        "for i, t in enumerate(sys.argv[4:]):\n"
        "    for p in range(int(sys.argv[2])):\n"
        "        w.write(f'{sys.argv[1]}/brut-{i}-{p}.wav', m.sample_rate, m.generate_audio(e, t).numpy())\n")


def entendre(fichier, liste):
    texte = subprocess.run(["whisper-cli", "-m", str(commun.WHISPER), "-l", "fr", "-nt", "-np", "--prompt", liste,
                            "-f", str(fichier)], capture_output=True, text=True).stdout
    return " ".join(texte.split())


def au_format_du_micro(brut, sortie):
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(brut), "-ac", "1", "-ar", "16000",
                    "-c:a", "pcm_s16le", str(sortie)], check=True)


def main():
    if commun.vraie_ana_tourne():
        print(commun.ANA_TOURNE)
        return 2
    debut = time.time()
    dossier = commun.TRAVAIL / "mesure-ecoute"
    dossier.mkdir(parents=True, exist_ok=True)
    for f in dossier.glob("*.wav"):
        f.unlink()
    phrases = [p for p, _ in SITES] + TEMOINS
    # Toutes les prises d'un coup (la voix se charge une fois), puis la voix de fond, d'une autre voix si elle existe.
    subprocess.run([str(commun.PYTHON), "-I", "-c", CODE, str(dossier), str(PRISES), "estelle", *phrases], check=True,
                   capture_output=True)
    subprocess.run([str(commun.PYTHON), "-I", "-c", CODE.replace("brut-", "fond-"), str(dossier), "1", "estelle", FOND],
                   check=True, capture_output=True)
    au_format_du_micro(dossier / "fond-0-0.wav", dossier / "fond.wav")
    _, fond = wav.read(dossier / "fond.wav")
    fond = fond.astype(np.float64)
    resultats = {}  # (sorte, condition, liste) → [bons, total]
    rates = []
    for i, phrase in enumerate(phrases):
        mot = dict(SITES).get(phrase)
        for p in range(PRISES):
            seule = dossier / f"voix-{i}-{p}.wav"
            au_format_du_micro(dossier / f"brut-{i}-{p}.wav", seule)
            taux, voix = wav.read(seule)
            voix = voix.astype(np.float64)
            derriere = np.resize(fond[taux * 2:], len(voix))  # on entre dans la « vidéo » en cours de phrase
            force = np.sqrt(np.mean(voix ** 2)) / max(1.0, np.sqrt(np.mean(derriere ** 2)))
            melange = voix + derriere * force * 0.5  # la voix de fond, moitié moins forte que celle d'Alex
            melange = np.clip(melange, -32768, 32767).astype(np.int16)
            avec = dossier / f"avec-{i}-{p}.wav"
            wav.write(avec, taux, melange)
            for condition, fichier in (("voix seule", seule), ("avec une vidéo derrière", avec)):
                for nom, liste in LISTES.items():
                    entendu = entendre(fichier, liste)
                    if mot:
                        bon = mot in commun.simplifier(entendu).replace(" ", "")
                        sorte = "le nom du site est entendu"
                    else:
                        bon = commun.bien_dit(phrase, entendu)
                        sorte = "phrase témoin bien entendue"
                    compte = resultats.setdefault((sorte, condition, nom), [0, 0])
                    compte[0] += bon
                    compte[1] += 1
                    if not bon:
                        rates.append(f"- {condition}, {nom} : « {phrase} » entendu « {entendu} »")
    lignes = [f"Mesure de l'écoute — {time.strftime('%Y-%m-%d %H:%M:%S')} — {time.time() - debut:.0f} s — {PRISES} prises "
              f"par phrase, voix d'essai", "Liste d'aujourd'hui : " + reglages.VOCABULAIRE,
              f"Liste allongée : + {AJOUT}", ""]
    for sorte in ("le nom du site est entendu", "phrase témoin bien entendue"):
        lignes.append(f"{sorte[0].upper()}{sorte[1:]} :")
        for condition in ("voix seule", "avec une vidéo derrière"):
            a, b = resultats[(sorte, condition, "liste d'aujourd'hui")], resultats[(sorte, condition, "liste allongée")]
            lignes.append(f"- {condition} : liste d'aujourd'hui {a[0]} sur {a[1]} ; liste allongée {b[0]} sur {b[1]}")
        lignes.append("")
    lignes += ["Limite : la voix d'essai n'est pas celle d'Alex ; le son de ses deux phrases ratées n'a pas été gardé.", "",
               "Détail des phrases mal entendues :"] + (rates or ["- aucune"]) + [""]
    commun.RESULTATS.mkdir(exist_ok=True)
    (commun.RESULTATS / "mesure_ecoute_sites.txt").write_text("\n".join(lignes), encoding="utf-8")
    print("\n".join(lignes))
    return 0


if __name__ == "__main__":
    sys.exit(main())
