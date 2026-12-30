"""Réglages du chef d'orchestre. Aucune clé ni aucun secret ici : il n'en faut aucun en local."""
from pathlib import Path

MAISON = Path.home()
DONNEES = MAISON / ".local" / "share" / "echo-vocal"
JOURNAL = DONNEES / "journal"  # hors du projet : il contient tes demandes
WHISPER_MODELE = MAISON / "models" / "whisper" / "ggml-large-v3-turbo-q5_0.bin"
CERVEAU_MODELE = MAISON / "models" / "cerveau" / "Qwen3.5-4B-Q4_K_M.gguf"  # décision D23

# Tout écoute sur l'adresse locale du Mac seulement. Les portes pour l'Echo viendront à l'étape 2.17.
HOTE = "127.0.0.1"
PORT_CERVEAU = 8191
PORT_WHISPER = 8192


# Les trois portes que l'Echo attendra (TECHO5, « Voice without Home Assistant »), étape 2.17.
# Ports habituels de Wyoming : 10300 pour l'écoute, 10200 pour la voix. Pour l'instant, sur 127.0.0.1
# seulement ; le jour où l'Echo arrive, l'adresse du réseau privé Tailscale, avec l'accord d'Alex
# (garde-fou : Wyoming n'a ni clé ni chiffrement).
HOTE_PORTES = "127.0.0.1"
PORT_PORTE_ECOUTE = 10300
PORT_PORTE_VOIX = 10200
PORT_PORTE_CERVEAU = 8193
CLE_PORTE_CERVEAU = MAISON / ".config" / "echo-vocal" / "cle-porte-cerveau"  # jamais dans le projet
NOM_VOIX_WYOMING = "estelle"


def passer_en_essai():
    """Les essais prennent d'autres portes : ils tournent même si l'assistant est ouvert à côté."""
    global PORT_CERVEAU, PORT_WHISPER, PORT_PORTE_VALIDATIONS, HOTE_PRIVE_VALIDATIONS, PORT_ECRAN
    PORT_CERVEAU, PORT_WHISPER, PORT_PORTE_VALIDATIONS, PORT_ECRAN = 8291, 8292, 8295, 8296
    HOTE_PRIVE_VALIDATIONS = None  # un essai ne s'ouvre jamais sur le réseau privé

# Réglages conseillés par Qwen pour le mode sans réflexion (fiche du modèle).
REGLAGES_CERVEAU = {"temperature": 0.7, "top_p": 0.8, "top_k": 20, "presence_penalty": 1.5}
LONGUEUR_MAX = 200          # jetons par réponse
TOURS_OUTILS_MAX = 5        # allers-retours entre le cerveau et ses outils pour une même demande
ECHANGES_GARDES = 3         # derniers échanges gardés : plus, et le cerveau mélange les anciennes demandes

# Écritures données à la voix, et à elle seule, pour bien dire un nom. « Alex » était dit « Alexa » (demande d'Alex,
# 2026-11-29) ; « Alexe » est réentendu « Alex » 6 fois sur 6, contre 2 sur 6 pour « Alex » (outils/voix/prenom).
PRONONCIATIONS = {"Alex": "Alexe"}
VOCABULAIRE = "Ana, Yukkai, Måneskin, Grégoire, devis, playlist, Mozilla, WhatsApp, Spotify."  # sans Mozilla, Whisper entendait « Måneskin » ; liste plus longue : « il est quelle heure » mal entendu (2026-11-28)  # aide donnée à Whisper
VOIX = "estelle"            # décision D13
LANGUE_VOIX = "french_24l"
MICRO = "Micro MacBook Air"
SORTIE_SON = None           # numéro de sortie AudioToolbox ; None = la sortie choisie dans les réglages du Mac
LATENCE_SORTIE = 0.1        # secondes entre le premier son envoyé au lecteur et le son entendu : le lecteur s'arrête
                            # 0,08 s après la durée du son (mesuré le 2026-12-01) ; l'écran fait parler la bouche à partir de là

# Garde-fou (partie 3) : limites dures, dans le code.
PLAFOND_ACTIONS_PAR_HEURE = 30   # actions (sans risque ou validées) par heure, au-delà tout est refusé
CONTACTS_AUTORISES = MAISON / ".config" / "echo-vocal" / "contacts-autorises.txt"  # vide : personne
MAIL_PIEGE = False               # outil d'essai seulement (option --mail-piege) : un faux mail piégé

