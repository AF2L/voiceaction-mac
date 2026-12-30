#!/usr/bin/env python3
"""Essai : artiste, chanson et artiste similaire sur Spotify, à la voix (chef/musique.py), sans clé.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_musique_recherche.py

Depuis le 2026-11-29 à 19 h, Lia cherche dans l'app Spotify elle-même et lit l'adresse exacte du résultat dans sa
fenêtre (Alex a refusé la clé de développeur). Le Mac doit être déverrouillé. Volume mis à 10, puis pause et
volume d'origine remis à la fin. Trois demandes à la voix :
1. « Lance un artiste comme Måneskin. » → un artiste proche (Deezer) joue, prouvé dans Spotify, et Lia le nomme ;
2. « Mets du Måneskin sur Spotify. » → Måneskin joue, jamais pris pour un artiste proche ;
3. « Joue la chanson Zitti e buoni de Måneskin. » → « Zitti e buoni » joue ;
3 bis. « Mets un morceau de Korn. » (entendu « corne ») → Korn joue.
Puis, sans la voix :
4. le choix artiste ou chanson se fait sur les noms trouvés, même si le cerveau s'est trompé ;
5. la lecture d'une page de Spotify range bien titres, artistes et artistes du morceau en cours ;
6. Spotify ne reste pas devant les autres apps à la fin ;
7. si le cerveau oublie l'artiste dit après le titre (« Ziti et Boenny de Måneskin »), le code le remet ;
8. un nom mal entendu (« Jumé Moneskin ») : le meilleur résultat de Spotify compte dans le choix ;
9. « un artiste comme X » pris pour une chanson par le cerveau : le code le remet en artiste proche de X ;
10. forme anglaise d'un nom mal entendu (« corne » → Korn), et « un morceau de X » cherché comme l'artiste X ;
11. le nom dit après « un morceau de » est repris dans la phrase si le cerveau cherche autre chose.
"""
import subprocess
import sys
import time
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

NOM = "essai_musique_recherche"
SPOTIFY = "com.spotify.client"
PHRASES = ["Lance un artiste comme Måneskin.", "Mets du Måneskin sur Spotify.", "Joue la chanson Zitti e buoni de Måneskin.",
           "Mets un morceau de Korn."]
# « Korn » est entendu « corne » (prononciation française) : Lia doit essayer la forme anglaise (2026-11-29, 21 h 40).
# Mots que la voix d'essai doit faire entendre tels quels (voir commun.fabriquer_phrase) ; « corne » est voulu : c'est
# ce que l'écoute entend aussi pour la vraie voix d'Alex.
# « Mets un artiste comme… » était toujours réentendu « Mais un artiste… » (10 prises sur 10) : la phrase 1 dit « Lance ».
MOTS = [("lance", "Måneskin"), ("Måneskin",), ("Måneskin", "chanson"), ("mets", "corne")]
# « Joue Måneskin » était entendu « Juméneskin » (voix d'essai), pris pour un titre de chanson (2026-11-29).


def osa(script):
    r = subprocess.run(["osascript", "-e", f'tell application id "{SPOTIFY}" to {script}'], capture_output=True,
                       text=True, timeout=15)
    return r.stdout.strip()


def devant():
    r = subprocess.run(["osascript", "-e", 'tell application "System Events" to get bundle identifier of first '
                        'application process whose frontmost is true'], capture_output=True, text=True)
    return r.stdout.strip()


