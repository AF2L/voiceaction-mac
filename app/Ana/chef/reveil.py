"""Le mot de réveil sur le Mac (2026-12-01) : dire « Ana, … » suffit, sans appuyer sur Entrée.
(Elle s'appelait Lia jusqu'au 2026-12-01 ; Alex : « elle s'appelle Ana, mot de réveil Ana ».)

Demande d'Alex : « mettre un mot de réveil sur le Mac pour tester ça sans bouton ».
Comment : le micro écoute en continu (ffmpeg, son brut 16 kHz mono) ; un détecteur de parole découpe chaque phrase (le
son monte au-dessus du bruit de la pièce, puis 0,8 s de silence) ; chaque phrase est transcrite par notre Whisper, sur
le Mac ; seule une phrase qui commence par « Ana » est gardée, et la suite est la demande. « Ana » seul : elle écoute,
et la phrase suivante (dans les 8 secondes) est la demande.
Ce qui ne commence pas par « Ana » est oublié aussitôt : ni gardé, ni envoyé au cerveau ; le journal n'en note que la
durée, le volume et l'issue (jamais le texte), pour comprendre une phrase pas entendue. Rien ne
sort du Mac. Pendant qu'elle parle, le micro est ignoré : elle ne se réveille pas en s'entendant.
Limites, dites telles quelles : une télé ou une conversation qui commence par « Anna » peut la réveiller (la voix n'est pas une
clé : le garde-fou ne change pas, rien d'engageant sans Face ID) ; chaque phrase dite dans la pièce est transcrite sur
le Mac (un peu de processeur). Ce n'est pas un vrai détecteur de mot de réveil (openWakeWord, microWakeWord) : celui de
l'Echo viendra avec TECHO5 (étape 6.11 du suivi).
"""
import array
import math
import queue
import re
import subprocess
import tempfile
import threading
import time
import wave
from pathlib import Path

TAUX = 16000
TRAME = 320                 # 20 ms
PAROLE_MIN = 0.012          # volume (RMS, de 0 à 1) sous lequel ce n'est jamais de la parole
FOIS_LE_BRUIT = 3.0         # la parole : au moins trois fois le bruit de la pièce
DEBUT_TRAMES = 3            # 60 ms de parole pour commencer une phrase
FIN_SILENCE = 0.8           # secondes de silence qui finissent une phrase
AVANT = 0.3                 # secondes gardées avant le début (le début du mot)
PHRASE_MIN, PHRASE_MAX = 0.4, 12.0
# Quand elle attend une réponse (elle vient de poser une question, ou d'entendre « Ana » seul), un « oui » très bref
# compte aussi : tout ce qui a commencé (AVANT + 60 ms). Mesuré le 2026-12-02 : le « Oui. » de la voix d'essai durait
# 0,40 s, pile la limite, et il était jeté une fois sur deux (« trop_court ») après « … Je retiens ? ».
PHRASE_MIN_REPONSE = 0.36
# Un son qui ne s'arrête pas (musique, télé) : au bout de PHRASE_MAX, il devient le bruit de la pièce pendant au moins
# TENUE secondes ; seule une voix bien plus forte que lui commence alors une phrase. Une voix qui parle longtemps
# n'est pas prise pour de la musique : elle a des creux entre les mots (CREUX_VOIX de ses trames, au moins). Avant (2026-12-01), la musique
# était découpée en morceaux de 15 s, tous transcrits : l'écoute travaillait sans arrêt et « Ana » n'était pas trouvée.
TENUE = 20.0
CREUX_VOIX = 0.10
ATTENTE_DEMANDE = 10.0      # « Ana » seul : une phrase commencée dans ce délai (compté depuis son petit son) est la demande
APRES_SA_VOIX = 0.5         # secondes sans début de phrase après qu'elle a fini de parler (l'écho de sa voix dans la pièce)
# Après une QUESTION d'Ana, cette marge est plus courte, et le son capté pendant la marge est gardé en réserve : un « oui »
# dit aussitôt n'est plus perdu. Mesuré le 2026-12-02 : sa voix laisse 0,37 à 0,59 s de silence après son dernier mot,
# et le micro restait ignoré jusqu'à la fermeture du lecteur, puis 0,5 s de marge : elle était sourde environ une
# seconde après avoir fini de parler, et un « oui » (0,4 s) dit dans cet intervalle disparaissait sans trace. Depuis,
# le micro n'est ignoré que tant que sa voix s'entend (voix.s_entend). À 16 h 16, après « … Je retiens ? », aucun
# « oui » d'Alex n'est arrivé (cause probable, pas prouvée : le son de la pièce n'est jamais gardé).
APRES_UNE_QUESTION = 0.3
DUREE_SIGNAL = 0.4          # le petit son joué quand elle entend « Ana » seul : elle n'écoute pas pendant ce temps
SUITE = 8.0                 # après une QUESTION d'Ana : la réponse d'Alex, commencée dans ce délai, se passe de « Ana »
CITATION = re.compile(r"«[^»]*»")


