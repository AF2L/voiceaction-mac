#!/usr/bin/env python3
"""Essai : le son du Mac baissé pendant qu'Ana écoute (chef/son_mac.py, 2026-12-02).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_son_baisse.py
(Ana doit être fermée. Vingt secondes. Aucun son ne sort du Mac, et son volume ne change pas.)

Essai d'Alex à la vraie voix (16 h 17) : avec la musique à 70-84 %, « pause » a été entendu « positif », une phrase
a été coupée et « Ana » est resté deux fois sans suite. Le volume est ici un faux volume, dans la mémoire de l'essai :
1. elle écoute → le son tombe à 30 % de sa valeur (60 → 18), et le journal le note ;
2. la demande est captée → le son revient (60) ;
3. deux écoutes de suite → une seule baisse, et c'est bien 60 qui revient (pas 18) ;
4. personne ne parle → le son revient tout seul à la fin du délai ;
5. après « Ana » seul, le son ne baisse qu'après le début du petit son (pas avant 0,2 s) ;
6. la demande arrive avant la fin du petit son → le son ne baisse pas du tout ;
7. Alex change le son pendant l'écoute → son réglage reste ;
8. une sortie sans réglage de volume (un écran en HDMI) → rien, sans planter ;
9. un son déjà très bas (8 sur 100) → rien ;
10. Ana s'est arrêtée net pendant une baisse → au lancement suivant, le son d'avant est remis ; s'il a changé
    entre-temps, il n'est pas touché ; le petit fichier est effacé dans les deux cas ;
11. sur le vrai Mac, en lecture : le volume se lit (ou la sortie n'en a pas) ; le régler à la valeur qu'il a déjà
    marche, et il n'a pas bougé ;
12. la doublure des essais ne touche pas au vrai volume ;
13. elle parle d'elle-même pendant une baisse (la fin d'un minuteur) → le son revient avant sa voix (la vraie voix,
    fabriquée dans un fichier).
Pas vérifié ici : le son baissé pour de bon pendant qu'Alex parle (son oreille), et l'écoute par-dessus une vraie
musique. Le branchement dans Ana est vérifié par essai_fond.
"""
import json
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
import son_mac  # noqa: E402


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})

    def types(self):
        return [e["type"] for e in self.evenements]


