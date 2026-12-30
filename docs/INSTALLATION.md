# Installation

*(Français plus bas.)*

Built and tested on one Apple silicon Mac. A full installation on a brand-new Mac has not been tested: please report what breaks.

## 1. Build the app (the arms)

Needs macOS 26 or later and Xcode 26 or later.

```bash
xcodebuild build -project app/VoiceAction.xcodeproj -scheme VoiceAction -configuration Release -derivedDataPath build ARCHS=arm64 ONLY_ACTIVE_ARCH=NO
```

The app is in `build/Build/Products/Release/VoiceAction.app`. Move it to `/Applications`, then open it. It lives in the menu bar: right-click the microphone icon for the menu.

The project signs the app "ad hoc", with no Apple account. After each new build, macOS sees a different app, so the permissions must be granted again. To avoid that, set your own signing team in Xcode.

Permissions are asked from the Home section: Accessibility and Screen Recording for the arms, Microphone for the voice.

## 2. Install what Ana needs (ear, brain, voice)

```bash
bash scripts/installer.sh --verifier-seulement   # only says what is missing, changes nothing
bash scripts/installer.sh                        # installs what is missing
```

It uses Homebrew (llama.cpp, whisper.cpp, ffmpeg, uv), creates a Python environment for the voice, and downloads pinned models from Hugging Face, checked by SHA-256. By default: Whisper large-v3-turbo and Qwen 3.5 4B, plus bigger brains if the Mac has 40 GB of memory or more. Everything goes to `~/models` and `~/.local/share/echo-vocal`.

Then press **Démarrer Ana** in the Home section.

## 3. Use a better brain

Create `~/Library/Application Support/VoiceAction/ana-cerveau.json`:

- another local model: `{"modele": "/path/to/model.gguf"}`
- a brain on a second Mac: `{"distant": "http://<address>:8490"}`, with its key in `~/.config/voiceaction/cle-cerveau-distant`. Plain `http` is accepted only on this Mac or over Tailscale; anything else must be `https`.

The remote side is a `llama-server` started with an API key. Best results so far: Qwen 4 35B-A3B on a 128 GB Mac, Gemma 4 12B on a 16 GB Mac (tight on memory).

Cohere Transcribe 2.0 is used instead of Whisper when its environment (`mlx-audio`) is in `~/.local/share/echo-vocal/oreille-cohere` and its model in `~/models/oreille/cohere-transcribe-2.0-8bit`.

## 4. Run the tests

```bash
xcodebuild test -project app/VoiceAction.xcodeproj -scheme VoiceAction -destination 'platform=macOS'
python3 -m unittest discover -s plugins/voiceaction -p 'test_*.py'
python3 -m unittest discover -s app/Ana/integration -p 'test_*.py'
```

Tests that need the character videos or the recorded sounds are skipped: those files are not published.

---

# Installation (français)

Construit et testé sur un seul Mac à puce Apple. L'installation complète sur un Mac neuf n'a pas été testée : dites ce qui casse.

1. **Construire l'app** avec la première commande plus haut, la déplacer dans Applications, puis l'ouvrir. Elle vit dans la barre du haut : clic droit sur le micro pour le menu. Sans compte Apple réglé dans Xcode, les autorisations sont à redonner après chaque construction.
2. **Installer l'oreille, le cerveau et la voix** avec `scripts/installer.sh`. L'option `--verifier-seulement` dit ce qui manque sans rien changer. Ensuite, bouton **Démarrer Ana** dans l'Accueil.
3. **Changer de cerveau** avec le fichier `ana-cerveau.json` décrit plus haut : une autre IA locale, ou une plus grosse sur un deuxième Mac.
4. **Lancer les tests** avec les trois commandes plus haut.
