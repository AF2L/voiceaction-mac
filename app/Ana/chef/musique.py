"""La musique par Spotify sur le Mac (Spotify ajouté par Alex le 2026-11-29).

Spotify (1.3.11) se commande par AppleScript : lecture, pause, morceau suivant ou précédent, volume, morceau en
cours, et lecture d'une adresse Spotify exacte (« play track "spotify:track:…" », vérifié pour un titre, un
artiste et une playlist).
Pour passer d'un nom (« Måneskin », « Zitti e buoni ») à cette adresse, Lia utilise la recherche de l'app Spotify
elle-même : « spotify:search:… » ouvre la recherche dans l'app, sans la faire passer devant, puis le petit
programme outils/spotify/ax/liens lit les liens de la page par l'accessibilité du Mac (titre, artiste, et leur
adresse exacte). Aucune clé, aucun compte de développeur : Alex l'a refusé le 2026-11-29 (« c'est non »).
Il faut que le Mac soit déverrouillé : verrouillé, macOS ne montre aucune fenêtre.
« Comme Måneskin » : Deezer donne les artistes similaires sans clé ni compte (vérifié le 2026-11-29). Lia en
choisit un, puis le cherche dans Spotify. Ce qui part en ligne : le nom demandé, chez Deezer, rien d'autre.
Règle d'Alex : si Spotify est fermé, Lia l'ouvre elle-même.
Le Mac demande une fois l'autorisation de commander Spotify, pour le programme qui lance Lia (Terminal) : sans
elle, Lia le dit au lieu de faire semblant.
"""
import difflib
import json
import random
import re
import subprocess
import threading
import time
import unicodedata
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

import services

SPOTIFY = "com.spotify.client"
LIENS = Path(__file__).resolve().parents[1] / "outils" / "spotify" / "ax" / "liens"
ATTENTE_PAGE = 8  # secondes au plus pour que la recherche s'affiche dans Spotify (environ 2 s mesurées)
RESSEMBLANCE_MIN = 0.35  # en dessous, ce que Spotify montre n'a rien à voir avec la demande
PRIME_PREMIER = 0.12  # bonus du meilleur résultat selon Spotify, dans le choix artiste ou chanson
TITRE_SUR = 0.8  # en dessous, une chanson « titre de artiste » est recherchée aussi parmi les titres de l'artiste
ANGLAIS_SUR = 0.9  # un résultat trouvé par la forme anglaise doit lui ressembler au moins à ce point
ANGLAIS_SI = 0.95  # la forme anglaise n'est essayée que si le nom entendu n'a pas été trouvé presque tel quel :
# « corne » ressemblait à 0,83 au titre « Corners », assez pour passer, mais ce n'était pas Korn (2026-11-29)
# « Un morceau de X », « la chanson de X » : X est un artiste. Le cerveau avait cherché « morceau de corne » (2026-11-29).
NOM_SEUL = re.compile(r"^(?:(?:un|une|le|la|les|des|du|de la)\s+)?(?:morceaux?|chansons?|titres?|sons?|musiques?|groupe|"
                      r"artiste|chanteu\w+)\s+(?:de|d['’]|du|des)\s*", re.IGNORECASE)
PAS = 15  # points de volume par « plus fort » ou « moins fort »
NOM_MAX = 60  # un nom venu d'internet est coupé : c'est une donnée, pas un texte à dire en entier
RECHERCHES = ("jouer_artiste", "jouer_chanson", "jouer_similaire", "rechercher")
# « Comme X » ne vaut que si la phrase d'Alex le dit : juste après « un artiste comme Måneskin », le cerveau avait
# aussi pris « Joue Måneskin » pour un artiste proche (2026-11-29). Le code vérifie la forme de la phrase.
MOTS_SIMILAIRE = re.compile(r"\b(comme|style|genre|proches?|ressembl\w*|similaires?|dans la veine|du meme)\b")
# Ce qui suit « comme » dans la phrase d'Alex est le nom voulu. Le cerveau avait cherché « Måneskin dernière chanson »
# pour « Mets un artiste comme Måneskin » (2026-11-29).
NOM_APRES_COMME = re.compile(r"\b(?:comme|style d[e'’]|genre d[e'’]|proches? d[e'’]|ressembl\w* [aà]|similaires? [aà]|"
                             r"dans la veine d[e'’])\s*([^?.!,;]{2,40})", re.IGNORECASE)
MOTS_CHANSON = re.compile(r"\b(chansons?|titres?|morceaux?|sons?)\b")
VERROUILLE = ("Le Mac est verrouillé : je ne peux pas chercher dans Spotify tant qu'il l'est. Déverrouille-le, puis "
              "redemande-moi.")


