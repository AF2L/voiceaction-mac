"""La porte des validations : ce que l'app du téléphone appelle (étape 3.3), sur le réseau privé seulement.

  POST /appairer             {code, nom}            → {telephone, cle_lecture, cle_validation}
  GET  /validations          (signé, clé de lecture)  → ce qui attend : action, destinataire, texte en entier
  POST /validations/<jeton>  {decision}             (signé, clé de validation) : « accorder » ou « refuser »
  POST /arret                (signé, clé de lecture)  → arrête Lia (bouton d'arrêt, étape 3.6)
  POST /defis/<jeton>        {signature} ou {refus}  (signé, clé de lecture) : la réponse du téléphone à une demande
                             à signer de VoiceAction (defis.py). La clé de lecture ne sert ici qu'au transport : la
                             preuve est la signature elle-même, que seul le téléphone peut faire.
  POST /cle-publique         {cle_publique}          (signé, clé de lecture) : la clé publique de ce téléphone
  POST /parler               {audio, format}        (signé, clé de lecture) → Lia répond (étape 8.5, parole.py)
  GET  /parler/<nom>.wav     le son de cette réponse (nom tiré au hasard, gardé cinq minutes)
  GET  /boite                (signé, clé de lecture)  → tout l'historique de la Boîte, avec la date de chaque envoi
  GET  /boite/<jeton>/<nom>  un document de la Boîte (jeton tiré au hasard), pour le navigateur du téléphone ; un
                             morceau (« Range: bytes=… ») pour qu'un lecteur vidéo puisse avancer ou reculer
  POST /claude/autorisation  (sur le Mac seulement, secret du travail) : une commande de Claude à valider
  POST /claude/boite         (sur le Mac seulement, secret du travail) : Claude envoie un document à Alex
Sur 127.0.0.1, et sur l'adresse du Mac dans le réseau privé Tailscale (ouvrir_portes_validations).
"""
import base64
import binascii
import http.server
import json
import re
import threading
import time
import urllib.parse

import reglages

CORPS_MAX = 64 * 1024
CORPS_MAX_PAROLE = 4 * 1024 * 1024  # une phrase enregistrée (base64) : environ trois minutes de son


REESSAI_PRIVE = 10  # secondes entre deux essais d'ouverture de la porte du réseau privé


def _reessayer_prive(serveurs, prive, journal, ouvrir):
    """Rouvre la porte du réseau privé dès que Tailscale est prêt. Au réveil du Mac, Tailscale arrive parfois après
    Lia (« Can't assign requested address », 2026-11-29 à 16:30) : le téléphone restait dehors jusqu'à la relance."""
    debut = time.monotonic()
    while True:
        time.sleep(REESSAI_PRIVE)
        try:
            s = ouvrir()
        except OSError:
            continue
        serveurs.append(s)  # la même liste que Lia ferme à l'arrêt
        threading.Thread(target=s.serve_forever, daemon=True).start()
        journal.ecrire("porte_reseau_prive_ouverte", hote=prive, port=reglages.PORT_PORTE_VALIDATIONS,
                       apres_secondes=round(time.monotonic() - debut))
        print("\n  La porte du téléphone est ouverte : le réseau privé est arrivé.", flush=True)
        return


def ouvrir_portes_validations(validations, telephones, journal, arreter, parole=None, travaux=None, courrier=None,
                              defis=None):
    """Ouvre la porte sur le Mac et, si l'adresse est disponible, sur le réseau privé ; rend les serveurs lancés.

    Jamais sur toutes les adresses : le Wi-Fi de la maison n'y a pas accès. Sur le réseau privé, la règle
    Tailscale ne laisse entrer que le téléphone d'Alex. Si Tailscale est coupé, la porte reste sur le Mac.
    """
    extras = {"parole": parole, "travaux": travaux, "courrier": courrier, "defis": defis}
    serveurs = [porte_validations(validations, telephones, journal, arreter, reglages.HOTE_PORTES, **extras)]
    prive = reglages.HOTE_PRIVE_VALIDATIONS
    if prive:
        try:
            serveurs.append(porte_validations(validations, telephones, journal, arreter, prive, **extras))
            journal.ecrire("porte_reseau_prive_ouverte", hote=prive, port=reglages.PORT_PORTE_VALIDATIONS)
        except OSError as e:
            journal.ecrire("porte_reseau_prive_fermee", hote=prive, erreur=str(e))
            journal.ecrire("porte_reseau_prive_reessai", toutes_les_secondes=REESSAI_PRIVE)
            threading.Thread(target=_reessayer_prive, daemon=True, args=(serveurs, prive, journal, lambda: porte_validations(
                validations, telephones, journal, arreter, prive, **extras))).start()
    for s in serveurs:
        threading.Thread(target=s.serve_forever, daemon=True).start()
    return serveurs


