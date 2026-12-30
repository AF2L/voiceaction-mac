#!/usr/bin/env python3
"""Essai : le mot de réveil sur le Mac (chef/reveil.py, 2026-12-01).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_reveil.py

Demande d'Alex : « mettre un mot de réveil sur le Mac pour tester ça sans bouton ». Le micro est remplacé par un
long enregistrement, donné au détecteur par morceaux de 100 ms comme le ferait le micro ; les phrases sont dites par
la voix « estelle » et transcrites par Whisper, réglé comme dans le programme. Dans l'ordre :
1. du silence, puis un bruit faible → rien ;
2. « Ana, quelle heure est-il ? » → une demande : « Quelle heure est-il ? » ;
3. « Il fait beau aujourd'hui. » (pas pour elle) → oubliée : ni demande, ni ligne au journal ;
4. « Ana. » seul (que l'écoute écrit « Anna. » ou « Anna ? » ; la prise de la voix d'essai est refaite jusqu'à
   une qui réveille, et le nombre de prises est noté) → elle se réveille et écoute ; puis
   « Quel temps fera-t-il demain ? » → la demande ;
5. « Ana, mets de la musique. » pendant qu'elle parle → ignorée (elle ne s'écoute pas) ;
6. « Il fait beau aujourd'hui. » plus de 10 s après « Ana » seul → oubliée ;
7. une minute de musique continue (des accords synthétiques, en rythme) → au plus 2 transcriptions (avant le
   2026-12-01 : un morceau de 15 s transcrit après l'autre, sans arrêt) ;
8. puis « Ana, quelle heure est-il ? » dit par-dessus la musique, plus fort qu'elle → la demande ;
9. « Salut Ana, quelle heure est-il ? » → la demande (Alex l'a dit le 2026-12-01 et rien ne s'est passé) ;
   « Salut tout le monde. » → oubliée.
Pas vérifié ici : le vrai micro du Mac, une télé allumée, une voix d'homme ou lointaine (à essayer par Alex).
"""
import array
import math
import random
import sys
import threading
import time
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
from reveil import Reveil, APRES_SA_VOIX, APRES_UNE_QUESTION  # noqa: E402


def pcm(wav):
    with wave.open(str(wav), "rb") as w:
        assert w.getframerate() == 16000 and w.getnchannels() == 1 and w.getsampwidth() == 2
        return w.readframes(w.getnframes())


def musique(secondes, volume=0.03):
    """Des accords qui changent toutes les 2 s, battus en rythme : un son continu, sans les creux d'une voix."""
    n, sortie = int(16000 * secondes), array.array("h")
    accords = [(220.0, 277.2, 329.6), (196.0, 246.9, 293.7), (174.6, 220.0, 261.6), (196.0, 246.9, 311.1)]
    for i in range(n):
        s = i / 16000
        a = accords[int(s / 2) % 4]
        battement = 0.75 + 0.25 * abs(math.sin(math.pi * 2 * s))
        v = sum(math.sin(2 * math.pi * f * s) for f in a) / 3 + 0.5 * math.sin(2 * math.pi * a[0] / 2 * s)
        sortie.append(int(max(-1.0, min(1.0, volume * 2.2 * battement * v)) * 32767))
    return sortie.tobytes()


def melanger(a, b):
    """Deux sons de même format joués ensemble (le plus court est complété par du silence)."""
    x, y = array.array("h", a), array.array("h", b)
    n = max(len(x), len(y))
    return array.array("h", [max(-32768, min(32767, (x[i] if i < len(x) else 0) + (y[i] if i < len(y) else 0)))
                             for i in range(n)]).tobytes()


def silence(secondes, bruit=0.0):
    n = int(16000 * secondes)
    return array.array("h", [int(bruit * 32767 * random.uniform(-1, 1)) for _ in range(n)]).tobytes()


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


PRISES_SEUL = 10


def prise_qui_reveille(chemin):
    """« Ana. » dit seul par la voix d'essai : chaque prise est tirée au hasard, et l'écoute peut en entendre un
    autre mot (avec l'ancien nom, « Lia. », c'était « Ja. », « Nia. », ou rien : un passage a raté pour cette seule raison). On garde la
    première prise qui réveille un détecteur neuf, passée par le même chemin que le micro ; ce que l'écoute a
    entendu à chaque prise est rendu dans le résultat (c'est une mesure de la voix d'essai, à dire à Alex)."""
    entendus = []

    def ecouter(wav):
        texte = commun.entendre(wav)
        entendus.append(texte)
        return texte

    for _ in range(PRISES_SEUL):
        try:
            commun.fabriquer_phrase("Ana.", chemin, prises=1)
        except RuntimeError:  # réentendue autrement que « Ana » : la prise reste dans le fichier, on la passe au détecteur
            pass
        reveils = []
        essai = Reveil(ecouter, lambda texte, fin: None, lambda: reveils.append(1))
        essai.nourrir(silence(0.5) + pcm(chemin) + silence(1.2), maintenant=1.0)
        essai.attendre()
        essai.arreter()
        if reveils:
            return True, entendus
    return False, entendus


