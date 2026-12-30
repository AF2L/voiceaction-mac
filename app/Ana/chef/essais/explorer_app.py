#!/usr/bin/env python3
"""Exploration d'une app par les bras d'Ana, sur la VRAIE VoiceAction (hors série, accord d'Alex à chaque fois).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/explorer_app.py telegram "ouvre les Réglages" …

Demande d'Alex (2026-12-04) : « explorer une nouvelle application grâce à ce système, et voir ce que ça donne à la
sortie, si Ana arrive à s'en servir sans avoir oublié le reste ». Pour chaque tâche (des gestes d'affichage seulement,
jamais d'envoi : le garde-fou des bras refuse envoyer, supprimer, payer) :
1. les bras d'Ana la font en explorant (voir puis agir, chef/bras.py) ;
2. une réussite prouvée est proposée à VoiceAction (elle entre « à confirmer » dans la liste de l'app) ;
3. VoiceAction la rejoue elle-même (run_action) : sa preuve la rend « sûre » ;
4. Ana la refait par sa route (« Dans Telegram, ouvre … »), comme Alex le dirait.
Écrit chef/essais/travail/exploration-<app>.txt (dernière ligne « BILAN … ») et le journal à côté.
"""
import json
import sys
import time
import uuid
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI.parent))

import actions  # noqa: E402
import bras  # noqa: E402
import voiceaction as va  # noqa: E402

TRAVAIL = ICI / "travail"
AUTRES_APPS = {"safari": ("Safari", "com.apple.Safari")}
NAVIGATEURS = ("safari", "chrome", "firefox")  # pas dans voiceaction.APPS (pas un outil d'Ana à ce jour)


class Journal:
    def __init__(self, chemin):
        self.chemin, self.evenements = chemin, []

    def ecrire(self, type_, **champs):
        e = {"heure": time.strftime("%Y-%m-%dT%H:%M:%S"), "type": type_, **champs}
        self.evenements.append(e)
        with self.chemin.open("a", encoding="utf-8") as f:
            f.write(json.dumps(e, ensure_ascii=False) + "\n")


def liste_de(app_porte):
    for a in actions.listes():
        if actions.app_porte(a) and actions.app_porte(a)[0] == app_porte:
            return a
    return None


