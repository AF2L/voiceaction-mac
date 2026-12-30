#!/bin/zsh
# Refabrique le petit lecteur de la fenêtre de Spotify utilisé par Lia (chef/musique.py) : liens.swift → liens.
# À relancer après une mise à jour de macOS ou de Xcode si Lia dit qu'elle n'arrive pas à lire Spotify.
cd "$(dirname "$0")" && swiftc -O liens.swift -o liens && echo "liens fabriqué"