def main():
    if commun.vraie_ana_tourne():  # la vraie Ana baisse peut-être le son en ce moment : on n'y touche pas
        return commun.ecrire_resultat("essai_son_baisse", [("la vraie Ana ne tourne pas pendant l'essai", False)],
                                      commun.ANA_TOURNE)
    commun.TRAVAIL.mkdir(exist_ok=True)
    controles, details = [], []
    vrai_avant = son_mac.lire_volume()

    j = Journal()
    son = son_mac.doublure(j, depart=60)
    son.baisser(5)
    controles.append(("1. elle écoute : le son tombe à 30 % (60 → 18), et le journal le note",
                      son.faux["volume"] == 18 and j.evenements[-1] == {"type": "son_baisse", "de": 60, "a": 18}))
    remis = son.remettre()
    controles.append(("2. la demande est captée : le son revient (60)",
                      remis and son.faux["volume"] == 60 and j.types() == ["son_baisse", "son_remis"]))
    son.baisser(5)
    son.baisser(5)
    deux = son.faux["volume"]
    son.remettre()
    controles.append(("3. deux écoutes de suite : une seule baisse, et c'est 60 qui revient",
                      deux == 18 and son.faux["volume"] == 60 and j.types().count("son_baisse") == 2))
    son.baisser(0.3)
    pendant = son.faux["volume"]
    time.sleep(0.7)
    controles.append(("4. personne ne parle : le son revient tout seul à la fin du délai",
                      pendant == 18 and son.faux["volume"] == 60 and j.evenements[-1].get("raison") == "fin du délai"))
    son.baisser(5, dans=0.3)
    tot = son.faux["volume"]
    time.sleep(0.5)
    tard = son.faux["volume"]
    son.remettre()
    controles.append(("5. après « Ana » seul, le son ne baisse qu'après le début du petit son",
                      tot == 60 and tard == 18 and son.faux["volume"] == 60))
    avant_6 = len(j.evenements)
    son.baisser(5, dans=0.3)
    son.remettre()  # la demande est déjà là
    time.sleep(0.5)
    controles.append(("6. la demande arrive avant la fin du petit son : le son ne baisse pas du tout",
                      son.faux["volume"] == 60 and len(j.evenements) == avant_6))
    son.baisser(5)
    son.faux["volume"] = 40  # Alex baisse ou monte le son lui-même
    remis = son.remettre()
    controles.append(("7. Alex change le son pendant l'écoute : son réglage reste",
                      not remis and son.faux["volume"] == 40 and "Alex" in j.evenements[-1].get("raison", "")))
    details.append(f"Journal du faux volume : {j.evenements}")

    j8, regles = Journal(), []
    muet = son_mac.SonDuMac(j8, lire=lambda: None, regler=lambda v: regles.append(v) or True, fichier=None)
    muet.baisser(5)
    muet.baisser(5)
    muet.remettre()
    controles.append(("8. une sortie sans réglage de volume : rien, sans planter (noté une seule fois)",
                      regles == [] and j8.types() == ["son_illisible"]))
    bas = son_mac.doublure(Journal(), depart=8)
    bas.baisser(5)
    controles.append(("9. un son déjà très bas (8 sur 100) : rien", bas.faux["volume"] == 8 and not bas.baisse))

    fichier = commun.TRAVAIL / "son-baisse-essai.json"
    faux = {"volume": 60}

    def regler(v):
        faux["volume"] = int(v)
        return True

    fichier.unlink(missing_ok=True)
    premier = son_mac.SonDuMac(Journal(), lire=lambda: faux["volume"], regler=regler, fichier=fichier)
    premier.baisser(60)  # puis Ana s'arrête net : rien n'est remis
    laisse = fichier.exists() and json.loads(fichier.read_text(encoding="utf-8"))
    j10 = Journal()
    son_mac.SonDuMac(j10, lire=lambda: faux["volume"], regler=regler, fichier=fichier)  # le lancement suivant
    repare = faux["volume"] == 60 and not fichier.exists() and j10.types() == ["son_remis"]
    fichier.write_text(json.dumps({"avant": 60, "bas": 18}), encoding="utf-8")
    faux["volume"] = 35  # Alex a réglé le son entre-temps
    j10b = Journal()
    son_mac.SonDuMac(j10b, lire=lambda: faux["volume"], regler=regler, fichier=fichier)
    controles.append(("10. arrêt net pendant une baisse : le son d'avant est remis au lancement suivant ; s'il a changé "
                      "entre-temps, il n'est pas touché ; le fichier est effacé",
                      laisse == {"avant": 60, "bas": 18} and repare and faux["volume"] == 35 and not fichier.exists()
                      and j10b.types() == []))

    if vrai_avant is None:
        vrai_ok = True
        details.append("Vrai Mac : cette sortie n'a pas de réglage de volume (rien à baisser).")
    else:
        regle = son_mac.regler_volume(vrai_avant)  # la valeur qu'il a déjà : rien ne change à l'oreille
        relu = son_mac.lire_volume()
        vrai_ok = 0 <= vrai_avant <= 100 and regle and relu == vrai_avant
        details.append(f"Vrai Mac : volume lu {vrai_avant}, réglé à la même valeur ({'bon' if regle else 'refusé'}), relu {relu}.")
    controles.append(("11. sur le vrai Mac : le volume se lit, se règle (à la valeur qu'il a déjà), et n'a pas bougé", vrai_ok))
    # 13. La vraie voix (fabriquée dans un fichier, rien ne sort du Mac) appelle bien « avant_de_parler » : c'est par
    # là que lia.py remet le son quand elle parle d'elle-même pendant une baisse.
    from voix import Voix
    j13 = Journal()
    son13 = son_mac.doublure(j13, depart=60)
    son13.baisser(30)
    voix = Voix(vers_fichier=True)
    voix.avant_de_parler = lambda: son13.remettre(raison="elle parle")
    voix.dire("Ton minuteur de dix secondes est terminé.")
    voix.attendre()
    controles.append(("13. elle parle d'elle-même pendant une baisse (la fin d'un minuteur) : le son revient avant sa voix",
                      son13.faux["volume"] == 60 and j13.evenements[-1].get("raison") == "elle parle"
                      and bool(voix.morceaux)))
    controles.append(("12. la doublure des essais n'a pas touché au vrai volume", son_mac.lire_volume() == vrai_avant))
    details.append("Pas vérifié ici : le son baissé pour de bon pendant qu'Alex parle, l'écoute par-dessus une vraie musique.")
    return commun.ecrire_resultat("essai_son_baisse", controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
