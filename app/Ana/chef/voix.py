"""La voix : Pocket TTS, voix « estelle » (décision D13), dite phrase par phrase dès qu'elle est prête.

Chaque phrase part vers le haut-parleur du Mac (ffmpeg vers AudioToolbox) au fil de sa fabrication.
Un lecteur neuf par phrase : un seul lecteur gardé ouvert se coupait pour de bon après un silence,
et plus aucune voix ne sortait en direct (vu et mesuré le 2026-11-27). En mode essai, le son est
gardé dans un fichier au lieu d'être joué.
"""
import queue
import subprocess
import threading
import time

import numpy as np
import scipy.io.wavfile as wavfile
from pocket_tts import TTSModel

import nombres
import reglages


def volume_par_50_ms(son, taux):
    """Le volume de la voix toutes les 50 ms, de 0 à 1 (1 : ses passages les plus forts) ; l'écran fait parler la
    bouche avec, et sait quand elle se tait."""
    pas = max(1, int(taux * 0.05))
    n = len(son) // pas
    if n == 0:
        return []
    rms = np.sqrt(np.mean(np.square(son[:n * pas].reshape(n, pas).astype(np.float64)), axis=1))
    haut = float(np.percentile(rms, 95)) or 1.0
    return [round(min(1.0, float(x) / haut), 3) for x in rms]


def silence_final(son, taux):
    """Les secondes de silence que la voix laisse après son dernier mot (sous 3 % de son passage le plus fort).
    Mesuré le 2026-12-02 sur six phrases d'Ana : de 0,37 à 0,59 s."""
    if not len(son):
        return 0.0
    fort = np.flatnonzero(np.abs(son) > 0.03 * (float(np.abs(son).max()) or 1.0))
    return (len(son) - 1 - int(fort[-1])) / taux if len(fort) else len(son) / taux


