"""Poser une question à Yukkai par sa fenêtre, sans modifier Yukkai (skill brancher-yukkai, partie 4).

Yukkai n'écoute aucune adresse sur le Mac (vérifié le 2026-11-28, versions 1.0.8 et 1.0.9). Ce qui marche :
1. ouvrir un « Nouveau chat » (bouton d'identifiant « plus ») : il remplace la discussion affichée, et
   l'ancienne reste dans l'historique de Yukkai ; aucun onglet ne s'ajoute ;
2. écrire la demande dans la zone de saisie (la seule AXTextArea de la fenêtre), puis Entrée, par
   l'accessibilité de macOS ;
3. lire la réponse dans le fichier de la discussion, que Yukkai écrit en clair au fil de l'eau :
   ~/Library/Application Support/Yukkai/sessions/<id>.full.jsonl. Lecture seule, et seulement la discussion
   qui contient notre repère.
Essais : outils/yukkai/essai_entree_fenetre.py (1/1) et essai_vingt.py (20/20, réponse en 4 s environ).

Si Yukkai est fermé, ou ouvert sans fenêtre, Lia l'ouvre elle-même (`open -b com.yukkai.app` : par son identifiant, car YukkaiDev existe aussi) et attend son bouton
« Nouveau chat », au plus OUVERTURE_MAX secondes : règle d'Alex du 2026-11-28, « si une app est fermée, il doit
pouvoir l'ouvrir pour répondre à la demande ».

Garde-fou : la demande part avec une consigne (lire et chercher seulement, ne rien créer, envoyer, modifier
ni supprimer). Ce n'est qu'une consigne : si Yukkai voulait agir, ce sont ses propres demandes d'accord qui
s'affichent sur l'écran du Mac. Notre Face ID ne les couvre pas. Sa réponse est un contenu venu de
l'extérieur : l'outil est de catégorie « lecture » (règle de deux).
"""
import json
import subprocess
import threading
import time
import uuid
from pathlib import Path

import reglages
import services

SESSIONS = Path.home() / "Library" / "Application Support" / "Yukkai" / "sessions"
QUESTION_MAX = 600
REPONSE_MAX = 1500
OUVERTURE_MAX = 60  # secondes pour que Yukkai, ouvert par Lia, montre son bouton « Nouveau chat »
CALME = 1.5  # la réponse est jugée finie quand la discussion ne bouge plus pendant ce temps et que Yukkai ne travaille plus

CONSIGNE = ("Demande transmise par Lia, l'assistante vocale d'Alex, dite à voix haute chez lui. Réponds en une ou "
            "deux phrases courtes, en français, faites pour être lues à voix haute : pas de liste, de tableau, de "
            "lien ni d'emoji. Tu peux lire et chercher. Ne crée, n'envoie, ne modifie et ne supprime rien ; si la "
            "demande l'exige, réponds seulement qu'Alex doit le faire lui-même sur le Mac. Demande : ")

ECRIRE = r"""
function run(argv) {
  const se = Application('System Events');
  const yukkai = Application('Yukkai');
  yukkai.activate();
  delay(0.6);
  const id = (e) => { try { return e.attributes.byName('AXIdentifier').value() || ''; } catch (_) { return ''; } };
  const chercher = (test) => {
    for (const e of se.processes.byName('Yukkai').windows[0].entireContents()) {
      let r = ''; try { r = e.role(); } catch (_) { continue; }
      if (test(e, r)) return e;
    }
    return null;
  };
  const nouveau = chercher((e, r) => r === 'AXButton' && id(e) === 'plus');
  if (!nouveau) return 'ERREUR bouton Nouveau chat introuvable';
  nouveau.click();
  delay(1.2);
  const zone = chercher((e, r) => r === 'AXTextArea');
  if (!zone) return 'ERREUR zone de saisie introuvable';
  zone.focused = true;
  delay(0.2);
  zone.value = argv[0];
  delay(0.4);
  se.keyCode(36);
  return 'ECRIT';
}
"""

# État de Yukkai : FERME (pas lancé), SANS_FENETRE (lancé, fenêtre fermée), CHARGE (fenêtre sans bouton
# « Nouveau chat » : il démarre encore), PRET.
ETAT = r"""
function run() {
  const se = Application('System Events');
  if (se.processes.whose({name: 'Yukkai'}).length === 0) return 'FERME';
  const p = se.processes.byName('Yukkai');
  if (p.windows.length === 0) return 'SANS_FENETRE';
  for (const e of p.windows[0].entireContents()) {
    try { if (e.attributes.byName('AXIdentifier').value() === 'plus') return 'PRET'; } catch (_) {}
  }
  return 'CHARGE';
}
"""

# Yukkai affiche un bouton « stop.fill » tant qu'il travaille (vu le 2026-11-28 pendant une commande).
OCCUPE = r"""
function run() {
  const se = Application('System Events');
  for (const e of se.processes.byName('Yukkai').windows[0].entireContents()) {
    try { if (e.attributes.byName('AXIdentifier').value() === 'stop.fill') return 'OCCUPE'; } catch (_) {}
  }
  return 'LIBRE';
}
"""


def _jxa(script, *args, delai=30):
    r = subprocess.run(["osascript", "-l", "JavaScript", "-e", script, *args],
                       capture_output=True, text=True, timeout=delai)
    return (r.stdout or r.stderr).strip()


A_DIRE_ACCESSIBILITE = ("Je n'ai pas le droit d'écrire à Yukkai sur le Mac : il faut m'autoriser dans les réglages "
                        "d'accessibilité.")


