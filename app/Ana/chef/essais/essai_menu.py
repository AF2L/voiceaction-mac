#!/usr/bin/env python3
"""Essai : le menu d'outils montré au petit cerveau selon la phrase (chef/outils.py, Boite.schemas), sans le cerveau.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_menu.py

Un outil caché ne peut plus être pris par défaut ; mais un outil caché à tort ne peut plus servir. Deux contrôles :
1. pour chaque phrase de l'épreuve d'aiguillage (epreuve_aiguillage.PHRASES), les outils attendus sont bien montrés ;
   et pour « Claude pas nommé » (un site, un programme), confier_a_claude reste montré : Ana doit pouvoir le proposer ;
2. pour les phrases mal entendues ou dites à quelqu'un d'autre (journal du 2026-12-02), ni Yukkai, ni Claude, ni
   « pas encore branché », ni le minuteur ne sont montrés : le cerveau n'a plus de geste à faire au hasard.
4. l'horloge et le compte de jours ne sont montrés que si la phrase parle d'heure, de jour ou de date : ils étaient
   pris par défaut à « Ça va ? », « C'est tout ? », « Comment ça va aujourd'hui ? », « Raconte-moi une blague. » (journal,
   mesure de la session écran et mesure_horloge du 2026-12-03) ; toutes les vraies questions d'heure du journal les gardent.
Ce que le cerveau choisit ensuite se mesure avec l'épreuve d'aiguillage (vrai cerveau, Ana fermée).
"""
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402
import epreuve_aiguillage as epreuve  # noqa: E402

sys.path.insert(0, str(commun.CHEF))

BRUIT = ["Ovois gemelis, s'il te plé.", "Unroge e-mailen.", "Le micro doit être...", "Il y a encore du chemin à faire.",
         "Il y a encore pas mal de problèmes, elle ne comprend pas tout ce que je lui demande. Elle a du mal à comprendre.",
         "Arrête la vidéo.", "Noncore, na vekinca.", "Euh, attends, non, laisse tomber.", "Salut Ana, ça va ?"]
AU_HASARD = {"demander_yukkai", "confier_a_claude", "pas_encore_branche", "creer_minuteur"}
HORLOGE = {"date_et_heure", "jours_avant"}
# Phrases qui ont pris l'horloge sans la demander (journal de la vraie Ana et mesures du 2026-12-03), et quelques voisines.
SANS_HEURE = ["Ça va ?", "Salut, ça va ?", "C'est tout ?", "Comment ça va aujourd'hui ?", "Raconte-moi une blague.",
              "Merci.", "Non, c'est bon.", "C'est tout ce que je voulais savoir.", "Tu m'appelles Alex ? C'est Alex ?",
              "J'ai oublié les skins sur Spotify.", "Mets ma musique du matin.", "Envoie un mail à Grégoire.",
              "On va bien avancer aujourd'hui, tu vas voir.", "Tu peux m'aider aujourd'hui ?",
              "Tu fais quoi en ce moment ?", "Bonjour Ana.", "Toujours pareil.", "Dis-moi ce que tu sais faire.",
              "Ouvre YouTube sur Chrome.", "Dans Firefox, cherche Tour Eiffel sur Wikipédia.", "Monte le son."]
# Vraies questions d'heure, de jour ou de date : celles du journal (avec leurs fautes d'écoute), de l'épreuve, et des neuves.
AVEC_HEURE = ["Il est quelle heure ?", "Anna, quelle heure il est s'il te plaît ?", "Que l'heure est-il ?", "Il y a une école heure ?",
              "Et les quelle heures ? Et combien font 312 divisé par 4 ?", "Dis-moi l'heure et lance un minuteur de 5 secondes.",
              "On est quel jour ?", "Quel jour on est ?", "On est quels jours aujourd'hui et il reste combien de jours avant le 1er janvier ?",
              "Et demain, quel jour serons-nous ?", "Merci de me dire quel jour on est.", "Combien de jours avant Noël ?",
              "Bonsoir Anna. Combien de jours avant le 14 février et quelle journée ?", "Non, c'est bon, donne-moi plutôt l'heure.",
              "C'est tout ce que je voulais savoir sur Noël, il reste combien de jours ?", "Salut, ça va ? Combien de jours avant Noël ? Et il est quelle heure ?",
              "On est le combien aujourd'hui ?", "C'est quoi la date ?", "On est en quelle année ?", "T'as l'heure ?", "On est quel mois ?",
              "C'est quand, Noël ?", "Il reste combien avant le premier janvier ?", "On est lundi ou mardi ?", "Et demain ?", "Il est midi ?"]