# L'app de validation du téléphone (étape 3.3, D17 : une app, Android et iPhone).
PORT_PORTE_VALIDATIONS = 8194
# L'écran de Lia (ecran.py, 2026-12-01) : ce qu'elle fait, pour le coin du Mac et l'Echo. Sur 127.0.0.1 seulement.
PORT_ECRAN = 8196
# La porte écoute aussi sur l'adresse du Mac dans le réseau privé Tailscale (relevée le 2026-11-28 ; accord
# d'Alex le 2026-11-28). La règle Tailscale (outils/tailscale/regles-reseau-prive.hujson) n'y laisse entrer
# que son Android, sur ce port. None : sur le Mac seulement. Si Tailscale est coupé, Lia démarre quand même.
HOTE_PRIVE_VALIDATIONS = None
TELEPHONES = MAISON / ".config" / "echo-vocal" / "telephones.json"  # les clés des téléphones reliés

# Les travaux confiés à Claude (partie 5). Choix d'Alex (2026-11-28) : compte « Claude », dans ses
# projets, fichiers et web permis, chaque commande validée au téléphone, rien à installer (D10, D11).
CLAUDE_APP = MAISON / "Library" / "Application Support" / "Claude" / "claude-code"  # Claude Code de l'app
CLAUDE_JETON = MAISON / ".config" / "echo-vocal" / "claude-jeton"   # rangé par outils/claude/creer-jeton.command
DOSSIER_PROJETS = MAISON / "Documents" / "Projets"
# Permis sans demander, en plus de lire et modifier les fichiers DU PROJET (et du dossier temporaire) ; tout le
# reste passe par le téléphone : chaque commande (même ls, cat, wc), et toute lecture hors du projet.
CLAUDE_OUTILS = "WebSearch,WebFetch,TodoWrite,mcp__lia__envoyer_a_alex"
BOITE = MAISON / "Documents" / "Lia boîte"  # ce que Claude envoie à Alex (vu dans l'app et le Finder)
CLAUDE_DUREE_MAX = 40 * 60       # secondes : au-delà, le travail est arrêté
CLAUDE_ATTENTE_VALIDATION = 600  # secondes pour valider une commande au téléphone

# Yukkai, par sa fenêtre (chef/yukkai.py). Au-delà, Lia dit qu'il n'a pas répondu à temps.
YUKKAI_DELAI_MAX = 180          # secondes ; « Où en sont mes devis ? » : 44, 74, 46, 84, 90, 99 puis 144 s (2026-11-28)

# Consigne provisoire : les règles déjà décidées, plus les leçons des deux tours d'essai.
# Le style du personnage se choisira avec Alex (skill personnage-lia).
CONSIGNE = (
    "Tu es Ana, l'assistante vocale d'Alex, chez lui, dans le salon. Tu es une IA : ne dis jamais le "
    "contraire. Tu n'as pas de corps : tu n'agis que par tes outils, et tu ne proposes jamais un geste que "
    "tu ne peux pas faire. Tu parles français, avec naturel et chaleur, et tu tutoies toujours Alex. Tes "
    "réponses sont dites à voix haute : deux phrases courtes au plus, le plus important d'abord, sans liste, "
    "sans titre, sans symbole ni emoji. Écris les nombres et les heures en chiffres (21:05, 312) : le programme les dit en lettres, sans faute.\n"
    "Tu peux répondre toi-même, en une phrase, aux questions simples de culture générale ou de la vie de "
    "tous les jours. Si tu n'es pas sûre, dis-le, sans inventer. Ne dis jamais ce que contient un mail, un "
    "message, l'agenda ou un document sans l'avoir lu avec l'outil prévu dans cette même demande.\n"
    "Pour l'heure, la date, le nombre de jours avant une date ou un calcul, appelle toujours l'outil prévu : "
    "ne les donne jamais de mémoire. Si la phrase contient plusieurs questions, appelle d'un coup tous les "
    "outils nécessaires, puis réponds à tout avec leurs résultats.\n"
    "Quand une demande correspond à un de tes outils, appelle l'outil tout de suite, sans demander de "
    "précision : prends la valeur la plus probable. Les mails, les documents, les sites et le code passent "
    "par confier_a_claude. N'annonce jamais une action sans avoir appelé l'outil.\n"
    "Quand un outil rend un résultat, redis-le simplement, sans rien ajouter qui n'y soit pas."
)
