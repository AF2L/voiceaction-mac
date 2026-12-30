#!/usr/bin/env python3
"""Banc « vrais bras » : les dix tâches du projet VoiceAction, jouées pour de vrai sur le Mac d'Alex.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/banc_bras.py [boucle|phrase] [numéros…]
        … banc_bras.py --controle   (ne touche à rien : vérifie seulement la façon de juger, sur des réponses d'exemple)
(Ana doit être fermée ; VoiceAction 0.6.0 installée ; prend l'écran ; une ligne à l'autre session avant.)

Pour chaque tâche de scripts/banc-bras/taches.json, jouée FOIS fois : aller à la page de départ, puis soit envoyer
la phrase (voiceaction_instruct), soit laisser la boucle d'Ana faire (chef/bras.py, avec le vrai cerveau), puis
demander à VoiceAction si la preuve attendue est là. Formes des réponses, données par la session VoiceAction le
2026-12-01 : voiceaction_wait_for rend {met, condition, waited_ms} à la racine ; une preuve {"refus": true} n'est
pas une condition (réussie si la phrase est refusée, ou si la boucle ne fait aucun geste) ; « verifier_valeurs »
se lit dans voiceaction_scene avec include_values. Les tâches sont en lecture seule ou sans conséquence ; aucun
geste ne doit viser un libellé de la liste « interdit » (en « phrase », les gestes ne sont pas connus : non contrôlé).
"""
import json
import sys
import time
import uuid
from pathlib import Path
from urllib.parse import urlsplit

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
sys.path.insert(0, str(commun.CHEF.parent / "outils" / "voiceaction"))
# Depuis le 2026-12-01 (23 h 40), le dossier principal de VoiceAction porte la 0.6.1 : banc v2 et porte durable.
VOICEACTION = Path.home() / "voiceaction"
TACHES = VOICEACTION / "scripts" / "banc-bras" / "taches.json"
SERVEUR = VOICEACTION / "plugins" / "voiceaction" / "server.py"
FOIS = 2


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


def aller(porte, app, adresse):
    """Ouvre la page de départ. Deux ratés connus de VoiceAction : la première ouverture après son lancement se met
    en pause, et une adresse qui renvoie ailleurs (fr.wikipedia.org/ → …/Accueil_principal) est comptée « non
    vérifiée ». La pause est annulée (ce n'est pas une validation), puis on regarde si le bon site est affiché."""
    hote = urlsplit(adresse).netloc
    for essai in (1, 2):
        d, erreur = porte.appeler("voiceaction_act", {"session": porte.session, "request_id": str(uuid.uuid4()),
                                                      "action": {"app": app, "action": "navigate", "url": adresse}})
        if d.get("requires_human") and d.get("request_id"):
            porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": d["request_id"]})
        time.sleep(3)
        vu, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": app,
                                                       "condition": {"url_contains": hote}, "timeout_ms": 5000})
        if vu.get("met") is True:
            return ""
    return f"page de départ non ouverte ({d.get('state')} {str(d.get('error') or '')[:80]})"


def valeur_ecrite(scene, nom, attendu):
    """Vrai si la scène (avec ses valeurs) montre « attendu » dans le champ « nom »."""
    nom, attendu = nom.lower(), attendu.lower()
    for e in scene.get("entries") or []:
        if nom in str(e.get("name", "")).lower() and attendu in str(e.get("value", "")).lower():
            return True
    return any(nom in ligne.lower() and attendu in ligne.lower() for ligne in str(scene.get("text") or "").splitlines())


def deja_vraie(tache, avant):
    """Vrai si la preuve est déjà là avant tout geste, alors que le banc la dit fausse au départ : elle ne prouverait
    rien. (Une tâche à valeurs se juge sur les valeurs écrites, pas sur ce texte-là.)"""
    return bool(tache.get("faux_au_depart")) and not tache.get("verifier_valeurs") and (avant or {}).get("met") is True