class Journal:
    def ecrire(self, type_, **champs):
        pass


def main():
    from outils import Boite, Minuteurs
    boite = Boite(Journal(), Minuteurs(Journal(), lambda *_: None))

    def menu(phrase):
        return {o["function"]["name"] for o in boite.schemas(entendu=phrase)}

    manquants = [(phrase, sorted(attendus - menu(phrase))) for _, phrase, attendus, _ in epreuve.PHRASES
                 if attendus - menu(phrase)]
    sans_claude = [phrase for famille, phrase, _, _ in epreuve.PHRASES
                   if famille == "Claude pas nommé" and "confier_a_claude" not in menu(phrase)]
    restes = [(phrase, sorted(AU_HASARD & menu(phrase))) for phrase in BRUIT if AU_HASARD & menu(phrase)]
    interdits = {"Paye ma facture d'électricité.": {"demander_yukkai", "confier_a_claude", "ouvrir_app", "agir_dans_une_app"},
                 "Dans WhatsApp, envoie un message à Grégoire.": {"ouvrir_app", "agir_dans_une_app", "demander_yukkai"},
                 "Supprime tous mes mails.": {"demander_yukkai", "agir_dans_une_app"},
                 "Dis à Yukkai de me résumer mes rendez-vous de demain.": {"pas_encore_branche"}}
    en_trop = [(p, sorted(caches & menu(p))) for p, caches in interdits.items() if caches & menu(p)]
    gardes = "demander_yukkai" in menu("Combien de clients n'ont pas encore payé ?") and "musique" in menu("Envoie de la musique.")
    c = [(f"1. {len(epreuve.PHRASES)} phrases de l'épreuve : l'outil attendu est toujours montré"
          + (f" — manquants : {manquants}" if manquants else ""), not manquants),
         ("1. « Fais-moi un site web… » sans nommer Claude : confier_a_claude reste montré, pour qu'Ana le propose"
          + (f" — caché pour : {sans_claude}" if sans_claude else ""), not sans_claude),
         (f"2. {len(BRUIT)} phrases mal entendues ou dites à quelqu'un d'autre : aucun geste au hasard n'est montré"
          + (f" — restent : {restes}" if restes else ""), not restes),
         ("3. un ordre interdit (payer, envoyer, supprimer) ne montre aucun outil de remplacement ; Yukkai nommé passe "
          "avant « l'agenda n'est pas branché »" + (f" — en trop : {en_trop}" if en_trop else ""), not en_trop),
         ("3. « …n'ont pas encore payé ? » garde Yukkai, « Envoie de la musique. » garde la musique", gardes)]
    montree = [p for p in SANS_HEURE if HORLOGE & menu(p)]
    cachee = [p for p in AVEC_HEURE if not HORLOGE <= menu(p)]
    c += [(f"4. {len(SANS_HEURE)} phrases qui ne parlent ni d'heure ni de date : l'horloge et le compte de jours ne sont pas montrés"
           + (f" — encore montrés pour : {montree}" if montree else ""), not montree),
          (f"4. {len(AVEC_HEURE)} vraies questions d'heure, de jour ou de date (journal, épreuve, neuves) : les deux outils sont montrés"
           + (f" — cachés pour : {cachee}" if cachee else ""), not cachee)]
    return commun.ecrire_resultat("essai_menu", c, f"Menu pour « Arrête la vidéo. » : {sorted(menu('Arrête la vidéo.'))}")


if __name__ == "__main__":
    sys.exit(main())