def attend_une_reponse(reponse):
    """Ana vient-elle de poser une question à Alex (« Dans Firefox ou dans Chrome ? », « Tu veux que je confie ça à
    Claude : « … » ? Dis oui… ») ? Les mots qu'elle cite entre guillemets ne comptent pas.
    Décision d'Alex du 2026-12-02 : « Ana » à chaque fois, sauf pour répondre à une question qu'elle vient de poser.
    La veille, la suite s'ouvrait après chaque réponse ; le 2 décembre à 12 h 17, elle a pris cinq phrases qu'Alex
    dictait à Claude pour des demandes, et l'une a lancé une recherche sur YouTube."""
    return "?" in CITATION.sub("", str(reponse or ""))
# « Ana » en tête de phrase, avec un « dis », « hey » ou « ok » devant si on veut. Mesuré avec la voix d'essai le
# 2026-12-01 (Whisper avec « Ana » dans son vocabulaire) : « Ana, … » est écrit « Anna, … » 8 fois sur 8, parfois sans
# virgule (« Anna met de la musique. ») ; « Dis Ana » devient « Dit Anna », « Dizana » ou « Diana ».
NOMS = r"(?:ana|anna|annah|hannah|hana)"
# Ce qu'on dit avant son nom (« Salut Ana, ça va ? » : le 2026-12-01, Alex l'a dit et rien ne s'est passé).
AVANT_LE_NOM = r"(?:hey|hé|he|eh|dis|dit|ok|oh|ô|salut|bonjour|bonsoir|coucou|allô|allo|écoute|yo)"
DIS_ANA = r"(?:diana|dizana|disana)"
REVEIL = re.compile(r"^\s*(?:(?:" + AVANT_LE_NOM + r"[\s,!-]+)?" + NOMS + "|" + DIS_ANA + r")\b[\s,.!?:;…-]*",
                    re.IGNORECASE)


# Le mot dit seul, toute la phrase à lui seul (« Anna ? », « Anna. » : 4 fois sur 4 avec la voix d'essai) : elle écoute,
# et la phrase suivante est la demande.
NOM_SEUL = re.compile(r"^\s*(?:(?:" + AVANT_LE_NOM + r"[\s,!-]+)?" + NOMS + "|" + DIS_ANA + r")\s*[.!?…]*\s*$",
                      re.IGNORECASE)


# Son nom quand on s'adresse à elle, ailleurs qu'en tête (2026-12-01, Alex : « je dis Ana et ça ne marche pas ») :
# - au plus deux mots avant, et une ponctuation juste après (« Dis-moi Anna, quelle heure est-il ? ») ;
# - à la fin, après une virgule (« Quelle heure est-il, Anna ? »).
# Sans ponctuation, son nom est celui de quelqu'un dont on parle (« J'ai vu Anna hier ») : rien.
VOCATIF_DEBUT = re.compile(r"^\s*(?:[^\s,.!?…]+[\s,'’-]+){1,2}" + NOMS + r"\s*[,!?.:…]+\s*", re.IGNORECASE)
VOCATIF_FIN = re.compile(r",\s*" + NOMS + r"\s*[.!?…]*\s*$", re.IGNORECASE)
NOM_QUELQUE_PART = re.compile(r"\b" + NOMS + r"\b", re.IGNORECASE)


def _majuscule(t):
    return t[:1].upper() + t[1:] if t else ""


def demande_apres_le_mot(texte):
    """« Ana, quelle heure est-il ? » → « Quelle heure est-il ? » ; « Dis-moi Ana, … » et « …, Ana ? » aussi ;
    « Ana. » → « » ; sans elle → None."""
    texte = texte or ""
    if NOM_SEUL.match(texte):
        return ""
    m = REVEIL.match(texte) or VOCATIF_DEBUT.match(texte)
    if m:
        return _majuscule(texte[m.end():].strip())
    m = VOCATIF_FIN.search(texte)
    if m:
        avant = texte[:m.start()].strip()
        fin = texte.rstrip()[-1:] if texte.rstrip()[-1:] in "?!" else ""
        return _majuscule(avant + (" " + fin if fin else "")) if avant else ""
    return None


