#!/bin/bash
# Prépare ce dont Ana a besoin sur un Mac : programmes (Homebrew), Python de la voix, modèles d'IA locaux.
# L'app elle-même se construit avec Xcode (voir docs/INSTALLATION.md).
#
# Usage :
#   bash scripts/installer.sh --verifier-seulement      dit ce qui est là et ce qui manque ; ne change RIEN
#   bash scripts/installer.sh [--cerveaux 4B,35B,122B]  installe ce qui manque (relançable sans risque)
#
# Ne fait jamais : installer Homebrew ni les outils Apple (c'est à toi), accepter une autorisation du Mac, copier un
# secret, envoyer quoi que ce soit. Modèles : Hugging Face, à une version figée, vérifiés par leur empreinte SHA-256.
set -uo pipefail

ICI="$(cd "$(dirname "$0")" && pwd)"
VERIFIER=0; CERVEAUX=""
while [ $# -gt 0 ]; do
  case "$1" in
    --verifier-seulement) VERIFIER=1; shift ;;
    --cerveaux) CERVEAUX="$2"; shift 2 ;;
    *) echo "argument inconnu : $1"; exit 2 ;;
  esac
done

VENV="$HOME/.local/share/echo-vocal/voix-pocket"
MODELES="$HOME/models"
BREW=/opt/homebrew/bin/brew
JOURNAL="$ICI/installer.log"
MANQUE=0
ok()    { printf "  ✅ %s\n" "$1"; }
manque(){ printf "  ❌ %s\n" "$1"; MANQUE=$((MANQUE + 1)); }
info()  { printf "  · %s\n" "$1"; }
echo "=== $(date '+%d/%m/%Y %H:%M') installer.sh $*" >> "$JOURNAL"

# --- les modèles : taille | chemin local | dépôt | version figée | fichier dans le dépôt | empreinte | Go ---
MODELE_LISTE() {
  cat <<'EOF'
ecoute|whisper/ggml-large-v3-turbo-q5_0.bin|ggerganov/whisper.cpp|5359861c739e955e79d9a303bcbc70fb988958b1|ggml-large-v3-turbo-q5_0.bin|394221709cd5ad1f40c46e6031ca61bce88931e6e088c188294c6d5a55ffa7e2|1
4B|cerveau/Qwen3.5-4B-Q4_K_M.gguf|unsloth/Qwen3.5-4B-GGUF|e87f176479d0855a907a41277aca2f8ee7a09523|Qwen3.5-4B-Q4_K_M.gguf|00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4|3
4B|cerveau/Qwen3.5-4B-mmproj-F16.gguf|unsloth/Qwen3.5-4B-GGUF|e87f176479d0855a907a41277aca2f8ee7a09523|mmproj-F16.gguf|cd88edcf8d031894960bb0c9c5b9b7e1fea6ebee02b9f7ce925a00d12891f864|1
35B|cerveau/Qwen3.5-35B-A3B-Q4_K_M.gguf|unsloth/Qwen3.5-35B-A3B-GGUF|bc014a17be43adabd7066b7a86075ff935c6a4e2|Qwen3.5-35B-A3B-Q4_K_M.gguf|3b46d1066bc91cc2d613e3bc22ce691dd77e6f0d33c9060690d24ce6de494375|22
35B|cerveau/Qwen3.5-35B-A3B-mmproj-F16.gguf|unsloth/Qwen3.5-35B-A3B-GGUF|bc014a17be43adabd7066b7a86075ff935c6a4e2|mmproj-F16.gguf|a516ab92e8240da4734d68352bdfba84c16e830ee40010b8fac80d69c77272ff|1
122B|cerveau/Qwen3.5-122B-A10B-Q4_K_M-00001-of-00003.gguf|unsloth/Qwen3.5-122B-A10B-GGUF|51eab4d59d53f573fb9206cb3ce613f1d0aa392b|Q4_K_M/Qwen3.5-122B-A10B-Q4_K_M-00001-of-00003.gguf|467c9bd92ea518539cf75bf5a5fbfbd35e9a0b40d766ccaa67bf120e12041df3|1
122B|cerveau/Qwen3.5-122B-A10B-Q4_K_M-00002-of-00003.gguf|unsloth/Qwen3.5-122B-A10B-GGUF|51eab4d59d53f573fb9206cb3ce613f1d0aa392b|Q4_K_M/Qwen3.5-122B-A10B-Q4_K_M-00002-of-00003.gguf|90db14846413aebdac365b57206441437cac5f7e5037d94b325f0167f902e6e7|50
122B|cerveau/Qwen3.5-122B-A10B-Q4_K_M-00003-of-00003.gguf|unsloth/Qwen3.5-122B-A10B-GGUF|51eab4d59d53f573fb9206cb3ce613f1d0aa392b|Q4_K_M/Qwen3.5-122B-A10B-Q4_K_M-00003-of-00003.gguf|e3c24b8ebec070bb4f69ea0aca25a16531da7440cd515529953e046882901f97|27
122B|cerveau/Qwen3.5-122B-A10B-mmproj-F16.gguf|unsloth/Qwen3.5-122B-A10B-GGUF|51eab4d59d53f573fb9206cb3ce613f1d0aa392b|mmproj-F16.gguf|691af71bd41d437ce4a1d989f589c4b492237d702b33819ed8f897f9fae6e725|1
EOF
}

