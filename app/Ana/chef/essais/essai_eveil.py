#!/usr/bin/env python3
"""Essai : Lia garde le Mac éveillé tant qu'elle tourne (étape 1.10), et plus du tout ensuite.

Usage : python3 -I chef/essais/essai_eveil.py   (ton assistant doit être fermé avant)

Lia est lancée pour de vrai par « Lancer Lia.command ». Ce qui doit passer : tant qu'elle tourne, le Mac
porte une demande « ne pas s'endormir quand on ne le touche pas », liée à Lia. Ce qui doit disparaître :
cette demande, dès que Lia s'arrête (q puis Entrée), et même si Lia plante (arrêt brutal) : un Mac retenu
éveillé pour rien viderait sa batterie.
"""
import re
import signal
import subprocess
import sys
import time
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI))
from essai_lancement import ARRETER, Lancement, lia_tourne, ports_pris, tout_est_arrete  # noqa: E402


def pid_de_lia():
    sortie = subprocess.run(["pgrep", "-f", "chef/lia.py"], capture_output=True, text=True).stdout.split()
    return int(sortie[0]) if sortie else None


def gardiens(pid):
    """Les programmes caffeinate qui gardent le Mac éveillé pour ce pid (-w pid)."""
    lignes = subprocess.run(["pgrep", "-fl", "caffeinate"], capture_output=True, text=True).stdout.splitlines()
    return [int(l.split()[0]) for l in lignes if re.search(rf"-w {pid}\b", l)]


def retient_le_mac(pid_gardien):
    """Le Mac a-t-il une demande « ne pas s'endormir » posée par ce programme ?"""
    # errors="replace" : un nom de programme dans cette liste n'était pas en UTF-8 (2026-11-28, plantage de l'essai)
    texte = subprocess.run(["pmset", "-g", "assertions"], capture_output=True, text=True, errors="replace").stdout
    return any(f"pid {pid_gardien}(caffeinate)" in l and "PreventUserIdleSystemSleep" in l for l in texte.splitlines())


def disparu(pid, gardien, attente=10):
    fin = time.monotonic() + attente
    while time.monotonic() < fin:
        if not gardiens(pid) and not retient_le_mac(gardien):
            return True
        time.sleep(0.5)
    return False


def ecrire(controles, details):
    (ICI / "resultats").mkdir(exist_ok=True)
    ok = bool(controles) and all(r for _, r in controles)
    lignes = [("RÉUSSI" if ok else "RATÉ") + f" — {time.strftime('%Y-%m-%d %H:%M:%S')}", ""]
    lignes += [f"- {'oui' if r else 'NON'} : {d}" for d, r in controles]
    lignes += ["", details.strip(), ""]
    (ICI / "resultats" / "essai_eveil.txt").write_text("\n".join(lignes), encoding="utf-8")
    print("\n".join(lignes))
    return 0 if ok else 1


def main():
    if lia_tourne() or ports_pris():
        return ecrire([("ton assistant est fermé avant l'essai", False)],
                      "Lia tourne déjà : ferme-la (q puis Entrée) pour que l'essai ne coupe pas ta session.")
    c, details = [], []

    # 1. Lia lancée : le Mac est retenu éveillé ; q puis Entrée : il ne l'est plus.
    lia = Lancement()
    prete = lia.prete()
    pid = pid_de_lia()
    g = gardiens(pid) if pid else []
    c.append(("Lia lancée, un gardien la suit (caffeinate lié à Lia)", prete and len(g) == 1))
    c.append(("tant que Lia tourne, le Mac ne s'endort pas quand on ne le touche pas", bool(g) and retient_le_mac(g[0])))
    details.append(f"Lia : {pid} ; gardien : {g}")
    lia.p.stdin.write("q\n")  # type: ignore[union-attr]
    lia.p.stdin.flush()  # type: ignore[union-attr]
    lia.finie()
    c.append(("Lia arrêtée (q), le Mac n'est plus retenu", bool(g) and disparu(pid, g[0])))
    c.append(("après q, rien ne tourne plus et les portes sont libres", tout_est_arrete()))

    # 2. Lia plante (arrêt brutal) : le Mac n'est pas retenu pour rien.
    lia = Lancement()
    prete = lia.prete()
    pid = pid_de_lia()
    g = gardiens(pid) if pid else []
    if pid:
        subprocess.run(["kill", "-9", str(pid)])
    c.append(("Lia plantée, le Mac n'est plus retenu", prete and bool(g) and disparu(pid, g[0])))
    subprocess.run([str(ARRETER)], capture_output=True, text=True, timeout=60)  # range l'écoute et le cerveau
    try:
        lia.p.send_signal(signal.SIGTERM)
    except ProcessLookupError:
        pass
    c.append(("après le plantage et l'icône « Arrêter Lia », rien ne tourne plus", tout_est_arrete()))
    return ecrire(c, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
