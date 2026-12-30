"""Les validations du garde-fou (partie 3.4) : une validation vaut pour un texte exact, une seule fois.

Ce qui engage (envoyer, créer, modifier) attend une validation par Face ID sur l'iPhone, qui montre le
destinataire et le texte en entier. Le jeton d'une demande est l'empreinte de l'action ET de tous ses
mots : si un seul mot change, c'est une autre demande, qui redemande la validation. Une validation sert
une fois et expire au bout de dix minutes. Le canal de l'iPhone n'existe pas encore (étape 3.3) : seul
l'essai peut accorder une validation, pour vérifier ces règles.
"""
import hashlib
import json
import threading
import time

DUREE = 600  # secondes pendant lesquelles une demande ou une validation reste valable


class Validations:
    def __init__(self, journal):
        self.journal = journal
        # Appelé (dans un fil à part) quand le téléphone accorde une demande : la boîte y relance l'action validée,
        # pour qu'Alex n'ait pas à redemander l'envoi (2026-12-03). None : rien n'est relancé.
        self.quand_accordee = None
        self.en_attente: dict[str, dict] = {}
        self.accordees: dict[str, float] = {}
        self._verrou = threading.Lock()

    @staticmethod
    def empreinte(nom, arguments):
        texte = json.dumps({"action": nom, "arguments": arguments}, sort_keys=True, ensure_ascii=False)
        return hashlib.sha256(texte.encode()).hexdigest()

    def _nettoyer(self):
        maintenant = time.monotonic()
        self.en_attente = {j: d for j, d in self.en_attente.items() if maintenant - d["depuis"] < DUREE}
        self.accordees = {j: t for j, t in self.accordees.items() if maintenant - t < DUREE}

    def demander(self, nom, arguments):
        """Une demande de validation : ce que l'iPhone montrera (action, destinataire et texte en entier)."""
        jeton = self.empreinte(nom, arguments)
        with self._verrou:
            self._nettoyer()
            self.en_attente[jeton] = {"action": nom, "arguments": arguments, "depuis": time.monotonic()}
        self.journal.ecrire("validation_demandee", jeton=jeton, nom=nom, arguments=arguments)
        return jeton

    def accorder(self, jeton):
        """Ce que fera l'iPhone après Face ID (étape 3.3). Rend False pour une demande inconnue ou expirée."""
        with self._verrou:
            self._nettoyer()
            if jeton not in self.en_attente:
                return False
            self.accordees[jeton] = time.monotonic()
            demande = dict(self.en_attente[jeton])
        self.journal.ecrire("validation_accordee", jeton=jeton)
        if self.quand_accordee:
            threading.Thread(target=self.quand_accordee, args=(demande["action"], demande["arguments"]), daemon=True).start()
        return True

    def liste(self):
        """Ce que le téléphone montre : chaque demande en attente, avec l'action et ses mots en entier."""
        with self._verrou:
            self._nettoyer()
            maintenant = time.monotonic()
            return [{"jeton": j, "action": d["action"], "arguments": d["arguments"],
                     "accordee": j in self.accordees, "secondes_restantes": int(DUREE - (maintenant - d["depuis"]))}
                    for j, d in self.en_attente.items()]

    def refuser(self, jeton):
        with self._verrou:
            self._nettoyer()
            connue = self.en_attente.pop(jeton, None) is not None
            self.accordees.pop(jeton, None)
        if connue:
            self.journal.ecrire("validation_refusee", jeton=jeton)
        return connue

    def etat(self, jeton):
        """« accordee », « attente », ou « inconnue » (refusée, expirée ou déjà servie)."""
        with self._verrou:
            self._nettoyer()
            if jeton in self.accordees:
                return "accordee"
            return "attente" if jeton in self.en_attente else "inconnue"

    def utiliser(self, nom, arguments):
        """Vrai seulement si exactement cette action, avec exactement ces mots, a été validée : une fois."""
        jeton = self.empreinte(nom, arguments)
        with self._verrou:
            self._nettoyer()
            if jeton not in self.accordees:
                return False
            del self.accordees[jeton]
            self.en_attente.pop(jeton, None)
        self.journal.ecrire("validation_utilisee", jeton=jeton, nom=nom)
        return True
