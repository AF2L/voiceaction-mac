#!/usr/bin/env python3
"""Préparer un message WhatsApp sur le Mac, sans jamais l'envoyer (session « écran », 2026-12-04).

Demande d'Alex (3 décembre, 23 h 45) : que l'envoi par WhatsApp marche vraiment. Son choix pour le dernier clic, en
attendant que VoiceAction accepte la preuve du téléphone : « Je clique, Touch ID ». Donc :
1. Ana trouve la personne dans les fiches de contacts qu'Alex remplit dans l'app VoiceAction (rubrique Envois,
   `~/.config/echo-vocal/contacts-coordonnees.json`) : le numéro vient de la fiche, jamais d'une recherche libre dans
   WhatsApp (règle convenue avec la session VoiceAction) ;
2. elle ouvre la discussion de ce numéro avec le texte déjà écrit, par l'adresse que WhatsApp connaît
   (`whatsapp://send?phone=…&text=…`) ;
3. elle vérifie à l'écran, par VoiceAction : la discussion ouverte porte le nom de la fiche, et le champ du message
   contient le texte exact ;
4. elle s'arrête là. JAMAIS de touche Entrée ni de clic sur « Envoyer » ici : c'est Alex qui dit « clique sur
   Envoyer » à VoiceAction, qui lui montre le message et demande son empreinte sur le Mac (VoiceAction 0.9.1).
Ce module ne donne aucun droit et ne décide rien : il est appelé par l'outil `envoyer_message` (outils.py, session
principale) après tous ses contrôles (contacts autorisés, validation du texte exact sur le téléphone, plafond). Le
texte est celui qu'Alex a dit et validé, tel quel. Usage : python3 -I chef/sortie_whatsapp.py --verifier
"""
import json
import re
import subprocess
import sys
import time
import unicodedata
import urllib.parse
from pathlib import Path

FICHES = Path.home() / ".config" / "echo-vocal" / "contacts-coordonnees.json"
CHIFFRES_MIN, CHIFFRES_MAX = 8, 15  # un numéro international (E.164) a au plus 15 chiffres
TEXTE_MAX = 2000                    # comme la demande à signer du téléphone (preuve-du-telephone.md)
ATTENTE = 12                        # secondes pour voir la discussion ouverte et le texte écrit
CHAMP_VIDE_MAX = 3                  # secondes : après, un champ resté vide est rempli par VoiceAction
ROLES_CHAMP = ("champ", "zone de texte")
A_ALEX = ("Le message pour {nom} est écrit dans WhatsApp. Pour l'envoyer, dis à VoiceAction : clique sur Envoyer, "
           "puis pose ton doigt.")


def cle(nom):
    """La forme comparée d'un nom : celle du garde-fou (`outils.cle_contact`), pour que la fiche trouvée soit bien la
    personne que le garde-fou a autorisée. Repli identique si outils.py ne se charge pas (essais sans Ana)."""
    try:
        from outils import cle_contact
        return cle_contact(nom)
    except ImportError:
        pass
    t = str(nom).casefold().replace("œ", "oe").replace("æ", "ae")
    t = unicodedata.normalize("NFKD", t)
    t = "".join(c for c in t if not unicodedata.combining(c))
    t = re.sub(r"['’`´ʼ]", "", t)
    return " ".join(re.sub(r"[^a-z0-9]+", " ", t).split())


def lire_fiches(chemin=FICHES):
    """Les fiches des contacts. Un fichier absent ou illisible : aucune fiche (rien ne part)."""
    try:
        donnees = json.loads(Path(chemin).read_text(encoding="utf-8"))
    except (OSError, ValueError):
        return []
    fiches = donnees.get("contacts") if isinstance(donnees, dict) else None
    return [f for f in fiches or [] if isinstance(f, dict)]


def noms_dits(fiche):
    """Les façons de nommer la personne : prénom, nom, prénom et nom de famille, nom dans WhatsApp."""
    p, n, fam, wa = (str(fiche.get(k, "")).strip() for k in ("prenom", "nom", "famille", "whatsapp"))
    return [x for x in {p, n, f"{p} {fam}".strip(), f"{n} {fam}".strip(), wa} if cle(x)]


