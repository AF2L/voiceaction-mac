"""Les demandes à signer par le téléphone (« défis ») : la preuve des gestes protégés de VoiceAction (D30, 2026-12-03).

Décision d'Alex : envoyer, appeler, partager, supprimer deviennent possibles, mais chaque geste attend son accord.
Quand c'est Ana qui agit, l'accord est une SIGNATURE faite par son téléphone, à l'empreinte, avec une clé qui ne sort
jamais du téléphone ; VoiceAction la vérifie avec la clé publique qu'Alex a acceptée dans sa fenêtre.

Ce module ne fait QUE transporter, et c'est voulu :
- il garde les octets du défi tels que VoiceAction les a fabriqués (en base64), sans les lire ni les réécrire ;
- il les propose au téléphone relié, et garde la signature ou le refus qu'il renvoie ;
- il ne vérifie rien et ne peut rien signer : la clé privée n'existe que dans le téléphone. Un programme du Mac (une
  IA comprise) peut porter une preuve, pas la fabriquer. C'est le défaut de l'ancienne validation (clé partagée
  rangée aussi sur le Mac) que cette preuve corrige.
Le journal ne note jamais le contenu d'un défi (il contient le destinataire et le texte du message).
"""
import base64
import binascii
import hashlib
import json
import os
import threading
import time

import reglages

DUREE = 600          # secondes : un défi vit dix minutes au plus (VoiceAction fixe sa propre fin, dans le défi)
OCTETS_MAX = 16384   # la même limite que dans l'app du téléphone
ATTENTE_MAX = 5      # défis en attente à la fois : au-delà, le plus ancien est oublié
SIGNATURE_MAX = 200  # une signature ECDSA P-256 en DER fait 72 octets au plus (96 caractères en base64)
CLE_MAX = 200        # une clé publique P-256 (SubjectPublicKeyInfo DER) fait 91 octets (124 caractères en base64)


def _octets(texte, maxi):
    """Les octets d'un texte en base64 strict, ou None."""
    try:
        brut = base64.b64decode(str(texte), validate=True)
    except (binascii.Error, ValueError):
        return None
    return brut if 0 < len(brut) <= maxi else None


class Defis:
    def __init__(self, journal, fichier=None):
        self.journal = journal
        self.fichier = fichier or (reglages.DONNEES / "cles-publiques-telephones.json")
        self._verrou = threading.Lock()
        self._defis = {}  # jeton → {"octets", "depuis", "signature", "refus", "telephone", "pret"}

    def _menage(self):
        maintenant = time.time()
        for jeton in [j for j, d in self._defis.items() if maintenant - d["depuis"] > DUREE]:
            del self._defis[jeton]

    def deposer(self, octets_b64):
        """Un défi fabriqué par VoiceAction, à faire signer. Rend son jeton (l'empreinte de ses octets), ou None s'il
        n'est pas du base64 ou s'il est trop gros. Redéposer les mêmes octets rend le même jeton."""
        brut = _octets(octets_b64, OCTETS_MAX)
        if brut is None:
            self.journal.ecrire("defi_refuse", raison="illisible ou trop gros")
            return None
        jeton = hashlib.sha256(brut).hexdigest()[:32]
        with self._verrou:
            self._menage()
            if jeton not in self._defis:
                en_attente = sorted((d["depuis"], j) for j, d in self._defis.items() if not d["pret"].is_set())
                for _, ancien in en_attente[:max(0, len(en_attente) - ATTENTE_MAX + 1)]:
                    del self._defis[ancien]
                self._defis[jeton] = {"octets": base64.b64encode(brut).decode(), "depuis": time.time(), "signature": None,
                                      "refus": None, "telephone": None, "pret": threading.Event()}
                self.journal.ecrire("defi_depose", jeton=jeton, octets=len(brut))
        return jeton

    def liste(self):
        """Ce que le téléphone doit signer ou refuser : [{jeton, octets, secondes_restantes}]."""
        with self._verrou:
            self._menage()
            maintenant = time.time()
            return [{"jeton": j, "octets": d["octets"], "secondes_restantes": int(DUREE - (maintenant - d["depuis"]))}
                    for j, d in sorted(self._defis.items(), key=lambda jd: jd[1]["depuis"]) if not d["pret"].is_set()]

    def repondre(self, jeton, telephone, signature=None, refus=None):
        """La réponse du téléphone : une signature (base64 d'un DER), ou un refus avec sa raison. Une seule réponse
        par défi. Rend True si elle est gardée."""
        signe = _octets(signature, SIGNATURE_MAX) if signature is not None else None
        if (signature is not None) == (refus is not None) or (signature is not None and signe is None):
            return False
        with self._verrou:
            self._menage()
            d = self._defis.get(str(jeton))
            if d is None or d["pret"].is_set():
                return False
            d["signature"] = base64.b64encode(signe).decode() if signe else None
            d["refus"] = None if signe else " ".join(str(refus).split())[:200] or "refusé"
            d["telephone"] = telephone
            d["pret"].set()
        self.journal.ecrire("defi_repondu", jeton=str(jeton), telephone=telephone, signe=bool(signe),
                            refus=None if signe else d["refus"])
        return True

    def attendre(self, jeton, secondes):
        """Attend la réponse du téléphone. Rend {"signature": …, "telephone": …}, {"refus": …}, ou None (rien reçu,
        défi inconnu ou expiré). La réponse reste lisible jusqu'à la fin de vie du défi."""
        with self._verrou:
            d = self._defis.get(str(jeton))
        if d is None or not d["pret"].wait(max(0.0, float(secondes))):
            return None
        return ({"signature": d["signature"], "telephone": d["telephone"]} if d["signature"]
                else {"refus": d["refus"], "telephone": d["telephone"]})

    # --- la clé publique du téléphone (elle n'est pas secrète ; c'est Alex qui l'accepte, dans VoiceAction) ---------

    def _lire(self):
        try:
            return json.loads(self.fichier.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            return {}

    def ranger_cle(self, telephone, cle_b64):
        """La clé publique annoncée par un téléphone relié (SubjectPublicKeyInfo DER en base64). Rend son empreinte
        (le SHA-256 du DER, en hexadécimal) ou None. Rien n'est accepté ici : VoiceAction la montrera à Alex, qui
        comparera cette empreinte à celle affichée sur son téléphone."""
        brut = _octets(cle_b64, CLE_MAX)
        if brut is None or not telephone:
            return None
        empreinte = hashlib.sha256(brut).hexdigest()
        with self._verrou:
            cles = self._lire()
            cles[str(telephone)] = {"cle_publique": base64.b64encode(brut).decode(), "empreinte": empreinte,
                                    "depuis": time.strftime("%Y-%m-%dT%H:%M:%S")}
            self.fichier.parent.mkdir(parents=True, exist_ok=True)
            provisoire = self.fichier.with_suffix(".tmp")
            provisoire.write_text(json.dumps(cles, ensure_ascii=False, indent=1), encoding="utf-8")
            os.chmod(provisoire, 0o600)
            os.replace(provisoire, self.fichier)
        self.journal.ecrire("cle_publique_recue", telephone=telephone, empreinte=empreinte[:16])
        return empreinte

    def cle(self, telephone):
        """{"cle_publique", "empreinte", "depuis"} pour ce téléphone, ou None."""
        return self._lire().get(str(telephone))
