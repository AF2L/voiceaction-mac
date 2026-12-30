#!/bin/bash
# Lance tous les essais de Lia, l'un après l'autre, et résume leur première ligne (RÉUSSI ou RATÉ).
# Usage : bash chef/essais/tous.sh        (Lia doit être fermée ; Yukkai ouvert pour essai_yukkai)
#         DEPUIS=essai_bras bash chef/essais/tous.sh   (reprend la série à cet essai, dans l'ordre des noms)
# Prend l'écran pendant essai_yukkai (environ une minute) ; essai_claude use un peu de l'abonnement Claude.
cd "$(dirname "$0")/../.." || exit 1
if pgrep -f "chef/lia.py" >/dev/null; then echo "Lia tourne : ferme-la avant les essais."; exit 1; fi
POCKET="$HOME/.local/share/echo-vocal/voix-pocket/bin/python"
# La vraie Ana (lancée sans --fichier) : si Alex la lance pendant la suite, on s'arrête pour ne pas la ralentir.
vraie_ana() { ps -Ao command | grep "chef/lia.py" | grep -v -- "--fichier" | grep -v grep >/dev/null; }
for f in chef/essais/essai_*.py; do
  nom=$(basename "$f" .py)
  if [ -n "$DEPUIS" ] && [[ "$nom" < "$DEPUIS" ]]; then continue; fi
  # Hors série depuis le 2026-12-03 :
  # - essai_bouton : le bouton du bureau est retiré (VoiceAction lance Ana) ; l'essai ouvrirait sa propre copie du
  #   bouton et démarrerait la vraie Ana. S'il revient un jour dans la série, lui laisser une minute après son
  #   passage : Ana met plusieurs secondes à se fermer, et la série s'arrêtait là à tort (2026-12-02).
  # - essai_agenda_reel : essai réel sur l'agenda de Google, à lancer seul, avec l'accord d'Alex.
  case "$nom" in essai_bouton|essai_agenda_reel) echo "hors série — $nom"; continue ;; esac
  if vraie_ana; then echo "SUITE ARRÊTÉE avant $nom : la vraie Ana vient d'être lancée."; break; fi
  case "$nom" in essai_eveil|essai_lancement) py=python3 ;; *) py="$POCKET" ;; esac
  debut=$(date +%s)
  "$py" -I "$f" > "chef/essais/travail/$nom.log" 2>&1
  echo "$(head -1 "chef/essais/resultats/$nom.txt" 2>/dev/null | cut -c1-40) — $nom ($(( $(date +%s) - debut )) s)"
done
