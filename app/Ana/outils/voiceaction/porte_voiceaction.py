"""Parler à VoiceAction depuis le programme de Lia, par sa porte MCP (le même chemin que Claude Code).

Lance le petit serveur de VoiceAction (plugins/voiceaction/server.py, bibliothèque standard seulement),
lui parle en lignes JSON, et rend les réponses. Rien ne sort du Mac : le serveur parle à l'app
VoiceAction par un fichier de connexion privé (/private/tmp/voiceaction-assistant-<uid>/bridge.sock).

Ce module ne fait QUE transmettre. Ce que Lia a le droit de demander se décide ailleurs (garde-fou).
VoiceAction refuse de lui-même : envoyer, supprimer, payer, appeler.
"""
import json
import subprocess
import uuid
from pathlib import Path

SERVEUR = Path.home() / "voiceaction" / "plugins" / "voiceaction" / "server.py"
APPS_VOULUES = ["whatsapp", "telegram", "firefox", "chrome", "yukkai", "claude"]


class ErreurPorte(RuntimeError):
    pass


class PorteVoiceAction:
    def __init__(self, serveur=SERVEUR, prise=None):
        commande = ["/usr/bin/python3", "-I", str(serveur)]
        if prise:
            commande += ["--socket", str(prise)]  # seulement pour les essais
        self._p = subprocess.Popen(commande, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                   stderr=subprocess.DEVNULL, text=True, encoding="utf-8")
        self._numero = 0
        reponse = self._demander("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                                "clientInfo": {"name": "lia", "version": "0.1"}})
        self.consignes = reponse.get("instructions", "")
        self._ecrire({"jsonrpc": "2.0", "method": "notifications/initialized"})
        self.session = None

    def _ecrire(self, message):
        self._p.stdin.write(json.dumps(message, ensure_ascii=False) + "\n")
        self._p.stdin.flush()

    def _demander(self, methode, params):
        self._numero += 1
        self._ecrire({"jsonrpc": "2.0", "id": self._numero, "method": methode, "params": params})
        ligne = self._p.stdout.readline()
        if not ligne:
            raise ErreurPorte("Le serveur de VoiceAction s'est arrêté.")
        reponse = json.loads(ligne)
        if "error" in reponse:
            raise ErreurPorte(reponse["error"].get("message", "erreur inconnue"))
        return reponse["result"]

    def outils(self):
        return [o["name"] for o in self._demander("tools/list", {})["tools"]]

    def appeler(self, nom, arguments=None):
        """Appelle un outil de VoiceAction. Rend (données, en_erreur)."""
        resultat = self._demander("tools/call", {"name": nom, "arguments": arguments or {}})
        donnees = json.loads(resultat["content"][0]["text"])
        return donnees, bool(resultat.get("isError"))

    def etat(self):
        donnees, erreur = self.appeler("voiceaction_status")
        if erreur:
            raise ErreurPorte(donnees.get("error", {}).get("message", "VoiceAction ne répond pas"))
        self.session = donnees["session"]
        return donnees

    def consigne(self, texte, app=None, request_id=None):
        """Transmet une phrase d'Alex à VoiceAction, qui la comprend et l'exécute avec ses preuves.
        Garder le même request_id pour réessayer après une réponse perdue : jamais en refaire un neuf."""
        if not self.session:
            self.etat()
        arguments = {"session": self.session, "request_id": request_id or str(uuid.uuid4()), "text": texte}
        if app:
            arguments["app"] = app
        return self.appeler("voiceaction_instruct", arguments)

    def fermer(self):
        try:
            self._p.stdin.close()
            self._p.wait(timeout=5)
        except Exception:
            self._p.kill()
