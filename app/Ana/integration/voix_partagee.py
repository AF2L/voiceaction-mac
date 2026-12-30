"""La voix d'Ana, dans VoiceAction : la MÊME interface que `chef/voix.py` (classe Voix), mais elle parle par le service
de voix unique de l'app (D38 : « VoiceAction et Ana ne sont qu'une seule application », fusion du 06/12/2026) au lieu
de charger Pocket TTS une seconde fois (≈ 2,4 Go de moins). Le code d'Ana (`chef/`) reste celui de son projet, à
l'identique : `lancer_ana.py` installe cette classe à la place de `voix` avant de lancer `chef/lia.py`.

Ce qu'Ana attend de sa voix (voix.py, lu le 06/12) et qui est rendu ici :
- `dire(phrase)` met en file (chiffres en lettres par SA règle `nombres`) ; une seule phrase à la fois ;
- `premier_son` (instant du premier son du tour), `dit`, `derniere`, `ecran.parle(...)` au premier son puis avec la
  durée et le volume toutes les 50 ms, `avant_de_parler()` avant chaque phrase ;
- `occupee()`, `s_entend()` (sa voix sort encore : le micro est ignoré, sauf pendant le silence final), `attendre()` ;
- `taux`, `modele.generate_audio(etat, texte)` et `etat` pour la réponse au téléphone (parole.py) ;
- `vers_fichier` (essais) : rien n'est joué, les sons sont gardés et `enregistrer(chemin)` les écrit.
Sans service de voix, Ana ne démarre pas (pas de voix de secours, D38) : VoiceAction le lance avant elle.
"""
import json
import queue
import sys
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

import nombres
import reglages

DOSSIER_VOIX = Path.home() / "Library" / "Application Support" / "VoiceAction" / "voix"


class VoixIndisponible(RuntimeError):
    pass


class Service:
    """Le service de voix de VoiceAction : son adresse (etat.json) et son jeton, écrits par VoiceAction (0600)."""

    def __init__(self, dossier=DOSSIER_VOIX):
        self.dossier = dossier
        self._lire()

    def _lire(self):
        try:
            etat = json.loads((self.dossier / "etat.json").read_text(encoding="utf-8"))
            self.port = int(etat["port"])
            self.jeton = (self.dossier / "jeton").read_text(encoding="utf-8").strip()
        except (OSError, ValueError, KeyError) as erreur:
            raise VoixIndisponible(f"la voix de VoiceAction n'est pas lancée ({erreur})") from erreur

    def _envoyer(self, chemin, corps, delai):
        donnees = None if corps is None else json.dumps(corps).encode()
        requete = urllib.request.Request(f"http://127.0.0.1:{self.port}{chemin}", data=donnees,
                                         headers={"X-Jeton": self.jeton, "Content-Type": "application/json"})
        return urllib.request.urlopen(requete, timeout=delai)   # noqa: S310 (127.0.0.1 seulement)

    def demande(self, chemin, corps=None, delai=30):
        """Relecture du 07/12 : la voix de l'app peut redémarrer (nouvelle adresse, nouveau jeton) pendant qu'Ana tourne ;
        sans réponse, ou refusée, Ana relit l'adresse et réessaie UNE fois, au lieu de rester muette pour de bon."""
        try:
            return self._envoyer(chemin, corps, delai)
        except urllib.error.HTTPError as erreur:
            if erreur.code != 403:
                raise
        except (urllib.error.URLError, ConnectionError, TimeoutError):
            pass
        self._lire()
        print(f"Voix de l'app : reconnectée (port {self.port}).", file=sys.stderr, flush=True)
        return self._envoyer(chemin, corps, delai)

    def sante(self):
        with self.demande("/sante", delai=5) as r:
            return json.loads(r.read())


class _Son:
    """Ce que rend `modele.generate_audio` de Pocket TTS : un objet qui a `.numpy()`."""

    def __init__(self, tableau):
        self._tableau = tableau

    def numpy(self):
        return self._tableau


class _Modele:
    """Pour parole.py (la réponse au téléphone) : `generate_audio(etat, texte)` fabrique le son par le service."""

    def __init__(self, service, taux):
        self.service, self.sample_rate = service, taux

    def generate_audio(self, etat, texte):
        import numpy as np
        with self.service.demande("/fabriquer", {"texte": texte}, delai=120) as r:
            return _Son(np.frombuffer(r.read(), dtype=np.float32).copy())


