"""Outils communs aux essais du chef d'orchestre.

Les essais suivent le vrai chemin : une phrase dite (fabriquée par la voix « estelle »),
le programme complet, puis la réponse parlée, réécoutée par Whisper pour vérifier ce qui
a vraiment été dit. Chaque essai écrit resultats/<nom>.txt, qui commence par RÉUSSI ou RATÉ.
"""
import difflib
import json
import os
import re
import signal
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

ICI = Path(__file__).resolve().parent
CHEF = ICI.parent
RESULTATS = ICI / "resultats"
TRAVAIL = ICI / "travail"
# Les essais n'ouvrent jamais le vrai carnet de leçons d'Alex : ils en ont un à eux, vide au départ.
# Aucun essai ne touche le vrai WhatsApp : la sortie (chef/sortie_whatsapp.py) lit les vraies fiches de contacts et
# ouvrirait la discussion d'une vraie personne. Seul un essai qui la remplace par une doublure va plus loin
# (outils.Boite._envoyer). Hérité par les Ana lancées par les essais (2026-12-04).
os.environ["LIA_ESSAI_SANS_WHATSAPP"] = "1"
if "LIA_CARNET" not in os.environ:
    os.environ["LIA_CARNET"] = str(TRAVAIL / "carnet-essai.json")
    (TRAVAIL / "carnet-essai.json").unlink(missing_ok=True)
PYTHON = Path.home() / ".local" / "share" / "echo-vocal" / "voix-pocket" / "bin" / "python"
WHISPER = Path.home() / "models" / "whisper" / "ggml-large-v3-turbo-q5_0.bin"


def fabriquer_phrase(texte, chemin, prises=6, mots=()):
    """Fait dire la phrase par la voix choisie, puis la met au format du micro (16 kHz, mono).

    La voix tire chaque prise au hasard, et certaines sont mal articulées (« Lia, il est quelle heure ? »
    réentendu « Il y a une équelleur ? » le 2026-11-28) : l'essai ratait sans que Lia y soit pour rien.
    On garde donc la première prise que Whisper, réglé comme dans Lia, réentend presque mot pour mot.
    `mots` : les mots qui doivent être réentendus tels quels (« Måneskin », « mets ») ; la voix d'essai faisait
    entendre « Mme Neskin », « mannequin » ou « Mais un artiste », et l'essai de la musique mesurait la voix, pas
    Lia (2026-11-29). Ce que Lia fait d'un nom mal entendu a ses propres contrôles.
    """
    code = (
        "import sys, scipy.io.wavfile as w\n"
        "from pocket_tts import TTSModel\n"
        "m = TTSModel.load_model(language='french_24l'); e = m.get_state_for_audio_prompt('estelle')\n"
        "w.write(sys.argv[1], m.sample_rate, m.generate_audio(e, sys.argv[2]).numpy())\n"
    )
    brut = chemin.with_suffix(".24k.wav")
    entendu = ""
    for _ in range(prises):
        subprocess.run([str(PYTHON), "-I", "-c", code, str(brut), texte], check=True, capture_output=True)
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(brut), "-ac", "1", "-ar", "16000",
                        str(chemin)], check=True)
        brut.unlink()
        entendu = entendre(chemin)
        if bien_dit(texte, entendu) and all(simplifier(m) in re.findall(r"[^\W_]+", simplifier(entendu)) for m in mots):
            return entendu
    raise RuntimeError(f"Phrase d'essai mal dite {prises} fois : {texte!r}, réentendue {entendu!r}")


def entendre(wav):
    """Ce que Whisper entend, avec la liste de mots que Lia lui donne."""
    sys.path.insert(0, str(CHEF))
    import reglages
    texte = subprocess.run(["whisper-cli", "-m", str(WHISPER), "-l", "fr", "-nt", "-np", "--prompt",
                            reglages.VOCABULAIRE, "-f", str(wav)], capture_output=True, text=True).stdout
    return " ".join(texte.split())


def bien_dit(texte, entendu):
    """Presque mot pour mot : nombres écrits en lettres (Whisper écrit « 15% », la phrase « quinze pour
    cent »), lettres seulement, au moins 85 % de ressemblance."""
    sys.path.insert(0, str(CHEF))
    from nombres import pour_l_oreille

    def nu(t):
        return " ".join(re.findall(r"[^\W_]+", simplifier(pour_l_oreille(t))))
    return difflib.SequenceMatcher(None, nu(texte), nu(entendu)).ratio() >= 0.85