def porte_validations(validations, telephones, journal, arreter, hote=None, parole=None, travaux=None,
                      courrier=None, defis=None):
    class Porte(http.server.BaseHTTPRequestHandler):
        server_version = "lia"

        def log_message(self, *_):
            pass

        def _json(self, statut, donnees):
            corps = json.dumps(donnees, ensure_ascii=False).encode()
            self.send_response(statut)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(corps)))
            self.end_headers()
            self.wfile.write(corps)

        def _corps(self, limite=CORPS_MAX):
            longueur = int(self.headers.get("Content-Length") or 0)
            if longueur > limite:
                raise OverflowError("trop gros")
            return self.rfile.read(longueur) if longueur else b""

        def _signe(self, corps, usage):
            numero = telephones.verifier(self.command, self.path, self.headers, corps, usage)
            if numero is None:
                # Le numéro annoncé (non prouvé, raccourci) dit quel téléphone se fait refuser.
                journal.ecrire("telephone_refuse", chemin=self.path, usage=usage, adresse=self.client_address[0],
                               telephone=str(self.headers.get("X-Lia-Telephone", ""))[:40])
            return numero

        def _du_mac(self):
            return self.client_address[0] in ("127.0.0.1", "::1")

        def do_GET(self):
            if self.path.startswith("/boite/"):
                morceaux = self.path.split("/", 3)
                trouve = courrier.fichier(morceaux[2], urllib.parse.unquote(morceaux[3])) if (
                    courrier and len(morceaux) == 4) else None
                if trouve is None:
                    return self._json(404, {"erreur": "document inconnu"})
                chemin, sorte = trouve
                taille = chemin.stat().st_size
                debut, fin = 0, taille - 1
                morceau = re.fullmatch(r"bytes=(\d*)-(\d*)", str(self.headers.get("Range", "")).strip())
                if morceau and (morceau.group(1) or morceau.group(2)):
                    if morceau.group(1):
                        debut = int(morceau.group(1))
                        fin = min(int(morceau.group(2)), taille - 1) if morceau.group(2) else taille - 1
                    else:  # « bytes=-16 » : les 16 derniers octets
                        debut = max(0, taille - int(morceau.group(2)))
                    if debut >= taille or debut > fin:
                        self.send_response(416)
                        self.send_header("Content-Range", f"bytes */{taille}")
                        self.send_header("Content-Length", "0")
                        self.end_headers()
                        return None
                    self.send_response(206)
                    self.send_header("Content-Range", f"bytes {debut}-{fin}/{taille}")
                else:
                    morceau = None
                    self.send_response(200)
                self.send_header("Content-Type", sorte + ("; charset=utf-8" if sorte.startswith("text/") else ""))
                self.send_header("Content-Length", str(fin - debut + 1))
                self.send_header("Accept-Ranges", "bytes")
                self.send_header("X-Content-Type-Options", "nosniff")
                self.end_headers()
                with open(chemin, "rb") as f:
                    f.seek(debut)
                    reste = fin - debut + 1
                    while reste > 0:
                        bloc = f.read(min(1 << 16, reste))
                        if not bloc:
                            break
                        try:
                            self.wfile.write(bloc)
                        except (BrokenPipeError, ConnectionResetError):
                            break  # le lecteur a coupé pour demander un autre morceau : c'est normal
                        reste -= len(bloc)
                return None
            if self.path.startswith("/parler/") and self.path.endswith(".wav"):
                son = parole.son(self.path.removeprefix("/parler/").removesuffix(".wav")) if parole else None
                if son is None:
                    return self._json(404, {"erreur": "son inconnu ou trop vieux"})
                self.send_response(200)
                self.send_header("Content-Type", "audio/wav")
                self.send_header("Content-Length", str(len(son)))
                self.end_headers()
                return self.wfile.write(son)
            if self.path == "/boite":
                if self._signe(b"", "lecture") is None:
                    return self._json(401, {"erreur": "signature refusée"})
                tout = courrier.tout() if courrier else []
                return self._json(200, {"boite": tout, "total": len(tout)})
            if self.path != "/validations":
                return self._json(404, {"erreur": "adresse inconnue"})
            if self._signe(b"", "lecture") is None:
                return self._json(401, {"erreur": "signature refusée"})
            self._json(200, {"validations": validations.liste(), "travaux": travaux.liste() if travaux else [],
                             "boite": courrier.liste() if courrier else [], "defis": defis.liste() if defis else []})

        def do_POST(self):
            try:
                corps = self._corps(CORPS_MAX_PAROLE if self.path == "/parler" else CORPS_MAX)
                donnees = json.loads(corps or b"{}")
            except OverflowError:
                self.close_connection = True
                return self._json(413, {"erreur": "trop gros"})
            except (ValueError, json.JSONDecodeError):
                return self._json(400, {"erreur": "demande illisible"})
            if self.path in ("/claude/autorisation", "/claude/boite"):
                if travaux is None or not self._du_mac():
                    return self._json(404, {"erreur": "adresse inconnue"})
                t, s = str(donnees.get("travail", "")), str(donnees.get("secret", ""))
                if self.path == "/claude/autorisation":
                    return self._json(200, travaux.autoriser(t, s, str(donnees.get("outil", "")),
                                                             donnees.get("entree") or {}))
                return self._json(200, travaux.envoyer(t, s, donnees.get("titre", ""), donnees.get("texte", ""),
                                                       donnees.get("chemin", "")))
            if self.path == "/parler":
                if parole is None:
                    return self._json(404, {"erreur": "Lia ne parle pas par cette porte"})
                if self._signe(corps, "lecture") is None:
                    return self._json(401, {"erreur": "signature refusée"})
                try:
                    son = base64.b64decode(str(donnees.get("audio", "")), validate=True)
                except (binascii.Error, ValueError):
                    son = b""
                if not son:
                    return self._json(400, {"erreur": "son manquant"})
                reponse = parole.repondre(son)
                return self._json(400 if "erreur" in reponse else 200, reponse)
            if self.path == "/appairer":
                fiche = telephones.appairer(donnees.get("code", ""), donnees.get("nom", "téléphone"))
                return self._json(200, fiche) if fiche else self._json(403, {"erreur": "code refusé"})
            if self.path == "/arret":
                numero = self._signe(corps, "lecture")
                if numero is None:
                    return self._json(401, {"erreur": "signature refusée"})
                journal.ecrire("arret_par_telephone", telephone=numero)
                self._json(200, {"ok": True})
                return arreter()
            if self.path.startswith("/defis/") or self.path == "/cle-publique":
                if defis is None:
                    return self._json(404, {"erreur": "adresse inconnue"})
                numero = self._signe(corps, "lecture")
                if numero is None:
                    return self._json(401, {"erreur": "signature refusée"})
                if self.path == "/cle-publique":
                    empreinte = defis.ranger_cle(numero, donnees.get("cle_publique"))
                    return self._json(200, {"empreinte": empreinte}) if empreinte else self._json(400, {"erreur": "clé illisible"})
                signature, refus = donnees.get("signature"), donnees.get("refus")
                ok = defis.repondre(self.path.removeprefix("/defis/"), numero,
                                    signature=signature if isinstance(signature, str) else None,
                                    refus=refus if isinstance(refus, str) else None)
                return self._json(200, {"ok": True}) if ok else self._json(404, {"erreur": "demande inconnue, expirée ou déjà répondue"})
            if self.path.startswith("/validations/"):
                numero = self._signe(corps, "validation")
                if numero is None:
                    return self._json(401, {"erreur": "signature refusée"})
                jeton = self.path.removeprefix("/validations/")
                decision = donnees.get("decision")
                if decision == "accorder":
                    ok = validations.accorder(jeton)
                elif decision == "refuser":
                    ok = validations.refuser(jeton)
                else:
                    return self._json(400, {"erreur": "décision inconnue"})
                journal.ecrire("decision_telephone", telephone=numero, jeton=jeton, decision=decision, connue=ok)
                return self._json(200, {"ok": True}) if ok else self._json(404, {"erreur": "demande inconnue ou expirée"})
            self._json(404, {"erreur": "adresse inconnue"})

    return http.server.ThreadingHTTPServer((hote or reglages.HOTE_PORTES, reglages.PORT_PORTE_VALIDATIONS), Porte)
