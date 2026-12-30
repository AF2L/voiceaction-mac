"""Le son du Mac baissé pendant qu'Ana écoute (2026-12-02, session « écran »).

Essai d'Alex à la vraie voix, 16 h 17 : avec la musique à 70-84 %, « mets la musique en pause » a été entendu « en
positif » (elle a monté le son), une phrase a été coupée (0,28 s), et « Ana » est resté deux fois sans suite.
Ce que fait ce fichier : dès qu'Ana attend la parole d'Alex (elle a entendu « Ana » seul, ou elle vient de poser une
question), le son du Mac tombe à PART de sa valeur ; il revient dès que la demande est captée, ou à la fin du délai.
Tout ce qui sort du Mac baisse (Spotify, une vidéo), pas seulement la musique : c'est le volume général.
Ce que ça ne fait pas : une phrase dite d'un trait (« Ana, mets pause ») est encore dite par-dessus le son, puisque
son nom n'est reconnu qu'à la fin de la phrase. Avec du son, dire « Ana », attendre le petit son, puis parler.
Garde-fous : si Alex touche au son pendant la baisse, son réglage reste ; une sortie sans réglage de volume (un écran
en HDMI) n'est pas touchée ; si Ana s'arrête net pendant une baisse, la valeur d'avant est remise à son prochain
lancement (elle est notée dans un petit fichier, effacé à chaque remise).
"""
import json
import subprocess
import threading
import time
from pathlib import Path

PART = 0.3      # ce qui reste du son pendant qu'elle écoute
PLANCHER = 10   # sur 100 : en dessous, on ne touche à rien (le son ne gêne pas l'écoute)
ECART = 1       # le Mac arrondit le volume : une relecture à 1 près est la même valeur
FICHIER = Path.home() / ".local" / "share" / "echo-vocal" / "son-baisse.json"


def lire_volume():
    """Le volume général du Mac, de 0 à 100 ; None si la sortie n'a pas de réglage (« missing value ») ou en cas de panne."""
    try:
        sortie = subprocess.run(["osascript", "-e", "output volume of (get volume settings)"], capture_output=True,
                                text=True, timeout=3).stdout.strip()
        return int(sortie)
    except (ValueError, OSError, subprocess.TimeoutExpired):
        return None


def regler_volume(valeur):
    try:
        return subprocess.run(["osascript", "-e", f"set volume output volume {int(valeur)}"], capture_output=True,
                              timeout=3).returncode == 0
    except (OSError, subprocess.TimeoutExpired):
        return False


class SonDuMac:
    def __init__(self, journal=None, lire=lire_volume, regler=regler_volume, fichier: "Path | None" = FICHIER):
        self.journal, self.lire, self.regler = journal, lire, regler
        self.fichier = Path(fichier) if fichier else None
        self.faux: "dict | None" = None  # le faux volume d'une doublure d'essai (voir doublure)
        self._verrou = threading.RLock()
        self._avant = None   # le volume d'Alex, tant que le son est baissé
        self._bas = None     # le volume baissé, tel que le Mac le relit
        self._jusqua = 0.0
        self._tour = 0       # chaque baisse ou remise a son numéro : un minuteur d'un tour passé ne fait plus rien
        self._illisible_dit = False
        self._apres_un_arret_brutal()

    def _noter(self, type_, **champs):
        if self.journal:
            self.journal.ecrire(type_, **champs)

    def _apres_un_arret_brutal(self):
        """Ana s'est arrêtée net pendant une baisse : le son est resté bas. On le remet, sauf si Alex l'a changé."""
        if not self.fichier or not self.fichier.exists():
            return
        try:
            note = json.loads(self.fichier.read_text(encoding="utf-8"))
            avant, bas = int(note["avant"]), int(note["bas"])
        except (ValueError, KeyError, TypeError, OSError):
            avant = bas = None
        self.fichier.unlink(missing_ok=True)
        if avant is None:
            return
        maintenant = self.lire()
        if maintenant is not None and abs(maintenant - bas) <= ECART and self.regler(avant):
            self._noter("son_remis", a=avant, raison="après un arrêt brutal")

    def baisser(self, pendant, dans=0.0):
        """Baisse le son pendant « pendant » secondes au plus, après « dans » secondes (le temps que son petit son
        s'entende). Une baisse déjà en cours est seulement prolongée."""
        debut = time.monotonic()
        with self._verrou:
            self._tour += 1
            tour = self._tour
            self._jusqua = debut + dans + pendant
            deja = self._avant is not None
        if not deja:
            volume = self.lire()  # tout de suite : au moment de baisser, il ne reste qu'un ordre à donner au Mac
            reste = dans - (time.monotonic() - debut)
            if reste > 0.01:
                self._plus_tard(reste, self._baisser, tour, volume)
            else:
                self._baisser(tour, volume)
        self._plus_tard(dans + pendant + 0.05, self._a_l_heure, tour)

    @staticmethod
    def _plus_tard(secondes, faire, *args):
        minuteur = threading.Timer(secondes, faire, args=args)
        minuteur.daemon = True
        minuteur.start()

    def _baisser(self, tour, volume):
        with self._verrou:
            if tour != self._tour or self._avant is not None:  # remis entre-temps, ou déjà baissé
                return
            if volume is None:
                if not self._illisible_dit:
                    self._illisible_dit = True
                    self._noter("son_illisible")
                return
            if volume <= PLANCHER:
                return
            if not self.regler(max(PLANCHER // 2, round(volume * PART))):
                return
            relu = self.lire()
            self._avant, self._bas = volume, relu if relu is not None else max(PLANCHER // 2, round(volume * PART))
            if self.fichier:
                try:
                    self.fichier.parent.mkdir(parents=True, exist_ok=True)
                    self.fichier.write_text(json.dumps({"avant": self._avant, "bas": self._bas}), encoding="utf-8")
                except OSError:
                    pass
            self._noter("son_baisse", de=self._avant, a=self._bas)

    def _a_l_heure(self, tour):
        with self._verrou:
            if tour == self._tour and time.monotonic() >= self._jusqua - 0.02:
                self.remettre(raison="fin du délai")

    def remettre(self, raison="demande captée"):
        """Remet le son d'Alex. Rend vrai si le son a été remis."""
        with self._verrou:
            self._tour += 1  # une baisse pas encore faite (elle attendait la fin du petit son) est annulée
            if self._avant is None:
                return False
            avant, bas = self._avant, self._bas
            self._avant = self._bas = None
            if self.fichier:
                self.fichier.unlink(missing_ok=True)
            maintenant = self.lire()
            if maintenant is not None and abs(maintenant - bas) > ECART:
                self._noter("son_remis", a=maintenant, raison="Alex a changé le son : son réglage reste")
                return False
            self.regler(avant)
            self._noter("son_remis", a=avant, raison=raison)
            return True

    @property
    def baisse(self):
        return self._avant is not None


def doublure(journal=None, depart=50):
    """Pour les essais : un faux volume, dans la mémoire du programme. Le vrai son du Mac n'est pas touché."""
    faux = {"volume": depart}

    def regler(valeur):
        faux["volume"] = int(valeur)
        return True

    son = SonDuMac(journal, lire=lambda: faux["volume"], regler=regler, fichier=None)
    son.faux = faux
    return son