def _refus_accessibilite(sortie):
    s = sortie.lower()
    return "-1719" in s or "-25211" in s or "assistive" in s or "accessibilit" in s


def _textes(message):
    morceaux = []
    for c in message.get("content") or []:
        if isinstance(c, dict) and isinstance(c.get("text"), str):
            morceaux.append(c["text"])
        elif isinstance(c, str):
            morceaux.append(c)
    return " ".join(morceaux).strip()


def _messages(fichier):
    sortie = []
    for ligne in fichier.read_text(encoding="utf-8").splitlines():
        try:
            sortie.append(json.loads(ligne))
        except ValueError:
            pass
    return sortie


def _discussion(repere, depuis):
    """La discussion qui contient notre repère, parmi les plus récentes (lecture seule)."""
    if not SESSIONS.is_dir():
        return None
    for f in sorted(SESSIONS.glob("*.jsonl"), key=lambda p: p.stat().st_mtime, reverse=True)[:15]:
        if f.stat().st_mtime < depuis:
            break
        try:
            if repere in f.read_text(encoding="utf-8"):
                return f
        except OSError:
            continue
    return None


class Yukkai:
    """L'outil « demander_yukkai » : une demande à la fois, avec un délai maximal et une phrase de secours."""

    def __init__(self, journal):
        self.journal = journal
        self.verrou = threading.Lock()

    def _preparer(self):
        """Yukkai prêt à recevoir une demande, en l'ouvrant s'il le faut. Rend 'pret', 'accessibilite' ou 'ferme'."""
        try:
            etat = _jxa(ETAT, delai=20)
        except subprocess.TimeoutExpired:
            etat = 'CHARGE'
        if _refus_accessibilite(etat):
            return 'accessibilite'
        if etat == 'PRET':
            return 'pret'
        self.journal.ecrire("yukkai_ouverture", etat=etat)
        debut = time.time()
        subprocess.run(["open", "-b", "com.yukkai.app"], capture_output=True)  # le lance, ou rouvre sa fenêtre
        relance = False
        while time.time() - debut < OUVERTURE_MAX:
            time.sleep(1)
            try:
                etat = _jxa(ETAT, delai=20)
            except subprocess.TimeoutExpired:
                continue
            if etat == 'PRET':
                time.sleep(1.5)  # laisser finir l'affichage avant d'écrire
                self.journal.ecrire("yukkai_ouvert", secondes=round(time.time() - debut, 1))
                return 'pret'
            if etat == 'SANS_FENETRE' and not relance and time.time() - debut > 5:
                subprocess.run(["open", "-b", "com.yukkai.app"], capture_output=True)  # une fois de plus : rouvrir la fenêtre
                relance = True
        return 'ferme'

    def _panne(self, raison, a_dire):
        self.journal.ecrire("yukkai_panne", raison=raison)
        return {"erreur": raison, "a_dire": a_dire}

    def demander(self, args):
        question = " ".join(str(args.get("question", "")).split())[:QUESTION_MAX]
        if services.ecran_verrouille():
            return self._panne("écran verrouillé", services.VERROUILLE)
        with self.verrou:
            pret = self._preparer()
            if pret == 'accessibilite':
                return self._panne("pas le droit d'accessibilité", A_DIRE_ACCESSIBILITE)
            if pret != 'pret':
                return self._panne("Yukkai ne s'est pas ouvert", "Je n'ai pas réussi à ouvrir Yukkai sur le Mac.")
            repere = f"[Lia {uuid.uuid4().hex[:6]}]"
            debut = time.time()
            try:
                ecrit = _jxa(ECRIRE, f"{repere} {CONSIGNE}{question}")
            except subprocess.TimeoutExpired:
                ecrit = "ERREUR délai dépassé"
            if ecrit != "ECRIT":
                if _refus_accessibilite(ecrit):
                    return self._panne("pas le droit d'accessibilité", A_DIRE_ACCESSIBILITE)
                return self._panne(f"écriture impossible : {ecrit[:120]}", "Je n'ai pas réussi à écrire à Yukkai.")
            ecrit_a = time.time()
            self.journal.ecrire("yukkai_demande", secondes_ecriture=round(ecrit_a - debut, 1))
            fichier, vu, reponse, change = None, False, "", 0.0
            while time.time() - ecrit_a < reglages.YUKKAI_DELAI_MAX:
                fichier = fichier or _discussion(repere, debut - 2)
                if fichier:
                    try:
                        ms = _messages(fichier)
                    except OSError:
                        ms = []
                    i = next((n for n, m in enumerate(ms) if m.get("role") == "user" and repere in _textes(m)), None)
                    if i is not None:
                        vu = True
                        suite = [m for m in ms[i + 1:] if m.get("role") == "assistant"]
                        derniere = _textes(suite[-1]) if suite and not suite[-1].get("isError") else ""
                        if derniere != reponse:
                            reponse, change = derniere, time.time()
                        if reponse and time.time() - change >= CALME:
                            try:
                                occupe = _jxa(OCCUPE, delai=10) == "OCCUPE"
                            except subprocess.TimeoutExpired:
                                occupe = True
                            if not occupe:
                                secondes = round(time.time() - ecrit_a, 1)
                                self.journal.ecrire("yukkai_reponse", secondes=secondes, longueur=len(reponse))
                                return {"reponse_de_yukkai": reponse[:REPONSE_MAX]}
                time.sleep(0.4)
            if not vu:
                return self._panne("la demande n'est pas arrivée dans Yukkai", "Je n'ai pas réussi à écrire à Yukkai.")
            return self._panne("pas de réponse à temps", "Yukkai n'a pas répondu à temps. Il attend peut-être ton "
                               "accord sur l'écran du Mac.")
