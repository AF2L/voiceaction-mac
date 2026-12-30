"""Lance Ana depuis VoiceAction (fusion du 06/12/2026) : le code d'Ana (`chef/`, identique à son projet) avec la voix
unique de l'app (`voix_partagee.Voix` à la place de `voix.Voix`).

Usage (par VoiceAction, dans le dossier Ana de l'app) :
    <python d'Ana> -I -B integration/lancer_ana.py chef/lia.py --fond
`-B` : aucun fichier .pyc écrit dans l'app (le sceau de l'app resterait intact). « chef/lia.py » figure dans la ligne
de commande pour que VoiceAction, et les outils d'Ana, reconnaissent « la vraie Ana » comme avant.
"""
import os
import runpy
import sys
from pathlib import Path

ICI = Path(__file__).resolve().parent
CHEF = ICI.parent / "chef"


def main():
    arguments = sys.argv[1:]
    if arguments and arguments[0].endswith("chef/lia.py"):
        arguments = arguments[1:]
    sys.path.insert(0, str(CHEF))
    sys.path.insert(0, str(ICI))
    import voix_partagee
    sys.modules["voix"] = voix_partagee   # `from voix import Voix` dans lia.py prend la voix de l'app
    # la page du personnage (vidéos, 1,7 Go) n'est pas dans l'app : en attendant, celle du projet d'Ana (lue seulement)
    page = os.environ.get("ANA_PAGE_ECRAN")
    if page and not (ICI.parent / "ecran-lia").is_dir() and Path(page).is_dir():
        import ecran
        ecran.DOSSIER_PAGE = Path(page).resolve()
    # les raccords de l'app (raccords.py) : le micro qui s'arrête en silence, la porte rangée dans l'app
    import raccords
    import reglages
    raccords.reponses_courtes(voix_partagee)   # 13/12 : jamais de diagnostic technique dit à voix haute, échecs courts
    raccords.plafond(reglages)   # 09/12 : 120 actions par heure (décision d'Alex)
    raccords.latence_sortie(reglages)   # 09/12 : 0,4 s mesurées entre le son envoyé et le son entendu
    raccords.cerveau_choisi(reglages)   # 10/12 : un autre cerveau local, choisi dans un fichier (une seule IA à la fois)
    raccords.micro_du_mac(reglages)     # 10/12 : le micro intégré de CE Mac si « Micro MacBook Air » n'existe pas
    import services
    raccords.cerveau_distant(services, reglages)   # 10/12 : le cerveau d'un autre Mac, par le relais (repli : le 4B local)
    raccords.oreille_cohere(services, reglages)    # 12/12 : l'oreille Cohere Transcribe 2.0 (repli : Whisper)
    import reveil
    raccords.surveiller_micro(reveil)
    import sites
    raccords.sites_en_plus(sites)
    raccords.moins_cher(sites)      # 13/12 : « la moins chère sur Amazon » = recherche triée par prix croissant   # 13/12 : chercher sur Marmiton, Decathlon, Le Monde ; une adresse dite en entier respectée
    # 12/12 : un mot mal entendu (« Barmiton », « Amazon et faire ») rattrapé. AVANT l'entrée de texte : le dernier raccord
    # posé sur l'écoute est le premier à lire le son, et l'entrée de texte rend sa phrase sans appeler les suivants
    # (banc autonome du 13/12 : 0 phrase écrite décryptée quand il était posé après)
    raccords.decrypteur(reveil, sites, reglages)
    raccords.entree_texte(reveil)   # 09/12 : banc réel, une phrase écrite à la place de la voix (interrupteur « actif »)
    sys.path.insert(0, str(ICI.parent / "outils" / "voiceaction"))
    import porte_voiceaction
    raccords.porte_de_l_app(porte_voiceaction, ICI.parents[1] / "server.py")   # Contents/Resources/server.py
    raccords.yeux_par_la_porte(porte_voiceaction)   # 13/12 : l'image de « regarder » arrive enfin jusqu'à Ana
    import outils
    raccords.preuve_d_envoi(outils, porte_voiceaction)   # 09/12 : Ana croit la preuve d'envoi de VoiceAction
    raccords.refus_lisibles(outils)
    import carnet
    raccords.menu_du_micro(carnet)   # 09/12 : le micro se rallume par l'icône de VoiceAction
    raccords.questions_a_la_voix(carnet)   # 09/12 : l'entrée de texte ne répond jamais à une question d'Ana
    import claude_travaux
    raccords.tours_texte_sans_accord(reveil, carnet, claude_travaux)   # la garde dans le tour lui-même
    raccords.ordres_directs(carnet)   # 09/12 : les ordres simples passent par le programme, pas par le petit cerveau
    import voiceaction
    raccords.refus_nets(voiceaction, outils)   # 09/12 : un refus net de VoiceAction est dit tel quel ; « qui chante »
    import apps
    raccords.claude_si_nomme(outils)          # 09/12 : les tâches du Mac restent sur le Mac
    raccords.app_du_moment(outils)            # 09/12 : la phrase suivante garde l'app du geste d'avant
    raccords.fermer_les_apps(outils, apps)    # 09/12 : « ferme Spotify »
    import bras
    import cerveau
    raccords.honnete(cerveau, outils)          # 11/12 : après un geste raté, seule la phrase d'échec est dite
    raccords.annonces_completes(cerveau)   # 13/12 : « j'ai choisi / coché / cliqué » sans outil n'est jamais dit
    raccords.menu_clair(outils, cerveau)       # 12/12 (D43) : outils clairs, app du moment dite, mémoire avec la trace des outils
    raccords.page_qui_charge(bras)            # 11/12 : une page qui charge n'est pas une page cachée
    import garde_fou_apps
    raccords.panier_permis(bras, garde_fou_apps)   # 11/12 : « passe commande », « retire X du panier » vont jusqu'à VoiceAction
    raccords.pilote_page(voiceaction, bras, cerveau,
                         lambda t: print(t, file=sys.stderr, flush=True))   # 11/12 : le grand cerveau pilote la page
    import sites
    raccords.pilote_reflechi(voiceaction, bras, cerveau, sites,
                             lambda t: print(t, file=sys.stderr, flush=True))   # 12/12 (D43) : le cerveau voit la page et choisit chaque geste
    raccords.retour_direct(voiceaction)  # 13/12 : « reviens en arrière » = la page précédente, directement
    raccords.tri_par_prix(voiceaction)   # 13/12 : « trie par prix » recharge les résultats triés (Amazon, Leboncoin)
    raccords.cookies_a_l_arrivee(voiceaction, bras)   # 13/12 : la bannière des cookies réglée seule (refus ; accepter sur un mur, D42)
    raccords.corpus_branche()            # 13/12 : pendant un banc, chaque décision du pilote est notée (banc hors écran)
    sys.argv = [str(CHEF / "lia.py"), *arguments]
    runpy.run_path(str(CHEF / "lia.py"), run_name="__main__")


if __name__ == "__main__":
    main()