def main():
    if commun.vraie_ana_tourne():  # ne pas charger une 2e voix ou une 2e écoute pendant qu'Alex lui parle
        return commun.ecrire_resultat("essai_reveil", [("la vraie Ana ne tourne pas pendant l'essai", False)],
                                      "Essai pas lancé : la vraie Ana tourne (ferme-la, puis relance l'essai).")
    commun.TRAVAIL.mkdir(exist_ok=True)
    debut = time.time()
    phrases = {}
    for nom, texte in [("heure", "Ana, quelle heure est-il ?"), ("beau", "Il fait beau aujourd'hui."),
                       ("meteo", "Quel temps fera-t-il demain ?"), ("musique", "Ana, mets de la musique."),
                       ("salut", "Salut Ana, quelle heure est-il ?"), ("tous", "Salut tout le monde.")]:
        chemin = commun.TRAVAIL / f"reveil-{nom}.wav"
        # Avec l'ancien nom, « Lia, quelle heure est-il ? » a été réentendu « Il y a quelle heure est-il ? » 6 prises
        # de suite (2026-12-01, voix d'essai) : plus de prises pour les phrases avec le nom. « Ana » s'écrit « Anna ».
        commun.fabriquer_phrase(texte, chemin, prises=15 if "Ana" in texte else 6,
                                mots=("anna",) if "Ana" in texte else ())
        phrases[nom] = pcm(chemin)
    seul_ok, seul_entendus = prise_qui_reveille(commun.TRAVAIL / "reveil-seul.wav")
    phrases["seul"] = pcm(commun.TRAVAIL / "reveil-seul.wav")

    journal, demandes, reveils = Journal(), [], []
    muet = {"oui": False}
    r = Reveil(commun.entendre, lambda texte, fin: demandes.append(texte), lambda: reveils.append(time.time()),
               muet=lambda: muet["oui"], journal=journal)
    horloge = [1000.0]

    def donner(octets, pendant_qu_elle_parle=False):
        """Par morceaux de 100 ms, avec une horloge d'essai (le délai de 8 s après « Ana » seul est réel, lui)."""
        muet["oui"] = pendant_qu_elle_parle
        for i in range(0, len(octets), 3200):
            r.nourrir(octets[i:i + 3200], maintenant=horloge[0])
            horloge[0] += 0.1
        muet["oui"] = False

    donner(silence(1.5))
    donner(silence(1.5, bruit=0.004))                       # 1. silence, bruit faible
    r.attendre()
    apres_silence, journal_apres_silence = list(demandes), len(journal.evenements)
    donner(phrases["heure"] + silence(1.5))                 # 2.
    r.attendre()
    apres_heure = list(demandes)
    donner(phrases["beau"] + silence(1.5))                  # 3.
    r.attendre()
    apres_beau = list(demandes)
    donner(phrases["seul"] + silence(1.2))                  # 4. « Ana. » seul
    r.attendre()
    reveille = len(reveils)
    donner(phrases["meteo"] + silence(1.5))                 # 4. puis la demande
    r.attendre()
    apres_meteo = list(demandes)
    donner(silence(0.5) + phrases["musique"] + silence(0.3), pendant_qu_elle_parle=True)  # 5.
    donner(silence(1.5))
    r.attendre()
    apres_muet = list(demandes)
    donner(phrases["seul"] + silence(1.2))                  # 6. « Ana. » seul, puis plus de 8 s
    r.attendre()
    time.sleep(10.5)  # plus que le délai après « Ana » seul (reveil.ATTENTE_DEMANDE, 10 s)
    donner(phrases["beau"] + silence(1.5))
    r.attendre()
    apres_6, reveils_6 = list(demandes), len(reveils)
    donner(phrases["salut"] + silence(1.5))                 # 9. un bonjour avant son nom
    r.attendre()
    apres_salut = list(demandes)
    donner(phrases["tous"] + silence(1.5))
    r.attendre()
    apres_tous = list(demandes)
    r.arreter()

    # 7. et 8. la musique : un détecteur neuf, dont on compte les transcriptions
    transcrits = []

    def compter(wav):
        texte = commun.entendre(wav)
        transcrits.append(texte)
        return texte

    demandes_m = []
    rm = Reveil(compter, lambda texte, fin: demandes_m.append(texte), journal=Journal())
    fond = musique(60)
    for i in range(0, len(fond), 3200):
        rm.nourrir(fond[i:i + 3200], maintenant=2000.0 + i / 32000)
    rm.attendre()
    pendant_musique = len(transcrits)
    voix_dessus = melanger(musique(len(phrases["heure"]) / 32000 + 3.0), silence(0.5) + phrases["heure"])
    for i in range(0, len(voix_dessus), 3200):
        rm.nourrir(voix_dessus[i:i + 3200], maintenant=2060.0 + i / 32000)
    rm.attendre()
    rm.arreter()
    # 11. Un « oui » très bref (2026-12-02) : 0,14 s de voix. D'ordinaire, c'est trop court pour être une phrase ;
    # quand elle attend une réponse (elle vient de poser une question), il compte. L'écoute est une doublure ici : on
    # ne vérifie que la règle de durée.
    bref = array.array("h", [int(0.2 * 32767 * math.sin(2 * math.pi * 220 * i / 16000)) for i in range(int(16000 * 0.14))]).tobytes()
    journal_b, pris_b = Journal(), []
    rb = Reveil(lambda wav: "Oui.", lambda texte, fin: pris_b.append(texte), lambda: None, muet=lambda: False, journal=journal_b)
    horloge_b = [5000.0]

    def donner_b(octets):
        for i in range(0, len(octets), 3200):
            rb.nourrir(octets[i:i + 3200], maintenant=horloge_b[0])
            horloge_b[0] += 0.1

    donner_b(silence(1.5) + bref + silence(1.5))  # personne n'attend de réponse
    rb.attendre()
    sans_attente, trop_courts = list(pris_b), [e for e in journal_b.evenements if e.get("issue") == "trop_court"]
    rb.ecouter_la_suite(8)                         # elle vient de poser une question
    donner_b(bref + silence(1.5))
    rb.attendre()
    avec_attente = list(pris_b)
    rb.arreter()

    # 12. à 14. Les deux moments où elle était sourde et où le début de la phrase d'Alex se perdait (essai à la vraie
    # voix du 2026-12-02, 16 h 13). L'écoute est une doublure, la « voix » un son de 220 Hz : on vérifie le découpage.
    def ton(secondes):
        return array.array("h", [int(0.2 * 32767 * math.sin(2 * math.pi * 220 * i / 16000))
                                 for i in range(int(16000 * secondes))]).tobytes()

    heure = [9000.0]

    def donner_c(detecteur, octets):
        for i in range(0, len(octets), 3200):
            detecteur.nourrir(octets[i:i + 3200], maintenant=heure[0])
            heure[0] += 0.1

    def apres_sa_voix(suite, question):
        """Elle parle une seconde, se tait, puis le micro capte « suite ». Rend (phrases prises, journal)."""
        j, pris, parle = Journal(), [], {"oui": False}
        d = Reveil(lambda wav: "Oui.", lambda texte, fin: pris.append(texte), muet=lambda: parle["oui"], journal=j,
                   horloge=lambda: heure[0], marge=lambda: APRES_UNE_QUESTION if question else APRES_SA_VOIX)
        donner_c(d, silence(1.0))
        parle["oui"] = True
        donner_c(d, ton(1.0))          # sa propre voix, que le micro capte : ignorée
        parle["oui"] = False           # son dernier mot est fini ; le lecteur joue encore 0,5 s de silence
        donner_c(d, suite[:16000])
        if question:
            d.ecouter_la_suite(8)      # le lecteur est fermé : sa phrase finissait par une question, la suite s'ouvre
        donner_c(d, suite[16000:])
        d.attendre()
        d.arreter()
        return pris, j.evenements

    # 12. « oui » commencé 0,1 s après la fin de sa question (0,4 s de voix) : pris en entier.
    oui_pris, oui_journal = apres_sa_voix(silence(0.1) + ton(0.4) + silence(1.5), question=True)
    oui_capte = [e.get("secondes") for e in oui_journal if e.get("issue") == "demande_apres_le_nom"]
    # 13. l'écho de sa propre voix (0,2 s de son juste après elle), sans personne qui répond : rien, avec ou sans question.
    echo_q, echo_q_journal = apres_sa_voix(ton(0.2) + silence(1.5), question=True)
    echo_o, echo_o_journal = apres_sa_voix(ton(0.3) + silence(1.5), question=False)

    # 14. « Ana », puis la demande commencée avant la fin de la reconnaissance du nom : pas de petit son par-dessus,
    # et la demande est captée en entier ; s'il attend le petit son, il est joué, et la demande est prise aussi.
    def apres_son_nom(il_parle_deja, ancienne_facon=False):
        j, pris, signaux = Journal(), [], []
        feu, reveille = threading.Event(), threading.Event()
        textes = iter(["Anna.", "Reprends la vidéo."])

        def ecouter(wav):
            texte = next(textes)
            if texte == "Anna." and il_parle_deja:
                feu.wait(10)  # la reconnaissance de « Ana » dure : pendant ce temps, Alex commence sa demande
            return texte

        def sur_reveil():
            if ancienne_facon:  # avant le 2026-12-02 : le petit son était joué quoi qu'il arrive, et elle n'écoutait pas
                signaux.append(1)
                d.taire(0.4)
            reveille.set()

        d = Reveil(ecouter, lambda texte, fin: pris.append(texte), sur_reveil, journal=j,
                   signal=None if ancienne_facon else lambda: signaux.append(1), horloge=lambda: heure[0])
        donner_c(d, silence(1.0) + ton(0.5) + silence(0.9))   # « Ana », puis le silence qui ferme la phrase
        if il_parle_deja:
            donner_c(d, ton(0.3))                             # le début de sa demande
            feu.set()
            reveille.wait(10)
            donner_c(d, ton(0.7) + silence(1.5))              # la suite de sa demande
        else:
            reveille.wait(10)
            d.attendre()
            donner_c(d, silence(0.5) + ton(1.0) + silence(1.5))  # il attend le petit son, puis parle
        d.attendre()
        d.arreter()
        capte = [e.get("secondes") for e in j.evenements if e.get("issue") == "demande_apres_le_nom"]
        return pris, signaux, capte

    deja_pris, deja_signaux, deja_capte = apres_son_nom(il_parle_deja=True)
    attend_pris, attend_signaux, attend_capte = apres_son_nom(il_parle_deja=False)
    ancien_pris, ancien_signaux, ancien_capte = apres_son_nom(il_parle_deja=True, ancienne_facon=True)

    # 15. Le micro n'est ignoré que tant que sa voix s'entend (voix.s_entend) : plus pendant le silence que la voix
    # laisse après son dernier mot. La voix n'est pas chargée ici : on vérifie la règle, pas le son.
    import queue
    import numpy as np
    import voix as la_voix
    une_seconde = np.sin(2 * np.pi * 220 * np.arange(24000) / 24000).astype(np.float32) * 0.5
    fin_muette = la_voix.silence_final(np.concatenate([une_seconde, np.zeros(12000, dtype=np.float32)]), 24000)
    v = la_voix.Voix.__new__(la_voix.Voix)   # sans charger le modèle de voix
    v.file, v._audible_jusqua = queue.Queue(), float("inf")
    au_repos = v.s_entend()
    v.file.put("une phrase")
    en_parlant = v.s_entend()
    v._audible_jusqua = time.monotonic() - 0.01           # son dernier mot vient de finir ; le lecteur tourne encore
    silence_de_fin, lecteur_ouvert = v.s_entend(), v.occupee()
    v.file.put("une autre phrase")                        # une autre phrase attend : elle parle encore
    entre_deux_phrases = v.s_entend()
    ecrits = [e for e in journal.evenements if "beau" in str(e.get("entendu", "")).lower()]
    from reveil import demande_apres_le_mot
    vocatifs = {"Dis-moi Anna, quelle heure est-il ?": "Quelle heure est-il ?",
                "Quelle heure est-il, Anna ?": "Quelle heure est-il ?",
                "Tu peux baisser le son, Anna ?": "Tu peux baisser le son ?",
                "J'ai vu Anna hier.": None, "Je parlais avec Anna.": None, "Anna, quelle heure est-il ?": "Quelle heure est-il ?"}
    vocatifs_lus = {t: demande_apres_le_mot(t) for t in vocatifs}
    controles = [
        ("1. silence et bruit faible : rien", apres_silence == [] and journal_apres_silence == 0),
        ("2. « Ana, quelle heure est-il ? » → la demande « Quelle heure est-il ? »",
         len(apres_heure) == 1 and "heure" in apres_heure[0].lower() and not apres_heure[0].lower().startswith(("ana", "anna"))),
        ("3. « Il fait beau aujourd'hui. » : oubliée (pas de demande, rien au journal)",
         apres_beau == apres_heure and not ecrits),
        ("4. « Ana. » seul la réveille, et la phrase suivante est la demande",
         reveille == 1 and len(apres_meteo) == 2 and "temps" in apres_meteo[1].lower()),
        ("5. « Ana, mets de la musique » pendant qu'elle parle : ignorée", apres_muet == apres_meteo),
        ("6. plus de 10 s après « Ana » seul, une phrase sans « Ana » est oubliée",
         apres_6 == apres_meteo and reveils_6 == 2),
        ("7. une minute de musique continue : au plus 2 transcriptions", pendant_musique <= 2),
        ("8. « Ana, quelle heure est-il ? » par-dessus la musique → la demande",
         len(demandes_m) == 1 and "heure" in demandes_m[0].lower()),
        ("10. son nom ailleurs qu'en tête quand on lui parle : « Dis-moi Anna, … », « …, Anna ? » → la demande ; "
         "« J'ai vu Anna hier. », « Je parlais avec Anna. » → rien", vocatifs_lus == vocatifs),
        ("9. « Salut Ana, quelle heure est-il ? » → la demande ; « Salut tout le monde. » : oubliée",
         len(apres_salut) == len(apres_6) + 1 and "heure" in apres_salut[-1].lower() and apres_tous == apres_salut),
        ("11. un « oui » très bref : jeté d'ordinaire (trop court), pris quand elle attend une réponse",
         sans_attente == [] and len(trop_courts) == 1 and avec_attente == ["Oui."]),
        ("12. un « oui » commencé dès la fin de sa question (0,1 s après sa voix) est pris, et en entier",
         oui_pris == ["Oui."] and len(oui_capte) == 1 and oui_capte[0] >= 0.38),
        ("13. l'écho de sa propre voix, sans personne qui répond : rien n'est pris, ni après une question ni après "
         "une réponse ordinaire", echo_q == [] and echo_o == []
         and not [e for e in echo_q_journal + echo_o_journal if e.get("type") == "reveil_ecoute"]),
        ("14. « Ana », puis la demande commencée sans attendre : pas de petit son par-dessus, demande captée en "
         "entier ; s'il attend le petit son, il est joué et la demande est prise ; avec l'ancienne façon, la même "
         "demande était coupée",
         deja_pris == ["Reprends la vidéo."] and deja_signaux == [] and deja_capte and deja_capte[0] >= 0.95
         and attend_pris == ["Reprends la vidéo."] and attend_signaux == [1] and attend_capte and attend_capte[0] >= 0.95
         and ancien_signaux == [1] and not (ancien_capte and ancien_capte[0] >= 0.95)),
        ("15. le micro n'est ignoré que tant que sa voix s'entend : plus pendant le silence qu'elle laisse après son "
         "dernier mot (0,5 s ici), mais encore entre deux phrases d'une même réponse",
         abs(fin_muette - 0.5) < 0.01 and not au_repos and en_parlant and not silence_de_fin and lecteur_ouvert
         and entre_deux_phrases),
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\n"
               f"« Ana. » seul, voix d'essai : {len(seul_entendus)} prise(s) pour une qui réveille "
               f"({'trouvée' if seul_ok else 'aucune'}) ; entendu : {seul_entendus}\n"
               f"Demandes reçues : {demandes}\nRéveils (« Ana » seul) : {len(reveils)}\n"
               f"Journal : {journal.evenements}\n"
               f"Son nom ailleurs qu'en tête (texte → demande) : {vocatifs_lus}\n"
               f"Musique : {pendant_musique} transcription(s) en 60 s ; tout ce qui a été transcrit : {transcrits} ; "
               f"demande par-dessus la musique : {demandes_m}\n"
               f"« Oui » dès la fin de sa question : pris {oui_pris}, durée captée {oui_capte} s (dit : 0,4 s) ; écho seul : "
               f"{echo_q} et {echo_o}\n"
               f"Demande commencée sans attendre le petit son : prise {deja_pris}, petit son {deja_signaux}, captée "
               f"{deja_capte} s (dite : 1,0 s) ; en attendant le petit son : {attend_pris}, {attend_signaux}, "
               f"{attend_capte} s ; ancienne façon : {ancien_pris}, {ancien_signaux}, {ancien_capte} s\n"
               "Musique d'essai : des accords synthétiques ; une vraie chanson (voix, batterie) peut faire plus.\n"
               "Pas vérifié ici : le vrai micro du Mac, une télé allumée, une voix d'homme ou lointaine.")
    return commun.ecrire_resultat("essai_reveil", controles, details)


if __name__ == "__main__":
    sys.exit(main())
