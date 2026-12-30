import importlib.util
import json
from pathlib import Path
import subprocess
import unittest
from unittest.mock import patch

SPEC = importlib.util.spec_from_file_location('voiceaction_install', Path(__file__).with_name('install.py'))
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)
SERVER = Path(__file__).with_name('server.py').resolve()
CLI = '/fixture/codex'


def connection():
    return {'enabled': True, 'transport': {'type': 'stdio', 'command': '/usr/bin/python3', 'args': [str(SERVER)]}}


def reply(value=None, error=None):
    return subprocess.CompletedProcess([], 1 if error else 0, json.dumps(value), error or '')


class InstallerTests(unittest.TestCase):
    def test_real_server_probe_does_not_call_the_mac_bridge(self):
        MODULE.verify_server(SERVER)

    @patch.object(MODULE, 'verify_server')
    @patch.object(MODULE, 'invoke')
    def test_check_never_registers(self, invoke, verify):
        invoke.return_value = reply(error="Error: No MCP server named 'voiceaction' found.")
        self.assertEqual(MODULE.install(CLI, SERVER, check=True), 'ready')
        self.assertEqual(invoke.call_count, 1)
        self.assertEqual(invoke.call_args.args[0], [CLI, 'mcp', 'get', 'voiceaction', '--json'])

    @patch.object(MODULE, 'verify_server')
    @patch.object(MODULE, 'invoke')
    def test_install_verifies_registration_and_preserves_spaces(self, invoke, verify):
        invoke.side_effect = [reply(error="No MCP server named 'voiceaction' found."), reply({}), reply(connection())]
        self.assertEqual(MODULE.install(CLI, SERVER), 'installed')
        self.assertEqual(invoke.call_args_list[1].args[0], [CLI, 'mcp', 'add', 'voiceaction', '--', '/usr/bin/python3', str(SERVER)])

    @patch.object(MODULE, 'verify_server')
    @patch.object(MODULE, 'invoke')
    def test_already_installed_is_not_overwritten(self, invoke, verify):
        invoke.return_value = reply(connection())
        self.assertEqual(MODULE.install(CLI, SERVER), 'already_installed')
        self.assertEqual(invoke.call_count, 1)

    @patch.object(MODULE, 'verify_server')
    @patch.object(MODULE, 'invoke')
    def test_conflicting_or_disabled_connection_is_preserved(self, invoke, verify):
        for existing in [dict(connection(), enabled=False), {'transport': {'type': 'http'}}]:
            invoke.reset_mock(); invoke.return_value = reply(existing)
            with self.assertRaises(MODULE.InstallError):
                MODULE.install(CLI, SERVER)
            self.assertEqual(invoke.call_count, 1)

    @patch.object(MODULE, 'invoke')
    def test_read_errors_do_not_become_missing_connections(self, invoke):
        for response in [reply(error='Cannot read config'), subprocess.CompletedProcess([], 0, 'invalid json', '')]:
            invoke.return_value = response
            with self.assertRaises(MODULE.InstallError):
                MODULE.read_connection(CLI)

    @patch.object(MODULE, 'verify_server')
    @patch.object(MODULE, 'invoke')
    def test_registration_must_be_confirmed(self, invoke, verify):
        missing = reply(error="No MCP server named 'voiceaction' found.")
        invoke.side_effect = [missing, reply({}), missing]
        with self.assertRaises(MODULE.InstallError):
            MODULE.install(CLI, SERVER)


if __name__ == '__main__':
    unittest.main()
