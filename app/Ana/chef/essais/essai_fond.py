#!/usr/bin/env python3
"""Essai : Ana sans fenêtre ni touche, réveillée par la voix, avec le bouton Micro du menu (2026-12-01).

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_fond.py

Alex : « je suis obligé d'appuyer sur Entrée… je dis « Ana », elle se réveille et j'ai juste à parler ; la fenêtre en
arrière-plan ; un bouton dans le menu, activer/désactiver micro ». Le vrai programme (chef/lia.py --fond) tourne en
mode essai ; le son de son « micro » lui arrive par son entrée, en temps réel, phrases dites par la voix d'essai.
1. il démarre sans fenêtre ni clavier, et son micro est allumé ;
2. « Ana, quelle heure est-il ? » → elle répond (la demande « Quelle heure est-il ? ») ;
2b. « Ana. », un petit blanc (0,7 s), puis « Quel temps fera-t-il demain à Lyon ? » → la question entière est la
   demande (le 2026-12-01, son « Oui ? » parlé coupait le début de la question d'Alex, qui était perdue) ;
2c. juste après sa réponse, qui n'est pas une question, « Et demain, quel jour serons-nous ? », sans son nom → rien
   (décision d'Alex du 2026-12-02 : « Ana » à chaque fois, sauf pour répondre à une question qu'elle vient de poser ;
   la veille, la suite s'ouvrait après chaque réponse, et elle a pris sa dictée à Claude pour des demandes) ;
2d. « Ana, retiens que mon navigateur, c'est Firefox. » → elle demande « Je retiens ? » ; « Oui. », sans son nom → elle
   répond (carnet d'essai) ; puis « Il fait beau aujourd'hui. », sans son nom → rien ;
3. le bouton Micro : une page web ne peut pas l'appuyer (sans l'en-tête, ou d'une autre origine : refusé) ;
4. micro coupé par le bouton : « Ana, quel jour sommes-nous ? » → rien (ni demande, ni réponse) ;
5. micro rallumé : « Salut Ana, combien font douze fois trois ? » → elle répond ;
5b. « Ana, coupe le micro. », à la voix (demande d'Alex du 2026-12-02) → elle le dit, le micro est coupé pour le menu
   aussi, et « Ana, quel jour sommes-nous ? » ne donne plus rien ;
6. arrêtée comme par le menu (SIGTERM) : elle s'arrête, et rien ne reste (ses serveurs, les ports d'essai).
Et, au journal : le son du Mac (un faux volume ici) baisse quand elle écoute, après « Ana » seul et après sa question,
et revient à chaque demande captée (2026-12-02 : la musique gênait son écoute).
Pas vérifié ici : le vrai micro du Mac et sa permission (macOS la demande à l'app du coin), le menu lui-même.
"""
import json
import os
import signal
import subprocess
import sys
import threading
import time
import urllib.error
import urllib.request
import wave
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

PORT_ECRAN = 8296  # l'écran en mode essai (reglages.passer_en_essai)
BASE = f"http://127.0.0.1:{PORT_ECRAN}"


def pcm(wav):
    with wave.open(str(wav), "rb") as w:
        return w.readframes(w.getnframes())


def demander(chemin, donnees=None, entetes=None):
    req = urllib.request.Request(BASE + chemin, data=json.dumps(donnees).encode() if donnees is not None else None,
                                 headers={"Content-Type": "application/json", **(entetes or {})},
                                 method="POST" if donnees is not None else "GET")
    try:
        with urllib.request.urlopen(req, timeout=5) as r:
            return r.status, json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        return e.code, {}
    except OSError:
        return None, {}


def humeur():
    code, boite = demander("/inbox")
    return (boite.get("lia") or {}).get("mood") if code == 200 else None