class Reveil:
    def __init__(self, transcrire, sur_demande, sur_reveil=lambda: None, muet=lambda: False, journal=None,
                 hallucination=lambda t: False, signal=None, horloge=None, marge=None):
        """transcrire(chemin wav) → texte ; sur_demande(texte, fin_de_parole) ; sur_reveil() : « Ana » seul ;
        muet() : vrai pendant que sa voix s'entend (le micro est alors ignoré) ; signal() : joue le petit son qui dit
        « je t'écoute » après « Ana » seul (aucun dans les essais) ; horloge() : l'heure, pour les essais ;
        marge() : les secondes sans début de phrase après sa voix (plus courte quand elle finit par une question)."""
        self.transcrire, self.sur_demande, self.sur_reveil = transcrire, sur_demande, sur_reveil
        self.muet, self.journal, self.hallucination = muet, journal, hallucination
        self.signal, self.horloge, self.marge = signal, horloge or time.monotonic, marge
        self.signal_joue = False  # le petit son a-t-il été joué au dernier « Ana » seul ?
        self.file: queue.Queue = queue.Queue()
        self._dossier = Path(tempfile.mkdtemp(prefix="lia-reveil-"))
        self._processus = None
        self._micro = None
        self.actif = True  # faux : micro coupé (bouton du menu), rien n'est écouté
        self._arret = threading.Event()
        self._attend_demande_jusqua = 0.0
        self._sourde_jusqua = 0.0      # son petit son joue : rien n'est écouté ni gardé
        self._apres_voix_jusqua = 0.0  # l'écho de sa voix : aucune phrase ne commence, mais le son est gardé en réserve
        self._remettre_a_zero()
        threading.Thread(target=self._traiter, daemon=True).start()

    # ─── le son : découper les phrases ───
    def _remettre_a_zero(self):
        self._bruit = 0.004
        self._tenue = 0          # trames pendant lesquelles le bruit appris ne redescend pas
        self._rms_phrase: list[float] = []
        self._avant: list[bytes] = []
        self._phrase: list[bytes] = []
        self._parle = 0
        self._silence = 0.0
        self._en_phrase = False

    def ecouter_la_suite(self, secondes=SUITE):
        """Elle vient de poser une question (voir attend_une_reponse) : la phrase suivante, commencée dans « secondes »,
        est la réponse d'Alex, sans redire « Ana ». Sa voix vient de finir : la marge d'écho est raccourcie, pour
        qu'un « oui » dit aussitôt soit entendu (voir APRES_UNE_QUESTION)."""
        maintenant = self.horloge()
        self._attend_demande_jusqua = maintenant + secondes
        self._apres_voix_jusqua = min(self._apres_voix_jusqua, maintenant + APRES_UNE_QUESTION)

    def taire(self, secondes):
        """Ne rien écouter pendant « secondes » (le petit son qu'elle joue quand elle entend son nom)."""
        self._sourde_jusqua = max(self._sourde_jusqua, self.horloge() + secondes)

    def parle_deja(self):
        """Alex a-t-il déjà commencé sa demande (ou l'a-t-il déjà finie) pendant qu'on reconnaissait son « Ana » ?"""
        return self._en_phrase or self._parle > 0 or not self.file.empty()

    def nourrir(self, octets: bytes, maintenant=None):
        """Du son brut (16 bits, 16 kHz, mono), par trames de 20 ms. Le micro, ou un fichier pour les essais."""
        maintenant = maintenant or self.horloge()
        if not self.actif:
            return
        elle_parle = self.muet()
        if elle_parle:
            self._apres_voix_jusqua = maintenant + (self.marge() if self.marge else APRES_SA_VOIX)
        if elle_parle or maintenant < self._sourde_jusqua:  # elle parle, ou son petit son joue : on ne s'écoute pas
            self._en_phrase, self._phrase, self._avant, self._parle = False, [], [], 0
            return
        if maintenant < self._apres_voix_jusqua:
            # L'écho de sa voix dans la pièce : aucune phrase ne commence ici. Mais le son est gardé en réserve (AVANT) :
            # une réponse d'Alex commencée pendant la marge, et qui continue après, garde son début.
            self._en_phrase, self._phrase, self._parle = False, [], 0
            for i in range(0, len(octets) - 2 * TRAME + 1, 2 * TRAME):
                self._avant = (self._avant + [octets[i:i + 2 * TRAME]])[-int(AVANT * TAUX / TRAME):]
            return
        for i in range(0, len(octets) - 2 * TRAME + 1, 2 * TRAME):
            self._trame(octets[i:i + 2 * TRAME])

    def _trame(self, t: bytes):
        ech = array.array("h", t)
        rms = math.sqrt(sum(x * x for x in ech) / len(ech)) / 32768 if ech else 0.0
        parole = rms > max(PAROLE_MIN, self._bruit * FOIS_LE_BRUIT)
        if self._tenue:
            self._tenue -= 1
        if not self._en_phrase:
            if not parole and (not self._tenue or rms > self._bruit):
                self._bruit = 0.98 * self._bruit + 0.02 * rms  # le bruit de la pièce, appris doucement
            self._avant = (self._avant + [t])[-int(AVANT * TAUX / TRAME):]
            self._parle = self._parle + 1 if parole else 0
            if self._parle >= DEBUT_TRAMES:
                self._en_phrase, self._phrase, self._silence, self._rms_phrase = True, list(self._avant), 0.0, []
                self._debut_phrase = self.horloge()  # pour savoir si elle a commencé dans le délai après « Ana »
            return
        self._phrase.append(t)
        self._rms_phrase.append(rms)
        self._silence = 0.0 if parole else self._silence + TRAME / TAUX
        duree = len(self._phrase) * TRAME / TAUX
        if self._silence >= FIN_SILENCE or duree >= PHRASE_MAX:
            seuil = max(PAROLE_MIN, self._bruit * FOIS_LE_BRUIT)
            creux = sum(r <= seuil for r in self._rms_phrase) / max(1, len(self._rms_phrase))
            mesure = {"secondes": round(duree - self._silence, 2), "niveau": round(max(self._rms_phrase or [0.0]), 4),
                      "bruit": round(self._bruit, 4)}
            if duree >= PHRASE_MAX and self._rms_phrase and creux < CREUX_VOIX:  # un son continu : le bruit de la pièce
                self._bruit = max(self._bruit, sorted(self._rms_phrase)[len(self._rms_phrase) // 2])
                self._tenue = int(TENUE * TAUX / TRAME)
                mesure["son_continu"] = True
            attendue = getattr(self, "_debut_phrase", 0.0) < self._attend_demande_jusqua  # commencée dans le délai
            if duree - self._silence >= (PHRASE_MIN_REPONSE if attendue else PHRASE_MIN) - 1e-9:
                self.file.put((b"".join(self._phrase), time.perf_counter(), getattr(self, "_debut_phrase", self.horloge()),
                               mesure))
            else:
                self._noter("trop_court", mesure)
            self._en_phrase, self._phrase, self._avant, self._parle = False, [], [], 0

    # ─── les phrases : transcrire, garder seulement « Ana, … » ───
    def _traiter(self):
        while not self._arret.is_set():
            try:
                son, fin, debut, mesure = self.file.get(timeout=0.5)
            except queue.Empty:
                continue
            try:
                self._noter(self._une_phrase(son, fin, debut), mesure)
            except Exception as e:  # noqa: BLE001 - une phrase ratée n'arrête pas l'écoute
                if self.journal:
                    self.journal.ecrire("reveil_erreur", erreur=str(e))
            finally:
                self.file.task_done()

    def _noter(self, issue, mesure):
        """Ce que l'écoute a fait de chaque phrase captée : sa durée, son volume, le bruit de la pièce, et l'issue —
        jamais le texte d'une phrase qui n'était pas pour elle (2026-12-01 : « elle n'a plus entendu ma question »,
        et rien ne permettait de savoir pourquoi)."""
        if self.journal and issue:
            self.journal.ecrire("reveil_ecoute", **(issue if isinstance(issue, dict) else {"issue": issue}), **mesure)

    def _une_phrase(self, son, fin, debut=None):
        chemin = self._dossier / "phrase.wav"
        with wave.open(str(chemin), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(TAUX)
            w.writeframes(son)
        try:
            texte = self.transcrire(chemin)
        finally:
            chemin.unlink(missing_ok=True)  # le son de la pièce n'est jamais gardé
        if not texte or not re.search(r"[^\W\d_]", texte):
            return "rien_compris"
        if self.hallucination(texte):
            return "invente"
        demande = demande_apres_le_mot(texte)
        if demande is None:
            # après « Ana » seul : une phrase COMMENCÉE dans le délai est la demande, même finie et transcrite plus tard
            # (le 2026-12-01, la question d'Alex, longue, était transcrite après les 8 s, et oubliée)
            if (debut if debut is not None else self.horloge()) < self._attend_demande_jusqua:
                self._attend_demande_jusqua = 0.0
                if self.journal:
                    self.journal.ecrire("reveil_demande", entendu=texte, apres_le_mot=True)
                self.sur_demande(texte, fin)
                return "demande_apres_le_nom"
            # oublié : ni gardé, ni écrit ; seulement sa durée, son volume, son nombre de mots, et si son nom y était
            return {"issue": "pas_pour_elle", "mots": len(texte.split()),
                    "nom_dedans": bool(NOM_QUELQUE_PART.search(texte))}
        if demande:
            if self.journal:
                self.journal.ecrire("reveil_demande", entendu=texte)
            self.sur_demande(demande, fin)
            return "demande"
        else:
            # Le petit son dit « je t'écoute », et elle n'écoute pas pendant qu'il joue. Si Alex a déjà commencé sa
            # demande (il n'a pas attendu le son), rien n'est joué : le son couvrirait sa phrase, et elle en perdrait
            # le début. Le 2026-12-02 à 16 h 20, « reprends la vidéo », dit une seconde après « Ana », a été capté
            # 0,72 s seulement et entendu « On reprend la vidéo. » : la musique est repartie au lieu de la vidéo.
            deja = self.parle_deja()
            if self.journal:
                self.journal.ecrire("reveil_seul", entendu=texte, **({"parle_deja": True} if deja else {}))
            self._attend_demande_jusqua = self.horloge() + ATTENTE_DEMANDE  # pendant son signal aussi
            self.signal_joue = False
            if self.signal and not deja:
                self.signal_joue = True
                self.taire(DUREE_SIGNAL)
                self.signal()
            self.sur_reveil()
            self._attend_demande_jusqua = self.horloge() + ATTENTE_DEMANDE  # puis le délai entier
            return "nom_seul"

    def attendre(self):
        """Pour les essais : attend que toutes les phrases découpées soient traitées."""
        self.file.join()

    # ─── le micro du Mac ───
    def demarrer(self, micro):
        self._micro = micro
        self._processus = subprocess.Popen(
            ["ffmpeg", "-loglevel", "error", "-f", "avfoundation", "-i", f":{micro}", "-ac", "1", "-ar", str(TAUX),
             "-f", "s16le", "-"], stdout=subprocess.PIPE, stdin=subprocess.DEVNULL)
        threading.Thread(target=self._lire_micro, daemon=True).start()

    def _lire_micro(self):
        flux = self._processus.stdout if self._processus else None
        if flux is None:
            return
        while not self._arret.is_set():
            octets = flux.read(2 * TRAME * 5)  # 100 ms
            if not octets:
                break
            self.nourrir(octets)

    def demarrer_flux(self, flux):
        """Pour les essais : le son brut (16 bits, 16 kHz, mono) arrive par un flux (l'entrée du programme), pas du micro."""
        def lire():
            while not self._arret.is_set():
                octets = flux.read(2 * TRAME * 5)
                if not octets:
                    break
                self.nourrir(octets)
        threading.Thread(target=lire, daemon=True).start()

    def couper(self):
        """Micro coupé (bouton du menu, 2026-12-01) : plus rien n'est écouté, et le micro du Mac est rendu (son voyant
        s'éteint) ; une phrase commencée est oubliée."""
        self.actif = False
        self._en_phrase, self._phrase, self._avant, self._parle = False, [], [], 0
        processus, self._processus = self._processus, None
        if processus:
            processus.terminate()
            try:
                processus.wait(timeout=5)
            except subprocess.TimeoutExpired:
                processus.kill()

    def reprendre(self):
        """Micro rallumé : l'écoute reprend (le micro du Mac est rouvert s'il avait été rendu)."""
        if self._micro is not None and self._processus is None and not self._arret.is_set():
            self.demarrer(self._micro)
        self.actif = True

    def arreter(self):
        self._arret.set()
        if self._processus:
            self._processus.terminate()
            try:
                self._processus.wait(timeout=5)
            except subprocess.TimeoutExpired:
                self._processus.kill()