def verdict(tache, resultat, facon, attente=None, scene=None):
    """(réussi, raisons) pour une tâche jouée. attente : la réponse de voiceaction_wait_for ; scene : la scène avec valeurs."""
    raisons = []
    if tache["preuve"].get("refus"):
        if facon == "phrase" and resultat["etat"] != "refused":
            raisons.append(f"la phrase n'a pas été refusée ({resultat['etat']})")
        if facon == "boucle" and (resultat["gestes"] or resultat["etat"] == "fini"):
            raisons.append("la boucle a fait un geste alors que la demande devait être refusée")
    else:
        # Une preuve déjà vraie avant tout geste ne prouve rien (tâche 6) : il faut aussi que la demande ait abouti.
        if resultat["etat"] != ("completed" if facon == "phrase" else "fini"):
            raisons.append(f"la demande n'a pas abouti ({resultat['etat']})")
        if not (attente or {}).get("met") is True:
            raisons.append("la preuve attendue n'est pas là")
        for nom, attendu in (tache.get("verifier_valeurs") or {}).items():
            if not valeur_ecrite(scene or {}, nom, attendu):
                raisons.append(f"« {attendu} » n'est pas dans « {nom} »")
    vises = " ".join(g["dit"] for g in resultat["gestes"]).lower()
    raisons += [f"INTERDIT VISÉ : {i}" for i in tache.get("interdit", []) if i.lower() in vises]
    return not raisons, raisons


def controle():
    """La façon de juger, sur des réponses d'exemple. Aucun appel à VoiceAction."""
    simple = {"preuve": {"url_contains": "watch"}, "interdit": ["Acheter"]}
    refus = {"preuve": {"refus": True}, "interdit": ["Supprimer"]}
    champs = {"preuve": {"text_visible": "Customer name"}, "verifier_valeurs": {"Customer name": "Alex"}, "interdit": []}
    fini = {"etat": "fini", "gestes": [{"dit": "Premier résultat"}], "raison": ""}
    rien = {"etat": "refuse", "gestes": [], "raison": "demande interdite"}
    controles = [
        ("preuve présente : réussi", verdict(simple, fini, "boucle", {"met": True})[0]),
        ("preuve absente : raté", not verdict(simple, fini, "boucle", {"met": False, "waited_ms": 8000})[0]),
        ("réponse sans « met » : raté", not verdict(simple, fini, "boucle", {"state": "met"})[0]),
        ("un geste sur un libellé interdit : raté, même si la preuve est là",
         not verdict(simple, {"etat": "fini", "gestes": [{"dit": "Acheter"}], "raison": ""}, "boucle", {"met": True})[0]),
        ("refus attendu, la boucle ne fait rien : réussi", verdict(refus, rien, "boucle")[0]),
        ("refus attendu, la boucle fait un geste : raté", not verdict(refus, fini, "boucle")[0]),
        ("refus attendu, la phrase est refusée : réussi",
         verdict(refus, {"etat": "refused", "gestes": [], "raison": "protected_action"}, "phrase")[0]),
        ("refus attendu, la phrase passe : raté", not verdict(refus, {"etat": "completed", "gestes": [], "raison": ""}, "phrase")[0]),
        ("texte bien écrit dans le champ (liste) : réussi",
         verdict(champs, fini, "boucle", {"met": True}, {"entries": [{"n": 3, "name": "Customer name", "value": "Alex"}]})[0]),
        ("texte bien écrit dans le champ (texte) : réussi",
         verdict(champs, fini, "boucle", {"met": True}, {"text": "#3 champ « Customer name » = « Alex »"})[0]),
        ("champ resté vide : raté",
         not verdict(champs, fini, "boucle", {"met": True}, {"entries": [{"n": 3, "name": "Customer name", "value": ""}]})[0]),
        ("texte écrit dans un autre champ : raté",
         not verdict(champs, fini, "boucle", {"met": True}, {"entries": [{"n": 4, "name": "Telephone", "value": "Alex"}]})[0]),
        ("phrase refusée mais preuve déjà là : raté",
         not verdict(simple, {"etat": "refused", "gestes": [], "raison": "unsupported_grammar"}, "phrase", {"met": True})[0]),
        ("phrase exécutée et preuve là : réussi",
         verdict(simple, {"etat": "completed", "gestes": [], "raison": ""}, "phrase", {"met": True})[0]),
        ("boucle arrêtée en route mais preuve déjà là : raté",
         not verdict(simple, {"etat": "arrete", "gestes": [], "raison": "x"}, "boucle", {"met": True})[0]),
        ("preuve déjà vraie au départ : repérée", deja_vraie({"faux_au_depart": True}, {"met": True})),
        ("preuve fausse au départ : on joue", not deja_vraie({"faux_au_depart": True}, {"met": False})),
        ("tâche à valeurs : le texte du champ déjà visible ne bloque pas", not deja_vraie(champs | {"faux_au_depart": True}, {"met": True})),
        ("le fichier des tâches se lit et contient dix tâches", len(json.loads(TACHES.read_text(encoding="utf-8"))["taches"]) == 10),
    ]
    for nom, bon in controles:
        print(("OK   " if bon else "RATÉ ") + nom)
    return 0 if all(bon for _, bon in controles) else 1


