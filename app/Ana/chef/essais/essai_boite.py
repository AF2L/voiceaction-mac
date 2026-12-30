#!/usr/bin/env python3
"""Essai de la Boîte côté Mac (chef/boite_aux_lettres.py et la porte des validations), sans téléphone.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_boite.py

Demande d'Alex (2026-12-03) : retrouver dans l'app ce qu'il a reçu il y a deux semaines, et pouvoir tout ouvrir
(MP3, MP4, image, HTML…). Jusque-là, le téléphone ne voyait que les 50 derniers envois, et une vidéo était un
« fichier » sans plus.
Ce qui doit passer :
1. une vidéo (.mp4, .mov, .webm) est rangée comme « vidéo » ; un son .m4a, une page .html, un texte .md sont lisibles ;
2. GET /boite (signé) rend TOUT l'historique, du plus récent au plus ancien, avec la date de chaque envoi ;
3. GET /validations garde sa « boite » des 50 derniers : l'app 1.2.0 déjà installée marche comme avant ;
4. un fichier se sert entier, ou par morceau (« Range »), comme le demande un lecteur vidéo pour avancer ou reculer ;
Ce qui doit être refusé : GET /boite sans signature ou d'un téléphone inconnu ; un morceau hors du fichier ; un
fichier par un jeton ou un nom faux.
"""
import json
import sys
import tempfile
import threading
import time
import urllib.error
import urllib.request
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402
import essai_telephone as modele  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT = 8302


def brut(chemin, entetes=None):
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}{chemin}", headers=entetes or {})
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, dict(r.headers), r.read()
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read()