class PanneSpotify(Exception):
    pass


def _osa(script):
    r = subprocess.run(["osascript", "-e", script], capture_output=True, text=True, timeout=15)
    return r.returncode, (r.stdout or r.stderr).strip()


def _ouvert():
    return _osa(f'application id "{SPOTIFY}" is running')[1] == "true"


def _devant():
    code, ident = _osa('tell application "System Events" to get bundle identifier of first application process '
                       'whose frontmost is true')
    return ident if code == 0 else ""


def _remettre_devant(ident, encore=True):
    if ident and ident != SPOTIFY and re.fullmatch(r"[\w.-]+", ident):
        _osa(f'tell application "System Events" to set frontmost of first application process whose bundle '
             f'identifier is "{ident}" to true')
        if encore:
            # Spotify repasse parfois devant un instant plus tard, surtout quand le Mac est chargé (vu le
            # 2026-12-01 : Firefox avant, Spotify après) : on regarde encore une fois, deux secondes après.
            def revoir():
                if _devant() == SPOTIFY:
                    _remettre_devant(ident, encore=False)
            threading.Timer(2.0, revoir).start()  # pas « daemon » : il doit finir même si Ana s'arrête juste après


def _pour_l_oreille(nom):
    """« ZITTI E BUONI » se dit « Zitti e buoni » : en capitales, la voix risquerait d'épeler."""
    return nom.capitalize() if nom.isupper() and len(nom) > 3 else nom


def avec_artiste_dit(texte, phrase):
    """« Joue Ziti et Boenny de Måneskin » : le cerveau avait cherché « Ziti et Boenny » seul, et Spotify a trouvé
    « CK CK » de Benny (2026-11-29). Si la phrase d'Alex nomme l'artiste juste après le titre, on le remet."""
    i = phrase.lower().find(texte.lower())
    if not texte or i < 0:
        return texte
    suite = re.match(r"\s*(?:de|d['’]|par)\s*([^?.!,;]{2,40})", phrase[i + len(texte):], re.IGNORECASE)
    return f"{texte} de {suite.group(1).strip()}" if suite else texte


def _de(nom):
    """« d'Angèle », « de Måneskin » : pour l'oreille."""
    return f"d'{nom}" if _simple(nom)[:1] in tuple("aeiouyh") else f"de {nom}"


# « Mets un morceau de corne » : le nom est dans la phrase d'Alex. Le cerveau avait cherché « classique instruments
# à vent » (la corne, l'instrument), ou repris la musique sans rien chercher (2026-11-29, 21 h 49 et 21 h 51).
NOM_DANS_LA_PHRASE = re.compile(r"\b(?:un|une|des|du|le|la)\s+(?:morceaux?|chansons?|titres?|sons?)\s+(?:de|d['’]|du|des)\s*"
                                r"([^?.!,;]{2,40})", re.IGNORECASE)


def nom_dans_la_phrase(phrase):
    """Le nom dit après « un morceau de », « une chanson de »… dans la phrase d'Alex, ou \"\"."""
    m = NOM_DANS_LA_PHRASE.search(phrase or "")
    nom = m.group(1).strip() if m else ""
    return "" if _simple(nom) in ("", "musique", "la musique") else nom


def forme_anglaise(texte):
    """L'écoute écrit en français les noms anglais qui sonnent pareil : « Korn » devient « corne » (2026-11-29).
    Rend l'orthographe anglaise probable : c dur et qu en k, puis e muet final retiré dans ces mots-là seulement
    (« Angèle » ne devient pas « Angèl », essai inutile de 3 s). Rend le texte tel quel sinon."""
    mots = []
    for mot in texte.split():
        m = re.sub(r"qu", "k", mot, flags=re.IGNORECASE)
        m = re.sub(r"c(?=[aoulr])", "k", m)
        m = re.sub(r"C(?=[aoulrAOULR])", "K", m)
        if m != mot and len(m) > 3 and m[-1] in "eE" and m[-2].lower() not in "aeiouy":
            m = m[:-1]
        mots.append(m)
    return " ".join(mots)


def _json(url, delai=10):
    req = urllib.request.Request(url, headers={"User-Agent": "Lia (assistant d'Alex)"})
    with urllib.request.urlopen(req, timeout=delai) as r:
        return json.load(r)


def _nom(texte):
    return " ".join(str(texte).split())[:NOM_MAX]


def _simple(t):
    t = unicodedata.normalize("NFD", str(t).lower())
    return " ".join("".join(c for c in t if unicodedata.category(c) != "Mn" and (c.isalnum() or c == " ")).split())


def _ressemblance(a, b):
    return difflib.SequenceMatcher(None, _simple(a), _simple(b)).ratio()