class Voix:
    def __init__(self, vers_fichier=False, service=None):
        self.service = service or Service()
        sante = self.service.sante()
        if not sante.get("pret"):
            raise VoixIndisponible("la voix de VoiceAction n'est pas prête (lecteur de son absent ?)")
        self.taux = int(sante.get("taux") or 24000)
        self.modele = _Modele(self.service, self.taux)
        self.etat = None
        self.vers_fichier = vers_fichier
        self.morceaux = []
        self.file = queue.Queue()
        self.premier_son = None
        self.ecran = None
        self.dit = []
        self.derniere = ""
        self.avant_de_parler = None
        self._audible_jusqua = 0.0
        self._fil = threading.Thread(target=self._parler, daemon=True)
        self._fil.start()

    def nouveau_tour(self):
        self.premier_son = None

    def dire(self, phrase):
        phrase = nombres.pour_l_oreille(phrase)
        if phrase:
            self.dit.append(phrase)
            self.file.put(phrase)

    def _parler(self):
        while True:
            phrase = self.file.get()
            self.derniere = phrase
            self._audible_jusqua = float("inf")
            if self.avant_de_parler:
                try:
                    self.avant_de_parler()
                except Exception:  # noqa: BLE001 - une panne du réglage du son ne la rend pas muette
                    pass
            try:
                texte = nombres.prononcer(phrase)
                if self.vers_fichier:
                    self._vers_fichier(phrase, texte)
                else:
                    self._a_voix_haute(phrase, texte)
            except Exception as erreur:  # noqa: BLE001 - une voix injoignable perd la phrase, pas l'assistant
                self._audible_jusqua = 0.0
                print(f"Voix : phrase perdue ({erreur})", file=sys.stderr, flush=True)
            finally:
                self.file.task_done()

    def _a_voix_haute(self, phrase, texte):
        corps = {"texte": texte, "brut": True}
        if reglages.SORTIE_SON is not None:
            corps["sortie"] = reglages.SORTIE_SON
        debut = None
        # + 60 s : la voix de l'app peut retenir la phrase pendant qu'elle écoute le « oui » d'Alex
        with self.service.demande("/flux", corps, delai=90 + 0.15 * len(texte)) as flux:
            for ligne in flux:
                evt = json.loads(ligne)
                if evt.get("evt") == "premier":
                    if self.premier_son is None:
                        self.premier_son = time.perf_counter()
                    if self.ecran:
                        debut = time.time() + reglages.LATENCE_SORTIE
                        self.ecran.parle(phrase, debut=debut)
                elif evt.get("evt") == "fabrique":
                    if debut is not None and self.ecran:
                        self.ecran.parle(phrase, secondes=evt.get("secondes", 0), debut=debut, niveaux=evt.get("niveaux", []), corrige=True)
                    # sa voix s'entend jusqu'à la fin de la lecture, moins le silence qu'elle laisse après son dernier mot
                    self._audible_jusqua = (time.monotonic() + reglages.LATENCE_SORTIE + float(evt.get("reste_a_jouer", 0))
                                            - float(evt.get("silence_final", 0)) + 0.05)
                elif evt.get("evt") == "fini":
                    break

    def _vers_fichier(self, phrase, texte):
        import numpy as np
        son = self.modele.generate_audio(None, texte).numpy()
        if self.premier_son is None:
            self.premier_son = time.perf_counter()
        self.morceaux.append(son)
        self.morceaux.append(np.zeros(int(0.25 * self.taux), dtype=np.float32))

    def occupee(self):
        return self.file.unfinished_tasks > 0

    def s_entend(self):
        en_cours = self.file.unfinished_tasks
        return en_cours > 1 or (en_cours > 0 and time.monotonic() < self._audible_jusqua)

    def attendre(self):
        self.file.join()

    def enregistrer(self, chemin):
        import numpy as np
        import scipy.io.wavfile as wavfile
        son = np.concatenate(self.morceaux) if self.morceaux else np.zeros(1, dtype=np.float32)
        wavfile.write(chemin, self.taux, son)

    def fermer(self):
        self.attendre()