def main():
    import boite_aux_lettres as module
    import reglages
    from boite_aux_lettres import BoiteAuxLettres
    from journal import Journal
    from outils import Boite, Minuteurs
    from porte_validations import porte_validations
    from telephones import Telephones

    dossier = Path(tempfile.mkdtemp(prefix="essai-boite-"))
    travail = dossier / "travail"
    travail.mkdir()
    reglages.JOURNAL, reglages.TELEPHONES, reglages.BOITE = dossier / "journal", dossier / "telephones.json", dossier / "boite"
    reglages.PORT_PORTE_VALIDATIONS = modele.PORT = PORT
    journal = Journal()
    courrier = BoiteAuxLettres(journal)
    noms = {"demo.mp4": "video", "film.MOV": "video", "clip.webm": "video", "resume.mp3": "audio", "note.m4a": "audio",
            "hello.html": "page", "notes.md": "texte", "capture.png": "image", "devis.pdf": "pdf", "archive.zip": "fichier"}
    for nom in noms:
        (travail / nom).write_bytes(bytes(range(256)) * 40)
    c = []
    sortes = {nom: courrier.deposer(nom, chemin=str(travail / nom), dossiers_permis=[travail]).get("sorte") for nom in noms}
    faux = [f"{n} → {s} (attendu {noms[n]})" for n, s in sortes.items() if s != noms[n]]
    c.append(("1. une vidéo .mp4, .MOV ou .webm est rangée comme vidéo, et chaque autre genre à sa place"
              + (f" — {faux}" if faux else ""), not faux))
    # 70 envois de plus, plus anciens : leurs dates sont reculées d'un jour chacun (jusqu'à dix semaines)
    for i in range(70):
        courrier.deposer(f"Ancien envoi {i}", texte=f"Texte {i}")
    fiches = sorted(reglages.BOITE.glob("*/fiche.json"))
    maintenant = time.time()
    for f in fiches:
        fiche = json.loads(f.read_text(encoding="utf-8"))
        if fiche["titre"].startswith("Ancien envoi"):
            fiche["depuis"] = maintenant - 86400 * (1 + int(fiche["titre"].split()[-1]))
            f.write_text(json.dumps(fiche, ensure_ascii=False), encoding="utf-8")

    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    telephones = Telephones(journal)
    serveur = porte_validations(boite.validations, telephones, journal, lambda: None, courrier=courrier)
    threading.Thread(target=serveur.serve_forever, daemon=True).start()
    tel, inconnu = modele.FauxTelephone(), modele.FauxTelephone()
    try:
        _, fiche, _ = tel.appeler("POST", "/appairer", {"code": telephones.nouveau_code(), "nom": "essai"})
        tel.id, tel.lecture = fiche["telephone"], bytes.fromhex(fiche["cle_lecture"])
        inconnu.id, inconnu.lecture = "0" * len(tel.id), bytes(32)

        s, tout, _ = tel.appeler("GET", "/boite", cle=tel.lecture)
        envois = tout.get("boite", [])
        dates = [e.get("date", 0) for e in envois]
        deux_semaines = [e for e in envois if e["titre"] == "Ancien envoi 13"]
        c.append(("2. GET /boite rend tout l'historique (80 envois), du plus récent au plus ancien, chacun avec sa date",
                  s == 200 and len(envois) == 80 == tout.get("total") and dates == sorted(dates, reverse=True)
                  and all(isinstance(d, int) and d > 0 for d in dates)))
        c.append(("2. un envoi d'il y a deux semaines y est, avec sa date exacte",
                  len(deux_semaines) == 1 and abs(deux_semaines[0]["date"] - (maintenant - 86400 * 14)) < 5))
        s2, _, _ = tel.appeler("GET", "/boite")
        s3, _, _ = inconnu.appeler("GET", "/boite", cle=inconnu.lecture)
        c.append(("2. GET /boite sans signature, ou d'un téléphone inconnu : refusé", (s2, s3) == (401, 401)))
        s, vu, _ = tel.appeler("GET", "/validations", cle=tel.lecture)
        c.append(("3. GET /validations garde sa « boite » des 50 derniers (l'app 1.2.0 installée marche comme avant)",
                  s == 200 and len(vu.get("boite", [])) == module.GARDES == 50
                  and [e["jeton"] for e in vu["boite"]] == [e["jeton"] for e in envois[:50]]))

        video = next(e for e in envois if e["nom"] == "demo.mp4")
        taille = 256 * 40
        s, ent, corps = brut(video["lien"])
        c.append(("4. la vidéo se sert entière, en video/mp4, et annonce qu'elle accepte les morceaux",
                  s == 200 and ent.get("Content-Type") == "video/mp4" and len(corps) == taille
                  and ent.get("Accept-Ranges") == "bytes"))
        s, ent, corps = brut(video["lien"], {"Range": "bytes=100-299"})
        s_fin, ent_fin, corps_fin = brut(video["lien"], {"Range": "bytes=10000-"})
        s_dernier, _, corps_dernier = brut(video["lien"], {"Range": "bytes=-16"})
        c.append(("4. un morceau demandé (« Range ») est servi seul, avec 206 et sa place dans le fichier",
                  s == 206 and len(corps) == 200 and corps == (bytes(range(256)) * 40)[100:300]
                  and ent.get("Content-Range") == f"bytes 100-299/{taille}"
                  and s_fin == 206 and len(corps_fin) == taille - 10000 and s_dernier == 206 and len(corps_dernier) == 16))
        s_hors, ent_hors, _ = brut(video["lien"], {"Range": f"bytes={taille + 5}-"})
        c.append(("4. un morceau hors du fichier : 416, rien n'est servi", s_hors == 416 and ent_hors.get("Content-Range") == f"bytes */{taille}"))
        texte = next(e for e in envois if e["nom"] == "notes.md")
        son = next(e for e in envois if e["nom"] == "note.m4a")
        s_t, ent_t, _ = brut(texte["lien"])
        s_s, ent_s, _ = brut(son["lien"])
        c.append(("1. le texte .md se sert en texte lisible, le son .m4a en audio",
                  s_t == 200 and ent_t.get("Content-Type", "").startswith("text/plain") and s_s == 200
                  and ent_s.get("Content-Type", "").startswith("audio/")))
        s_j, _, _ = brut("/boite/" + "0" * 32 + "/demo.mp4")
        s_n, _, _ = brut(video["lien"].rsplit("/", 1)[0] + "/autre.mp4")
        c.append(("un jeton ou un nom faux : 404", (s_j, s_n) == (404, 404)))
    finally:
        serveur.shutdown()
        serveur.server_close()
    return commun.ecrire_resultat("essai_boite", c, "Pas essayé ici : la lecture d'une vraie vidéo par le téléphone (essai sur l'émulateur).")


if __name__ == "__main__":
    sys.exit(main())
