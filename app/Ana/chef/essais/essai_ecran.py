#!/usr/bin/env python3
"""Essai : l'écran de Lia suit ce qu'elle fait (ecran.py, 2026-12-01).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_ecran.py

Demande d'Alex : brancher Lia (le coin du Mac, puis l'Echo) sur le système de voix, pour qu'elle réagisse à ce
qu'il demande. L'écran lit GET /inbox sur 127.0.0.1 (port d'essai 8296).
1. La porte, seule (sans Lia) : un état neuf se lit, une demande qui attend reçoit le changement suivant, une demande
   sans changement reçoit « rien de neuf » (304) ; seule l'app du coin (origine lia://app) a la permission de lire,
   pas une page web quelconque ; « elle écoute » se lit.
2. À la voix, par le vrai chemin du Mac (lia.py), pendant qu'un lecteur suit l'écran comme le coin du Mac :
   a. deux secondes de silence → « Je n'ai rien entendu » (puzzled), puis repos ;
   b. « Quelle heure est-il ? » → elle réfléchit, regarde l'heure, parle (la phrase dite, avec sa durée), puis repos ;
   c. « Quel temps fera-t-il demain à Lyon ? » (pas encore branché) → elle le dit, puis « gênée » (embarrassed),
      puis repos.
Pas vérifié ici : l'Echo (pas encore là) ; le chemin du téléphone (même module, appelé par parole.py).
"""
import array
import json
import sys
import threading
import time
import urllib.error
import urllib.request
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT_ESSAI = 8296


def lire(port, etag="", attente=0, origine=None):
    """Une lecture de l'écran : (code, état, etag, en-têtes)."""
    req = urllib.request.Request(f"http://127.0.0.1:{port}/inbox?wait={attente}")
    if etag:
        req.add_header("If-None-Match", etag)
    if origine:
        req.add_header("Origin", origine)
    try:
        with urllib.request.urlopen(req, timeout=attente + 5) as r:
            return r.status, json.loads(r.read())["lia"], r.headers.get("ETag", ""), dict(r.headers)
    except urllib.error.HTTPError as e:
        return e.code, None, e.headers.get("ETag", ""), dict(e.headers)


def porte_seule():
    import ecran as module

    e = module.Ecran()
    serveur = e.ouvrir(port=PORT_ESSAI + 10)
    port = PORT_ESSAI + 10
    try:
        code, lia, etag, _ = lire(port)
        neuf = code == 200 and lia["mood"] == "idle" and etag
        # une demande qui attend reçoit le changement suivant
        recu = {}
        fil = threading.Thread(target=lambda: recu.update(r=lire(port, etag, 5)))
        fil.start()
        time.sleep(0.4)
        e.reflechit("Je regarde l'heure…")
        fil.join(6)
        attend = bool(recu) and recu["r"][0] == 200 and recu["r"][1]["mood"] == "thinking"
        # sans changement : 304 après l'attente
        code2, _, etag2, _ = lire(port, recu["r"][2] if recu else "", 1)
        rien = code2 == 304
        # permission : l'app du coin oui, une page web non
        _, _, _, h_coin = lire(port, origine="lia://app")
        _, _, _, h_web = lire(port, origine="https://exemple.com")
        coin = h_coin.get("Access-Control-Allow-Origin") == "lia://app" and "ETag" in h_coin.get("Access-Control-Expose-Headers", "")
        web = "Access-Control-Allow-Origin" not in h_web
        e.ecoute()
        _, lia3, _, _ = lire(port)
        ecoute = lia3["mood"] == "listening"
    finally:
        serveur.shutdown()
        serveur.server_close()
    return [
        ("1. la porte rend l'état et son ETag", bool(neuf)),
        ("1. une demande qui attend reçoit le changement suivant (« Je regarde l'heure… »)", attend),
        ("1. sans changement, la porte répond « rien de neuf » (304)", rien),
        ("1. seule l'app du coin (lia://app) a la permission de lire ; une page web non", coin and web),
        ("1. « elle écoute » se lit", ecoute),
    ]


