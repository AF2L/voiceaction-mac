#!/usr/bin/env python3
"""Preuve réelle : client MCP -> serveur Python livré -> IPC -> pilote Swift.
Les seules données lues/écrites sont celles de la page de test locale.
"""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import time
import uuid


class Client:
    def __init__(self, endpoint):
        self.process = subprocess.Popen(["/usr/bin/python3", str(Path(__file__).with_name("server.py")), "--socket", endpoint],
                                        stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True)
        self.counter = 0
        self.request("initialize", {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "VoiceActionAcceptance", "version": "1"}})
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", "method": "notifications/initialized"}) + "\n"); self.process.stdin.flush()

    def request(self, method, params):
        self.counter += 1
        self.process.stdin.write(json.dumps({"jsonrpc": "2.0", "id": self.counter, "method": method, "params": params}, ensure_ascii=False) + "\n")
        self.process.stdin.flush()
        line = self.process.stdout.readline()
        if not line:
            raise RuntimeError("Le serveur MCP a fermé la connexion.")
        value = json.loads(line)
        assert value["id"] == self.counter, "Réponse MCP non corrélée"
        return value

    def call(self, name, arguments, expected_error=None):
        value = self.request("tools/call", {"name": name, "arguments": arguments})
        if "error" in value:
            if expected_error == "unknown_tool":
                assert value["error"]["code"] == -32602
                return value
            raise RuntimeError(str(value["error"]))
        result = value["result"]
        data = result.get("structuredContent") or json.loads(result["content"][0]["text"])
        if expected_error:
            assert result["isError"], "La demande aurait dû être refusée"
            if expected_error != "any":
                assert data["error"]["code"] == expected_error, str(data)
        elif result["isError"]:
            raise RuntimeError(str(data))
        return data

    def close(self):
        self.process.stdin.close()
        self.process.wait(timeout=3)
        self.process.stdout.close(); self.process.stderr.close()


def run(endpoint, url):
    results = []
    client = Client(endpoint)
    def passed(name, evidence):
        results.append({"name": name, "passed": True, "evidence": evidence})
    try:
        tools = client.request("tools/list", {})["result"]["tools"]
        assert len(tools) == 5
        passed("Initialisation MCP et cinq outils", [t["name"] for t in tools])
        status = client.call("voiceaction_status", {})
        session = status["session"]
        assert status["can_start"]
        passed("Connexion IPC privée au vrai moteur", {"session": session, "actions": status["actions"]})
        def start(actions, review=False, request_id=None, expected_error=None):
            mission = request_id or str(uuid.uuid4())
            payload = {"session": session, "request_id": mission, "actions": actions, "review_at_end": review}
            return mission, client.call("voiceaction_start_mission", payload, expected_error)
        def wait(mission):
            deadline = time.monotonic() + 60
            while time.monotonic() < deadline:
                report = client.call("voiceaction_mission_report", {"session": session, "request_id": mission})
                if not report["busy"] and report["state"] != "preparing":
                    assert report["state"] == "completed", str(report)
                    return report
                time.sleep(0.15)
            raise TimeoutError("La mission n'a pas terminé dans le délai prévu.")
        # Tout le plan invalide est refusé avant ouverture de la première app.
        start([{"app": "chrome", "action": "open"}, {"app": "whatsapp", "action": "click", "label": "Envoyer"}], expected_error="any")
        assert client.call("voiceaction_status", {})["can_start"]
        passed("Envoi protégé refusé avant toute action", "Aucun plan enregistré ; moteur encore disponible.")
        first_actions = [{"app": "chrome", "action": "open"}, {"app": "chrome", "action": "navigate", "url": url}]
        first, _ = start(first_actions)
        start(first_actions, request_id=first) # Même identifiant pendant l'exécution.
        start([{"app": "chrome", "action": "open"}], expected_error="busy")
        passed("Deuxième mission refusée pendant le travail", "Un seul pilote admis.")
        opened = wait(first)
        assert opened["sequence"]["checkpoint"] == 2 and len(opened["sequence"]["receipts"]) == 2
        passed("Chrome et page locale ouverts et vérifiés", opened)
        repeated = start(first_actions, request_id=first)[1]
        assert repeated == opened
        passed("Identifiant répété sans refaire les actions", repeated["sequence"]["receipts"])
        start([{"app": "chrome", "action": "open"}], request_id=first, expected_error="request_conflict")
        passed("Identifiant réutilisé avec un autre plan refusé", "request_conflict")
        scene = client.call("voiceaction_observe", {"session": session, "app": "chrome"})
        assert all(c["value"] == "" for c in scene["controls"])
        # Les noms de champs sont choisis dans les contrôles réellement observés.
        def label(role, expected):
            matches = [c for c in scene["controls"] if c["role"] == role and c["label"].lower() == expected.lower() and c["enabled"]]
            assert len(matches) == 1, "Contrôle non unique : " + expected
            return matches[0]["label"]
        draft_label = label("AXTextArea", "Brouillon")
        checkbox_label = label("AXCheckBox", "Relecture")
        popup_label = label("AXPopUpButton", "Priorité")
        passed("Observation de l'interface sans valeurs de champs", {"draft": draft_label, "checkbox": checkbox_label, "popup": popup_label})
        text = "Brouillon synthétique préparé par la passerelle MCP. Aucun envoi."
        actions = [{"app": "chrome", "action": "fill", "label": draft_label, "text": text},
                   {"app": "chrome", "action": "set_checked", "label": checkbox_label, "checked": True},
                   {"app": "chrome", "action": "choose", "field": popup_label, "option": "Urgent"}]
        second, _ = start(actions)
        finished = wait(second)
        assert finished["sequence"]["checkpoint"] == 3 and not finished["requires_human"]
        passed("Actions choisies à partir de l'observation puis prouvées", finished)
        after = client.call("voiceaction_observe", {"session": session, "app": "chrome", "include_values": True})
        values = {c["label"]: c["value"] for c in after["controls"] if c["label"] in [draft_label, checkbox_label, popup_label]}
        assert values[draft_label] == text and values[checkbox_label] in ("1", "true", "on") and values[popup_label] == "Urgent", str(values)
        passed("Résultat relu indépendamment dans les trois contrôles", values)
        # Même review_at_end=false ne contourne pas une pause explicite.
        final, _ = start([{"app": "chrome", "action": "pause"}])
        final_report = wait(final)
        assert final_report["requires_human"]
        start([{"app": "chrome", "action": "open"}], expected_error="busy")
        client.call("voiceaction_validate", {}, expected_error="unknown_tool")
        passed("Pause humaine imposée, aucune auto-validation MCP", final_report)
        client.call("voiceaction_cancel_mission", {"session": session, "request_id": final})
        cancelled = client.call("voiceaction_mission_report", {"session": session, "request_id": final})
        assert cancelled["state"] == "cancelled"
        passed("Annulation limitée à la mission possédée", cancelled)
        client.call("voiceaction_observe", {"session": str(uuid.uuid4()), "app": "chrome"}, expected_error="expired_session")
        passed("Session périmée refusée", "Aucune ancienne action rejouée.")
    except Exception as exc:
        results.append({"name": "Poursuivre le parcours réel", "passed": False, "evidence": str(exc)})
    finally:
        client.close()
    return {"transport": "MCP stdio -> IPC Unix -> ActionEngineStore -> ApplicationMission", "results": results}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(); parser.add_argument("--socket", required=True); parser.add_argument("--url", required=True)
    args = parser.parse_args()
    print(json.dumps(run(args.socket, args.url), ensure_ascii=False))
