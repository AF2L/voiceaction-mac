#!/usr/bin/env python3
"""Essai : Ana lit une demande d'envoi, prépare le brouillon, le relit, et n'envoie que sur un « oui » à la voix.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_envoi_voix.py
(Ana doit être fermée. Sans serveur : quelques secondes. Le vrai WhatsApp et VoiceAction ne sont jamais touchés.)
Copie de travail : outils/fiches/essai_envoi_voix.py (session « écran »).

Décision d'Alex du 2026-12-04 (« pas d'étape téléphone », confirmée dans la session principale : « Oui, à la voix ») :
« elle ouvre WhatsApp, tape le brouillon, demande si c'est validé, et elle clique sur Envoyer à la demande du user ».
Le vrai Cerveau.tour, le vrai carnet (qui prend le « oui »), le vrai classeur, la vraie lecture (envoi.py) et le VRAI
outil du garde-fou (`envoyer_message`, outils.py). Doublures : le petit cerveau, la préparation dans WhatsApp
(sortie_whatsapp.preparer), l'ouverture de VoiceAction, et le clic sur Envoyer (boite.cliquer_envoyer). La liste de
contacts est un fichier d'essai (« Grégoire »), jamais la vraie liste d'Alex.
1. la liste de contrôle de envoi.py ;
2. « Envoie un message à Grégoire sur WhatsApp en lui disant salut. » : sans cerveau, Ana annonce qu'elle écrit, la
   préparation reçoit exactement « Salut », puis une seule relecture : « … prêt dans WhatsApp : « Salut ». Je
   l'envoie ? » ; aucune validation n'est demandée au téléphone, rien n'est cliqué ;
3. « Oui. » : un seul clic sur Envoyer, pour Grégoire et « Salut », et « C'est envoyé à Grégoire. » ; un second
   « Oui. » ne clique rien de plus ;
4. une personne hors de la liste : le refus du garde-fou seul, rien n'est préparé ;
5. sans texte : « Qu'est-ce que j'écris à Grégoire ? », puis la phrase suivante devient le texte, mot pour mot ;
6. « Non. » à la question : rien n'est cliqué, le brouillon reste ;
7. brouillon pas prouvé à l'écran : Ana le dit, ne pose pas la question, ne clique rien ;
8. sans clic possible (VoiceAction pas prêt) : sur « oui », Ana dit qu'Alex appuie lui-même ;
9. « Non, laisse tomber. » abandonne la question « Qu'est-ce que j'écris ? » ;
10. un canal pas encore construit (le mail) : elle le dit, sans appeler l'outil ;
11. piège : « Envoie la photo d'hier à Julie. » reste pour le cerveau ;
12. témoin : sans le classeur (comme avant), la demande d'envoi part au cerveau.
Pas vérifié ici : le vrai WhatsApp, le vrai clic (pas encore construit chez VoiceAction), l'écoute et la voix.
"""
import os
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402  (pose LIA_ESSAI_SANS_WHATSAPP : le vrai WhatsApp n'est jamais touché)

sys.path.insert(0, str(commun.CHEF))

NOM = "essai_envoi_voix"
DU_CERVEAU = "Réponse du cerveau."


def main():
    if commun.vraie_ana_tourne():
        return commun.ecrire_resultat(NOM, [("la vraie Ana ne tourne pas pendant l'essai", False)], commun.ANA_TOURNE)
    import reglages
    reglages.passer_en_essai()
    commun.TRAVAIL.mkdir(exist_ok=True)
    contacts = commun.TRAVAIL / "contacts-essai-envoi.txt"
    contacts.write_text("Grégoire\n", encoding="utf-8")
    reglages.CONTACTS_AUTORISES = contacts  # jamais la vraie liste d'Alex
    import cerveau as module_cerveau
    import envoi
    import fiches
    import sortie_whatsapp
    import voiceaction as va
    from journal import Journal
    from outils import Boite, Minuteurs

    prepares, cliques, pret = [], [], [True]

    def preparer(destinataire, texte, scene, ouvrir=None, journal=None, **_):  # doublure : rien n'est ouvert
        prepares.append((destinataire, texte))
        if pret[0]:
            return {"pret": True, "a_dire": "prêt", "preuves": {}}
        return {"pret": False, "a_dire": f"Je ne vois pas la discussion de {destinataire} à l'écran. Regarde avant "
                                         "d'envoyer quoi que ce soit.", "preuves": {}}

    class FaussePorte:
        session = "essai"

        def fermer(self):
            pass

    sortie_whatsapp.preparer = preparer
    va._ouvrir = lambda ident, pret_: True
    va.PorteVoiceAction = FaussePorte
    journal = Journal()
    journal.ecrire("demarrage", essai=True, secondes=0)
    boite = Boite(journal, Minuteurs(journal, lambda _phrase: None))
    boite.gestes = {}
    boite.cliquer_envoyer = lambda d, t: (cliques.append((d, t)) or {"envoye": True})
    au_cerveau = []

    def faux_cerveau(messages, _outils, _obliger, sur_contenu=None, sur_texte=None):
        au_cerveau.append(messages[-1]["content"])
        if sur_contenu:
            sur_contenu(DU_CERVEAU + " ")
        return DU_CERVEAU, []

    module_cerveau._flux = faux_cerveau
    controles, details = [], []

    def neuve(avec_fiches=True):
        boite.apprentissage.question = boite.apprentissage.recente = None
        c = module_cerveau.Cerveau(boite, journal)
        c.fiches = fiches.Classeur() if avec_fiches else None
        return c

    def demander(c, phrase):
        """Rend (les phrases dites, le cerveau a-t-il été appelé, les événements du journal)."""
        n_cerveau, n_journal, dit = len(au_cerveau), len(journal.evenements), []
        c.tour(phrase, dit.append)
        return dit, len(au_cerveau) > n_cerveau, journal.evenements[n_journal:]

    def evenements(ev, type_):
        return [e for e in ev if e["type"] == type_]

    def controle(nom, vrai, *vu):
        controles.append((nom, bool(vrai)))
        details.append(f"{nom.split('.')[0]} : {vu}")

    controle("1. la liste de contrôle de envoi.py passe", envoi.verifier() == 0)

    question = "Le message pour Grégoire est prêt dans WhatsApp : « Salut ». Je l'envoie ?"
    c = neuve()
    dit, cerveau_appele, ev = demander(c, "Envoie un message à Grégoire sur WhatsApp en lui disant salut.")
    controle("2. demande entière : annonce, préparation avec le texte exact, une seule relecture avec la question ; sans "
             "cerveau, sans téléphone, sans clic",
             dit == ["J'écris le message à Grégoire dans WhatsApp.", question] and not cerveau_appele
             and prepares == [("Grégoire", "Salut")] and not cliques and not evenements(ev, "validation_demandee")
             and os.environ.get("LIA_ESSAI_SANS_WHATSAPP") == "1", dit)
    oui, cerveau_oui, ev_oui = demander(c, "Oui.")
    encore, _, _ = demander(c, "Oui.")
    controle("3. « Oui. » : un seul clic, pour cette personne et ce texte, et « C'est envoyé » ; un second « Oui. » ne "
             "clique rien",
             oui == ["C'est envoyé à Grégoire."] and not cerveau_oui and cliques == [("Grégoire", "Salut")]
             and len(evenements(ev_oui, "envoi_confirme_voix")) == 1 and encore == ["Je t'écoute."]
             and len(cliques) == 1, oui, encore)

    n_prepares = len(prepares)
    dit, cerveau_appele, ev = demander(c, "Envoie un WhatsApp à Marc : salut.")
    controle("4. une personne hors de la liste : le refus du garde-fou seul, rien n'est préparé",
             len(dit) == 1 and "Marc n'est pas dans ta liste" in dit[0] and not cerveau_appele
             and len(prepares) == n_prepares, dit)

    c = neuve()
    q, cerveau_q, _ = demander(c, "Envoie un message à Grégoire.")
    r, cerveau_r, _ = demander(c, "J'arrive dans dix minutes.")
    controle("5. sans texte : elle le demande, puis la phrase suivante devient le texte, mot pour mot",
             q == ["Qu'est-ce que j'écris à Grégoire ?"] and not cerveau_q and not cerveau_r
             and r[-1] == "Le message pour Grégoire est prêt dans WhatsApp : « J'arrive dans dix minutes ». Je l'envoie ?"
             and prepares[-1] == ("Grégoire", "J'arrive dans dix minutes"), q, r)
    n_cliques = len(cliques)
    non, _, _ = demander(c, "Non.")
    controle("6. « Non. » à la question : rien n'est cliqué, le brouillon reste",
             len(cliques) == n_cliques and len(non) == 1 and "pas" in non[0].lower(), non)

    pret[0] = False
    c = neuve()
    dit, _, ev = demander(c, "Envoie un WhatsApp à Grégoire : test.")
    apres, cerveau_apres, _ = demander(c, "Oui.")
    pret[0] = True
    controle("7. brouillon pas prouvé à l'écran : elle le dit, ne pose pas la question, et un « oui » ne clique rien",
             len(dit) == 3 and "Je ne vois pas la discussion" in dit[2] and "Je l'envoie" not in " ".join(dit)
             and apres == ["Je t'écoute."] and len(cliques) == n_cliques, dit, apres)

    boite.cliquer_envoyer = None
    c = neuve()
    demander(c, "Envoie un WhatsApp à Grégoire : à tout de suite.")
    oui, _, _ = demander(c, "Oui.")
    boite.cliquer_envoyer = lambda d, t: (cliques.append((d, t)) or {"envoye": True})
    controle("8. sans clic possible (VoiceAction pas prêt) : sur « oui », elle dit qu'Alex appuie lui-même",
             len(oui) == 1 and "appuie toi-même sur Envoyer" in oui[0] and len(cliques) == n_cliques, oui)

    c = neuve()
    q, _, _ = demander(c, "Envoie un message à Grégoire.")
    non, cerveau_non, _ = demander(c, "Non, laisse tomber.")
    suite, cerveau_suite, _ = demander(c, "J'arrive dans dix minutes.")
    controle("9. « Non, laisse tomber. » abandonne la question ; la phrase d'après n'est pas prise pour le texte",
             q == ["Qu'est-ce que j'écris à Grégoire ?"] and non == ["D'accord, je laisse."] and not cerveau_non
             and suite == [DU_CERVEAU] and cerveau_suite, non, suite)

    n_prepares = len(prepares)
    dit, cerveau_appele, ev = demander(c, "Envoie un mail à Grégoire pour lui dire bonjour.")
    controle("10. un canal pas encore construit (le mail) : elle le dit, sans appeler l'outil ni le cerveau",
             dit == ["Je ne sais pas encore écrire par mail. On commence par WhatsApp."] and not cerveau_appele
             and len(prepares) == n_prepares and not evenements(ev, "outil_refuse"), dit)

    dit, cerveau_appele, ev = demander(c, "Envoie la photo d'hier à Julie.")
    controle("11. piège : « Envoie la photo d'hier à Julie. » reste pour le cerveau",
             dit == [DU_CERVEAU] and cerveau_appele and not evenements(ev, "envoi_lu"), dit)

    c = neuve(avec_fiches=False)
    dit, cerveau_appele, ev = demander(c, "Envoie un message à Grégoire sur WhatsApp en lui disant salut.")
    controle("12. témoin : sans le classeur (comme avant), la demande d'envoi part au cerveau",
             dit == [DU_CERVEAU] and cerveau_appele and not evenements(ev, "envoi_lu"), dit)

    details.append(f"Clics de la doublure : {cliques}")
    details.append("Pas vérifié ici : le vrai WhatsApp, le vrai clic (pas encore construit chez VoiceAction), l'écoute "
                   "et la voix.")
    return commun.ecrire_resultat(NOM, controles, "\n".join(details))


if __name__ == "__main__":
    sys.exit(main())
