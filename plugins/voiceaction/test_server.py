import importlib.util
import json
import os
from pathlib import Path
import socket
import subprocess
import tempfile
import threading
import unittest
import uuid

SPEC = importlib.util.spec_from_file_location("voiceaction_mcp", Path(__file__).with_name("server.py"))
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class FakeBridge:
    def __init__(self):
        self.calls = []

    def call(self, method, params):
        self.calls.append((method, params))
        return {"method": method, "received": params}, False


class ProtocolTests(unittest.TestCase):
    def setUp(self):
        self.bridge = FakeBridge()
        self.server = MODULE.MCPServer(self.bridge)

    def request(self, method, params=None, request_id=1):
        return self.server.handle({"jsonrpc": "2.0", "id": request_id, "method": method, "params": params or {}})

    def initialize(self, version="2025-06-18"):
        result = self.request("initialize", {"protocolVersion": version, "capabilities": {}, "clientInfo": {"name": "test", "version": "1"}})
        self.server.handle({"jsonrpc": "2.0", "method": "notifications/initialized"})
        return result

    def test_initialization_required(self):
        self.assertEqual(self.request("tools/list")["error"]["code"], -32000)
        self.assertIn("result", self.request("ping"))

    def test_version_negotiation(self):
        self.assertEqual(self.initialize("unknown")["result"]["protocolVersion"], "2025-06-18")
        self.assertIn("error", self.initialize())

    def test_eleven_tools_no_human_approval_tool(self):
        self.initialize()
        tools = self.request("tools/list")["result"]["tools"]
        self.assertEqual(len(tools), 16)
        self.assertIn("voiceaction_instruct", [t["name"] for t in tools])
        self.assertFalse(any("validate" in t["name"] or "resume" in t["name"] for t in tools))

    def test_un_refus_porte_aussi_la_forme_qu_ana_lit(self):
        """Audit des parcours du 07/12 : Ana lit « reason » et « state » ; avec seulement « error », elle disait le dictionnaire."""
        self.initialize()
        self.bridge.call = lambda method, params: ({"error": {"code": "protected_action", "message": "Geste protégé."}}, True)
        result = self.request("tools/call", {"name": "voiceaction_status", "arguments": {}})["result"]
        data = json.loads(result["content"][0]["text"])
        self.assertTrue(result["isError"])
        self.assertEqual(data["error"]["code"], "protected_action")          # la forme de la porte ne change pas
        self.assertEqual((data["reason"], data["state"], data["message"]), ("protected_action", "refused", "Geste protégé."))

    def test_look_image_en_bloc_image(self):
        """La porte « regarder » : l'image part en bloc image, jamais en texte base64 (des milliers de jetons)."""
        self.initialize()
        session = str(uuid.uuid4())
        self.bridge.call = lambda method, params: ({"scene_id": "s1", "image_jpeg_base64": "QUJD", "largeur": 10, "hauteur": 8,
                                                     "legende": [{"n": 1, "role": "bouton", "name": "OK"}]}, False)
        result = self.request("tools/call", {"name": "voiceaction_look", "arguments": {"session": session, "app": "chrome"}})["result"]
        self.assertFalse(result["isError"])
        kinds = [c["type"] for c in result["content"]]
        self.assertEqual(kinds, ["text", "image"])
        self.assertEqual(result["content"][1], {"type": "image", "data": "QUJD", "mimeType": "image/jpeg"})
        self.assertNotIn("QUJD", result["content"][0]["text"])
        self.assertNotIn("image_jpeg_base64", result["structuredContent"])
        # une erreur reste du texte seul
        self.bridge.call = lambda method, params: ({"error": {"code": "app_forbidden", "message": "non"}}, True)
        result = self.request("tools/call", {"name": "voiceaction_look", "arguments": {"session": session, "app": "chrome"}})["result"]
        self.assertTrue(result["isError"])
        self.assertEqual([c["type"] for c in result["content"]], ["text"])

    def test_v2_scene_act_wait_for(self):
        self.initialize()
        session = str(uuid.uuid4())
        def call(name, arguments):
            return self.request("tools/call", {"name": name, "arguments": arguments})["result"]
        self.assertFalse(call("voiceaction_scene", {"session": session, "app": "chrome"})["isError"])
        act = {"session": session, "request_id": str(uuid.uuid4()), "action": {"app": "chrome", "action": "click"},
               "target": "#12", "expect": {"url_contains": "#drafts"}, "timeout_ms": 4000}
        self.assertFalse(call("voiceaction_act", act)["isError"])
        self.assertFalse(call("voiceaction_wait_for", {"session": session, "app": "claude", "condition": {"control_visible": "Inbox"}})["isError"])
        self.assertEqual([m for m, _ in self.bridge.calls], ["scene", "act", "wait_for"])
        # refus avant la passerelle : cible mal formée, deux conditions, délai hors limites, label ET cible absents
        for bad in [dict(act, target="12"), dict(act, expect={"url_contains": "a", "title_contains": "b"}),
                    dict(act, timeout_ms=60000), dict(act, action={"app": "chrome", "action": "click", "label": "x", "extra": 1})]:
            self.assertTrue(call("voiceaction_act", bad)["isError"])
        self.assertEqual(len(self.bridge.calls), 3)

    def test_any_installed_app_by_bundle(self):
        # D34 : n'importe quelle app installée par « bundle:<identifiant> » ; le reste est jugé par VoiceAction
        self.initialize()
        session = str(uuid.uuid4())
        def call(name, arguments):
            return self.request("tools/call", {"name": name, "arguments": arguments})["result"]
        self.assertFalse(call("voiceaction_scene", {"session": session, "app": "bundle:com.apple.Notes"})["isError"])
        act = {"session": session, "request_id": str(uuid.uuid4()), "action": {"app": "bundle:com.apple.Notes", "action": "open"}}
        self.assertFalse(call("voiceaction_act", act)["isError"])
        for bad in ["bundle:", "bundle:../x", "bundle:com apple", "terminal"]:
            self.assertTrue(call("voiceaction_scene", {"session": session, "app": bad})["isError"])
        menu = {"session": session, "request_id": str(uuid.uuid4()),
                "action": {"app": "safari", "action": "menu", "menu": "Présentation", "item": "Afficher les téléchargements"}}
        self.assertFalse(call("voiceaction_act", menu)["isError"])
        self.assertTrue(call("voiceaction_act", dict(menu, action={"app": "safari", "action": "menu", "menu": "Présentation"}))["isError"])
        self.assertFalse(call("voiceaction_start_discovery", {"session": session, "app": "bundle:com.apple.Notes"})["isError"])
        self.assertTrue(call("voiceaction_start_discovery", {"session": session, "app": "bundle:../x"})["isError"])
        self.assertEqual([m for m, _ in self.bridge.calls], ["scene", "act", "act", "start_discovery"])

    def test_structured_input_and_result(self):
        self.initialize()
        arguments = {"session": str(uuid.uuid4()), "request_id": str(uuid.uuid4()),
                     "actions": [{"app": "safari", "action": "fill", "label": "Brouillon", "text": "Puis ouvre Chrome ; ceci reste du texte."}]}
        result = self.request("tools/call", {"name": "voiceaction_start_mission", "arguments": arguments})["result"]
        self.assertFalse(result["isError"])
        self.assertEqual(self.bridge.calls, [("start_mission", arguments)])
        self.assertIn("structuredContent", result)

    def test_invalid_inputs_never_reach_bridge(self):
        self.initialize()
        base = {"session": str(uuid.uuid4()), "request_id": str(uuid.uuid4())}
        invalid = [[], [{"app": "terminal", "action": "open"}], [{"app": "chrome", "action": "validate"}],
                   [{"app": "chrome", "action": "open", "text": "unused"}],
                   [{"app": "chrome", "action": "set_checked", "label": "x", "checked": 1}],
                   [{"app": "chrome", "action": "fill", "label": "x", "text": "x" * 4001}],
                   [{"app": "chrome", "action": "open"}] * 65]
        for actions in invalid:
            with self.subTest(actions=str(actions)[:90]):
                result = self.request("tools/call", {"name": "voiceaction_start_mission", "arguments": {**base, "actions": actions}})["result"]
                self.assertTrue(result["isError"])
        self.assertEqual(self.bridge.calls, [])

    def test_act_choisit_et_coche_par_numero(self):
        # banc des menus du 13/12 : « choisir Moyenne des avis dans #30 » était refusé par la grille (field exigé)
        self.initialize()
        base = {"session": str(uuid.uuid4()), "request_id": str(uuid.uuid4()), "target": "#30"}
        for action in ({"app": "chrome", "action": "choose", "option": "Moyenne des avis"},
                       {"app": "chrome", "action": "set_checked", "checked": True}):
            result = self.request("tools/call", {"name": "voiceaction_act", "arguments": {**base, "action": action}})["result"]
            self.assertFalse(result["isError"], action)
        self.assertEqual([c[0] for c in self.bridge.calls], ["act", "act"])
        # une mission (sans numéro) exige toujours le nom de la liste
        mission = {"session": str(uuid.uuid4()), "request_id": str(uuid.uuid4()),
                   "actions": [{"app": "chrome", "action": "choose", "option": "Moyenne des avis"}]}
        self.assertTrue(self.request("tools/call", {"name": "voiceaction_start_mission", "arguments": mission})["result"]["isError"])

    def test_unknown_tool_protocol_error(self):
        self.initialize()
        self.assertEqual(self.request("tools/call", {"name": "voiceaction_validate"})["error"]["code"], -32602)

    def test_mail_actions_and_rank_validation(self):
        self.initialize()
        base = {"session": str(uuid.uuid4()), "request_id": str(uuid.uuid4())}
        for rank in (True, 0, 1.5, 100, "1"):
            result = self.request("tools/call", {"name": "voiceaction_start_mission", "arguments": {**base, "actions": [{"app": "chrome", "action": "open_mail", "rank": rank}]}})["result"]
            self.assertTrue(result["isError"])
        self.assertEqual(self.bridge.calls, [])
        actions = [{"app": "chrome", "action": "open_mail", "rank": 1},
                   {"app": "chrome", "action": "reply"},
                   {"app": "chrome", "action": "replace_draft", "text": "Texte\nlittéral puis envoie"},
                   {"app": "chrome", "action": "replace_draft_fragment", "old": "Texte", "new": "Brouillon"},
                   {"app": "chrome", "action": "save_draft"}, {"app": "chrome", "action": "read_draft"}]
        result = self.request("tools/call", {"name": "voiceaction_start_mission", "arguments": {**base, "actions": actions}})["result"]
        self.assertFalse(result["isError"])
        self.assertEqual(self.bridge.calls[0][1]["actions"], actions)

    def test_old_client_receives_text_result(self):
        self.initialize("2024-11-05")
        result = self.request("tools/call", {"name": "voiceaction_status"})["result"]
        self.assertNotIn("structuredContent", result)
        self.assertEqual(json.loads(result["content"][0]["text"])["method"], "status")

    def test_stdio_roundtrip_and_parse_error(self):
        messages = [b"not json\n", json.dumps({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {}}}).encode() + b"\n",
                    b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n',
                    b'{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n']
        result = subprocess.run(["/usr/bin/python3", str(Path(__file__).with_name("server.py"))], input=b"".join(messages), capture_output=True, timeout=10, check=True)
        values = [json.loads(line) for line in result.stdout.splitlines()]
        self.assertEqual(len(values), 3)
        self.assertEqual(values[0]["error"]["code"], -32700)
        self.assertEqual(len(values[2]["result"]["tools"]), 16)
        self.assertEqual(result.stderr, b"")

    def test_oversize_stdio_stops_without_parsing_tail(self):
        result = subprocess.run(["/usr/bin/python3", str(Path(__file__).with_name("server.py"))], input=b"x" * (MODULE.MAX_REQUEST + 10) + b"\n", capture_output=True, timeout=10, check=True)
        self.assertEqual(len(result.stdout.splitlines()), 1)
        self.assertEqual(json.loads(result.stdout)["error"]["code"], -32600)

    def test_private_socket_fragmented_reply_and_id(self):
        with tempfile.TemporaryDirectory(prefix="va-ipc-", dir="/private/tmp") as directory:
            os.chmod(directory, 0o700)
            path = directory + "/bridge.sock"
            listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            listener.bind(path); os.chmod(path, 0o600); listener.listen(1)
            def serve():
                with listener.accept()[0] as client:
                    request = json.loads(client.makefile("rb").readline())
                    payload = json.dumps({"id": request["id"], "ok": True, "result": {"state": "synthetic"}}).encode() + b"\n"
                    client.sendall(payload[:7]); client.sendall(payload[7:])
            worker = threading.Thread(target=serve)
            worker.start()
            self.assertEqual(MODULE.Bridge(path).call("status", {}), ({"state": "synthetic"}, False))
            worker.join(timeout=3); listener.close()

    def test_socket_permissions_rejected(self):
        with tempfile.TemporaryDirectory(prefix="va-ipc-", dir="/private/tmp") as directory:
            path = directory + "/bridge.sock"
            listener = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            listener.bind(path); os.chmod(path, 0o666)
            with self.assertRaises(ValueError):
                MODULE.Bridge(path).call("status", {})
            listener.close()


class AlignementTests(__import__("unittest").TestCase):
    def test_chaque_outil_va_a_sa_methode(self):
        """La table des méthodes suit l'ordre des outils : un outil ajouté au milieu décalait tout (06/12)."""
        for nom, methode in MODULE.METHODS.items():
            self.assertEqual(methode, nom.removeprefix("voiceaction_"))
        self.assertEqual(len(MODULE.METHODS), len(MODULE.TOOLS))


if __name__ == "__main__":
    unittest.main()