def ressemblance_titre(texte, morceau):
    """« Zitti e buoni », « Zitti e buoni Måneskin » ou « Zitti e buoni de Måneskin » : la meilleure des trois."""
    return max(_ressemblance(texte, morceau["nom"]), _ressemblance(texte, f"{morceau['nom']} {morceau['artiste']}"),
               _ressemblance(texte, f"{morceau['nom']} de {morceau['artiste']}"))


def similaires(nom, combien=5):
    """Les artistes proches de « nom », par Deezer (sans clé). Rend (nom trouvé, [noms proches]) ou (None, [])."""
    q = urllib.parse.quote(nom)
    trouve = _json(f"https://api.deezer.com/search/artist?q={q}&limit=1").get("data") or []
    if not trouve:
        return None, []
    proches = _json(f"https://api.deezer.com/artist/{trouve[0]['id']}/related?limit=10").get("data") or []
    noms = [_nom(a["name"]) for a in proches if _nom(a["name"]).casefold() != _nom(trouve[0]["name"]).casefold()]
    return _nom(trouve[0]["name"]), noms[:combien]


def lire_page():
    """Les liens de la fenêtre de Spotify (titres, artistes, albums, playlists), dans l'ordre de la page."""
    if not LIENS.exists():
        raise PanneSpotify("le lecteur outils/spotify/ax/liens manque (fabriquer.sh)")
    r = subprocess.run([str(LIENS)], capture_output=True, text=True, timeout=15)
    if r.returncode != 0:
        raise PanneSpotify(f"lecteur de Spotify : {(r.stdout + r.stderr).strip()[:120]}")
    return [json.loads(ligne) for ligne in r.stdout.splitlines() if ligne.startswith("{")]


def lire_page_eveillee(journal=None):
    """Comme lire_page, mais réveille Spotify si sa page est vide. Au bout d'un moment sans lecture, Spotify coupe
    son accessibilité : la fenêtre affichait la recherche, mais le lecteur ne voyait plus aucun lien (2026-11-29,
    21 h 25). Ce qui la rouvre (vu aussi par VoiceAction) : mettre Spotify devant, puis relire après un temps."""
    liens = lire_page()
    if liens:
        return liens
    _osa(f'tell application id "{SPOTIFY}" to activate')
    for essai in range(1, 5):
        time.sleep(1.5)
        liens = lire_page()
        if liens:
            break
    if journal:
        journal.ecrire("spotify_reveille", reussi=bool(liens), lectures=essai)
    return liens


def resultats(liens):
    """Titres (avec leurs artistes, les liens qui suivent) et artistes de la page. Rend (titres, artistes)."""
    titres, artistes, vus = [], [], set()
    for i, lien in enumerate(liens):
        if lien["sorte"] == "track":
            noms = []
            for suivant in liens[i + 1:i + 4]:
                if suivant["sorte"] != "artist":
                    break
                noms.append(suivant["texte"])
            titres.append({"adresse": f"spotify:track:{lien['id']}", "nom": _nom(lien["texte"]),
                           "artiste": _nom(", ".join(noms[:2]))})
        elif lien["sorte"] == "artist" and lien["id"] not in vus:
            vus.add(lien["id"])
            artistes.append({"adresse": f"spotify:artist:{lien['id']}", "nom": _nom(lien["texte"]),
                             "artiste": _nom(lien["texte"])})
    return titres, artistes


def debut_des_resultats(liens):
    """La page commence par la barre de lecture : un album (le morceau en cours), puis ses artistes, chacun une fois.
    Le premier lien qui n'en fait pas partie (un artiste déjà vu, ou autre chose) ouvre les résultats."""
    if not liens or liens[0]["sorte"] != "album":
        return 0
    i, vus = 1, set()
    while i < len(liens) and liens[i]["sorte"] == "artist" and liens[i]["id"] not in vus:
        vus.add(liens[i]["id"])
        i += 1
    return i


def premier_resultat(liens):
    """L'adresse du meilleur résultat selon Spotify (premier titre ou artiste après la barre de lecture), ou "".
    Pour « Jumé Moneskin » (« du Måneskin » mal entendu), c'était Måneskin, alors que la ressemblance des noms
    seule avait choisi « Jump » de Caneschi (2026-11-29)."""
    for lien in liens[debut_des_resultats(liens):]:
        if lien["sorte"] in ("track", "artist"):
            return f"spotify:{lien['sorte']}:{lien['id']}"
    return ""


