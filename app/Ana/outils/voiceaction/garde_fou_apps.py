"""Garde-fou de Lia avant toute consigne transmise à VoiceAction (première barrière ; VoiceAction est la seconde).

Règles (skill garde-fou-assistant, note lia-et-voiceaction.md) :
1. liste fermée d'apps ;
2. ta phrase, pas autre chose : la consigne transmise doit être la phrase entendue d'Alex, mot pour mot.
   Le cerveau choisit seulement l'app. Un texte lu dans une page ou un message ne peut donc jamais devenir
   une consigne (c'est ce qui arrête un ordre caché) ;
3. lire ou agir, jamais les deux : après une lecture dans la même demande, plus aucune action ;
4. envoyer, supprimer, payer, appeler, partager, publier : refusés ici, avant VoiceAction ;
5. Telegram : jamais vers le robot de Yukkai (il y saute ses confirmations).
Ces contrôles sont dans le code : une consigne donnée au modèle se contourne, pas un contrôle.
"""
import re
import unicodedata

APPS_PERMISES = ("whatsapp", "telegram", "firefox", "chrome", "yukkai", "claude")

# Racines des gestes qui engagent. Cherchées sur la phrase sans accents, en minuscules, mot par mot.
GESTES_INTERDITS = [
    (r"\b(envoi|envoie|envoies|envoyer|envoyez|expedie|expedier|send|forward|transfere|transferer)\w*", "envoyer"),
    (r"\b(supprim|efface|effacer|vide la corbeille|corbeille|delete|remove|erase)\w*", "supprimer"),
    (r"\b(paie|paye|payer|paiement|achete|acheter|vire|virement|pay|buy|purchase)\w*", "payer"),
    (r"\b(appel|appelle|appeler|appelez|telephone|facetime|visio|call)\w*", "appeler"),
    (r"\b(partage|partager|publie|publier|poste|poster|share|publish|post)\w*", "partager ou publier"),
    (r"\b(mot de passe|code de|double authentification|banque|bancaire|password)\b", "un sujet interdit"),
]
ROBOT_YUKKAI = r"yukkai|bifrost|robot|\byuk\b|\w*bot\b"  # « YukkaiBot » devient « yukkaibot »


def simple(texte):
    texte = unicodedata.normalize("NFKD", texte or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"\s+", " ", re.sub(r"[^\w\s]", " ", texte)).strip()


def verifier(app, consigne, entendu, deja_lu=False):
    """Rend (permis, raison). raison est une phrase courte, dite à Alex si c'est refusé."""
    app = (app or "").lower()
    if app not in APPS_PERMISES:
        return False, f"Je ne pilote pas l'app « {app} » : seulement WhatsApp, Telegram, Firefox, Chrome, Yukkai et Claude."
    if simple(consigne) != simple(entendu):
        return False, "Je ne transmets que ta propre phrase, mot pour mot."
    if deja_lu:
        return False, "J'ai déjà lu un contenu dans cette demande : je ne peux plus agir. Redemande-le à part."
    phrase = simple(consigne)
    for motif, geste in GESTES_INTERDITS:
        if re.search(motif, phrase):
            return False, f"Je ne peux pas {geste} pour toi. C'est à toi de le faire."
    if app == "telegram" and re.search(ROBOT_YUKKAI, phrase):
        return False, "Je n'écris pas au robot de Yukkai sur Telegram : ce chemin saute ses confirmations."
    return True, ""