def trouver(fiches, destinataire):
    """La fiche de la personne nommée, ou None. Deux fiches pour le même nom (deux Grégoire) : None, Ana ne choisit
    pas à la place d'Alex."""
    voulu = cle(destinataire)
    vues = [f for f in fiches if voulu and voulu in {cle(x) for x in noms_dits(f)}]
    return vues[0] if len(vues) == 1 else None


def numero(fiche):
    """Les chiffres du numéro WhatsApp de la fiche (le champ « téléphone »), sans « + » ni espaces ; "" si douteux."""
    brut = str(fiche.get("telephone", "")).strip()
    if not brut.startswith("+") or re.search(r"[^\d\s+().-]", brut):
        return ""  # un numéro sans indicatif international ouvrirait une autre personne
    chiffres = re.sub(r"\D", "", brut)
    return chiffres if CHIFFRES_MIN <= len(chiffres) <= CHIFFRES_MAX else ""


def adresse(fiche, texte):
    """L'adresse qui ouvre la discussion de ce numéro dans WhatsApp, le texte déjà écrit. "" si quelque chose cloche."""
    tel = numero(fiche)
    texte = str(texte)
    if not tel or not texte.strip() or len(texte) > TEXTE_MAX:
        return ""
    return f"whatsapp://send?phone={tel}&text={urllib.parse.quote(texte, safe='')}"


def nom_affiche(fiche):
    return str(fiche.get("whatsapp") or fiche.get("prenom") or fiche.get("nom") or "").strip()


# WhatsApp vu le 2026-12-04 à 0 h 40 (scène lue par VoiceAction 0.9.1, avec l'accord d'Alex, sans aucun clic) :
# - le titre de la discussion ouverte est un BOUTON au nom WhatsApp de la personne, en zone « haut centre » ; à sa
#   droite, « Démarrer l'appel vocal avec <nom> » et « Démarrer l'appel vidéo avec <nom> » (zone « haut droite ») ;
# - la colonne de gauche (zones « … gauche ») liste les discussions : un nom qui y figure ne prouve RIEN ;
# - le champ du message : « zone de texte » nommée « Saisissez un message », sa valeur est le brouillon ;
# - le bouton « Envoyer » est en « bas droite » ; beaucoup de noms commencent par un caractère invisible (U+200E).
# Le 4 décembre à 0 h 29, la discussion de Grégoire était ouverte et « Salut » écrit, mais l'ancienne règle (zone
# exactement « haut ») ne reconnaissait pas le titre : « pas prêt ». D'où la règle ci-dessous.
APPEL_AVEC = re.compile(r"^\W*d[ée]marrer l[’']appel (?:vocal|vid[ée]o) avec (.+)$", re.IGNORECASE)


def ouverte(entrees, fiche):
    """La discussion ouverte est-elle celle de la fiche ? Le titre au centre en haut porte son nom, ou un bouton
    d'appel dit « … avec <son nom> ». La liste des discussions, à gauche, ne compte pas."""
    voulus = {cle(x) for x in noms_dits(fiche)}
    voulus |= {f"{v} vous" for v in voulus}  # la discussion avec soi-même : « Alex (vous) » (pas encore vue)
    for e in entrees:
        zone, nom = str(e.get("zone", "")), str(e.get("name", ""))
        if "gauche" in zone or e.get("role") in ROLES_CHAMP:
            continue
        appel = APPEL_AVEC.match(nom)
        if (zone.startswith("haut") and cle(nom) in voulus) or (appel and cle(appel.group(1)) in voulus):
            return True
    return False


def ecrit(entrees, texte):
    """Le champ du message contient-il exactement le texte ?"""
    return any(e.get("role") in ROLES_CHAMP and str(e.get("value", "")).strip() == str(texte).strip() for e in entrees)


def _champ_vide(entrees):
    champs = [e for e in entrees if e.get("role") in ROLES_CHAMP]
    return bool(champs) and not any(str(e.get("value", "")).strip() for e in champs)


def _champ_autre(entrees, texte):
    """Le champ du message est là, et il contient autre chose que le texte voulu (un ancien brouillon) ?"""
    champs = [e for e in entrees if e.get("role") in ROLES_CHAMP]
    return bool(champs) and not ecrit(entrees, texte) and any(str(e.get("value", "")).strip() for e in champs)


def lire_scene(donnees):
    """Les contrôles d'une scène lue avec include_values : [{role, name, zone, value}]."""
    return [{"role": str(e.get("role", "")), "name": str(e.get("name", "")), "zone": str(e.get("zone", "")),
             "value": e.get("value", "")} for e in (donnees.get("entries") or []) if isinstance(e, dict)]