def simple(t):
    t = unicodedata.normalize("NFD", str(t).lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


def par_demande(evenements):
    demandes = []
    for e in evenements:
        if e["type"] == "demande":
            demandes.append([])
        elif demandes:
            demandes[-1].append(e)
    return demandes


def jume_moneskin(musique):
    """Page relevée le 2026-11-29 à 19 h 15 : barre de lecture (Zitti e buoni, Måneskin), puis Måneskin en tête."""
    page = [{"sorte": "album", "id": "zb", "texte": "ZITTI E BUONI"}, {"sorte": "artist", "id": "man", "texte": "Måneskin"},
            {"sorte": "artist", "id": "man", "texte": "Måneskin"}, {"sorte": "playlist", "id": "p", "texte": "Radio Måneskin"},
            {"sorte": "track", "id": "jump", "texte": "Jump"}, {"sorte": "artist", "id": "can", "texte": "Caneschi"}]
    source = musique.PageSpotify()
    source.titres, source.artistes = musique.resultats(page)
    source.premier = musique.premier_resultat(page)
    return musique.chercher_spotify(source, "Jumé Moneskin", "track")["adresse"] == "spotify:artist:man"


def sans_la_voix():
    """Le choix et la lecture de page, sur des données fixes (relevées dans Spotify le 2026-11-29)."""
    sys.path.insert(0, str(commun.CHEF))
    import musique

    class FausseSource:
        def __init__(self, a, t):
            self.a, self.t = a, t

        def chercher(self, texte, sorte):
            return self.a if sorte == "artist" else self.t

    a = {"nom": "Måneskin", "artiste": "Måneskin", "adresse": "spotify:artist:a"}
    cas = [("Måneskin", a, {"nom": "Beggin'", "artiste": "Måneskin", "adresse": "spotify:track:t"}, "track", "spotify:artist:a"),
           ("Zitti e buoni de Måneskin", a, {"nom": "ZITTI E BUONI", "artiste": "Måneskin", "adresse": "spotify:track:t"},
            "track", "spotify:track:t"),
           ("Zitti e buoni", {"nom": "Zitti", "artiste": "Zitti", "adresse": "spotify:artist:z"},
            {"nom": "ZITTI E BUONI", "artiste": "Måneskin", "adresse": "spotify:track:t"}, "artist", "spotify:track:t")]
    controles = [(f"4. « {q} » (le cerveau penchait pour {'une chanson' if p == 'track' else 'un artiste'}) → "
                  f"{'chanson' if att.startswith('spotify:track') else 'artiste'}",
                  musique.chercher_spotify(FausseSource(x, y), q, p)["adresse"] == att) for q, x, y, p, att in cas]
    page = [{"sorte": "album", "id": "al1", "texte": "Fever"}, {"sorte": "artist", "id": "dua", "texte": "Dua Lipa"},
            {"sorte": "artist", "id": "ang", "texte": "Angèle"},
            {"sorte": "track", "id": "t1", "texte": "Papaoutai"}, {"sorte": "artist", "id": "str", "texte": "Stromae"},
            {"sorte": "track", "id": "t2", "texte": "Papaoutai (Stromae Cover)"},
            {"sorte": "artist", "id": "pen", "texte": "Pentatonix"}, {"sorte": "album", "id": "al2", "texte": "Racine carrée"},
            {"sorte": "artist", "id": "str", "texte": "Stromae"}]
    titres, artistes = musique.resultats(page)
    source = musique.PageSpotify()
    source.titres, source.artistes = titres, artistes
    controles += [
        ("5. page : deux titres, chacun avec son artiste", [(t["nom"], t["artiste"]) for t in titres] ==
         [("Papaoutai", "Stromae"), ("Papaoutai (Stromae Cover)", "Pentatonix")]),
        ("5. page : chaque artiste une seule fois", [x["nom"] for x in artistes] == ["Dua Lipa", "Angèle", "Stromae", "Pentatonix"]),
        ("5. page : « Papaoutai Stromae » choisit l'original, pas la reprise",
         source.chercher("Papaoutai Stromae", "track")["adresse"] == "spotify:track:t1"),
        ("5. page : les artistes du morceau en cours sont Dua Lipa et Angèle", musique.artistes_en_cours(page) == {"dua", "ang"}),
        ("7. « Ziti et Boenny » + « …de Måneskin ? » → l'artiste est remis",
         musique.avec_artiste_dit("Ziti et Boenny", "Joue la chanson Ziti et Boenny de Måneskin ?") == "Ziti et Boenny de Måneskin"),
        ("8. « Jumé Moneskin » (mal entendu) : le meilleur résultat de Spotify, Måneskin, passe devant « Jump »",
         jume_moneskin(musique)),
        ("9. « un artiste comme Måneskin » : le nom repris est Måneskin",
         musique.NOM_APRES_COMME.search("Mais un artiste comme Måneskin,").group(1).strip() == "Måneskin"),
        ("9. « la chanson Comme d'habitude » reste une chanson",
         bool(musique.MOTS_CHANSON.search(musique._simple("Joue la chanson Comme d'habitude.")))),
        ("10. « corne » a pour forme anglaise « korn »", musique.forme_anglaise("corne") == "korn"),
        ("10. « Angèle » reste « Angèle » (pas d'essai inutile)", musique.forme_anglaise("Angèle") == "Angèle"),
        ("10. « morceau de corne » : on cherche l'artiste « corne »",
         musique.NOM_SEUL.sub("", "morceau de corne", count=1).strip() == "corne"),
        ("11. « Mets un morceau de corne » : le nom repris dans la phrase est « corne »",
         musique.nom_dans_la_phrase("Mets un morceau de corne.") == "corne"),
        ("11. « Mets un morceau de musique » : aucun nom", musique.nom_dans_la_phrase("Mets un morceau de musique.") == ""),
        ("7. « Papaoutai » seul : rien d'ajouté", musique.avec_artiste_dit("Papaoutai", "Mets Papaoutai, s'il te plaît.") == "Papaoutai"),
        ("7. déjà complet : rien de doublé", musique.avec_artiste_dit("Zitti e buoni de Måneskin",
                                                             "Joue Zitti e buoni de Måneskin.") == "Zitti e buoni de Måneskin"),
    ]
    return controles


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    entrees = []
    for i, phrase in enumerate(PHRASES, 1):
        f = commun.TRAVAIL / f"musique-recherche-{i}.wav"
        commun.fabriquer_phrase(phrase, f, prises=10, mots=MOTS[i - 1])
        entrees.append(f)
    # Le volume n'est touché qu'une fois les phrases prêtes : un plantage l'avait laissé à 10 (2026-11-29).
    volume = osa("get sound volume") or "50"
    osa("pause")
    osa("set sound volume to 10")
    sortie, resultat = commun.TRAVAIL / f"reponse-{NOM}.wav", commun.TRAVAIL / f"resultat-{NOM}.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    devant_avant = devant()
    debut = time.time()
    try:
        r, erreur = commun.lancer_lia(entrees, sortie, resultat)
        devant_apres = devant()
    finally:
        osa("pause")
        osa(f"set sound volume to {volume}")
        if int(osa("get sound volume") or 0) < int(volume):  # Spotify arrondit en dessous : un point de moins à chaque fois
            osa(f"set sound volume to {int(volume) + 1}")
    if r is None:
        return commun.ecrire_resultat(NOM, [("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = par_demande(r["evenements"])
    if len(demandes) != len(PHRASES):
        return commun.ecrire_resultat(NOM, [("les quatre demandes ont été comprises", False)],
                                      f"Demandes comprises : {[t['entendu'] for t in r['tours']]}")
    t = r["tours"]
    rep = [simple(x.get("reponse", "")) for x in t]
    joues = [[e for e in d if e["type"] == "musique" and e.get("lance")] for d in demandes]
    dernier = [j[-1] if j else {} for j in joues]
    pannes = [[e.get("raison") for e in d if e["type"] == "musique_panne"] for d in demandes]

    def nomme(i):  # Lia dit ce qu'elle a lancé (au moins un mot de 4 lettres du nom)
        mots = [w for w in simple(dernier[i].get("lance", "")).split() if len(w) >= 4]
        return bool(mots) and any(w in rep[i] for w in mots)

    controles = [
        ("1. « comme Måneskin » : un artiste proche joue, prouvé dans Spotify",
         bool(dernier[0].get("prouve")) and bool(dernier[0].get("dans_le_style_de"))
         and "maneskin" not in simple(dernier[0].get("artiste", ""))),
        ("1. Lia nomme l'artiste qu'elle a lancé", nomme(0)),
        ("2. « Mets du Måneskin » : Måneskin joue, prouvé", bool(dernier[1].get("prouve"))
         and "maneskin" in simple(dernier[1].get("artiste", "")) and not dernier[1].get("dans_le_style_de")),
        # Si l'écoute déforme trop le nom, Lia demande au lieu de deviner : la bonne question compte aussi.
        # La voix d'essai déforme souvent ce titre italien (« Ziti et Bonnie de M. M. M. Eskin ») : ce qui compte,
        # c'est que Lia ne lance jamais autre chose avec assurance. Soit le bon titre joue, soit elle demande.
        ("3. « Zitti e buoni » joue, prouvé ; ou bien Lia pose la question et ne lance rien",
         (bool(dernier[2].get("prouve")) and "zitti" in simple(dernier[2].get("lance", "")))
         or (any(e["type"] == "musique_doute" for e in demandes[2]) and not joues[2])),
        ("3 bis. « un morceau de Korn » (entendu « corne ») : Korn joue, prouvé",
         bool(dernier[3].get("prouve")) and "korn" in simple(dernier[3].get("artiste", ""))),
        *sans_la_voix(),
        # Alex peut changer d'app pendant l'essai (Teams à la place de Claude, le 2026-12-01) : ce qui compte,
        # c'est que Spotify ne soit pas resté devant.
        ("6. Spotify n'est pas resté devant les autres apps", devant_apres != SPOTIFY or devant_avant == SPOTIFY),
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes comprises : {[x['entendu'] for x in t]}\n"
               f"Ce que Lia a dit : {[x.get('reponse') for x in t]}\n"
               f"Lancé : {[(d.get('lance'), d.get('artiste'), d.get('morceau'), d.get('prouve')) for d in dernier]}\n"
               f"Pannes : {pannes}\nApp devant avant / après : {devant_avant} / {devant_apres}")
    return commun.ecrire_resultat(NOM, controles, details)


if __name__ == "__main__":
    sys.exit(main())