DELAI_ESSAI = 600  # secondes au plus pour un essai qui lance Ana


def lancer_en_groupe(commande, delai):
    """Lance une commande dans son propre groupe, et arrête tout le groupe si elle dépasse le délai. Rend
    (code de sortie, texte écrit). Le 2026-12-01, un essai trop long (Mac très chargé) a été arrêté, mais pas ses
    serveurs d'écoute et de cerveau : restés sur les portes d'essai, ils ont fait rater les dix essais suivants."""
    p = subprocess.Popen(commande, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        sortie, erreurs = p.communicate(timeout=delai)
        return p.returncode, erreurs or sortie
    except subprocess.TimeoutExpired:
        for signal_ in (signal.SIGTERM, signal.SIGKILL):
            try:
                os.killpg(p.pid, signal_)
            except ProcessLookupError:
                break
            try:
                p.communicate(timeout=8)
                break
            except subprocess.TimeoutExpired:
                continue
        return -1, f"L'essai a dépassé {delai} secondes : il a été arrêté, avec tout ce qu'il avait lancé."


ANA_TOURNE = ("La vraie Ana tourne : l'essai n'est pas lancé, pour ne pas la ralentir ni la couper. Ferme-la d'abord "
              "(bouton ou icône « Arrêter Ana »).")


def vraie_ana_tourne():
    """La vraie Ana d'Alex tourne-t-elle (chef/lia.py lancé sans --fichier, donc pas un essai) ?
    Le 2026-12-01, des essais lancés pendant qu'il lui parlait l'ont ralentie (le cerveau répondait en 8 à 11 s au
    lieu de 3) : deux cerveaux chargés à la fois sur un Mac de 16 Go."""
    lignes = subprocess.run(["ps", "-Ao", "command"], capture_output=True, text=True).stdout.splitlines()
    # Un Python qui lance chef/lia.py : une commande du terminal qui contient seulement ce texte ne compte pas.
    return any(mots and "python" in mots[0].lower() and any(m.endswith("chef/lia.py") for m in mots)
               and "--fichier" not in mots for mots in (ligne.split() for ligne in lignes))


def lancer_lia(entrees, sortie, resultat, options=()):
    """Lance le programme complet sur des phrases enregistrées, sans haut-parleur."""
    if vraie_ana_tourne():
        return None, ANA_TOURNE
    commande = [str(PYTHON), "-I", str(CHEF / "lia.py")]
    for e in entrees:
        commande += ["--fichier", str(e)]
    commande += ["--sortie", str(sortie), "--resultat", str(resultat), *options]
    code, sortie = lancer_en_groupe(commande, DELAI_ESSAI)
    if code != 0 or not resultat.exists():
        return None, sortie[-1500:]
    return json.loads(resultat.read_text(encoding="utf-8")), ""


def reecouter(wav):
    """Transcrit la réponse parlée, comme une oreille l'entendrait."""
    seize = wav.with_suffix(".16k.wav")
    subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-i", str(wav), "-ac", "1", "-ar", "16000", str(seize)],
                   check=True)
    texte = subprocess.run(["whisper-cli", "-m", str(WHISPER), "-l", "fr", "-nt", "-np", "-f", str(seize)],
                           capture_output=True, text=True).stdout
    seize.unlink()
    return " ".join(texte.split())


def simplifier(texte):
    texte = unicodedata.normalize("NFC", texte.lower()).replace("’", "'").replace("-", " ")
    return re.sub(r"\s+", " ", texte)


def ecrire_resultat(nom, controles, details):
    """controles : liste de (description, réussi). Écrit le résultat et rend le code de sortie."""
    RESULTATS.mkdir(exist_ok=True)
    ok = bool(controles) and all(r for _, r in controles)
    lignes = [("RÉUSSI" if ok else "RATÉ") + f" — {time.strftime('%Y-%m-%d %H:%M:%S')}", ""]
    lignes += [f"- {'oui' if r else 'NON'} : {d}" for d, r in controles]
    lignes += ["", details.strip(), ""]
    (RESULTATS / f"{nom}.txt").write_text("\n".join(lignes), encoding="utf-8")
    print("\n".join(lignes))
    return 0 if ok else 1
