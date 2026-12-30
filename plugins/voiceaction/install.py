#!/usr/bin/env python3
"""Enregistre seulement le MCP VoiceAction via le gestionnaire officiel de Codex."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys


class InstallError(Exception):
    pass


def find_codex():
    candidates = [
        Path('/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex'),
        Path('/Applications/Codex.app/Contents/Resources/codex'),
    ]
    found = shutil.which('codex')
    if found:
        candidates.append(Path(found))
    for candidate in candidates:
        if candidate.is_file() and os.access(candidate, os.X_OK):
            return str(candidate)
    raise InstallError("Codex est introuvable. Ouvre l'application ChatGPT/Codex installée sur ce Mac.")


def invoke(args):
    return subprocess.run(args, capture_output=True, text=True, timeout=30)


def read_connection(cli):
    result = invoke([cli, 'mcp', 'get', 'voiceaction', '--json'])
    if result.returncode:
        if "No MCP server named 'voiceaction' found" in result.stderr:
            return None
        # Ne jamais afficher la configuration générale, qui peut contenir des secrets.
        raise InstallError("Impossible de lire la connexion VoiceAction. Son état n'est pas confirmé.")
    try:
        connection = json.loads(result.stdout)
        if not isinstance(connection, dict):
            raise ValueError()
        return connection
    except ValueError as exc:
        raise InstallError("Réponse de Codex illisible. L'état de la connexion n'est pas confirmé.") from exc


def matches(connection, server):
    transport = connection.get('transport', {})
    if not isinstance(transport, dict):
        return False
    return (transport.get('type') == 'stdio'
            and transport.get('command') == '/usr/bin/python3'
            and transport.get('args') == [str(server)]
            and connection.get('enabled', True) is True)


def verify_server(server):
    messages = [
        {'jsonrpc': '2.0', 'id': 1, 'method': 'initialize', 'params': {
            'protocolVersion': '2025-06-18', 'capabilities': {},
            'clientInfo': {'name': 'voiceaction-installer', 'version': '1'}}},
        {'jsonrpc': '2.0', 'method': 'notifications/initialized'},
        {'jsonrpc': '2.0', 'id': 2, 'method': 'tools/list'},
    ]
    result = subprocess.run(['/usr/bin/python3', str(server)],
                            input=''.join(json.dumps(m) + '\n' for m in messages),
                            capture_output=True, text=True, timeout=10)
    try:
        replies = {m['id']: m for m in map(json.loads, result.stdout.splitlines())}
        names = {t['name'] for t in replies[2]['result']['tools']}
        expected = {'voiceaction_status', 'voiceaction_observe', 'voiceaction_start_mission',
                    'voiceaction_mission_report', 'voiceaction_cancel_mission',
                    'voiceaction_scene', 'voiceaction_act', 'voiceaction_mission_state', 'voiceaction_wait_for', 'voiceaction_instruct',
                    'voiceaction_next_request', 'voiceaction_finish_request',
                    'voiceaction_run_action', 'voiceaction_propose_action', 'voiceaction_start_discovery', 'voiceaction_look'}
        if result.returncode or 'result' not in replies[1] or names != expected:
            raise ValueError()
    except (ValueError, KeyError, TypeError) as exc:
        raise InstallError("Le serveur VoiceAction ne répond pas correctement. Installation arrêtée.") from exc


def install(cli, server, check=False):
    verify_server(server)
    existing = read_connection(cli)
    if existing is not None:
        if not matches(existing, server):
            raise InstallError("Une connexion VoiceAction différente ou désactivée existe déjà. "
                               "Elle a été conservée ; vérifie-la dans Réglages > MCP servers.")
        return 'already_installed'
    if check:
        return 'ready'
    result = invoke([cli, 'mcp', 'add', 'voiceaction', '--', '/usr/bin/python3', str(server)])
    if result.returncode:
        raise InstallError("Codex n'a pas pu enregistrer la connexion. L'installation n'est pas confirmée.")
    registered = read_connection(cli)
    if registered is None or not matches(registered, server):
        raise InstallError("La connexion enregistrée n'a pas pu être vérifiée. Consulte Réglages > MCP servers.")
    return 'installed'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='Vérifier sans modifier la configuration')
    args = parser.parse_args()
    try:
        state = install(find_codex(), Path(__file__).resolve().with_name('server.py'), args.check)
        if state == 'ready':
            print("Prêt à installer. Le serveur répond avec ses huit outils. Aucun réglage modifié.")
        else:
            print("Connexion VoiceAction " + ("déjà installée et vérifiée." if state == 'already_installed' else "installée et vérifiée."))
            print("1. Dans ChatGPT/Codex : Réglages > MCP servers > Restart pour recharger les connexions.")
            print("2. Ouvre VoiceAction-Assistant-Preview, puis clique Connecter l'assistant.")
            print("3. Demande à l'IA : Utilise VoiceAction pour ouvrir Chrome et vérifier son ouverture.")
            print("Le bouton Vérifier la connexion assistant lance une démonstration sur un formulaire.")
            print("La connexion ne remplace pas encore le planificateur vocal de VoiceAction.")
        return 0
    except (InstallError, OSError, subprocess.TimeoutExpired) as exc:
        print('Installation non confirmée : ' + str(exc), file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main())
