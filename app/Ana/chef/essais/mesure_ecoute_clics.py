#!/usr/bin/env python3
"""Mesure : pourquoi « Clique sur Brouillons » et « Reprends la vidéo » ont été mal entendus le 2026-12-02 à 16 h 18.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/mesure_ecoute_clics.py [prises]
(Ana doit être fermée. Whisper seul, sans serveur ni port. Cinq à dix minutes. Aucun son ne sort du Mac.)

Essai d'Alex à la vraie voix : « Clique sur Brouillons » entendu « Tricks sur Bouillon. » (dans le silence, phrase
captée en entier : 1,14 s) ; « Reprends la vidéo » entendu « On reprend la vidéo. » (0,72 s captée seulement, une
seconde après « Ana » : le début de la phrase est tombé pendant le petit son, où elle n'écoute pas).
Deux questions, donc :
1. des mots de plus dans la liste donnée à Whisper (reglages.VOCABULAIRE) aident-ils, ou abîment-ils le reste ?
2. une phrase dont le début est coupé (0,25 s) est-elle encore comprise ?
Une mesure, pas un essai : chaque phrase est dite plusieurs fois par la voix d'essai (prises tirées au hasard, sans en
écarter aucune). Limite : la voix d'essai n'est pas celle d'Alex, et le son de ses phrases ratées n'a pas été gardé.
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

PRISES = int(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1].isdigit() else 4
AJOUT = "clique, Brouillons, reprends, pause"
LISTES = {"liste d'aujourd'hui": reglages.VOCABULAIRE,
          "liste allongée": reglages.VOCABULAIRE.rstrip(". ") + ", " + AJOUT + "."}
COUPE = 0.25  # secondes retirées au début de la voix
AUTRES = [a for a in sys.argv[2:] if a.strip()]  # d'autres phrases à mesurer, à la place de la liste (résultat à part)
CIBLES = AUTRES or ["Clique sur Brouillons.", "Clique sur Paramètres.", "Clique sur le premier mail.",
                    "Reprends la vidéo.", "Mets la musique en pause.", "Qu'est-ce qui joue ?"]
TEMOINS = [] if AUTRES else ["Il est quelle heure ?", "Quelle heure est-il ?", "Mets du jazz.", "Coupe le micro.",
                             "Arrête la vidéo.", "Combien font douze fois trois ?"]
NOM = "mesure_ecoute_clics-autres" if AUTRES else "mesure_ecoute_clics"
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
    dossier = commun.TRAVAIL / NOM.replace("_", "-")
    dossier.mkdir(parents=True, exist_ok=True)
    for f in dossier.glob("*.wav"):
        f.unlink()
    phrases = CIBLES + TEMOINS
    subprocess.run([str(commun.PYTHON), "-I", "-c", CODE, str(dossier), str(PRISES), "estelle", *phrases], check=True,
                   capture_output=True)
    resultats = {}  # (sorte, condition, liste) → [bons, total]
    rates, fins_muettes = [], []
    for i, phrase in enumerate(phrases):
        sorte = "phrase d'Alex bien entendue" if phrase in CIBLES else "phrase témoin bien entendue"
        for p in range(PRISES):
            entiere = dossier / f"voix-{i}-{p}.wav"
            au_format_du_micro(dossier / f"brut-{i}-{p}.wav", entiere)
            taux, voix = wav.read(entiere)
            fort = np.flatnonzero(np.abs(voix.astype(np.int32)) > 0.03 * np.abs(voix.astype(np.int32)).max())
            depart, fin = int(fort[0]), int(fort[-1])
            fins_muettes.append((len(voix) - fin) / taux)  # le silence que la voix d'essai laisse après son dernier mot
            coupee = dossier / f"coupee-{i}-{p}.wav"
            wav.write(coupee, taux, np.concatenate([np.zeros(int(0.1 * taux), dtype=np.int16),
                                                    voix[depart + int(COUPE * taux):]]))
            for condition, fichier in (("phrase entière", entiere), (f"début coupé de {COUPE} s", coupee)):
                for nom, liste in LISTES.items():
                    entendu = entendre(fichier, liste)
                    bon = commun.bien_dit(phrase, entendu)
                    compte = resultats.setdefault((sorte, condition, nom), [0, 0])
                    compte[0] += bon
                    compte[1] += 1
                    if not bon:
                        rates.append(f"- {condition}, {nom} : « {phrase} » entendu « {entendu} »")
    lignes = [f"Mesure de l'écoute — {time.strftime('%Y-%m-%d %H:%M:%S')} — {time.time() - debut:.0f} s — {PRISES} prises "
              f"par phrase, voix d'essai", "Liste d'aujourd'hui : " + reglages.VOCABULAIRE,
              f"Liste allongée : + {AJOUT}", ""]
    for sorte in ("phrase d'Alex bien entendue", "phrase témoin bien entendue"):
        if (sorte, "phrase entière", "liste d'aujourd'hui") not in resultats:
            continue
        lignes.append(f"{sorte[0].upper()}{sorte[1:]} :")
        for condition in ("phrase entière", f"début coupé de {COUPE} s"):
            a, b = resultats[(sorte, condition, "liste d'aujourd'hui")], resultats[(sorte, condition, "liste allongée")]
            lignes.append(f"- {condition} : liste d'aujourd'hui {a[0]} sur {a[1]} ; liste allongée {b[0]} sur {b[1]}")
        lignes.append("")
    fins_muettes.sort()
    lignes += [f"Silence laissé par la voix d'essai après son dernier mot : de {fins_muettes[0]:.2f} à "
               f"{fins_muettes[-1]:.2f} s (médiane {fins_muettes[len(fins_muettes) // 2]:.2f} s).", "",
               "Limite : la voix d'essai n'est pas celle d'Alex ; le son de ses phrases ratées n'a pas été gardé.", "",
               "Détail des phrases mal entendues :"] + (rates or ["- aucune"]) + [""]
    commun.RESULTATS.mkdir(exist_ok=True)
    if AUTRES:  # par phrase : c'est ce qu'on cherche, une façon de le dire qu'elle entend bien
        tete = "- phrase entière, liste d'aujourd'hui"
        par_phrase = [f"« {p} » {sum(1 for r in rates if r.startswith(tete) and '« ' + p + ' »' in r)} ratée(s) sur {PRISES}"
                      for p in CIBLES]
        lignes.insert(4, "Par phrase, entière, liste d'aujourd'hui : " + " ; ".join(par_phrase))
    (commun.RESULTATS / f"{NOM}.txt").write_text("\n".join(lignes), encoding="utf-8")
    print("\n".join(lignes))
    return 0


if __name__ == "__main__":
    sys.exit(main())
