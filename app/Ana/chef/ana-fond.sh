#!/bin/zsh
# Ana sans fenêtre (2026-12-01, Alex : « je suis obligé d'appuyer sur Entrée… on fait tourner la fenêtre terminal en
# arrière-plan, on ne la voit pas, et on peut directement parler avec »).
#   zsh chef/ana-fond.sh start   lance Ana sans fenêtre : on lui parle en disant « Ana, … » (mot de réveil)
#   zsh chef/ana-fond.sh stop    l'arrête (et ce qu'elle a lancé : l'écoute et le cerveau)
#   zsh chef/ana-fond.sh etat    « lancée » ou « arrêtée »
# Utilisé par le menu de l'app « Ana dans le coin ». Ce qu'elle écrit (ce qu'elle a entendu et répondu, comme dans la
# fenêtre) va dans ~/Library/Logs/Ana-voix.log. Le micro : l'app qui la lance doit en avoir la permission (macOS la
# demande une fois).
PROJET="${0:A:h:h}"
POCKET="$HOME/.local/share/echo-vocal/voix-pocket/bin/python"
MOTIF='bin/python -I chef/lia\.py( |$)'   # la vraie Ana seulement, jamais ses essais (--fichier, chemin complet)
JOURNAL="$HOME/Library/Logs/Ana-voix.log"
PORTS=(-iTCP:8191 -iTCP:8192)            # l'écoute et le cerveau d'Ana sur le Mac (127.0.0.1)

case "$1" in
  start)
    if pgrep -f "$MOTIF" >/dev/null; then echo "Ana tourne déjà."; exit 0; fi
    cd "$PROJET" || { echo "Dossier d'Ana introuvable : $PROJET"; exit 1; }
    print "\n=== $(date '+%Y-%m-%d %H:%M:%S') : lancée sans fenêtre" >> "$JOURNAL"
    nohup "$POCKET" -I chef/lia.py --fond >> "$JOURNAL" 2>&1 < /dev/null &
    echo "Ana se lance (une dizaine de secondes)."
    ;;
  stop)
    if ! pgrep -f "$MOTIF" >/dev/null && ! lsof -nP -t $PORTS -sTCP:LISTEN >/dev/null; then
      echo "Ana n'était pas lancée."; exit 0
    fi
    pkill -TERM -f "$MOTIF"                 # d'abord Ana : elle range tout elle-même
    for i in {1..20}; do pgrep -f "$MOTIF" >/dev/null || break; sleep 0.5; done
    restes=$(lsof -nP -t $PORTS -sTCP:LISTEN)
    [ -n "$restes" ] && kill -TERM ${=restes}
    sleep 1
    restes=$(lsof -nP -t $PORTS -sTCP:LISTEN)
    [ -n "$restes" ] && kill -KILL ${=restes}
    pgrep -f "$MOTIF" >/dev/null && pkill -KILL -f "$MOTIF"
    print "=== $(date '+%Y-%m-%d %H:%M:%S') : arrêtée" >> "$JOURNAL"
    echo "Ana est arrêtée."
    ;;
  etat)
    pgrep -f "$MOTIF" >/dev/null && echo "lancée" || echo "arrêtée"
    ;;
  *)
    echo "Usage : zsh chef/ana-fond.sh start | stop | etat"; exit 2
    ;;
esac