def main():
    if commun.vraie_ana_tourne():
        return commun.ecrire_resultat("essai_fond", [("la vraie Ana ne tourne pas pendant l'essai", False)],
                                      "Essai pas lancé : la vraie Ana tourne (ferme-la, puis relance l'essai).")
    commun.TRAVAIL.mkdir(exist_ok=True)
    debut = time.time()
    phrases = {}
    for nom, texte in [("heure", "Ana, quelle heure est-il ?"), ("jour", "Ana, quel jour sommes-nous ?"),
                       ("calcul", "Salut Ana, combien font douze fois trois ?"), ("nom", "Ana."),
                       ("meteo", "Quel temps fera-t-il demain à Lyon ?"),
                       ("suite", "Et demain, quel jour serons-nous ?"), ("beau", "Il fait beau aujourd'hui."),
                       ("coupe", "Ana, coupe le micro."), ("retiens", "Ana, retiens que mon navigateur, c'est Firefox."),
                       ("oui", "Oui.")]:
        chemin = commun.TRAVAIL / f"fond-{nom}.wav"
        commun.fabriquer_phrase(texte, chemin, prises=15,
                                mots=(("anna",) if "Ana" in texte else ()) + (("coupe", "micro") if nom == "coupe" else ()))
        phrases[nom] = pcm(chemin)
    silence = b"\x00\x00" * 16000
    sortie, resultat = commun.TRAVAIL / "reponse-fond.wav", commun.TRAVAIL / "resultat-fond.json"
    for f in (sortie, resultat):
        f.unlink(missing_ok=True)
    lia = subprocess.Popen([str(commun.PYTHON), "-I", str(commun.CHEF / "lia.py"), "--fond", "--entree-son", "-",
                            "--sortie", str(sortie), "--resultat", str(resultat)],
                           stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                           start_new_session=True)
    sortie_texte = []
    threading.Thread(target=lambda: sortie_texte.extend(l.decode(errors="replace") for l in lia.stdout), daemon=True).start()
    verrou = threading.Lock()

    def dire(octets):
        """Au rythme du vrai micro : 100 ms de son toutes les 100 ms."""
        with verrou:
            for i in range(0, len(octets), 3200):
                lia.stdin.write(octets[i:i + 3200])
                lia.stdin.flush()
                time.sleep(0.1)

    def attendre_reponse(limite=120):
        """Elle parle, puis revient au repos ou écoute la suite ; rend vrai si elle a parlé."""
        fin, a_parle = time.time() + limite, False
        while time.time() < fin:
            m = humeur()
            a_parle = a_parle or m == "speaking"
            if a_parle and m in ("idle", "puzzled", "embarrassed", "happy", "listening"):
                return True
            time.sleep(0.3)
        return a_parle

    controles, details = [], []
    try:
        pret = False
        for _ in range(600):  # jusqu'à 3 minutes : le cerveau et l'écoute démarrent
            if lia.poll() is not None:
                break
            code, etat = demander("/micro")
            if code == 200 and etat.get("actif") is True:
                pret = True
                break
            time.sleep(0.3)
        controles.append(("1. démarrée sans fenêtre ni clavier, micro allumé", pret))
        if not pret:
            raise RuntimeError("pas démarrée")
        time.sleep(1.0)
        dire(silence + phrases["heure"] + silence + silence)
        repondu_heure = attendre_reponse()
        controles.append(("2. « Ana, quelle heure est-il ? » → elle répond", repondu_heure))
        dire(silence + phrases["suite"] + silence + silence)  # juste après sa réponse, sans son nom
        suite_prise, fin = False, time.time() + 10
        while time.time() < fin:
            suite_prise = suite_prise or humeur() in ("speaking", "thinking")
            time.sleep(0.3)  # jugé à la fin : dépend de sa réponse à l'heure (une question, ou non)
        # Le carnet répond sans le cerveau, et en essai sa voix ne dure qu'un instant : on ne guette pas son humeur
        # (elle a fini de parler avant qu'on regarde), on enchaîne dans les 8 secondes et on juge à la fin, au journal.
        dire(silence + phrases["retiens"] + silence + silence)  # elle demande « … Je retiens ? »
        fin = time.time() + 20  # Alex répond quand elle a fini de parler : le voyant « J'écoute » le montre
        while time.time() < fin and humeur() != "listening":
            time.sleep(0.2)
        dire(silence + phrases["oui"] + silence + silence)  # la réponse d'Alex, sans son nom
        time.sleep(5)
        dire(silence + phrases["beau"] + silence + silence)
        bavarde, fin = False, time.time() + 10
        while time.time() < fin:
            bavarde = bavarde or humeur() in ("speaking", "thinking")
            time.sleep(0.3)
        controles.append(("2d. ensuite, « Il fait beau aujourd'hui. » sans son nom → rien", not bavarde))
        dire(silence + phrases["nom"] + b"\x00\x00" * int(16000 * 0.7) + phrases["meteo"] + silence + silence)
        repondu_meteo = attendre_reponse()
        controles.append(("2b. « Ana. », un blanc, puis la question : elle répond à la question entière", repondu_meteo))
        sans_entete = demander("/micro", {"actif": False})[0]
        autre_page = demander("/micro", {"actif": False}, {"X-Ana-Micro": "1", "Origin": "https://exemple.com"})[0]
        controles.append(("3. une page web ne peut pas couper le micro (sans l'en-tête ; d'une autre origine)",
                          sans_entete == 403 and autre_page == 403))
        coupe = demander("/micro", {"actif": False}, {"X-Ana-Micro": "1"})
        dire(silence + phrases["jour"] + silence + silence)
        a_parle, fin = False, time.time() + 12
        while time.time() < fin:
            a_parle = a_parle or humeur() in ("speaking", "thinking")
            time.sleep(0.3)
        controles.append(("4. micro coupé par le bouton : « Ana, quel jour sommes-nous ? » → rien",
                          coupe == (200, {"actif": False}) and demander("/micro")[1].get("actif") is False and not a_parle))
        rallume = demander("/micro", {"actif": True}, {"X-Ana-Micro": "1"})
        dire(silence + phrases["calcul"] + silence + silence)
        repondu_calcul = attendre_reponse()
        controles.append(("5. micro rallumé : « Salut Ana, combien font douze fois trois ? » → elle répond",
                          rallume == (200, {"actif": True}) and repondu_calcul))
        time.sleep(9)  # la suite sans son nom (8 s) est passée : la phrase qui vient commence bien par « Ana »
        dire(silence + phrases["coupe"] + silence + silence)
        fin = time.time() + 20  # le carnet répond sans le cerveau : on guette le micro coupé, pas son humeur
        while time.time() < fin and demander("/micro")[1].get("actif") is not False:
            time.sleep(0.2)
        coupe_a_la_voix = demander("/micro")
        time.sleep(2)
        dire(silence + phrases["jour"] + silence + silence)
        a_parle, fin = False, time.time() + 12
        while time.time() < fin:
            a_parle = a_parle or humeur() in ("speaking", "thinking", "listening")
            time.sleep(0.3)
        controles.append(("5b. « Ana, coupe le micro. » à la voix : le menu voit le micro coupé, et la phrase suivante ne "
                          "donne rien", coupe_a_la_voix == (200, {"actif": False}) and not a_parle))
    except RuntimeError:
        pass
    finally:
        os.kill(lia.pid, signal.SIGTERM)  # comme le menu du coin (chef/ana-fond.sh stop)
        try:
            lia.stdin.close()
        except OSError:
            pass
        try:
            lia.wait(timeout=60)
            arretee = True
        except subprocess.TimeoutExpired:
            arretee = False
        time.sleep(1.0)
        restes = subprocess.run(["pgrep", "-g", str(lia.pid)], capture_output=True, text=True).stdout.split()
        ports = subprocess.run(["lsof", "-nP", "-t", "-iTCP:8291", "-iTCP:8292", f"-iTCP:{PORT_ECRAN}", "-sTCP:LISTEN"],
                               capture_output=True, text=True).stdout.split()
        if restes:
            os.killpg(lia.pid, signal.SIGKILL)
    r = json.loads(resultat.read_text(encoding="utf-8")) if resultat.exists() else {}
    evenements = r.get("evenements", [])
    demandes = [e.get("entendu") for e in evenements if e.get("type") == "reveil_demande"]
    micro = [e.get("actif") for e in evenements if e.get("type") == "micro"]
    controles.append(("6. arrêtée comme par le menu : elle s'arrête, et rien ne reste", arretee and not restes and not ports))
    seul = [e for e in evenements if e.get("type") == "reveil_seul"]
    question = [d for d in demandes if "temps" in (d or "").lower()]
    controles.append(("   2b. le journal : « Ana » seul, puis la question entière (« Quel temps fera-t-il demain… »)",
                      len(seul) == 1 and len(question) == 1 and question[0].lower().lstrip().startswith("quel temps")))
    suites = [e.get("entendu") for e in evenements if e.get("type") == "reveil_demande" and e.get("apres_le_mot")]
    sys.path.insert(0, str(commun.CHEF))
    from reveil import attend_une_reponse
    reponse_heure = (r.get("tours") or [{}])[0].get("reponse", "")
    question = attend_une_reponse(reponse_heure)  # si sa réponse à l'heure finit par une question, la suite est permise
    controles.append(("2c. juste après une réponse qui n'est pas une question, une phrase sans son nom → rien"
                      + (" (cette fois sa réponse était une question : la phrase est prise)" if question else ""),
                      locals().get("suite_prise") == question
                      and any("serons" in (d or "").lower() for d in demandes) == question))
    reponses = [t.get("reponse") or "" for t in r.get("tours", [])]
    demande_posee = next((i for i, x in enumerate(reponses) if "Je retiens ?" in x), None)
    controles.append(("2d. après une question d'Ana (« Je retiens ? »), « Oui. » sans son nom → elle répond « C'est retenu. »",
                      demande_posee is not None and reponses[demande_posee + 1:demande_posee + 2] == ["C'est retenu."]
                      and any("".join(c for c in (s or "").lower() if c.isalpha()) == "oui" for s in suites)))  # « Oui. », « Oui ? »
    controles.append(("   5b. elle dit qu'elle coupe son micro", any("Je coupe mon micro" in x for x in reponses)))
    controles.append(("   2d. le journal : « Il fait beau », dit ensuite sans son nom, n'est pas pris",
                      not any("beau" in (d or "").lower() for d in demandes)))
    # Le son du Mac (un faux volume en essai, son_mac.py) : il baisse quand elle attend la parole d'Alex, après
    # « Ana » seul et après sa question, et il revient dès que la demande est captée ; rien ne reste baissé à la fin.
    fil = [e.get("type") for e in evenements if e.get("type") in ("reveil_seul", "reveil_demande", "son_baisse", "son_remis")]
    paires = list(zip(fil, fil[1:]))
    controles.append(("   le son baisse quand elle écoute (après « Ana » seul, après sa question « Je retiens ? ») et "
                      "revient à chaque demande captée ; rien ne reste baissé à l'arrêt",
                      ("reveil_seul", "son_baisse") in paires and ("reveil_demande", "son_remis") in paires
                      and fil.count("son_baisse") >= 2 and fil.count("son_baisse") == fil.count("son_remis")))
    a_la_voix = [e.get("fait") for e in evenements if e.get("type") == "micro_a_la_voix"]
    controles.append(("   le journal : six demandes entendues (aucune pendant que le micro est coupé), micro coupé par le "
                      "bouton, rallumé, puis coupé à la voix",
                      len(demandes) == 6 + question and not any("sommes-nous" in (d or "").lower() for d in demandes)
                      and micro == [False, True, False] and a_la_voix == [True]))
    details += [f"Durée : {time.time() - debut:.0f} s",
                f"Demandes entendues : {demandes}",
                f"Réponses : {[t.get('reponse') for t in r.get('tours', [])]}",
                f"Bouton Micro (journal) : {micro} ; refus sans en-tête : {locals().get('sans_entete')}, "
                f"d'une autre page : {locals().get('autre_page')}",
                f"Restes après l'arrêt : processus {restes}, ports {ports}",
                f"Son du Mac (faux volume) : {[(e.get('type'), e.get('de'), e.get('a'), e.get('raison')) for e in evenements if str(e.get('type')).startswith('son_')]}",
                f"« Ana » seul : {[(e.get('entendu'), bool(e.get('parle_deja'))) for e in seul]} (vrai : Alex parlait déjà, aucun petit son)",
                "Ce que le programme a écrit (fin) :", *[l.rstrip() for l in sortie_texte[-12:]],
                "Pas vérifié ici : le vrai micro du Mac et sa permission, le menu de l'app du coin."]
    return commun.ecrire_resultat("essai_fond", controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