def artistes_en_cours(liens):
    """Les artistes du morceau en cours, lus en tête de page (barre de lecture : un album, puis ses artistes).
    AppleScript ne donne que le premier : pour « Fever » de Dua Lipa et Angèle, il ne disait que Dua Lipa."""
    debut = next((i for i, lien in enumerate(liens) if lien["sorte"] == "album"), None)
    if debut is None:
        return set()
    noms = set()
    for lien in liens[debut + 1:]:
        if lien["sorte"] != "artist":
            break
        noms.add(lien["id"])
    return noms


class PageSpotify:
    """La recherche de l'app Spotify, lue dans sa fenêtre."""

    def __init__(self, journal=None):
        self.titres, self.artistes, self.premier = [], [], ""
        self.journal = journal

    def charger(self, texte):
        """Lance la recherche dans l'app et attend que la nouvelle page soit affichée et stable. Rend la durée."""
        avant = {lien["id"] for lien in lire_page_eveillee(self.journal) if lien["sorte"] == "track"}
        subprocess.run(["open", "-g", "spotify:search:" + urllib.parse.quote(texte)], capture_output=True)
        debut, precedent, liens = time.time(), None, []
        while time.time() - debut < ATTENTE_PAGE:
            time.sleep(0.6)
            liens = lire_page()
            ids = [lien["id"] for lien in liens if lien["sorte"] == "track"]
            # Nouvelle page, identique sur deux lectures ; ou même page qu'avant (même recherche) après 2,5 s.
            if ids and ids == precedent and (set(ids) != avant or time.time() - debut > 2.5):
                break
            precedent = ids
        self.titres, self.artistes = resultats(liens)
        self.premier = premier_resultat(liens)
        return round(time.time() - debut, 1)

    def chercher(self, texte, sorte):
        """sorte : « artist » ou « track ». Rend le résultat de la page qui ressemble le plus, ou None. À égalité,
        le premier de la page : c'est le mieux classé par Spotify."""
        if sorte == "track":
            return max(self.titres, key=lambda m: ressemblance_titre(texte, m), default=None)
        return max(self.artistes, key=lambda a: _ressemblance(texte, a["nom"]), default=None)


def chercher_spotify(source, texte, prefere="artist"):
    """Artiste ou chanson : on regarde les deux, et on garde le nom qui ressemble le plus à la demande. Le cerveau
    prenait parfois « Mets du Måneskin » pour une chanson (2026-11-29) : ce sont les résultats qui tranchent. Le choix
    du cerveau ne compte que pour départager deux résultats très proches."""
    artiste, morceau = source.chercher(texte, "artist"), source.chercher(texte, "track")
    score_a = _ressemblance(texte, artiste["nom"]) if artiste else -1
    score_m = ressemblance_titre(texte, morceau) if morceau else -1
    premier = getattr(source, "premier", "")  # le meilleur résultat selon Spotify compte aussi
    if artiste and artiste["adresse"] == premier:
        score_a += PRIME_PREMIER
    if morceau and morceau["adresse"] == premier:
        score_m += PRIME_PREMIER
    if prefere == "artist":
        score_a += 0.05
    else:
        score_m += 0.05
    return artiste if score_a >= score_m else morceau


SANS_NOM = ("pause", "volume_plus", "volume_moins", "quoi", "suivant", "precedent")
LECON_SURE = 0.8  # pour retenir un nom, ce que Spotify trouve doit lui ressembler au moins à ce point
# En dessous, Lia demande au lieu de deviner (demande d'Alex, 2026-11-29). Relevé ce soir-là : les bons choix
# étaient à 0,86 et plus ; les mauvais (« Jump », « Bonnie », « Chosen », « Morceau de concert ») entre 0,46 et 0,83.
NOM_SUR = 0.85


