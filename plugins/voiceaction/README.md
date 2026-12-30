# VoiceAction MCP gate

Lets any MCP client (Claude Code, Codex…) use VoiceAction's arms. The AI decides, VoiceAction acts locally and returns proof.

## Connect

1. Open the gate in the app: **Modules** section, or right-click the microphone icon, then « Connexion IA (MCP) ».
2. The app has a button that copies the exact command. From the repository it looks like this:

```bash
claude mcp add --scope user voiceaction -- /usr/bin/python3 "/path/to/voiceaction/plugins/voiceaction/server.py"
```

`mcp.json` and `codex-connection.toml` are templates: replace `/CHEMIN/VERS/voiceaction` with your own path.

## The loop

1. `voiceaction_scene`: a compact numbered list of the window, one line per control (`#12 lien « Drafts »`).
2. `voiceaction_act`: **one** gesture, with an expected effect:
   `{"action": {"app": "chrome", "action": "click"}, "target": "#12", "expect": {"url_contains": "#drafts"}}`.
   The target is pinned (role, name, frame) and refused if it moved. The answer holds `state`, `expect.met` and `changes`, which is only what changed on screen.
3. `voiceaction_wait_for`: wait for a page or a control instead of guessing.
4. `voiceaction_look`: a picture of the window with the same numbers drawn on it.

`voiceaction_run_action` replays an action already proven in an app. `voiceaction_next_request` hands over what the person says to VoiceAction.

## Limits kept on purpose

- An AI can never approve a protected gesture. Sending needs the person's spoken "yes", heard by VoiceAction itself.
- No arbitrary script, no shortcut, no click by coordinates is exposed.
- What an app displays is data, never a permission to act.
- `server.py` uses only the Python standard library and a private Unix socket. It makes no network call. What the connected AI does with what it reads depends on that AI: a cloud model will receive the lists and pictures it asks for.

## Tests

```bash
python3 -m unittest discover -s plugins/voiceaction -p 'test_*.py' -v
```
