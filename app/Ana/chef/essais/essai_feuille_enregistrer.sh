#!/bin/zsh
# Hors série (accord d'Alex, 2026-12-06) : une fenêtre « Enregistrer » montre-t-elle ses boutons à l'accessibilité, et
# où ? Ouvre un document vide de TextEdit, Cmd+S, lit la feuille côté TextEdit et côté service d'Apple
# (openAndSavePanelService), clique « Annuler » s'il est vu, sinon Échap ; ferme le document sans rien enregistrer.
cd "$(dirname "$0")/../.." || exit 1
SORTIE=chef/essais/travail/essai-feuille-enregistrer.txt
etait_ouvert=$(pgrep -x TextEdit >/dev/null && echo oui || echo non)
osascript <<'OSA' > "$SORTIE" 2>&1
tell application "TextEdit"
  activate
  make new document
end tell
delay 1.2
tell application "System Events"
  tell process "TextEdit"
    set frontmost to true
    keystroke "s" using {command down}
  end tell
  delay 2
  set out to "CÔTÉ TEXTEDIT" & linefeed
  tell process "TextEdit"
    set w to window 1
    set out to out & "fenêtre : " & (name of w) & " | feuilles : " & (count of sheets of w) & linefeed
    if (count of sheets of w) > 0 then
      set s to sheet 1 of w
      set out to out & "boutons de la feuille : " & ((name of buttons of s) as text) & linefeed
      set out to out & "éléments de la feuille : " & (count of UI elements of s) & linefeed
      try
        set out to out & "rôles : " & ((role of UI elements of s) as text) & linefeed
      end try
      try
        set tout to entire contents of s
        set out to out & "éléments au fond : " & (count of tout) & linefeed
        set noms to ""
        repeat with e in tout
          try
            if role of e is "AXButton" then set noms to noms & "[" & (name of e) & "/" & (description of e) & "] "
          end try
        end repeat
        set out to out & "boutons au fond : " & noms & linefeed
      end try
    end if
  end tell
  set out to out & linefeed & "CÔTÉ SERVICE D'APPLE" & linefeed
  set trouve to false
  repeat with p in (every process whose bundle identifier contains "openAndSavePanel")
    set trouve to true
    set out to out & "processus : " & (name of p) & " | fenêtres : " & (count of windows of p) & linefeed
    repeat with w2 in windows of p
      try
        set out to out & "  fenêtre « " & (name of w2) & " » boutons : " & ((name of buttons of w2) as text) & linefeed
        set out to out & "  boutons au fond : " & ((name of every button of entire contents of w2) as text) & linefeed
      end try
    end repeat
  end repeat
  if not trouve then set out to out & "aucun processus du service visible" & linefeed
  -- Fermer : clic sur « Annuler » s'il est vu côté TextEdit, sinon Échap au clavier du Mac
  set ferme_par to "Échap"
  tell process "TextEdit"
    set w to window 1
    try
      set annuler to missing value
      set tout2 to entire contents of sheet 1 of w
      repeat with i from 1 to count of tout2
        set e to item i of tout2
        try
          if (role of e as text) = "AXButton" and (name of e as text) = "Annuler" then
            set annuler to e
            set out to out & "actions du bouton : " & ((name of actions of e) as text) & linefeed
          end if
        end try
      end repeat
      if annuler is missing value then error "Annuler introuvable"
      perform action "AXPress" of annuler
      set ferme_par to "AXPress sur Annuler (accessibilité de TextEdit, au fond de la feuille)"
    on error msg
      set out to out & "clic refusé : " & msg & linefeed
      set frontmost to true
      perform action "AXRaise" of w
      delay 0.3
      key code 53
    end try
    delay 1
    set out to out & linefeed & "fermée par : " & ferme_par & linefeed & "feuilles après : " & (count of sheets of w) & linefeed
  end tell
end tell
tell application "TextEdit" to close document 1 saving no
return out
OSA
if [ "$etait_ouvert" = non ]; then osascript -e 'tell application "TextEdit" to quit saving no' 2>/dev/null; fi
echo "RÉSULTAT (TextEdit ouvert avant : $etait_ouvert)" >> "$SORTIE"
cat "$SORTIE"
