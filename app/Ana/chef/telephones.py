"""Les téléphones reliés à Lia (étape 3.3) : appairage par un code à 6 chiffres, deux clés par téléphone.

- Appairer : Lia affiche un code à 6 chiffres, valable 2 minutes, pour un seul téléphone, 5 essais au plus.
  Le téléphone l'envoie et reçoit son numéro et deux clés secrètes :
  * la clé de lecture : voir ce qui attend une validation, et le bouton d'arrêt ;
  * la clé de validation : accorder ou refuser. L'app la range dans le coffre du téléphone, qui ne
    s'ouvre qu'avec Face ID ou l'empreinte : une validation signée prouve donc ce geste.
- Chaque demande du téléphone est signée (HMAC-SHA256) sur : la méthode, l'adresse, l'heure, un numéro
  unique et l'empreinte du contenu. Le Mac refuse une heure à plus d'une minute de la sienne, et une
  signature déjà vue.
Les clés sont rangées dans ~/.config/echo-vocal/telephones.json, lisible par Alex seul, jamais ailleurs.
Le code d'appairage ne passe que par le réseau privé Tailscale (chiffré), jamais par Internet.
"""
import hashlib
import hmac
import json
import os
import re
import secrets
import threading
import time

import reglages

DUREE_CODE = 120     # secondes
ESSAIS_CODE = 5
ECART_HEURE = 60     # secondes d'écart permis entre l'heure du téléphone et celle du Mac
UNIQUE = re.compile(r"[0-9a-f]{16,64}")  # numéro unique de chaque demande (X-Lia-Unique)


class Telephones:
    def __init__(self, journal):
        self.journal = journal
        self._verrou = threading.Lock()
        self._code = None            # (code, expire_a, essais_restants)
        self._vues: dict[str, float] = {}  # signatures déjà reçues, pour refuser un rejeu

    # --- registre -------------------------------------------------------------------------------
    def _lire(self):
        f = reglages.TELEPHONES
        return json.loads(f.read_text(encoding="utf-8")) if f.exists() else {}

    def _ecrire(self, registre):
        f = reglages.TELEPHONES
        f.parent.mkdir(parents=True, exist_ok=True)
        os.chmod(f.parent, 0o700)
        tmp = f.with_suffix(".tmp")
        tmp.write_text(json.dumps(registre, ensure_ascii=False, indent=1), encoding="utf-8")
        os.chmod(tmp, 0o600)
        tmp.replace(f)

    # --- appairage ------------------------------------------------------------------------------
    def nouveau_code(self):
        code = f"{secrets.randbelow(1_000_000):06d}"
        with self._verrou:
            self._code = (code, time.monotonic() + DUREE_CODE, ESSAIS_CODE)
        self.journal.ecrire("appairage_ouvert", secondes=DUREE_CODE)
        return code

    def appairer(self, code, nom):
        """Rend le numéro du téléphone et ses deux clés, ou None (code faux, expiré, servi ou grillé)."""
        with self._verrou:
            if self._code is None:
                return None
            attendu, expire, restants = self._code
            if time.monotonic() > expire or restants <= 0:
                self._code = None
                return None
            if not hmac.compare_digest(str(code), attendu):
                self._code = (attendu, expire, restants - 1) if restants > 1 else None
                self.journal.ecrire("appairage_refuse", essais_restants=max(0, restants - 1))
                return None
            self._code = None  # un code ne sert qu'une fois
            registre = self._lire()
            numero = secrets.token_hex(8)
            fiche = {"nom": str(nom)[:60], "cle_lecture": secrets.token_hex(32),
                     "cle_validation": secrets.token_hex(32), "depuis": time.strftime("%Y-%m-%dT%H:%M:%S")}
            registre[numero] = fiche
            self._ecrire(registre)
        self.journal.ecrire("telephone_relie", telephone=numero, nom=fiche["nom"])
        return {"telephone": numero, "cle_lecture": fiche["cle_lecture"], "cle_validation": fiche["cle_validation"]}

    def oublier(self, numero):
        with self._verrou:
            registre = self._lire()
            if registre.pop(numero, None) is not None:
                self._ecrire(registre)
                self.journal.ecrire("telephone_oublie", telephone=numero)
                return True
        return False

    # --- signatures -----------------------------------------------------------------------------
    def verifier(self, methode, chemin, entetes, corps, usage):
        """Rend le numéro du téléphone si la demande est bien signée avec la clé de cet usage, sinon None.

        usage : « lecture » (voir, arrêter) ou « validation » (accorder, refuser).
        """
        numero = entetes.get("X-Lia-Telephone", "")
        heure = entetes.get("X-Lia-Heure", "")
        # Numéro unique de chaque demande, signé lui aussi : deux demandes pareilles dans la même seconde
        # (l'app le fait en revenant au premier plan) ont des signatures différentes, et le rejeu reste refusé.
        unique = entetes.get("X-Lia-Unique", "")
        signature = entetes.get("X-Lia-Signature", "")
        fiche = self._lire().get(numero)
        if not fiche or not heure.isdigit() or len(signature) != 64 or not UNIQUE.fullmatch(unique):
            return None
        if abs(time.time() - int(heure)) > ECART_HEURE:
            return None
        cle = bytes.fromhex(fiche["cle_lecture" if usage == "lecture" else "cle_validation"])
        message = f"{methode}\n{chemin}\n{heure}\n{unique}\n{hashlib.sha256(corps).hexdigest()}".encode()
        if not hmac.compare_digest(hmac.new(cle, message, hashlib.sha256).hexdigest(), signature):
            return None
        with self._verrou:
            maintenant = time.monotonic()
            self._vues = {s: t for s, t in self._vues.items() if maintenant - t < 2 * ECART_HEURE + 5}
            if signature in self._vues:
                return None  # rejeu
            self._vues[signature] = maintenant
        return numero