echo "== 1. Le Mac"
ARCH=$(uname -m); RAM_GO=$(( $(sysctl -n hw.memsize) / 1073741824 )); LIBRE_GO=$(df -g "$HOME" | awk 'NR==2{print $4}')
MACOS=$(sw_vers -productVersion); MACOS_MAJ=${MACOS%%.*}
[ "$ARCH" = "arm64" ] && ok "puce Apple ($ARCH, $(sysctl -n machdep.cpu.brand_string))" || manque "puce Apple attendue (vu : $ARCH)"
[ "$MACOS_MAJ" -ge 26 ] && ok "macOS $MACOS (26 au moins)" || manque "macOS $MACOS : VoiceAction demande macOS 26 au moins"
info "mémoire $RAM_GO Go, place libre $LIBRE_GO Go"
if [ -z "$CERVEAUX" ]; then
  if [ "$RAM_GO" -ge 100 ]; then CERVEAUX="4B,35B,122B"; elif [ "$RAM_GO" -ge 40 ]; then CERVEAUX="4B,35B"; else CERVEAUX="4B"; fi
fi
info "cerveaux prévus : $CERVEAUX"
case ",$CERVEAUX," in *,122B,*) [ "$RAM_GO" -ge 100 ] || manque "le 122B ne tient pas dans $RAM_GO Go de mémoire : --cerveaux 4B,35B";; esac
# place : ce qui reste à télécharger + 10 Go de marge
BESOIN=0
while IFS='|' read -r taille chemin _ _ _ _ go; do
  [ -z "$taille" ] && continue
  [ "$taille" = "ecoute" ] || case ",$CERVEAUX," in *,"$taille",*) ;; *) continue ;; esac
  [ -f "$MODELES/$chemin" ] || BESOIN=$((BESOIN + go))
done < <(MODELE_LISTE)
[ -d "$VENV" ] || BESOIN=$((BESOIN + 2))
if [ "$LIBRE_GO" -ge $((BESOIN + 10)) ]; then ok "place : $BESOIN Go à télécharger, $LIBRE_GO Go libres"
else manque "place insuffisante : $BESOIN Go à télécharger + 10 de marge, $LIBRE_GO Go libres"; fi

echo "== 2. Outils Apple, Homebrew et ses programmes"
if xcode-select -p >/dev/null 2>&1; then ok "outils en ligne de commande d'Apple"; APPLE_OK=1
else manque "outils en ligne de commande d'Apple absents : l'humain les installe (xcode-select --install, ou avec Homebrew)"; APPLE_OK=0; fi
if [ -x "$BREW" ]; then ok "Homebrew"; else
  manque "Homebrew absent : à installer PAR L'HUMAIN (mot de passe) depuis https://brew.sh, puis relancer ce script"