def main():
    app, taches = sys.argv[1].lower(), sys.argv[2:]
    nom, ident = va.APPS.get(app) or AUTRES_APPS[app]
    TRAVAIL.mkdir(exist_ok=True)
    bilan = TRAVAIL / f"exploration-{app}.txt"
    journal = Journal(TRAVAIL / f"exploration-{app}.jsonl")
    lignes = [f"Exploration de {nom} — {time.strftime('%Y-%m-%d %H:%M')}", ""]
    agir = va.AgirDansApp(journal)
    if not va._ouvrir(va.VOICEACTION, va._voiceaction_repond) or not va._ouvrir(ident, lambda: va._ouverte(ident)):
        lignes.append(f"BILAN : {nom} ou VoiceAction ne s'est pas ouvert")
        bilan.write_text("\n".join(lignes) + "\n", encoding="utf-8")
        return 1
    actions.oublier()
    avant = {a["id"] for a in (actions.liste(liste_de(app)["slug"]) or {}).get("actions", [])} if liste_de(app) else set()
    reussies, proposees = 0, 0
    # Un navigateur ne crée pas sa liste par propose_action : elle doit exister (exploration de VoiceAction, lancée
    # par Alex dans Apprentissage), et on la nomme (session VoiceAction, 2026-12-04).
    liste_nav = liste_de(app)["slug"] if app in NAVIGATEURS and liste_de(app) else None
    if app in NAVIGATEURS and not liste_nav:
        lignes.append(f"BILAN : {nom} n'a pas encore de liste : lance d'abord son exploration dans VoiceAction")
        bilan.write_text("\n".join(lignes) + "\n", encoding="utf-8")
        return 1
    porte = va.PorteVoiceAction()
    try:
        porte.etat()
        for tache in taches:
            va._mettre_devant(ident)
            r = bras.Bras(porte, journal).faire(app, tache)
            prouves = [g for g in r["gestes"] if g.get("prouve")]
            fini = r["etat"] == "fini" and prouves and len(prouves) == len(r["gestes"])
            ok = agir.proposer(porte, app, r["gestes"], liste=liste_nav) if fini else False
            reussies += bool(fini)
            proposees += bool(ok)
            lignes.append(f"1. exploration « {tache} » : {'réussie' if fini else r['etat']} — gestes : "
                          f"{[g['dit'] for g in r['gestes']]}" + ("" if fini else f" — {r['raison'][:120]}")
                          + (" — proposée à VoiceAction" if ok else ""))
            time.sleep(1)
            if app in NAVIGATEURS:  # refermer un panneau ou une bulle ouverte avant la tâche suivante (Échap)
                porte.appeler("voiceaction_act", {"session": porte.session, "request_id": str(uuid.uuid4()),
                                                  "action": {"app": app, "action": "dismiss"}})
                time.sleep(0.5)
    finally:
        porte.fermer()

    actions.oublier()
    liste = liste_de(app)
    nouvelles = [a for a in (actions.liste(liste["slug"]) or {}).get("actions", []) if a["id"] not in avant] if liste else []
    lignes.append("")
    lignes.append(f"2. liste de {nom} dans VoiceAction : {'aucune' if not liste else liste['slug']} ; "
                  f"{len(nouvelles)} action(s) nouvelle(s) : {[(a['id'], a['nom'], a['etat']) for a in nouvelles]}")

    prouvees = 0
    porte = va.PorteVoiceAction()
    try:
        porte.etat()
        for a in nouvelles:
            if a.get("parametres") or a.get("famille"):
                continue
            va._mettre_devant(ident)
            d, erreur = porte.appeler("voiceaction_run_action", {"session": porte.session, "request_id": str(uuid.uuid4()),
                                                                 "app": app, "id": a["id"],
                                                                 **({"liste": liste["slug"]} if app in NAVIGATEURS else {})})
            if d.get("requires_human"):
                porte.appeler("voiceaction_instruct", {"session": porte.session, "request_id": str(uuid.uuid4()),
                                                       "text": "stop"})
            prouvees += bool(d.get("preuve")) and not erreur
            lignes.append(f"3. VoiceAction rejoue « {a['nom']} » : état {d.get('state')}, preuve {bool(d.get('preuve'))}"
                          + (f" — {str(d.get('error'))[:120]}" if d.get("error") else ""))
            time.sleep(1)
    finally:
        porte.fermer()

    # 4. Ana, par sa route, comme Alex le dirait (la vraie boîte d'outils, la vraie VoiceAction)
    from outils import Boite, Minuteurs, Tour
    boite = Boite(journal, Minuteurs(journal, lambda p: None))
    actions.oublier()
    if liste:  # l'app explorée est peut-être « en sommeil » (actions.py) : réveillée le temps de cet essai
        actions.EVEILLEES.add(liste["slug"])
    refaites = 0
    for a in (actions.liste(liste["slug"]) or {}).get("actions", []) if liste else []:
        if a["id"] not in {n["id"] for n in nouvelles} or a.get("parametres"):
            continue
        libelle = actions.nom_clair(a).replace("ouvrir ", "", 1)
        phrase = f"Dans {nom}, ouvre {libelle}."
        va._mettre_devant(ident)
        rep = boite.apprentissage.traiter(phrase, Tour(entendu=phrase))
        ok = bool(rep) and rep[0].startswith("C'est fait")
        refaites += ok
        lignes.append(f"4. Ana : « {phrase} » → {rep}")
        time.sleep(1)
    sait = actions.ce_que_je_sais_faire(f"Qu'est-ce que tu sais faire dans {nom} ?")
    lignes.append(f"4. Ana : « Qu'est-ce que tu sais faire dans {nom} ? » → {sait}")
    lignes.append("")
    lignes.append(f"BILAN : {reussies}/{len(taches)} tâches réussies en explorant, {proposees} proposées, "
                  f"{len(nouvelles)} nouvelles dans la liste, {prouvees} prouvées par VoiceAction, "
                  f"{refaites} refaites par Ana à la voix (texte)")
    bilan.write_text("\n".join(lignes) + "\n", encoding="utf-8")
    print("\n".join(lignes))
    return 0


if __name__ == "__main__":
    sys.exit(main())