class Musique:
    def __init__(self, journal, carnet=None):
        self.journal = journal
        self.carnet = carnet  # les noms appris (carnet.py) : appliqués ici, par le programme
        self.dernier = None  # la dernière musique lancée et prouvée (pour « retiens ça comme… »)
        self.poser = None  # branché par la boîte : poser une question à laquelle « oui » répond (carnet.py)
        self.page = PageSpotify(journal)

    def _panne(self, raison, a_dire):
        self.journal.ecrire("musique_panne", raison=raison)
        return {"erreur": raison, "a_dire": a_dire}

    def joue(self):
        """Spotify joue-t-il en ce moment ? Lecture seule : Spotify fermé n'est pas ouvert pour autant."""
        if not _ouvert():
            return False
        code, etat = _osa(f'tell application id "{SPOTIFY}" to get player state as string')
        return code == 0 and etat == "playing"

    def _ouvrir_spotify(self):
        if not _ouvert():
            subprocess.run(["open", "-g", "-b", SPOTIFY], capture_output=True)  # -g : sans passer devant
            fin = time.time() + 20
            while not _ouvert() and time.time() < fin:
                time.sleep(0.5)
            time.sleep(2)
        code, etat = _osa(f'tell application id "{SPOTIFY}" to get player state as string')
        if code != 0:
            if "-1743" in etat or "autoris" in etat.lower() or "not allowed" in etat.lower():
                return self._panne("pas l'autorisation de commander Spotify", "Je n'ai pas encore le droit de "
                                   "commander Spotify : le Mac doit me l'autoriser une fois.")
            return self._panne(f"Spotify ne répond pas : {etat[:120]}", "Spotify ne répond pas.")
        return None

    def _en_cours(self):
        code, s = _osa(f'tell application id "{SPOTIFY}" to get (spotify url of current track) & linefeed & '
                       f'(name of current track) & linefeed & (artist of current track) & linefeed & '
                       f'(player state as string)')
        adresse, nom, artiste, etat = (s.split("\n") + ["", "", "", ""])[:4] if code == 0 else ("", "", "", "")
        return {"adresse": adresse, "nom": nom, "artiste": artiste, "etat": etat}

    def _prouve(self, resultat, en_cours):
        """Ce qui joue est bien ce qui a été lancé (lu dans Spotify, pas supposé)."""
        if en_cours["etat"] != "playing":
            return False
        if resultat["adresse"].startswith("spotify:track:"):
            return en_cours["adresse"] == resultat["adresse"] or _ressemblance(en_cours["nom"], resultat["nom"]) > 0.8
        if _simple(resultat["nom"]) in _simple(en_cours["artiste"]):
            return True
        try:
            return resultat["adresse"].rsplit(":", 1)[-1] in artistes_en_cours(lire_page())
        except PanneSpotify:
            return False

    def _rechercher(self, action, texte):
        """Artiste, chanson ou artiste similaire : trouver l'adresse dans l'app Spotify, puis la jouer."""
        sorte = "track" if action == "jouer_chanson" else "artist"
        style, candidats = None, [texte]
        if action == "jouer_similaire":
            try:
                trouve, proches = similaires(texte)
            except (urllib.error.URLError, OSError, ValueError, KeyError) as e:
                return self._panne(f"Deezer : {str(e)[:100]}", "Je n'ai pas réussi à trouver des artistes proches.")
            if not proches:
                return self._panne("aucun artiste proche", f"Je ne trouve pas d'artiste proche de {_nom(texte)}.")
            self.journal.ecrire("musique_similaires", demande=texte, trouve=trouve, proches=proches)
            if _ressemblance(texte, trouve) < NOM_SUR and self.poser:  # « comme Mme Neskin » : on demande
                def oui(nom=trouve):
                    r = self._rechercher("jouer_similaire", nom)
                    return r.get("phrase_faite") or r.get("a_dire") or "C'est lancé."

                self.journal.ecrire("musique_doute", demande=texte, propose=trouve,
                                    score=round(_ressemblance(texte, trouve), 2))
                self.poser(oui, "D'accord, je ne lance rien. Redis-moi le nom.", quoi=f"comme {trouve}")
                return {"erreur": "nom pas sûr : question posée", "a_dire": "Je ne suis pas sûre d'avoir bien "
                        f"compris. Tu veux un artiste dans le style {_de(trouve)} ?"}
            style = trouve
            candidats = random.sample(proches[:3], len(proches[:3])) + proches[3:]
        if services.ecran_verrouille():
            return self._panne("écran verrouillé", VERROUILLE)
        probleme = self._ouvrir_spotify()
        if probleme:
            return probleme
        # La recherche et la lecture font passer Spotify devant, même avec « open -g » (vu le 2026-11-29) : l'app où
        # était Alex est remise devant à la fin, comme pour les autres commandes de la musique.
        devant = _devant()
        try:
            return self._chercher_et_jouer(action, texte, sorte, style, candidats)
        finally:
            _remettre_devant(devant)

    def _forme_anglaise(self, texte, sorte):
        """Si le nom entendu ressemble mal à ce que Spotify trouve, on cherche aussi sa forme anglaise (« corne »
        → « Korn ») ; elle n'est gardée que si Spotify trouve un nom presque identique. Rend (résultat, score) ou None."""
        variante = forme_anglaise(texte)
        if variante == texte:
            return None
        self.page.charger(variante)
        r = chercher_spotify(self.page, variante, sorte)
        if not r:
            return None
        score = (_ressemblance(variante, r["nom"]) if r["adresse"].startswith("spotify:artist:")
                 else ressemblance_titre(variante, r))
        self.journal.ecrire("musique_forme_anglaise", entendu=texte, variante=variante, choisi=r["nom"],
                            score=round(score, 2), garde=score >= ANGLAIS_SUR)
        return (r, score) if score >= ANGLAIS_SUR else None

    def _parmi_ses_titres(self, titre, artiste):
        """« Ziti et Bonnie de Måneskin » : Spotify ne trouvait pas la chanson sous ce nom mal entendu, et Lia mettait
        « Chosen » (2026-11-29). La page de l'artiste montre ses titres connus : on y prend le plus proche du titre
        entendu. Rend (titre, ressemblance) ou None."""
        if not titre or not artiste:
            return None
        self.page.charger(artiste)
        siens = [m for m in self.page.titres
                 if any(_ressemblance(artiste, a) > 0.75 for a in m["artiste"].split(", "))]
        meilleur = max(siens, key=lambda m: _ressemblance(titre, m["nom"]), default=None)
        if not meilleur:
            return None
        score = _ressemblance(titre, meilleur["nom"])
        self.journal.ecrire("musique_parmi_ses_titres", titre=titre, artiste=artiste, titres=len(siens),
                            choisi=meilleur["nom"], score=round(score, 2))
        return meilleur, score

    def _chercher_et_jouer(self, action, texte, sorte, style, candidats):
        trouve = self._trouver(action, texte, sorte, candidats)
        if isinstance(trouve, dict):  # une panne, déjà dite
            return trouve
        resultat, score = trouve
        artiste = _simple(resultat.get("artiste", "").split(", ")[0])
        if resultat["adresse"].startswith("spotify:track:") and artiste and f" {artiste} " in f" {_simple(texte)} ":
            # L'artiste dit par Alex est bien celui du titre trouvé : c'est un indice de plus (« Ziti et Boigny,
            # Måneskin » → « Zitti e buoni » de Måneskin était à 0,84, et Lia demandait pour rien, 2026-12-01).
            score += 0.1
        if action != "jouer_similaire" and score < NOM_SUR and self.poser:
            return self._demander(resultat, texte, score, action)
        return self._jouer(resultat, action, style)

    def _demander(self, resultat, texte, score, action):
        """Le nom trouvé ressemble mal à ce qui a été entendu : Lia demande, et ne lance qu'après « oui »."""
        nom, artiste = _pour_l_oreille(resultat["nom"]), _pour_l_oreille(resultat.get("artiste", ""))
        artiste = " et ".join(artiste.rsplit(", ", 1))
        quoi = f"{nom}, {_de(artiste)}" if resultat["adresse"].startswith("spotify:track:") and artiste else nom

        def oui():
            devant = _devant()
            try:
                r = self._jouer(resultat, action)
            finally:
                _remettre_devant(devant)
            return r.get("phrase_faite") or r.get("a_dire") or "C'est lancé."

        self.journal.ecrire("musique_doute", demande=texte, propose=resultat["nom"], score=round(score, 2))
        self.poser(oui, "D'accord, je ne lance rien. Redis-moi le nom.", quoi=f"jouer {resultat['nom']}")
        return {"erreur": "nom pas sûr : question posée",
                "a_dire": f"Je ne suis pas sûre d'avoir bien compris. Tu veux {quoi} ?"}

    def _trouver(self, action, texte, sorte, candidats):
        """Cherche dans l'app Spotify. Rend (résultat, ressemblance), ou une panne (un dictionnaire)."""
        resultat, score, secondes = None, 0.0, 0.0
        try:
            for nom in candidats[:3]:  # « comme X » : si un artiste proche est introuvable, le suivant
                secondes = self.page.charger(nom)
                resultat = (self.page.chercher(nom, "artist") if action == "jouer_similaire"
                            else chercher_spotify(self.page, nom, sorte))
                if resultat:
                    score = (_ressemblance(nom, resultat["nom"]) if resultat["adresse"].startswith("spotify:artist:")
                             else ressemblance_titre(nom, resultat))
                if resultat and score >= (0.6 if action == "jouer_similaire" else RESSEMBLANCE_MIN):
                    texte = nom
                    break
                resultat = None
            if action in ("jouer_artiste", "jouer_chanson") and (not resultat or score < ANGLAIS_SI):
                autre = self._forme_anglaise(texte, sorte)
                if autre and autre[1] > score:
                    resultat, score = autre
            if action == "jouer_chanson" and " de " in texte and (not resultat or score < TITRE_SUR):
                autre = self._parmi_ses_titres(*[x.strip() for x in texte.rsplit(" de ", 1)])
                if autre and autre[1] > score:
                    # trouvé parmi les titres du bon artiste : l'artiste compte aussi dans la ressemblance
                    resultat, score = autre[0], max(autre[1], ressemblance_titre(texte, autre[0]))
        except (PanneSpotify, subprocess.TimeoutExpired, ValueError) as e:
            return self._panne(f"lecture de Spotify : {str(e)[:120]}", "Je n'arrive pas à lire la recherche dans "
                               "Spotify.")
        self.journal.ecrire("musique_recherche", demande=texte, action=action, secondes=secondes,
                            titres=len(self.page.titres), artistes=len(self.page.artistes),
                            choisi=resultat and resultat["nom"], score=round(score, 2))
        if not resultat:
            return self._panne(f"rien trouvé pour {texte}", f"Je ne trouve rien sur Spotify pour {_nom(texte)}.")
        return resultat, score

    def _jouer(self, resultat, action, style=None):
        """Fait jouer une adresse exacte, puis vérifie dans Spotify que c'est bien elle qui joue."""
        code, sortie = _osa(f'tell application id "{SPOTIFY}" to play track "{resultat["adresse"]}"')
        if code != 0:
            return self._panne(f"lecture : {sortie[:120]}", "Spotify n'a pas pu le lancer.")
        en_cours, prouve = {}, False
        for _ in range(3):  # Spotify met une à deux secondes à annoncer le nouveau morceau
            time.sleep(1.5)
            en_cours = self._en_cours()
            prouve = self._prouve(resultat, en_cours)
            if prouve:
                break
        faits = {"action": action, "lance": resultat["nom"], "artiste": resultat["artiste"],
                 "morceau": f"{en_cours.get('nom', '')} — {en_cours.get('artiste', '')}", "prouve": prouve}
        if style:
            faits["dans_le_style_de"] = style
        self.journal.ecrire("musique", **faits)
        if prouve:  # la phrase est fixée ici, d'après ce que Spotify joue vraiment (voir outils.Resultat)
            self.dernier = resultat
            nom, artiste = _pour_l_oreille(resultat["nom"]), _pour_l_oreille(resultat["artiste"])
            artiste = " et ".join(artiste.rsplit(", ", 1))
            faits["phrase_faite"] = (f"Je mets {nom}, dans le style {_de(style)}." if style else
                                     f"Je mets {nom}, {_de(artiste)}." if resultat["adresse"].startswith("spotify:track:")
                                     and artiste else f"Je mets {nom}.")
        if not prouve:
            return self._panne(f"pas prouvé : {resultat['nom']} lancé, {faits['morceau']} en cours",
                               f"J'ai demandé {resultat['nom']} à Spotify, mais je ne vois pas que ça joue.")
        return faits

    def trouver_pour_lecon(self, nom):
        """Pour apprendre un nom : ce que Spotify trouve pour « nom », sans rien jouer. Rend le résultat (nom,
        adresse, artiste), ou {"a_dire": …} si rien de sûr n'est trouvé."""
        if services.ecran_verrouille():
            return {"a_dire": VERROUILLE}
        probleme = self._ouvrir_spotify()
        if probleme:
            return probleme
        devant = _devant()
        try:
            trouve = self._trouver("jouer_artiste", nom, "artist", [nom])
        finally:
            _remettre_devant(devant)
        if isinstance(trouve, dict):
            return trouve
        if trouve[1] < LECON_SURE:
            return {"a_dire": f"Je ne trouve pas {_nom(nom)} sur Spotify, alors je ne retiens rien."}
        return trouve[0]

    def _jouer_lecon(self, cle, lecon):
        """Un nom appris : son adresse exacte est jouée, sans recherche. Rend None si ça rate (on cherche alors)."""
        probleme = self._ouvrir_spotify()
        if probleme:
            return probleme
        devant = _devant()
        try:
            r = self._jouer({"adresse": lecon["cible"], "nom": lecon["nom"],
                             "artiste": lecon.get("artiste") or lecon["nom"]}, "jouer_artiste")
        finally:
            _remettre_devant(devant)
        self.carnet.compter(cle, "erreur" not in r)
        return None if "erreur" in r else r

    def faire(self, args):
        action = str(args.get("action", ""))
        texte = " ".join(str(args.get("recherche", "")).split())
        appris = self.carnet and action not in SANS_NOM and (
            self.carnet.trouver(texte, "musique") or self.carnet.dans(str(args.get("phrase", "")), "musique"))
        if appris:  # un nom appris l'emporte sur tout le reste : c'est Alex qui l'a fixé
            cle, lecon = appris
            reste = _simple(str(args.get("phrase", ""))).replace(cle, " ")
            if action == "jouer_similaire" or MOTS_SIMILAIRE.search(reste):
                return self._rechercher("jouer_similaire", lecon["nom"])
            return self._jouer_lecon(cle, lecon) or self._rechercher("jouer_artiste", lecon["nom"])
        dit = nom_dans_la_phrase(str(args.get("phrase", "")))
        # La phrase d'Alex l'emporte : le cerveau avait cherché « morceau de corne Måneskin », mêlant la demande
        # d'avant (2026-11-29, 21 h 55).
        # « Comme X » se lit dans la phrase, pas dans le choix du cerveau : pour « Mets un morceau de corne », il avait
        # proposé un artiste proche de Måneskin, et le nom dit n'était pas repris (2026-12-01, 18 h 07).
        if dit and not MOTS_SIMILAIRE.search(_simple(str(args.get("phrase", "")))) and _simple(dit) != _simple(texte):
            self.journal.ecrire("musique_nom_repris", recherche=texte, action=action, retenu=dit)
            texte, action = dit, "jouer_artiste"
        if action in RECHERCHES or (texte and action not in ("pause", "volume_plus", "volume_moins", "quoi")):
            if action not in RECHERCHES[:3]:
                action = "jouer_artiste"  # « rechercher », ou un nom donné avec « reprendre »
            phrase = str(args.get("phrase", ""))
            if action == "jouer_chanson" and phrase and MOTS_SIMILAIRE.search(_simple(phrase)) \
                    and not MOTS_CHANSON.search(_simple(phrase)):
                # « Un artiste comme Måneskin » pris pour une chanson (2026-11-29) ; « la chanson Comme d'habitude »
                # reste une chanson, car la phrase dit « chanson ».
                self.journal.ecrire("musique_geste_corrige", phrase=phrase, propose=action, retenu="jouer_similaire")
                action = "jouer_similaire"
            if action in ("jouer_artiste", "jouer_similaire") and phrase:
                # Artiste ou artiste proche : décidé par la phrase elle-même (« comme X »), dans les deux sens. Le
                # cerveau se trompait dans les deux sens selon la demande d'avant (2026-11-29).
                voulu = "jouer_similaire" if MOTS_SIMILAIRE.search(phrase.lower()) else "jouer_artiste"
                if voulu != action:
                    self.journal.ecrire("musique_geste_corrige", phrase=phrase, propose=action, retenu=voulu)
                    action = voulu
            if action == "jouer_similaire" and phrase:
                nom = NOM_APRES_COMME.search(phrase)
                if nom and _simple(nom.group(1)) != _simple(texte):
                    self.journal.ecrire("musique_nom_repris", recherche=texte, phrase=phrase, retenu=nom.group(1).strip())
                    texte = nom.group(1).strip()
            seul = NOM_SEUL.sub("", texte, count=1).strip()
            if seul and seul != texte and action != "jouer_similaire":
                self.journal.ecrire("musique_nom_seul", recherche=texte, retenu=seul)
                texte, action = seul, "jouer_artiste"
            if not texte:
                return self._panne("nom absent", "Dis-moi quel artiste ou quelle chanson tu veux.")
            if action == "jouer_chanson" and phrase:
                complet = avec_artiste_dit(texte, phrase)
                if complet != texte:
                    self.journal.ecrire("musique_artiste_repris", recherche=texte, phrase=phrase, retenu=complet)
                    texte = complet
            return self._rechercher(action, texte)
        probleme = self._ouvrir_spotify()
        if probleme:
            return probleme
        commandes = {
            "reprendre": "play", "pause": "pause", "suivant": "next track", "precedent": "previous track",
            "volume_plus": f"set sound volume to (sound volume + {PAS})",
            "volume_moins": f"set sound volume to (sound volume - {PAS})",
        }
        if action in commandes:
            code, sortie = _osa(f'tell application id "{SPOTIFY}" to {commandes[action]}')
            if code != 0:
                return self._panne(f"commande {action} : {sortie[:120]}", "Spotify n'a pas pu le faire.")
            time.sleep(1.5)  # Spotify met environ une seconde à annoncer son nouvel état (vu le 2026-11-29)
        code, infos = _osa(f'tell application id "{SPOTIFY}" to get {{player state as string, sound volume}}')
        etat, _, volume = infos.partition(", ")
        faits = {"action": action, "etat": etat, "volume": volume}
        code, morceau = _osa(f'tell application id "{SPOTIFY}" to get (name of current track) & " — " & '
                             f'(artist of current track)')
        if code == 0 and morceau:
            faits["morceau"] = morceau
        elif action in ("reprendre", "suivant", "precedent", "quoi"):
            return self._panne("aucun morceau chargé", "Rien n'est chargé dans Spotify pour l'instant : choisis "
                               "d'abord une playlist dans Spotify.")
        self.journal.ecrire("musique", **faits)
        return faits
