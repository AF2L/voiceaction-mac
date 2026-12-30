#!/usr/bin/env python3
"""Génère les chemins locaux sans modifier la configuration de Codex."""
import json
from pathlib import Path

root = Path(__file__).resolve().parent
script = str(root / "server.py")
config = {"$schema": "https://agent-plugins.org/schemas/1.0.0/mcp.schema.json",
          "mcpServers": {"voiceaction": {"type": "stdio", "command": "/usr/bin/python3", "args": [script]}}}
(root / "mcp.json").write_text(json.dumps(config, ensure_ascii=False, indent=2) + "\n")
(root / "codex-connection.toml").write_text(
    "# Ajouter à la configuration d'un client Codex local.\n"
    "[mcp_servers.voiceaction]\ncommand = \"/usr/bin/python3\"\nargs = " + json.dumps([script], ensure_ascii=False) + "\n")
print("Configuration locale préparée : " + str(root / "codex-connection.toml"))