class Voix:
    def __init__(self, vers_fichier=False):
        self.modele = TTSModel.load_model(language=reglages.LANGUE_VOIX)
        self.etat = self.modele.get_state_for_audio_prompt(reglages.VOIX)
        self.modele.generate_audio(self.etat, "Bonjour.")  # première passe, pour ne pas compter le démarrage
        self.taux = self.modele.sample_rate
        self.vers_fichier = vers_fichier
        self.morceaux: list[np.ndarray] = []
        self.file: queue.Queue = queue.Queue()
        self.premier_son = None  # instant du premier son du tour en cours
        self.ecran = None  # l'écran de Lia (ecran.py) : chaque phrase y est annoncée à son premier son
        self.dit: list[str] = []
        self.derniere = ""  # la dernière phrase dite (ou en train de l'être) : finit-elle par une question ?
        self.avant_de_parler = None  # appelé avant chaque phrase (lia.py y remet le son du Mac, voir son_mac.py)
        self._audible_jusqua = 0.0  # instant (time.monotonic) où la phrase en cours ne s'entend plus (voir s_entend)
        self._fil = threading.Thread(target=self._parler, daemon=True)
        self._fil.start()

    def nouveau_tour(self):
        self.premier_son = None

    def dire(self, phrase):
        phrase = nombres.pour_l_oreille(phrase)
        if phrase:
            self.dit.append(phrase)
            self.file.put(phrase)

    def _lecteur(self):
        """Un lecteur pour une phrase, vers la sortie du Mac (ou celle choisie pour un essai)."""
        sortie = [] if reglages.SORTIE_SON is None else ["-audio_device_index", str(reglages.SORTIE_SON)]
        return subprocess.Popen(["ffmpeg", "-loglevel", "error", "-f", "f32le", "-ar", str(self.taux), "-ac", "1",
                                 "-i", "pipe:0", "-f", "audiotoolbox", *sortie, "-"], stdin=subprocess.PIPE)

    def _parler(self):
        while True:
            phrase = self.file.get()
            self.derniere = phrase
            self._audible_jusqua = float("inf")  # une phrase se prépare : sa voix va sortir
            if self.avant_de_parler:  # le son du Mac, baissé pendant qu'elle écoutait, revient avant sa voix
                try:
                    self.avant_de_parler()
                except Exception:  # noqa: BLE001 - une panne du réglage du son ne la rend pas muette
                    pass
            lecteur = None
            debut = None  # l'instant où la phrase s'entend (pour la bouche, sur l'écran)
            fin_lecture = 0.0  # l'instant où le lecteur aura joué tout ce qu'il a reçu (un morceau en retard le repousse)
            sons: list[np.ndarray] = []
            try:
                for morceau in self.modele.generate_audio_stream(self.etat, nombres.prononcer(phrase)):
                    son = morceau.numpy().astype(np.float32)
                    sons.append(son)
                    if self.premier_son is None:
                        self.premier_son = time.perf_counter()
                    if self.vers_fichier:
                        self.morceaux.append(son)
                    else:
                        lecteur = lecteur or self._lecteur()
                        if lecteur.stdin:
                            lecteur.stdin.write(son.tobytes())
                            lecteur.stdin.flush()
                        fin_lecture = (max(fin_lecture, time.monotonic() + reglages.LATENCE_SORTIE)
                                       + len(son) / self.taux)
                    if debut is None and self.ecran:
                        # tout de suite, avec une durée estimée : la phrase n'est pas encore toute fabriquée
                        debut = time.time() + (0.0 if self.vers_fichier else reglages.LATENCE_SORTIE)
                        self.ecran.parle(phrase, debut=debut)
                if sons:
                    # toute la phrase est fabriquée (bien avant d'être toute dite) : sa vraie durée et son volume
                    tout = np.concatenate(sons)
                    if debut is not None:
                        self.ecran.parle(phrase, secondes=len(tout) / self.taux, debut=debut,
                                         niveaux=volume_par_50_ms(tout, self.taux), corrige=True)
                    if fin_lecture:
                        # Son dernier mot fini, le lecteur joue encore le silence que la voix laisse (0,4 à 0,6 s) :
                        # pendant ce silence, on peut déjà écouter Alex (voir s_entend).
                        self._audible_jusqua = fin_lecture - silence_final(tout, self.taux) + 0.05
                if self.vers_fichier:
                    self.morceaux.append(np.zeros(int(0.25 * self.taux), dtype=np.float32))
            except (BrokenPipeError, OSError):
                pass  # le lecteur s'est fermé : la phrase est perdue, pas l'assistant
            finally:
                if lecteur and lecteur.stdin:
                    try:
                        lecteur.stdin.close()  # le lecteur joue la fin de la phrase, puis s'arrête
                        lecteur.wait(timeout=60)
                    except (BrokenPipeError, OSError, subprocess.TimeoutExpired):
                        lecteur.kill()
                self.file.task_done()

    def occupee(self):
        """Vrai tant qu'une phrase attend, se fabrique ou se joue (le mot de réveil ignore alors le micro)."""
        return self.file.unfinished_tasks > 0

    def s_entend(self):
        """Vrai tant que sa voix sort vraiment du haut-parleur : c'est pendant ce temps que le micro est ignoré.
        Avant le 2026-12-02, le micro était ignoré jusqu'à la fermeture du lecteur, donc aussi pendant le silence
        que la voix laisse après son dernier mot ; avec la marge d'écho, elle restait sourde environ une seconde
        après avoir fini de parler, et un « oui » dit aussitôt après sa question disparaissait sans trace.
        Une autre phrase attend : elle parle encore. En essai (son dans un fichier) : comme occupee()."""
        en_cours = self.file.unfinished_tasks
        return en_cours > 1 or (en_cours > 0 and time.monotonic() < self._audible_jusqua)

    def attendre(self):
        """Attend que tout ce qui est en file soit fabriqué et joué."""
        self.file.join()

    def enregistrer(self, chemin):
        son = np.concatenate(self.morceaux) if self.morceaux else np.zeros(1, dtype=np.float32)
        wavfile.write(chemin, self.taux, son)

    def fermer(self):
        self.attendre()
