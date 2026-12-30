#!/usr/bin/env python3
"""Essai : Lia ignore le silence et les phrases que l'écoute invente, et la porte du téléphone se rouvre seule.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_silence.py

Le 2026-11-29 à 16:30, après une relance d'Alex : la porte du téléphone ne s'est pas ouverte (Tailscale pas encore
prêt, et Lia ne réessayait pas) ; puis, sur le Mac, Whisper a « entendu » « Kis », « Vi vale », « Sous-titrage
Société Radio-Canada »… et le cerveau y a répondu, jusqu'à confier un travail à Claude. Le Mac n'avait pas le filtre
de silence du téléphone.

À la voix, par le chemin du Mac (lia.py), quatre enregistrements à la suite :
1. deux secondes de silence → rien n'est demandé au cerveau ;
2. un bruit très faible → rien non plus ;
3. « Sous-titrage Société Radio-Canada », dit pour de vrai → ignoré (phrase inventée par Whisper) ;
4. « Quelle heure est-il ? » → une vraie demande, avec une réponse : un essai qui ignore tout ne prouve rien.
Dans le code : la porte du réseau privé, ratée au départ, se rouvre seule après deux essais ratés.
Pas vérifié ici : le vrai retard de Tailscale au réveil du Mac (simulé par une porte qui refuse deux fois).
"""
import array
import random
import sys
import time
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


def ecrire_wav(chemin, amplitude, secondes=2.0):
    n = int(16000 * secondes)
    valeurs = [int(amplitude * 32767 * random.uniform(-1, 1)) for _ in range(n)] if amplitude else [0] * n
    with wave.open(str(chemin), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(array.array("h", valeurs).tobytes())


def porte_qui_se_rouvre():
    """La porte du réseau privé refuse deux fois (comme Tailscale pas prêt), puis s'ouvre : Lia doit la rouvrir."""
    import porte_validations as pv
    import reglages

    class Journal:
        def __init__(self):
            self.evenements = []

        def ecrire(self, type_, **champs):
            self.evenements.append({"type": type_, **champs})

    class FausseePorte:
        def serve_forever(self):
            time.sleep(0.05)

        def shutdown(self):
            pass

    essais = {"prive": 0}
    vraie = pv.porte_validations

    def fausse(validations, telephones, journal, arreter, hote=None, **_):
        if hote == "100.64.0.250":
            essais["prive"] += 1
            if essais["prive"] <= 3:  # le premier essai, au démarrage, puis deux nouveaux essais ratés
                raise OSError(49, "Can't assign requested address")
        return FausseePorte()

    journal = Journal()
    ancien = (reglages.HOTE_PRIVE_VALIDATIONS, pv.REESSAI_PRIVE)
    try:
        pv.porte_validations, pv.REESSAI_PRIVE = fausse, 0.1
        reglages.HOTE_PRIVE_VALIDATIONS = "100.64.0.250"
        serveurs = pv.ouvrir_portes_validations(None, None, journal, lambda: None)
        au_depart = len(serveurs)
        for _ in range(40):
            if len(serveurs) > au_depart:
                break
            time.sleep(0.05)
    finally:
        pv.porte_validations, pv.REESSAI_PRIVE = vraie, ancien[1]
        reglages.HOTE_PRIVE_VALIDATIONS = ancien[0]
    types = [e["type"] for e in journal.evenements]
    return [
        ("5. au départ, la porte du téléphone ne s'ouvre pas, et Lia prévoit de réessayer",
         au_depart == 1 and "porte_reseau_prive_fermee" in types and "porte_reseau_prive_reessai" in types),
        ("6. après deux nouveaux essais ratés, la porte s'ouvre seule", len(serveurs) == 2
         and "porte_reseau_prive_ouverte" in types and essais["prive"] == 4),
    ]


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    silence, bruit = commun.TRAVAIL / "silence-1.wav", commun.TRAVAIL / "silence-2-bruit.wav"
    ecrire_wav(silence, 0.0)
    ecrire_wav(bruit, 0.008)
    invente, question = commun.TRAVAIL / "silence-3-invente.wav", commun.TRAVAIL / "silence-4-question.wav"
    commun.fabriquer_phrase("Sous-titrage Société Radio-Canada", invente)
    commun.fabriquer_phrase("Quelle heure est-il ?", question)
    sortie, resultat = commun.TRAVAIL / "reponse-silence.wav", commun.TRAVAIL / "resultat-silence.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    debut = time.time()
    r, erreur = commun.lancer_lia([silence, bruit, invente, question], sortie, resultat)
    code = porte_qui_se_rouvre()
    if r is None:
        return commun.ecrire_resultat("essai_silence", [("le programme a tourné jusqu'au bout", False), *code],
                                      f"Le programme n'a pas tourné :\n{erreur}")
    demandes = [e for e in r["evenements"] if e["type"] == "demande"]
    ignorees = [e for e in r["evenements"] if e["type"] == "hallucination_ignoree"]
    autres = [e for e in demandes if "heure" not in e.get("entendu", "").lower()
              and "radio" not in e.get("entendu", "").lower()]
    controles = [
        ("1-2. le silence et le bruit très faible ne sont pas envoyés au cerveau", not autres),
        ("3. « Sous-titrage Société Radio-Canada » est ignoré", bool(ignorees)
         and not any("radio" in e.get("entendu", "").lower() for e in demandes)),
        ("4. « Quelle heure est-il ? » est une vraie demande, avec une réponse",
         len(demandes) == 1 and "heure" in demandes[0].get("entendu", "").lower()
         and bool(r["tours"]) and bool(r["tours"][-1].get("reponse"))),
        *code,
    ]
    details = (f"Durée : {time.time() - debut:.0f} s\nDemandes reçues par le cerveau : {[e.get('entendu') for e in demandes]}\n"
               f"Phrases inventées ignorées : {[e.get('entendu') for e in ignorees]}\n"
               f"Réponse : {[t.get('reponse') for t in r['tours']]}\n"
               "Pas vérifié ici : le vrai retard de Tailscale au réveil du Mac (simulé).")
    return commun.ecrire_resultat("essai_silence", controles, details)


if __name__ == "__main__":
    sys.exit(main())