def scene_par(porte):
    """La scène de WhatsApp lue par la porte de VoiceAction (outils/voiceaction/porte_voiceaction.py), valeurs des
    champs comprises : c'est ce que `preparer` attend comme `scene`. Lecture seule : aucun geste."""
    def scene():
        if not getattr(porte, "session", None):
            porte.etat()
        donnees, erreur = porte.appeler("voiceaction_scene", {"session": porte.session, "app": "whatsapp",
                                                              "full": True, "include_values": True, "max": 400})
        if erreur:
            raise RuntimeError(str(donnees.get("error") or donnees)[:160])
        return lire_scene(donnees)
    scene.ecrire = ecrire_par(porte)  # pour remplacer un brouillon déjà là (preparer le prend s'il le faut)
    return scene


def ecrire_par(porte):
    """Remplacer le brouillon du champ de WhatsApp par le texte, par le geste « replace_draft » de VoiceAction (il écrit
    dans le champ et relit ; il n'envoie jamais). Rend True si VoiceAction dit le geste fait.
    Le 4 décembre à 0 h 50 : un « Salut » laissé par un essai restait dans le champ de Grégoire, et l'adresse
    whatsapp://send n'écrit pas par-dessus un brouillon déjà là."""
    import uuid

    def ecrire(texte):
        if not getattr(porte, "session", None):
            porte.etat()
        donnees, erreur = porte.appeler("voiceaction_act", {
            "session": porte.session, "request_id": str(uuid.uuid4()),
            "action": {"app": "whatsapp", "action": "replace_draft", "text": str(texte)}})
        if donnees.get("requires_human") and donnees.get("request_id"):  # jamais validé ici : annulé
            porte.appeler("voiceaction_cancel_mission", {"session": porte.session, "request_id": donnees["request_id"]})
            return False
        return not erreur and donnees.get("state") == "completed"
    return ecrire


def preparer(destinataire, texte, scene, ouvrir=None, journal=None, fiches=None, attente: float = ATTENTE, pause=0.5,
             ecrire=None):
    """Ouvre la discussion et écrit le texte, sans envoyer. `scene()` rend la scène de WhatsApp (liste de contrôles).
    Rend {"pret": bool, "a_dire": phrase pour Alex, "preuves": {...}} ; jamais d'exception vers l'outil."""
    fiches = lire_fiches() if fiches is None else fiches
    fiche = trouver(fiches, destinataire)

    def fin(pret, a_dire, **preuves):
        if journal:
            journal.ecrire("whatsapp_prepare", destinataire=destinataire, pret=pret, **preuves)
        return {"pret": pret, "a_dire": a_dire, "preuves": preuves}

    if fiche is None:
        return fin(False, f"Je n'ai pas trouvé une seule fiche pour {destinataire} dans tes contacts : rien n'est "
                          "écrit. Vérifie sa fiche dans l'app VoiceAction, rubrique Envois.")
    lien = adresse(fiche, texte)
    if not lien:
        return fin(False, f"La fiche de {destinataire} n'a pas de numéro avec son indicatif, ou le texte ne va pas : "
                          "rien n'est écrit.", numero=bool(numero(fiche)))
    ouvrir = ouvrir or (lambda url: subprocess.run(["open", url], capture_output=True, timeout=15).returncode == 0)
    if not ouvrir(lien):
        return fin(False, "Je n'ai pas réussi à ouvrir WhatsApp : rien n'est écrit.", ouvert=False)
    ecrire = ecrire or getattr(scene, "ecrire", None)
    vu_discussion = vu_texte = lu = remplace = False
    panne = ""
    debut = time.monotonic()
    limite = debut + attente
    while time.monotonic() < limite:
        try:
            entrees = scene()
        except Exception as e:  # noqa: BLE001 - VoiceAction ne lit que la fenêtre au premier plan : on réessaie
            panne = str(e)[:120]  # (le 4 décembre à 0 h 30 : « pas dans le périmètre de la mission », une fois)
            time.sleep(pause)
            continue
        lu = True
        vu_discussion, vu_texte = ouverte(entrees, fiche), ecrit(entrees, texte)
        if vu_discussion and vu_texte:
            return fin(True, A_ALEX.format(nom=destinataire), discussion=True, texte=True,
                       **({"remplace": True} if remplace else {}))
        champ_vide_trop_longtemps = time.monotonic() - debut > CHAMP_VIDE_MAX and _champ_vide(entrees)
        if vu_discussion and not remplace and ecrire and (_champ_autre(entrees, texte) or champ_vide_trop_longtemps):
            # La bonne discussion, mais un autre texte dans le champ (ou rien, après quelques secondes) : on écrit le
            # texte une fois par VoiceAction, puis on relit l'écran.
            remplace = True
            try:
                ok = ecrire(texte)
            except Exception as e:  # noqa: BLE001
                ok, panne = False, str(e)[:120]
            if journal:
                journal.ecrire("whatsapp_brouillon_remplace", destinataire=destinataire, fait=bool(ok))
            continue
        time.sleep(pause)
    if not lu:
        return fin(False, "Je ne vois pas l'écran de WhatsApp : je ne peux pas vérifier que le message est prêt. "
                          "Regarde avant de l'envoyer.", ouvert=True, scene=panne)
    if vu_discussion:
        return fin(False, f"La discussion avec {destinataire} est ouverte, mais je ne vois pas ton texte dans le champ. "
                          "Regarde avant d'envoyer quoi que ce soit.", discussion=True, texte=False)
    return fin(False, f"Je ne vois pas la discussion de {destinataire} à l'écran. Regarde avant d'envoyer quoi que ce "
                      "soit.", discussion=False, texte=vu_texte)


