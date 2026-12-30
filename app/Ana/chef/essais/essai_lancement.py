#!/usr/bin/env python3
"""Essai du lancement simple : une action lance Lia, une action l'arrête, et rien ne reste derrière.

Usage : python3 -I chef/essais/essai_lancement.py   (ton assistant doit être fermé avant)

Trois façons d'arrêter, chacune après un vrai lancement par « Lancer Lia.command » :
1. taper q puis Entrée ;
2. double-cliquer sur « Arrêter Lia.command » ;
3. fermer la fenêtre (le Mac envoie alors le signal de fin à tout ce qui y tourne).
Après chacune : plus aucun programme de Lia ne tourne, et ses deux portes du Mac sont libres.
"""
import os
import signal
import subprocess
import sys
import threading
import time
from pathlib import Path

ICI = Path(__file__).resolve().parent
RACINE = ICI.parents[1]


def trouver(nom):
    """Les icônes vivent dans le dossier du projet, ou sur le Bureau si Alex les y a mises (2026-11-28), ou, depuis
    le retrait du bouton du bureau (2026-12-03), dans le dossier des commandes que lit VoiceAction."""
    for dossier in (RACINE, Path.home() / "Desktop", Path.home() / ".local/share/echo-vocal/commandes"):
        if (dossier / nom).exists():
            return dossier / nom
    return RACINE / nom


LANCER = trouver("Lancer Ana.command")  # Lia s'appelle Ana depuis le 2026-12-01
ARRETER = trouver("Arrêter Ana.command")
PORTS = (8191, 8192)


def ecrire(controles, details):
    (ICI / "resultats").mkdir(exist_ok=True)
    ok = bool(controles) and all(r for _, r in controles)
    lignes = [("RÉUSSI" if ok else "RATÉ") + f" — {time.strftime('%Y-%m-%d %H:%M:%S')}", ""]
    lignes += [f"- {'oui' if r else 'NON'} : {d}" for d, r in controles] + ["", details.strip(), ""]
    (ICI / "resultats" / "essai_lancement.txt").write_text("\n".join(lignes), encoding="utf-8")
    print("\n".join(lignes))
    return 0 if ok else 1


def ports_pris():
    sortie = subprocess.run(["lsof", "-nP", "-t", *[f"-iTCP:{p}" for p in PORTS], "-sTCP:LISTEN"],
                            capture_output=True, text=True).stdout.split()
    return sortie


def lia_tourne():
    return bool(subprocess.run(["pgrep", "-f", "chef/lia.py"], capture_output=True, text=True).stdout.strip())


def tout_est_arrete(attente=20):
    fin = time.monotonic() + attente
    while time.monotonic() < fin:
        if not ports_pris() and not lia_tourne():
            return True
        time.sleep(0.5)
    return False


class Lancement:
    """Lance « Lancer Lia.command » comme un double-clic (dans un terminal à lui), et lit ce qu'il écrit."""

    def __init__(self):
        self.p = subprocess.Popen([str(LANCER)], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.STDOUT, text=True, start_new_session=True)
        self.sortie = ""
        threading.Thread(target=self._lire, daemon=True).start()

    def _lire(self):
        for ligne in self.p.stdout:  # type: ignore[union-attr]
            self.sortie += ligne

    def prete(self, limite=120):
        fin = time.monotonic() + limite
        while time.monotonic() < fin:
            if "Prête en" in self.sortie:
                return True
            if self.p.poll() is not None:
                return False
            time.sleep(0.5)
        return False

    def finie(self, limite=30):
        try:
            self.p.wait(timeout=limite)
            return True
        except subprocess.TimeoutExpired:
            os.killpg(self.p.pid, signal.SIGKILL)
            return False


def main():
    if not (os.access(LANCER, os.X_OK) and os.access(ARRETER, os.X_OK)):
        return ecrire([("les icônes « Lancer Lia » et « Arrêter Lia » existent", False)],
                      "Les fichiers de lancement n'existent pas encore.")
    if lia_tourne() or ports_pris():
        return ecrire([("ton assistant est fermé avant l'essai", False)],
                      "Lia tourne déjà : ferme-la (q puis Entrée) pour que l'essai ne coupe pas ta session.")
    controles, details = [], []

    # 1. q puis Entrée
    lia = Lancement()
    controles.append(("double-clic : Lia démarre et se dit prête", lia.prete()))
    lia.p.stdin.write("q\n")  # type: ignore[union-attr]
    lia.p.stdin.flush()  # type: ignore[union-attr]
    controles.append(("q puis Entrée : Lia s'arrête", lia.finie() and "Assistant arrêté." in lia.sortie))
    controles.append(("après q, rien ne tourne plus et les portes sont libres", tout_est_arrete()))
    details.append("Lancement 1 :\n" + lia.sortie[-600:])

    # 2. l'icône « Arrêter Lia »
    lia = Lancement()
    prete = lia.prete()
    arret = subprocess.run([str(ARRETER)], capture_output=True, text=True, timeout=60)
    controles.append(("icône « Arrêter Lia » : Lia s'arrête", prete and lia.finie() and "Ana est arrêtée" in arret.stdout))
    controles.append(("après l'icône, rien ne tourne plus et les portes sont libres", tout_est_arrete()))
    details.append("Arrêter Lia :\n" + arret.stdout[-300:])

    # 3. fermer la fenêtre : le signal de fin va à tout ce qui tourne dedans
    lia = Lancement()
    prete = lia.prete()
    os.killpg(lia.p.pid, signal.SIGHUP)
    controles.append(("fenêtre fermée : Lia s'arrête", prete and lia.finie()))
    controles.append(("après la fenêtre fermée, rien ne tourne plus et les portes sont libres", tout_est_arrete()))
    controles.append(("l'icône « Arrêter Lia » sans Lia lancée le dit simplement",
                      "n'était pas lancée" in subprocess.run([str(ARRETER)], capture_output=True, text=True,
                                                             timeout=30).stdout))
    return ecrire(controles, "\n\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