fi
for paire in llama-server:llama.cpp whisper-server:whisper.cpp ffmpeg:ffmpeg uv:uv; do
  prog="${paire%%:*}"; paquet="${paire##*:}"
  if [ -x "/opt/homebrew/bin/$prog" ] || { [ "$prog" = uv ] && command -v uv >/dev/null; }; then ok "$prog"; else
    if [ "$VERIFIER" = 1 ] || [ ! -x "$BREW" ]; then manque "$prog (brew install $paquet)"; else
      info "installation de $paquet (journal : installer.log)…"
      "$BREW" install "$paquet" >> "$JOURNAL" 2>&1 && ok "$prog installé" || manque "$prog : échec de brew install $paquet (voir installer.log)"
    fi
  fi
done
UV="$(command -v uv || echo /opt/homebrew/bin/uv)"

echo "== 3. Python de la voix et d'Ana"
if [ -x "$VENV/bin/python" ] && "$VENV/bin/python" -I -c "import pocket_tts, numpy, torch" 2>/dev/null; then ok "environnement de la voix ($VENV)"
elif [ "$VERIFIER" = 1 ] || [ ! -x "$UV" ]; then manque "environnement de la voix ($VENV)"
else
  info "création de l'environnement (environ 1 Go, quelques minutes ; journal : installer.log)…"
  "$UV" venv --python 3.12 "$VENV" >> "$JOURNAL" 2>&1 && \
  "$UV" pip install --python "$VENV/bin/python" -r "$ICI/voix-requirements.txt" >> "$JOURNAL" 2>&1 && \
  "$VENV/bin/python" -I -c "import pocket_tts" && ok "environnement de la voix créé" || manque "environnement de la voix : échec (voir installer.log)"
fi
# la voix télécharge ses poids au premier usage ; VoiceAction ne l'attend que 90 s : on le fait ici, une fois
if [ "$VERIFIER" = 0 ] && [ -x "$VENV/bin/python" ]; then
  info "préchauffage de la voix (téléchargement de ses poids, une fois)…"
  "$VENV/bin/python" -I -c "from pocket_tts import TTSModel; m = TTSModel.load_model(language='french_24l'); m.get_state_for_audio_prompt('estelle')" \
    >> "$JOURNAL" 2>&1 && ok "voix prête (estelle)" || manque "voix : préchauffage raté (voir installer.log)"
fi

echo "== 4. Modèles (Hugging Face, version figée, empreintes vérifiées)"
while IFS='|' read -r taille chemin depot version fichier empreinte go; do
  [ -z "$taille" ] && continue
  [ "$taille" = "ecoute" ] || case ",$CERVEAUX," in *,"$taille",*) ;; *) continue ;; esac
  cible="$MODELES/$chemin"
  if [ -f "$cible" ]; then
    if [ "$VERIFIER" = 1 ] && [ "$go" -ge 3 ]; then ok "$chemin (présent ; empreinte vérifiée à l'installation)"; continue; fi
    vu=$(shasum -a 256 "$cible" | cut -c1-64)
    if [ "$vu" = "$empreinte" ]; then ok "$chemin"; continue; fi
    manque "$chemin : empreinte différente ($vu)"; [ "$VERIFIER" = 1 ] && continue; rm -f "$cible"
  elif [ "$VERIFIER" = 1 ]; then manque "$chemin (à télécharger depuis $depot, ~$go Go)"; continue
  fi
  mkdir -p "$(dirname "$cible")"
  info "téléchargement de $fichier ($depot, ~$go Go)…"
  if curl -fL --retry 3 -C - -o "$cible.partiel" "https://huggingface.co/$depot/resolve/$version/$fichier" 2>> "$JOURNAL"; then
    vu=$(shasum -a 256 "$cible.partiel" | cut -c1-64)
    if [ "$vu" = "$empreinte" ]; then mv "$cible.partiel" "$cible"; ok "$chemin"
    else rm -f "$cible.partiel"; manque "$chemin : empreinte fausse après téléchargement ($vu) ; fichier supprimé, relancer le script"; fi
  else manque "$chemin : téléchargement interrompu (relancer le script : il reprend où il en était)"; fi
done < <(MODELE_LISTE)

echo
if [ "$MANQUE" -eq 0 ]; then echo "Tout est en place."; else echo "$MANQUE élément(s) manquant(s) : voir les ❌ ci-dessus (et installer.log)."; fi
[ "$VERIFIER" = 1 ] && exit 0
[ "$MANQUE" -eq 0 ]
