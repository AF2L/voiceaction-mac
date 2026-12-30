#!/usr/bin/env python3
"""Essai : le bouton du bureau démarre et arrête vraiment Ana (outils/bouton-mac).

Usage : python3 -I chef/essais/essai_bouton.py        (Ana doit être fermée ; prend la souris quelques secondes)

Le chemin d'Alex : un vrai clic de souris sur le bouton (outils/bouton-mac/essai/clic), pas un appel interne.
« click at » de System Events n'atteint pas le bouton, et chercher « chef/lia.py » dans la liste des programmes
attrape aussi les essais : les deux ont donné de faux résultats le 2026-12-01. La preuve est donc le journal d'Ana.
1. le bouton s'affiche ;
2. témoin : sans clic, rien ne démarre ;
3. un clic : la vraie Ana démarre (son journal écrit « demarrage », pas un essai), et son personnage est ouvert ;
4. un second clic : Ana s'arrête (son journal écrit « arret »), et son personnage se ferme.
L'essai lance sa propre copie du bouton, au-dessus des fenêtres, puis la ferme.
"""
import json
import subprocess
import sys
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

DOSSIER = commun.CHEF.parent / "outils" / "bouton-mac"
APP = DOSSIER / "Bouton Ana.app" / "Contents" / "MacOS" / "BoutonAna"
CLIC = DOSSIER / "essai" / "clic"
JOURNAL = Path.home() / ".local" / "share" / "echo-vocal" / "journal"


def coin_ouvert():
    return subprocess.run(["pgrep", "-x", "LiaCoin"], capture_output=True).returncode == 0


def evenements_depuis(heure):
    f = JOURNAL / f"{time.strftime('%Y-%m-%d')}.jsonl"
    if not f.exists():
        return []
    lus = [json.loads(ligne) for ligne in f.read_text(encoding="utf-8").splitlines()[-200:] if ligne.strip()]
    return [e for e in lus if e.get("heure", "") >= heure]


def attendre(condition, secondes):
    fin = time.time() + secondes
    while time.time() < fin:
        if condition():
            return True
        time.sleep(0.5)
    return condition()


def fenetre(pid):
    r = subprocess.run(["osascript", "-l", "JavaScript", "-e", (
        f"var p = Application('System Events').processes.whose({{unixId: {pid}}})()[0];"
        "var w = p.windows[0]; JSON.stringify([w.position(), w.size()])")], capture_output=True, text=True)
    try:
        (x, y), (w, h) = json.loads(r.stdout)
        return x, y, w, h
    except (ValueError, TypeError):
        return None


def main():
    nom = "essai_bouton"
    if commun.vraie_ana_tourne():
        return commun.ecrire_resultat(nom, [("Ana est fermée au départ", False)], commun.ANA_TOURNE)
    if not APP.exists() or not CLIC.exists():
        return commun.ecrire_resultat(nom, [("le bouton et l'outil de clic sont fabriqués", False)], f"{APP}\n{CLIC}")
    depart = time.strftime("%Y-%m-%dT%H:%M:%S")
    bouton = subprocess.Popen([str(APP), "--style", "1", "--devant"])
    details, c = [], []
    try:
        vue = attendre(lambda: fenetre(bouton.pid) is not None, 8) and fenetre(bouton.pid)
        c.append(("1. le bouton s'affiche", bool(vue)))
        time.sleep(3)
        c.append(("2. témoin : sans clic, rien ne démarre", not commun.vraie_ana_tourne()))
        if vue:
            x, y, w, h = vue
            clic = subprocess.run([str(CLIC), str(x + w / 2), str(y + h / 2)], capture_output=True, text=True)
            details.append(f"Fenêtre du bouton : {vue} ; {clic.stdout.strip()}")
            demarree = attendre(lambda: any(e["type"] == "demarrage" and e.get("essai") is False
                                            for e in evenements_depuis(depart)), 60)
            c.append(("3. un clic : la vraie Ana démarre (écrit dans son journal)", demarree and commun.vraie_ana_tourne()))
            c.append(("3. son personnage est ouvert", attendre(coin_ouvert, 10)))
            if demarree:
                time.sleep(3)
                subprocess.run([str(CLIC), str(x + w / 2), str(y + h / 2)], capture_output=True, text=True)
                arretee = attendre(lambda: any(e["type"] == "arret" for e in evenements_depuis(depart)), 25)
                c.append(("4. un second clic : Ana s'arrête (écrit dans son journal)",
                          arretee and attendre(lambda: not commun.vraie_ana_tourne(), 15)))
                c.append(("4. et son personnage se ferme", attendre(lambda: not coin_ouvert(), 8)))
    finally:
        bouton.terminate()
        if commun.vraie_ana_tourne():  # ne jamais laisser Ana lancée par l'essai (motif étroit : pas les essais)
            subprocess.run(["pkill", "-TERM", "-f", r"python.* -I chef/lia\.py$"])
    return commun.ecrire_resultat(nom, c, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