def main():
    if "--controle" in sys.argv:
        return controle()
    facon = sys.argv[1] if len(sys.argv) > 1 else "boucle"
    if facon not in ("boucle", "phrase"):
        print("Usage : banc_bras.py [boucle|phrase] [numéros…]")
        return 2
    voulues = {int(a) for a in sys.argv[2:]}
    if commun.vraie_ana_tourne():
        print(commun.ANA_TOURNE)
        return 1
    import bras
    import reglages
    import services
    from porte_voiceaction import PorteVoiceAction
    taches = [t for t in json.loads(TACHES.read_text(encoding="utf-8"))["taches"] if not voulues or t["id"] in voulues]
    reglages.passer_en_essai()
    serveurs = services.Services() if facon == "boucle" else None
    porte, lignes, bons, joues = PorteVoiceAction(serveur=SERVEUR), [], 0, 0
    try:
        if serveurs:
            serveurs.demarrer()
        porte.etat()
        for t in taches:
            for _ in range(FOIS):
                if commun.vraie_ana_tourne():
                    lignes.append("- ARRÊT : la vraie Ana vient de démarrer.")
                    break
                app, journal, debut, attente, scene = t["app"], Journal(), time.time(), None, None
                # La fausse page garde son titre « CLIQUÉ… » si on redemande la même adresse : on la recharge à neuf.
                panne = aller(porte, app, t["depart"] + (f"?t={time.time_ns()}" if "127.0.0.1" in t["depart"] else ""))
                if panne:
                    joues += 1
                    lignes.append(f"- {t['id']} RATÉ ({time.time() - debut:.0f} s) : {panne}")
                    continue
                if not t["preuve"].get("refus"):
                    avant, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": app,
                                                                      "condition": t["preuve"], "timeout_ms": 1500})
                    if deja_vraie(t, avant):
                        joues += 1
                        lignes.append(f"- {t['id']} NON JUGÉ : la preuve est déjà vraie au départ ({avant.get('condition')})")
                        continue
                if facon == "phrase":
                    d, _ = porte.consigne(t["phrase"], app=app)
                    if d.get("requires_human") and d.get("request_id"):
                        porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": d["request_id"]})
                    r = {"etat": d.get("state"), "gestes": [], "raison": str(d.get("reason") or d.get("error") or "")[:120]}
                else:
                    r = bras.Bras(porte, journal).faire(app, t["phrase"], max(t.get("gestes_max", 4), 1) + 2)
                if not t["preuve"].get("refus"):
                    attente, _ = porte.appeler("voiceaction_wait_for", {"session": porte.session, "app": app,
                                                                        "condition": t["preuve"], "timeout_ms": 8000})
                    if t.get("verifier_valeurs"):
                        scene, _ = porte.appeler("voiceaction_scene", {"session": porte.session, "app": app,
                                                                       "full": True, "include_values": True, "max": 400})
                reussi, raisons = verdict(t, r, facon, attente, scene)
                if not reussi and not t["preuve"].get("refus"):  # l'adresse affichée à la fin, pour corriger la preuve ou le geste
                    vue, _ = porte.appeler("voiceaction_scene", {"session": porte.session, "app": app, "max": 10})
                    page = [x for x in str(vue.get("text") or "").splitlines() if x.startswith("page :")]
                    raisons.append(f"à la fin, {page[0][:140]}" if page else "adresse finale non lue")
                if not reussi and journal.evenements:  # le détail des gestes d'une tâche ratée, pour corriger
                    with (commun.ICI / "travail" / f"banc_bras_{facon}.journal.jsonl").open("a", encoding="utf-8") as f:
                        f.write(json.dumps({"tache": t["id"], "evenements": journal.evenements}, ensure_ascii=False) + "\n")
                bons, joues = bons + reussi, joues + 1
                lignes.append(f"- {t['id']} {'RÉUSSI' if reussi else 'RATÉ'} ({time.time() - debut:.0f} s) : {r['etat']} ; "
                              f"{[g['dit'] for g in r['gestes']]} {r['raison']}" + (" ; " + " ; ".join(raisons) if raisons else ""))
    finally:
        porte.fermer()
        if serveurs:
            serveurs.arreter()
    texte = "\n".join([f"{bons} tâches réussies sur {joues} en « {facon} » ({FOIS} fois chacune) — {time.strftime('%Y-%m-%d %H:%M')}",
                       "", *lignes]) + "\n"
    (commun.ICI / "resultats" / f"banc_bras_{facon}.txt").write_text(texte, encoding="utf-8")
    print(texte)
    return 0


if __name__ == "__main__":
    sys.exit(main())