def verifier():
    """Les contrôles, sans WhatsApp ni VoiceAction. Rend 0 si tout est bon."""
    sys.path.insert(0, str(Path(__file__).resolve().parent))
    gregoire = {"prenom": "Grégoire", "nom": "Grégoire", "famille": "Dupré", "whatsapp": "Grégoire D.",
                "telephone": "+33 6 12 34 56 78", "mail": "", "telegram": "", "instagram": ""}
    marie = {"prenom": "Marie", "nom": "Marie", "famille": "Roux", "whatsapp": "Marie", "telephone": "06 12 34 56 78"}
    deux = [gregoire, dict(gregoire, famille="Martin", whatsapp="Grégoire M.", telephone="+33 7 00 00 00 00")]
    ouverts = []

    def ouvrir(url):
        ouverts.append(url)
        return True

    def scene_prete(texte, nom="Grégoire D."):  # la forme du vrai WhatsApp (vu le 2026-12-04)
        return lambda: [{"role": "bouton", "name": nom, "zone": "haut centre", "value": ""},
                        {"role": "bouton", "name": "\u200eOptions", "zone": "haut droite", "value": ""},
                        {"role": "bouton", "name": "Julie", "zone": "haut gauche", "value": ""},
                        {"role": "bouton", "name": "\u200eEnvoyer", "zone": "bas droite", "value": ""},
                        {"role": "zone de texte", "name": "\u200eSaisissez un message", "zone": "bas droite", "value": texte}]

    gauche = [{"role": "bouton", "name": "Grégoire D.", "zone": "haut gauche"},
              {"role": "bouton", "name": "Paul", "zone": "haut centre"}]
    appel = [{"role": "bouton", "name": "\u200eDémarrer l’appel vocal avec Grégoire D.", "zone": "haut droite"}]

    r_ok = preparer("Grégoire", "Salut", scene_prete("Salut"), ouvrir, fiches=[gregoire, marie], attente=1, pause=0)
    r_texte = preparer("Grégoire", "Salut", scene_prete("Salut, ça va ?"), ouvrir, fiches=[gregoire], attente=0.2, pause=0)
    r_autre = preparer("Grégoire", "Salut", scene_prete("Salut", "Paul"), ouvrir, fiches=[gregoire], attente=0.2, pause=0)
    n_ouverts = len(ouverts)
    r_deux = preparer("Grégoire", "Salut", scene_prete("Salut"), ouvrir, fiches=deux, attente=0.2, pause=0)
    rien_ouvert = len(ouverts) == n_ouverts
    r_sans_indicatif = preparer("Marie", "Salut", scene_prete("Salut", "Marie"), ouvrir, fiches=[marie], attente=0.2, pause=0)
    r_inconnu = preparer("Julie", "Salut", scene_prete("Salut"), ouvrir, fiches=[gregoire], attente=0.2, pause=0)

    def panne():
        raise OSError("porte fermée")

    r_aveugle = preparer("Grégoire", "Salut", panne, ouvrir, fiches=[gregoire], attente=0.2, pause=0)
    champ = ["Salut"]  # un ancien brouillon « Salut » ; on demande « Ça va ? »
    ecrits = []

    def ecrire(t):
        ecrits.append(t)
        champ[0] = t
        return True

    r_remplace = preparer("Grégoire", "Ça va ?", lambda: scene_prete(champ[0])(), ouvrir, fiches=[gregoire], attente=1,
                          pause=0, ecrire=ecrire)
    champ_vide = [""]
    r_vide = preparer("Grégoire", "Ça va ?", lambda: scene_prete(champ_vide[0])(), ouvrir, fiches=[gregoire],
                      attente=0.2, pause=0, ecrire=lambda t: ecrits.append(("vide", t)) or True)
    controles = [
        ("la même forme de nom que le garde-fou (outils.cle_contact)", _meme_cle()),
        ("la personne est trouvée par son prénom, son prénom et nom de famille, ou son nom WhatsApp",
         all(trouver([gregoire, marie], n) is gregoire for n in ("Grégoire", "gregoire dupre", "Grégoire D."))),
        ("deux fiches pour le même prénom : aucune n'est choisie, rien n'est ouvert",
         trouver(deux, "Grégoire") is None and not r_deux["pret"] and rien_ouvert),
        ("l'adresse vient de la fiche : le numéro sans « + » ni espaces, le texte encodé",
         ouverts[0] == "whatsapp://send?phone=33612345678&text=Salut"
         and adresse(gregoire, "J'arrive à 8 h & demi ?") == "whatsapp://send?phone=33612345678&text=J%27arrive%20%C3%A0%208%20h%20%26%20demi%20%3F"),
        ("prêt seulement si la discussion porte le nom de la fiche ET si le champ contient le texte exact",
         r_ok["pret"] and r_ok["a_dire"].startswith("Le message pour Grégoire est écrit dans WhatsApp.")
         and not r_texte["pret"] and r_texte["preuves"] == {"discussion": True, "texte": False}
         and not r_autre["pret"] and r_autre["preuves"]["discussion"] is False),
        ("la discussion est reconnue à son titre au centre ou à son bouton d'appel, jamais à la liste de gauche",
         ouverte(scene_prete("x")(), gregoire) and ouverte(appel, gregoire) and not ouverte(gauche, gregoire)),
        ("un numéro sans indicatif international n'est jamais ouvert", not r_sans_indicatif["pret"] and not numero(marie)),
        ("une personne sans fiche : rien n'est ouvert", not r_inconnu["pret"] and "pas trouvé" in r_inconnu["a_dire"]),
        ("écran illisible : elle le dit, sans planter", not r_aveugle["pret"] and "Je ne vois pas" in r_aveugle["a_dire"]),
        ("un ancien brouillon dans le champ : remplacé une fois par le texte voulu, puis vérifié à l'écran",
         r_remplace["pret"] and r_remplace["preuves"].get("remplace") is True and ecrits[:1] == ["Ça va ?"]),
        ("un champ vide n'est pas rempli tout de suite : on laisse d'abord le lien l'écrire", not r_vide["pret"]
         and ("vide", "Ça va ?") not in ecrits),
        ("jamais Envoyer ni Entrée : le seul geste demandé à VoiceAction est « replace_draft »",
         set(re.findall(r'"action": "(\w+)"', Path(__file__).read_text(encoding="utf-8").split("def verifier")[0]))
         == {"replace_draft"} and "Envoyer" not in re.findall(r'"label": "(\w+)"', Path(__file__).read_text(encoding="utf-8"))),
    ]
    for nom, vrai in controles:
        print(f"- {'oui' if vrai else 'NON'} : {nom}")
    return 0 if all(v for _, v in controles) else 1


def _meme_cle():
    try:
        from outils import cle_contact
    except Exception:  # noqa: BLE001 - outils.py introuvable : le contrôle rate, il ne passe pas en silence
        return False
    essais = ["Grégoire", "Gregoire  Dupré", "Marie-Ève O'Neil", "Ælis", "Cœur", "Jérôme"]
    return all(cle(x) == cle_contact(x) for x in essais)


if __name__ == "__main__":
    if "--verifier" in sys.argv:
        sys.exit(verifier())
    print(__doc__)
