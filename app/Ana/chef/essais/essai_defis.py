#!/usr/bin/env python3
"""Essai du transport des demandes à signer (chef/defis.py et la porte des validations), sans téléphone ni VoiceAction.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_defis.py

Le Mac dépose un défi (des octets fabriqués par VoiceAction), le faux téléphone relié le reçoit TEL QUEL, le signe
avec une clé que le Mac n'a pas (ici une clé jetable d'openssl), et la signature revient. Un autre outil (openssl)
la vérifie avec la clé publique. Ce qui doit passer : ce parcours, un refus dit par le téléphone, l'annonce de la clé
publique. Ce qui doit être refusé : une réponse sans la signature de transport, d'un téléphone inconnu, une seconde
réponse, un défi inconnu ou expiré, une signature ou une clé illisibles, un défi trop gros. Et le journal ne doit
jamais contenir le destinataire ni le texte.
"""
import base64
import hashlib
import json
import stat
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402
import essai_telephone as modele  # noqa: E402  (le faux téléphone, avec sa signature de transport)
import signature_openssl  # noqa: E402

sys.path.insert(0, str(commun.CHEF))
PORT = 8297
SECRET = "Garde-moi une place au fond, à côté de la fenêtre."


def main():
    import defis as module
    import reglages
    from journal import Journal
    from outils import Boite, Minuteurs
    from porte_validations import porte_validations
    from telephones import Telephones

    dossier = Path(tempfile.mkdtemp(prefix="essai-defis-"))
    reglages.JOURNAL, reglages.TELEPHONES = dossier / "journal", dossier / "telephones.json"
    reglages.PORT_PORTE_VALIDATIONS = modele.PORT = PORT
    journal = Journal()
    boite = Boite(journal, Minuteurs(journal, lambda phrase: None))
    telephones = Telephones(journal)
    defis = module.Defis(journal, fichier=dossier / "cles.json")
    serveur = porte_validations(boite.validations, telephones, journal, lambda: None, defis=defis)
    threading.Thread(target=serveur.serve_forever, daemon=True).start()
    tel, inconnu, c = modele.FauxTelephone(), modele.FauxTelephone(), []
    cle = signature_openssl.CleDEssai()
    try:
        _, fiche, _ = tel.appeler("POST", "/appairer", {"code": telephones.nouveau_code(), "nom": "essai"})
        tel.id, tel.lecture = fiche["telephone"], bytes.fromhex(fiche["cle_lecture"])
        inconnu.id, inconnu.lecture = "0" * len(tel.id), bytes(32)

        def defi(texte=SECRET, n=1):
            return json.dumps({"usage": "voiceaction-validation-v1", "numero": f"essai-000{n}", "famille": "send",
                               "app": "WhatsApp", "destinataire": "Zénobie Quillévéré", "texte": texte,
                               "hasard": base64.b64encode(bytes([n]) * 32).decode(), "fin": int(time.time()) + 600},
                              ensure_ascii=False).encode()

        octets = defi()
        jeton = defis.deposer(base64.b64encode(octets).decode())
        s, vu, _ = tel.appeler("GET", "/validations", cle=tel.lecture)
        recu = (vu.get("defis") or [{}])[0]
        c.append(("1. le défi déposé arrive au téléphone relié, octet pour octet",
                  s == 200 and len(vu["defis"]) == 1 and recu.get("jeton") == jeton
                  and base64.b64decode(recu.get("octets", "")) == octets and 0 < recu.get("secondes_restantes", 0) <= 600))
        c.append(("1. redéposer les mêmes octets rend le même jeton, sans doublon",
                  defis.deposer(base64.b64encode(octets).decode()) == jeton and len(defis.liste()) == 1))
        c.append(("2. tant que le téléphone n'a pas répondu, le Mac n'a rien", defis.attendre(jeton, 0.2) is None))

        signature = cle.signer(base64.b64decode(recu["octets"]))
        corps = {"signature": base64.b64encode(signature).decode()}
        s_sans, _, _ = tel.appeler("POST", f"/defis/{jeton}", corps)
        s_faux, _, _ = tel.appeler("POST", f"/defis/{jeton}", corps, cle=tel.lecture, signature="0" * 64)
        s_inconnu, _, _ = inconnu.appeler("POST", f"/defis/{jeton}", corps, cle=inconnu.lecture)
        c.append(("3. réponse sans signature de transport, avec une fausse, ou d'un téléphone inconnu : refusée",
                  (s_sans, s_faux, s_inconnu) == (401, 401, 401) and defis.attendre(jeton, 0) is None))
        s_illisible, _, _ = tel.appeler("POST", f"/defis/{jeton}", {"signature": "pas du base64 !"}, cle=tel.lecture)
        s_longue, _, _ = tel.appeler("POST", f"/defis/{jeton}", {"signature": base64.b64encode(b"x" * 300).decode()}, cle=tel.lecture)
        s_deux, _, _ = tel.appeler("POST", f"/defis/{jeton}", {**corps, "refus": "non"}, cle=tel.lecture)
        s_rien, _, _ = tel.appeler("POST", f"/defis/{jeton}", {}, cle=tel.lecture)
        c.append(("3. signature illisible, trop longue, signature ET refus à la fois, ou rien : refusées",
                  (s_illisible, s_longue, s_deux, s_rien) == (404, 404, 404, 404) and defis.attendre(jeton, 0) is None))

        s, _, _ = tel.appeler("POST", f"/defis/{jeton}", corps, cle=tel.lecture)
        rendu = defis.attendre(jeton, 1) or {}
        c.append(("4. la signature du téléphone revient au Mac, avec le numéro du téléphone",
                  s == 200 and rendu.get("telephone") == tel.id and base64.b64decode(rendu.get("signature", "")) == signature))
        c.append(("4. un autre outil (openssl) la reconnaît, avec la clé publique, sur les octets déposés",
                  signature_openssl.verifier(cle.publique_der, octets, base64.b64decode(rendu.get("signature", "")))))
        c.append(("4. la même signature ne vaut pas pour un autre texte, ni avec une autre clé",
                  not signature_openssl.verifier(cle.publique_der, defi("Vire cinq mille euros."), signature)
                  and not signature_openssl.verifier(signature_openssl.CleDEssai().publique_der, octets, signature)))
        s_encore, _, _ = tel.appeler("POST", f"/defis/{jeton}", corps, cle=tel.lecture)
        s, vu, _ = tel.appeler("GET", "/validations", cle=tel.lecture)
        c.append(("5. une seule réponse par défi : la seconde est refusée, et le défi n'est plus proposé",
                  s_encore == 404 and vu.get("defis") == []))

        j2 = defis.deposer(base64.b64encode(defi(n=2)).decode())
        s, _, _ = tel.appeler("POST", f"/defis/{j2}", {"refus": "Refusé  par\nAlex."}, cle=tel.lecture)
        c.append(("6. le téléphone refuse : le Mac reçoit le refus, pas une signature",
                  s == 200 and defis.attendre(j2, 1) == {"refus": "Refusé par Alex.", "telephone": tel.id}))
        s, _, _ = tel.appeler("POST", "/defis/" + "0" * 32, corps, cle=tel.lecture)
        c.append(("6. défi inconnu : refusé", s == 404))

        c.append(("7. ce qui n'est pas du base64, ou qui est trop gros, n'est pas déposé",
                  defis.deposer("pas du base64 !") is None and defis.deposer("") is None
                  and defis.deposer(base64.b64encode(b"x" * (module.OCTETS_MAX + 1)).decode()) is None))
        jetons = [defis.deposer(base64.b64encode(defi(n=10 + i)).decode()) for i in range(module.ATTENTE_MAX + 2)]
        attente = [d["jeton"] for d in defis.liste()]
        c.append((f"7. pas plus de {module.ATTENTE_MAX} défis en attente : les plus anciens sont oubliés",
                  attente == jetons[-module.ATTENTE_MAX:]))
        garde, module.DUREE = module.DUREE, 0.2
        time.sleep(0.4)
        s, _, _ = tel.appeler("POST", f"/defis/{jetons[-1]}", corps, cle=tel.lecture)
        c.append(("8. passé son temps, un défi disparaît : plus proposé, réponse refusée, rien à attendre",
                  defis.liste() == [] and s == 404 and defis.attendre(jeton, 0) is None))
        module.DUREE = garde

        s, r, _ = tel.appeler("POST", "/cle-publique", {"cle_publique": base64.b64encode(cle.publique_der).decode()}, cle=tel.lecture)
        rangee = defis.cle(tel.id) or {}
        droits = stat.S_IMODE((dossier / "cles.json").stat().st_mode)
        c.append(("9. le téléphone annonce sa clé publique : rangée avec son empreinte (SHA-256 de la clé), fichier lisible par Alex seul",
                  s == 200 and r.get("empreinte") == hashlib.sha256(cle.publique_der).hexdigest() == rangee.get("empreinte")
                  and base64.b64decode(rangee.get("cle_publique", "")) == cle.publique_der and droits == 0o600))
        s1, _, _ = tel.appeler("POST", "/cle-publique", {"cle_publique": "pas du base64 !"}, cle=tel.lecture)
        s2, _, _ = tel.appeler("POST", "/cle-publique", {"cle_publique": base64.b64encode(b"x" * 400).decode()}, cle=tel.lecture)
        s3, _, _ = inconnu.appeler("POST", "/cle-publique", {"cle_publique": base64.b64encode(cle.publique_der).decode()}, cle=inconnu.lecture)
        c.append(("9. clé illisible ou trop longue : refusée ; téléphone inconnu : refusé, sa clé n'est pas rangée",
                  (s1, s2, s3) == (400, 400, 401) and defis.cle(inconnu.id) is None))

        ecrit = json.dumps(journal.evenements, ensure_ascii=False) + "".join(
            p.read_text(encoding="utf-8") for p in (dossier / "journal").glob("*") if p.is_file())
        c.append(("10. le journal ne contient ni le texte du message, ni le destinataire, ni les octets du défi",
                  SECRET not in ecrit and "Quillévéré" not in ecrit and base64.b64encode(octets).decode()[:40] not in ecrit
                  and any(e["type"] == "defi_depose" for e in journal.evenements)
                  and any(e["type"] == "defi_repondu" and e.get("signe") for e in journal.evenements)))
        c.append(("11. le transport du Mac n'a rien pour signer : ni clé privée, ni fonction de signature",
                  not any("sign" in n.lower() and n not in ("SIGNATURE_MAX",) for n in dir(module))
                  and not any("sign" in n.lower() for n in dir(defis))))
    finally:
        serveur.shutdown()
        serveur.server_close()

    sans = porte_validations(boite.validations, telephones, journal, lambda: None)
    threading.Thread(target=sans.serve_forever, daemon=True).start()
    try:
        s, vu, _ = tel.appeler("GET", "/validations", cle=tel.lecture)
        s2, _, _ = tel.appeler("POST", "/defis/" + "0" * 32, {"refus": "x"}, cle=tel.lecture)
        c.append(("12. une porte ouverte sans ce transport (Ana d'aujourd'hui) : aucun défi proposé, adresses inconnues",
                  s == 200 and vu.get("defis") == [] and s2 == 404))
    finally:
        sans.shutdown()
        sans.server_close()
    return commun.ecrire_resultat("essai_defis", c, "Pas essayé ici : le vrai téléphone (clé dans son coffre, empreinte), ni VoiceAction.")


if __name__ == "__main__":
    sys.exit(main())