def ecrire_silence(chemin, secondes=2.0):
    with wave.open(str(chemin), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(16000)
        w.writeframes(array.array("h", [0] * int(16000 * secondes)).tobytes())


def main():
    commun.TRAVAIL.mkdir(exist_ok=True)
    debut = time.time()
    porte = porte_seule()
    silence = commun.TRAVAIL / "ecran-1-silence.wav"
    heure, meteo = commun.TRAVAIL / "ecran-2-heure.wav", commun.TRAVAIL / "ecran-3-meteo.wav"
    ecrire_silence(silence)
    commun.fabriquer_phrase("Quelle heure est-il ?", heure)
    commun.fabriquer_phrase("Quel temps fera-t-il demain à Lyon ?", meteo)
    sortie, resultat = commun.TRAVAIL / "reponse-ecran.wav", commun.TRAVAIL / "resultat-ecran.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)

    # le lecteur, comme le coin du Mac : il suit l'écran pendant que Lia tourne
    vus, fini = [], threading.Event()

    def suivre():
        etag = ""
        while not fini.is_set():
            try:
                code, lia, nouveau, _ = lire(PORT_ESSAI, etag, 2)
            except (urllib.error.URLError, ConnectionError, OSError):
                time.sleep(0.2)
                continue
            if code == 200 and lia:
                etag = nouveau
                vus.append((round(time.time() - debut, 1), lia))

    fil = threading.Thread(target=suivre, daemon=True)
    fil.start()
    r, erreur = commun.lancer_lia([silence, heure, meteo], sortie, resultat)
    time.sleep(0.5)
    fini.set()
    fil.join(4)
    if r is None:
        return commun.ecrire_resultat("essai_ecran", [*porte, ("le programme a tourné jusqu'au bout", False)],
                                      f"Le programme n'a pas tourné :\n{erreur}")

    # L'historique de l'écran, écrit par Lia : chaque état posé, même ceux remplacés aussitôt (les phrases
    # d'essai s'enchaînent sans pause, et un lecteur ne voit que le dernier état).
    h = r.get("ecran", [])
    etats = [(e["mood"], e.get("text", "")) for e in h]
    humeurs = [m for m, _ in etats]
    vus_humeurs = {l["mood"] for _, l in vus}
    # a. silence : « Je n'ai rien entendu », puis repos prévu
    rien = any(e["mood"] == "puzzled" and "rien entendu" in e.get("text", "") and e.get("puis") == "idle" for e in h)
    # b. l'heure : réfléchit en regardant l'heure, parle (phrase dite, durée, début), puis repos
    i_heure = next((i for i, (m, x) in enumerate(etats) if m == "thinking" and "heure" in x.lower()), None)
    paroles = [e for e in h[i_heure:] if e["mood"] == "speaking"] if i_heure is not None else []
    heure_ok = bool(paroles) and paroles[0].get("text") in r["dit"] and float(paroles[0].get("seconds", 0)) > 0.5 \
        and bool(paroles[0].get("start"))
    suite = humeurs[i_heure:] if i_heure is not None else []
    repos_apres_heure = "speaking" in suite and "idle" in suite[suite.index("speaking"):] \
        and suite.index("idle", suite.index("speaking")) < (suite.index("thinking", suite.index("speaking"))
                                                             if "thinking" in suite[suite.index("speaking"):] else 10**6)
    # c. la météo : dite, puis gênée, puis repos prévu
    i_meteo = next((i for i, e in enumerate(h) if e["mood"] == "speaking" and "météo" in e.get("text", "").lower()), None)
    gene = i_meteo is not None and h[i_meteo].get("after") == "embarrassed" and any(
        e["mood"] == "embarrassed" and e.get("puis") == "idle" for e in h[i_meteo:])
    lu_en_direct = {"thinking", "speaking"} <= vus_humeurs
    controles = [
        *porte,
        ("2a. silence : « Je n'ai rien entendu » à l'écran", rien),
        ("2b. « Quelle heure est-il ? » : elle réfléchit en regardant l'heure, puis parle (phrase dite, durée)", bool(heure_ok)),
        ("2b. après sa réponse, elle revient au repos", repos_apres_heure),
        ("2c. la météo (pas branchée) : elle le dit, puis se montre gênée, puis revient au repos", gene),
        ("2. un lecteur branché sur l'adresse de l'écran a suivi Lia en direct (réfléchit, parle)", lu_en_direct),
        ("2. l'écran n'a jamais montré un état inconnu",
         all(m in ("idle", "listening", "thinking", "speaking", "happy", "puzzled", "embarrassed", "asleep") for m in humeurs)),
    ]
    t0 = h[0]["t"] if h else 0
    details = (f"Durée : {time.time() - debut:.0f} s\nHistorique de l'écran (secondes, état, texte) :\n"
               + "\n".join(f"  {e['t'] - t0:6.1f}  {e['mood']:<12} {e.get('text', '')}"
                           + (f"  ({e.get('seconds')} s, puis {e.get('after')})" if e["mood"] == "speaking" else "")
                           + (f"  → {e['puis']} dans {e['dans']} s" if e.get("puis") else "")
                           for e in h)
               + f"\nLu en direct par le lecteur : {[l['mood'] for _, l in vus]}"
               + f"\nCe que Lia a dit : {r['dit']}\n"
               "Pas vérifié ici : l'Echo (pas encore là) ; le chemin du téléphone (parole.py, même module).")
    return commun.ecrire_resultat("essai_ecran", controles, details)


if __name__ == "__main__":
    sys.exit(main())
