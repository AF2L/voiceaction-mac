#!/usr/bin/env python3
"""Essai RÉEL (prend l'écran une minute) : « affiche la semaine prochaine dans l'agenda » dans Chrome, par la vraie
route d'Ana (chef/voiceaction.py), sans le cerveau.

Usage (Ana fermée, VoiceAction et Chrome ouverts, accord d'Alex) :
  ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_agenda_reel.py
Écrit pour vérifier la correction du 2026-12-03 : le 3 décembre, Google Agenda était caché par sa fenêtre « Agenda est
maintenant disponible en mode sombre ! » et la boucle cliquait un onglet. L'essai ouvre l'agenda (un onglet de plus),
relève ce que VoiceAction en voit (gardé dans travail/scene_agenda.json), puis joue la demande :
- page cachée : aucun geste, le cerveau n'est pas consulté, Ana dit qu'elle ne voit presque rien ;
- page visible : « Semaine suivante » est cliqué par le programme, et l'adresse passe à …/week/….
Rien n'est créé ni modifié dans l'agenda. Le cerveau est remplacé par un témoin qui répond « aucun » : s'il est
consulté, l'essai le dit.
"""
import json
import sys
import time
import uuid
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
sys.path.insert(0, str(commun.CHEF.parent / "outils" / "voiceaction"))
PHRASE = "Dans Chrome, affiche la semaine prochaine dans l'agenda."
SORTIE = commun.RESULTATS / "banc-0.8.0" / "agenda-reel-apres-correction.txt"


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def main():
    if commun.vraie_ana_tourne():
        print(commun.ANA_TOURNE)
        return 1
    import bras
    import voiceaction as va
    from porte_voiceaction import PorteVoiceAction

    def semaine(porte, attente):
        vu, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": "chrome",
                                                       "condition": {"url_contains": "/week/"}, "timeout_ms": attente})
        return vu.get("met") is True

    porte = PorteVoiceAction()
    etat = porte.etat()
    for _ in (1, 2):
        d, _e = porte.appeler("voiceaction_act", {"session": porte.session, "request_id": str(uuid.uuid4()),
                                                  "action": {"app": "chrome", "action": "navigate",
                                                             "url": "https://calendar.google.com/"}})
        if d.get("requires_human") and d.get("request_id"):
            porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": d["request_id"]})
        time.sleep(3)
        vu, _e = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": "chrome",
                                                        "condition": {"url_contains": "calendar.google.com"}, "timeout_ms": 5000})
        if vu.get("met") is True:
            break
    time.sleep(3)
    brute, _e = porte.appeler("voiceaction_scene", {"session": porte.session, "app": "chrome", "include_text": False,
                                                    "full": True, "max": 400})
    entrees = bras.lire_scene(brute)
    (commun.RESULTATS.parent / "travail" / "scene_agenda.json").write_text(
        json.dumps(brute.get("entries") or [], ensure_ascii=False, indent=1), encoding="utf-8")
    vus = bras.page_cachee(entrees)
    dessous = [e for e in entrees if e["name"].strip() and not e["zone"].startswith("haut")]
    deja = semaine(porte, 800)
    porte.fermer()

    journal, consulte = Journal(), []
    outil = va.AgirDansApp(journal)
    outil.choisir = lambda voulu, phrase, faits, candidats: consulte.append([c["name"][:30] for c in candidats]) or {"action": "aucun"}
    debut = time.time()
    r = outil.faire({"app": "chrome", "phrase": PHRASE})
    duree = time.time() - debut
    porte = PorteVoiceAction()
    porte.etat()
    apres = semaine(porte, 3000)
    porte.fermer()

    gestes = [e for e in journal.evenements if e["type"] == "bras_geste"]
    choix = [(e.get("par"), e.get("numero")) for e in journal.evenements if e["type"] == "bras_choix"]
    cachee = vus is not None
    if cachee:
        conforme = (not gestes and not consulte and "presque rien de la page" in str(r.get("a_dire")) and not apres)
    else:
        conforme = (r.get("fait_et_prouve") is True and [g["dit"] for g in gestes] == ["cliqué « Semaine suivante »"]
                    and not consulte and apres and not deja)
    lignes = [
        f"Verdict : {'CONFORME' if conforme else 'PAS CONFORME'} — page {'cachée' if cachee else 'visible'} — "
        f"{time.strftime('%Y-%m-%d %H:%M:%S')} — VoiceAction prêt : {etat.get('ready')}", "",
        f"Phrase : {PHRASE}",
        f"Ce que VoiceAction voit de l'agenda : {len(entrees)} contrôles, dont {len(dessous)} sous la barre du navigateur "
        f"et {sum(bras.onglet_du_navigateur(e) for e in entrees)} onglets",
        f"Sous la barre (20 premiers) : {[(e['role'], e['name'][:40], e['zone']) for e in dessous[:20]]}",
        f"Page jugée cachée : {cachee}" + (f" ; visibles : {vus}" if cachee else ""),
        f"Adresse déjà en …/week/… avant la demande : {deja} ; après : {apres}",
        f"Choix : {choix} ; cerveau consulté : {consulte or 'non'}",
        f"Gestes : {[(g['dit'], g['etat'], g['prouve']) for g in gestes]}",
        f"Réponse de l'outil ({duree:.0f} s) : {r}",
        f"Journal : {[(e['type'], e.get('facon'), e.get('etat'), str(e.get('raison', ''))[:120]) for e in journal.evenements if e['type'].startswith('voiceaction')]}",
        "", "Pas essayé ici : le vrai cerveau, la vraie voix, Firefox."]
    SORTIE.write_text("\n".join(lignes) + "\n", encoding="utf-8")
    print("\n".join(lignes))
    return 0 if conforme else 1


if __name__ == "__main__":
    sys.exit(main())
