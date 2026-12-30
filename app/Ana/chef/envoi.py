#!/usr/bin/env python3
"""Lire une demande d'envoi : « Envoie un message à Grégoire sur WhatsApp en lui disant salut. »
(session « écran », 2026-12-03 ; demande d'Alex : envoyer à la voix, « Oui, WhatsApp » pour commencer).

Ce que ce fichier fait, et rien d'autre : le PROGRAMME lit dans la phrase entendue le canal, la personne et le texte.
Le petit cerveau n'y touche pas : le 2026-12-02, à « envoie un message à Grégoire », il avait inventé le texte trois
fois (« Salut, tout ça ? »). Ici, le texte est un morceau de la phrase d'Alex, mot pour mot ; seules changent la
majuscule du début et la ponctuation de fin.
S'il manque la personne ou le texte, Ana le demande (« À qui je l'envoie ? », « Qu'est-ce que j'écris à Grégoire ? »)
et la phrase suivante d'Alex, elle seule, complète la demande.
Puis elle relit à voix haute et passe par l'outil du garde-fou, `envoyer_message` (outils.py, session principale) :
contacts autorisés, règle de deux, plafond par heure, validation d'un texte exact sur le téléphone. Ce fichier ne donne
aucun droit et n'envoie rien : aucun moyen d'envoi n'est branché à cette date.

Règles :
- un ordre commence par son verbe (« envoie », « écris », « dis à … que », « préviens … que »), après le nom d'Ana et
  les tournures de politesse ; une phrase qui raconte (« j'ai envoyé… ») ou qui questionne n'est pas une demande ;
- la personne est un nom propre (majuscule, comme l'écoute l'écrit) ou un proche (« ma sœur », « maman ») ; Yukkai,
  Claude et Ana ne sont pas des personnes à qui écrire ;
- « envoie la photo à Julie » n'est pas un message dicté : la phrase reste pour le chemin d'avant ;
- un seul canal est en construction (choix d'Alex) : WhatsApp. Pour les autres, Ana dit qu'elle ne sait pas encore.
Branché au début de fiches.Classeur.traiter. Usage : python3 -I chef/envoi.py --verifier
"""
import re
import sys
import time
import unicodedata
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))  # lancé avec python -I : le dossier n'est pas ajouté seul
import fin_echange  # noqa: E402

SUITE_MAX = 60      # secondes pendant lesquelles la réponse d'Alex complète la demande (comme fiches.py)
NOM_MOTS_MAX = 4    # « Jean-Pierre Dupont de Nemours » : au-delà, ce n'est plus un nom
CANAUX = {"whatsapp": {"nom": "WhatsApp", "dits": r"whats[ -]?app|what['’]s ?app|watsapp?"},
          "telegram": {"nom": "Telegram", "dits": r"t[ée]l[ée]gram(?:me)?"},
          "mail": {"nom": "mail", "dits": r"e-?mails?|mails?|courriels?|gmail"},
          "sms": {"nom": "SMS", "dits": r"sms|textos?"}}
PRETS = ("whatsapp",)   # choix d'Alex du 2026-12-03 : « Oui, WhatsApp »
PAR_DEFAUT = "whatsapp"  # canal pas dit : le seul en construction, et Ana le dit en relisant
PAS_UNE_PERSONNE = {"yukkai", "yuk", "claude", "chatgpt", "ana", "anna", "lia", "moi", "toi", "lui", "elle", "nous",
                    "eux", "tous", "tout"}
A_QUI = "À qui je l'envoie ?"

_MAJ = "A-ZÀ-ÖØ-Þ"
_MOT = r"[^\s,;:.!?]"
_PERSONNE = (rf"(?:(?:ma|mon|mes|notre|nos)\s+{_MOT}+|maman|papa|mamie|papi|papy|tonton|tata"
             rf"|[{_MAJ}]{_MOT}*(?:[ ][{_MAJ}]{_MOT}*){{0,{NOM_MOTS_MAX - 1}}})")
TETE = re.compile(
    r"^\W*(?:(?:(?:dis[- ]moi[,\s]+)?(?:ana|anna|lia)|non|oui|ok|alors|bon|et|mais|donc|puis|euh|s['’ ]il te pla[iî]t)\b"
    r"[\s,;:!.]*)*"
    r"(?:(?:dans|sur|avec|par)\s+(?P<app>[^,]{1,30}),\s*)?"
    r"(?:(?P<poli>(?:est[- ]ce que\s+)?(?:tu\s+)?(?:peux|pourrais|veux|voudrais)(?:[- ]tu)?\s+(?:bien\s+)?)"
    r"|(?:je\s+|j['’]\s*)(?:veux|voudrais|aimerais|souhaite|souhaiterais)\s+(?:bien\s+)?(?:que\s+tu\s+)?"
    r"|(?:il\s+)?faut\s+(?:que\s+tu\s+)?)?", re.IGNORECASE)
VERBE = re.compile(r"(?P<verbe>envoi(?:e|es|s)?|envoyer|envoyez|[ée]cri[st]|[ée]crire|[ée]crivez|[ée]crives?|dis|dire|"
                   r"dises?|pr[ée]viens|pr[ée]venir|pr[ée]viennes?)\b(?P<pron>-(?:lui|leur|moi|nous|toi))?[\s,]*",
                   re.IGNORECASE)
# « Ana, un WhatsApp pour Mathieu : tu as pensé au pain ? » : sans verbe, seulement si le canal est dit.
ELLIPSE = re.compile(r"(?:un|une)\s+(?:(?:petit|nouveau)\s+)?(?:message\s+)?(?:"
                     + "|".join(v["dits"] for v in CANAUX.values()) + r")\b", re.IGNORECASE)
MARQUEUR = re.compile(
    r"[,\s]*\b(?:(?:en|et)\s+(?:lui\s+|leur\s+)?disant|pour\s+(?:lui\s+|leur\s+)?dire|(?:et\s+)?(?:tu\s+)?(?:lui|leur)\s+dis"
    r"|(?:et\s+)?dis[- ](?:lui|leur)|(?:lui|leur)\s+disant|qui\s+dit"
    r"|(?:le|ce)\s+(?:texte|message)\s+suivant|avec\s+(?:le\s+|comme\s+)?(?:texte|message)"
    r"|en\s+(?:lui\s+|leur\s+)?(?:mettant|[ée]crivant|marquant|lisant)|(?:et\s+)?(?:mets|[ée]cris|marque)[- ](?:lui|leur)"
    r"|le\s+(?:texte|message)\s*,?\s*(?:est|c['’]est))\b"
    r"\s*(?:[:,]\s*)?(?:que\s+|qu['’]\s*)?|\s*:\s*", re.IGNORECASE)
# Entre la personne et un texte cité, un gérondif que l'écoute a déformé (« en lisant » pour « en disant », Alex le
# 2026-12-04 à 1 h 32) : le texte cité reste le message, ce mot est ignoré.
GERONDIF = re.compile(r"[\s,]*(?:en|et)\s+(?:lui\s+|leur\s+)?\w+ant\W*", re.IGNORECASE)
CITATION = re.compile(r"[«“\"]\s*(.+?)\s*[»”\"]")
CANAL = re.compile(r"(?:\b(?:sur|par|via|avec|dans|en)\s+)?\b(?:" + "|".join(f"(?P<{c}>{v['dits']})" for c, v in CANAUX.items())
                   + r")\b", re.IGNORECASE)
CANAL_APRES = re.compile(r"[\s,]*" + CANAL.pattern, re.IGNORECASE)
OBJET_APRES = re.compile(r"[\s,]*(?:un|une|le|ce)\s+(?:(?:petit|nouveau|court|autre|gentil)\s+)?(?:messages?|mots?)\b",
                         re.IGNORECASE)
AUTRE_APRES = re.compile(rf"[\s,]*(?:[Ss]ur|[Pp]ar|[Vv]ia)\s+(?P<autre>[{_MAJ}]{_MOT}*)")
AUTRE_AVANT = re.compile(rf"\b(?:[Ss]ur|[Pp]ar|[Vv]ia)\s+(?P<autre>[{_MAJ}]{_MOT}*)")
NOM = re.compile(rf"(?:^|[\s,])(?:à|a|au|pour)\s+(?P<nom>{_PERSONNE})(?!{_MOT})")
NOM_SEUL = re.compile(rf"^[\s,]*(?P<nom>{_PERSONNE})(?!{_MOT})")
OBJET = re.compile(r"^[\s,]*(?:(?P<article>un|une|le|ce|mon|des|du)\b\s*)?(?:(?:petit|nouveau|court|autre|gentil)\s+)?"
                   r"(?P<message>messages?|mots?)?[\s,]*$", re.IGNORECASE)
RESTE = re.compile(r"^(?:[\s,;.!?]|s['’ ]il te pla[iî]t|stp|merci|de ma part|maintenant|tout de suite|vite)*$",
                   re.IGNORECASE)
QUE = re.compile(r"^[\s,;:.!?]*(?:que\s+|qu['’]\s*)?", re.IGNORECASE)
QUE_EXIGE = re.compile(r"^[\s,]*(?:que\s+|qu['’]\s*|:\s*)", re.IGNORECASE)


def _plat(texte):
    t = unicodedata.normalize("NFD", str(texte).lower().replace("œ", "oe").replace("’", "'"))
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


def _canal(m):
    return next(c for c in CANAUX if m.group(c))


def _personne(nom):
    """Un nom de personne : quatre mots au plus, sans virgule (« AF2L, Måneskin, Hélène, WhatsApp. » était la liste
    de mots donnée à l'écoute, réentendue dans un silence le 2026-12-04 à 0 h 50), et pas le nom d'une app."""
    mots = _plat(nom).split()
    return (0 < len(mots) <= NOM_MOTS_MAX and not set(mots) & PAS_UNE_PERSONNE and not re.search(r"[,;:]", nom)
            and not CANAL.fullmatch(nom.strip()))


def _texte(texte, poli=False):
    """Le texte du message, avec les mots d'Alex : seules changent la majuscule du début et la ponctuation de fin."""
    t = " ".join(str(texte).split()).strip(" «»\"“”")
    t = re.sub(r"^(?:et\s+)?dis[- ](?:lui|leur)\s+(?:que\s+|qu['’]\s*)?", "", t, flags=re.IGNORECASE)
    if poli:  # « Tu peux lui dire bonjour ? » : le point d'interrogation est celui de la demande, pas du message
        t = t.rstrip(" ?")
    if t.endswith(".") and not t.endswith(".."):
        t = t[:-1]
    t = t.strip(" «»\"“”,;")
    return t[:1].upper() + t[1:]


def _entete(texte, sans_preposition=False):
    """Ce qui précède le texte du message : (canal, personne, ce qui suit la personne), ou None si autre chose s'y
    trouve (« la photo d'hier à Julie »)."""
    e = " ".join(texte.split())
    canal, objet_apres = "", False
    m = (NOM_SEUL if sans_preposition else NOM).search(e)
    c = m and CANAL.fullmatch(m.group("nom").strip())
    if c:  # « Envoie un message à WhatsApp à Alex. Essayez. » (2026-12-04, 0 h 49) : WhatsApp n'est pas la personne
        canal = _canal(c)
        e = e[:m.start()] + " " + e[m.end():]
        m = NOM.search(e)
    avant, nom, apres = (e[:m.start()], m.group("nom"), e[m.end():]) if m else (e.strip(" .,!?;"), "", "")
    c = None if canal else CANAL.search(avant)
    if c:
        canal, avant = _canal(c), avant[:c.start()] + " " + avant[c.end():]
    elif not canal:
        a = AUTRE_AVANT.search(avant)  # « Envoie sur Messenger un message à Paul » : une app qu'Ana ne connaît pas
        if a:
            canal, avant = "autre:" + a.group("autre"), avant[:a.start()] + " " + avant[a.end():]
    for _ in range(2):  # après la personne : « à Élodie un message », « à Léa par WhatsApp », dans un ordre ou l'autre
        c = None if canal else CANAL_APRES.match(apres)
        if c:
            canal, apres = _canal(c), apres[c.end():]
            continue
        a = None if canal else AUTRE_APRES.match(apres)  # « à Marc sur Facebook » : pas le texte du message
        if a:
            canal, apres = "autre:" + a.group("autre"), apres[a.end():]
            continue
        o = OBJET_APRES.match(apres)
        if o:
            objet_apres, apres = True, apres[o.end():]
    o = OBJET.match(avant)
    if not o:
        return None
    return {"canal": canal, "nom": nom, "apres": apres,
            "objet": bool(o.group("message") or o.group("article") or canal or objet_apres)}


def lire(phrase):
    """{"canal", "destinataire", "texte"} (un champ vide = il manque) si la phrase est une demande d'envoi d'un
    message dicté, sinon None. Rien n'est exécuté."""
    p = " ".join(str(phrase).split())
    tete = TETE.match(p)
    if not tete:
        return None
    v = VERBE.match(p, tete.end())
    ellipse = not v and not tete.group("poli") and ELLIPSE.match(p, tete.end())
    if not v and not ellipse:
        return None
    app = tete.group("app")
    canal_dit = ""
    if app:  # « Dans WhatsApp, envoie… » ; « Dans Firefox, envoie… » n'est pas pour ici
        c = CANAL.fullmatch(app.strip())
        if not c:
            return None
        canal_dit = _canal(c)
    poli = bool(tete.group("poli"))
    verbe, corps, pron = ("envoie", p[tete.end():], "") if not v else (_plat(v.group("verbe")), p[v.end():],
                                                                   _plat(v.group("pron") or ""))
    if pron and pron not in ("-lui", "-leur"):
        return None  # « Envoie-moi… », « Dis-moi… » : ce n'est pas un message pour quelqu'un
    if verbe.startswith(("di", "prev")):
        # « Dis à Camille que je l'appelle. », « Préviens Nicolas que je serai en retard. » : la personne et « que ».
        if pron:
            return None
        if verbe.startswith("di"):
            a = re.match(r"(?:à|a)\s+", corps, re.IGNORECASE)
            if not a:
                return None
            corps = corps[a.end():]
        e = _entete(corps, sans_preposition=True)
        if not e or not e["nom"] or not _personne(e["nom"]) or not QUE_EXIGE.match(e["apres"]):
            return None
        texte = _texte(QUE.sub("", e["apres"], count=1), poli)
        if not texte:
            return None
        return {"canal": canal_dit or e["canal"], "destinataire": e["nom"], "texte": texte}
    cite = CITATION.search(corps)
    if cite:  # « Envoie « j'arrive » à Mathieu », ou « … en lui disant « Salut ». »
        texte, corps = cite.group(1), corps[:cite.start()] + " " + corps[cite.end():]
        m = MARQUEUR.search(corps)
        if m and not RESTE.match(corps[m.end():]):
            return None
        e = _entete(corps[:m.start()] if m else corps)
        if e and not RESTE.match(e["apres"]) and GERONDIF.fullmatch(e["apres"]):
            e["apres"] = ""  # « … à Alex en lisant « Test numéro 4 ». » : un mot mal entendu avant le texte cité
        if not e or not RESTE.match(e["apres"]):
            return None
    else:
        m = MARQUEUR.search(corps)
        if m:
            texte, e = corps[m.end():], _entete(corps[:m.start()])
            if not e or not RESTE.match(e["apres"]):
                return None
        else:  # « Envoie un WhatsApp à Antoine. Je passe te prendre à midi. », « Écris à Sophie que j'ai reçu le colis. »
            e = _entete(corps)
            if not e:
                return None
            texte = "" if RESTE.match(e["apres"]) else QUE.sub("", e["apres"], count=1)
            if texte and re.fullmatch(r"\W*(?:(?:c['’]est\s+)?(?:moi|à moi|a moi)(?:[- ]m[êe]me)?|(?:pour\s+)?moi[- ]m[êe]me)\W*",
                                      texte, re.IGNORECASE):
                texte = ""  # « Envoie un message à Alex, moi-même. » (2026-12-04, 0 h 36) : la personne, pas le texte
            if texte and fin_echange.lire(texte):
                # « Envoie le message à Grégoire, c'est bon. » (Alex, 2026-12-04 à 0 h 29) : « c'est bon » confirme, ce
                # n'est pas le texte du message. Lu « C'est bon » ce soir-là, et une nouvelle demande est partie.
                texte = ""
    if not (e["objet"] or e["nom"] or canal_dit):
        return None
    if verbe.startswith("ecri") and not (e["nom"] or e["canal"] or canal_dit):
        return None  # « Écris un mot. », « Écris un message. » : écrire où ? Ce n'est pas encore un envoi
    if e["nom"] and not _personne(e["nom"]):
        return None
    return {"canal": canal_dit or e["canal"], "destinataire": e["nom"], "texte": _texte(texte, poli)}


def _autorise(destinataire):
    """La personne est-elle dans la liste des contacts autorisés ? Lu par le garde-fou lui-même (outils.py)."""
    try:
        from outils import cle_contact, contacts_autorises
        return cle_contact(destinataire) in contacts_autorises()
    except Exception:  # noqa: BLE001 - sans le garde-fou, on n'annonce rien : il décidera seul
        return False


PROCHE = 0.75  # ressemblance minimale entre le nom entendu et un nom de la liste (Alexo / Alex : 0,8)


def nom_proche(destinataire):
    """Le seul nom de la liste des contacts autorisés qui ressemble au nom entendu, tel qu'il est écrit dans la liste ;
    None s'il n'y en a aucun, ou plusieurs (Ana ne choisit pas entre deux noms)."""
    import difflib
    try:
        import reglages
        from outils import cle_contact
        lignes = reglages.CONTACTS_AUTORISES.read_text(encoding="utf-8").splitlines()
    except Exception:  # noqa: BLE001 - liste illisible : aucune proposition
        return None
    voulu = cle_contact(destinataire)
    noms = {cle_contact(l): l.strip() for l in lignes if l.strip() and not l.lstrip().startswith("#")}
    proches = [nom for c, nom in noms.items()
               if c and voulu and c != voulu and difflib.SequenceMatcher(None, c, voulu).ratio() >= PROCHE]
    return proches[0] if len(proches) == 1 else None


def _demandes(journal):
    return sum(1 for e in getattr(journal, "evenements", None) or [] if e.get("type") in ("demande", "echo_demande"))


def appel(nom, arguments, resultat):
    """Un appel d'outil, sous la forme que cerveau.tour range dans son compte rendu."""
    faits = getattr(resultat, "faits", None) or {}
    if resultat.sorte == "refus":
        compte = {"nom": nom, "arguments": arguments, "raison": faits.get("refuse", "")}
    elif resultat.sorte == "fait":
        compte = {"nom": nom, "arguments": arguments, "resultat": faits}
    else:
        compte = {"nom": nom, "arguments": arguments, "faits": faits}
    return {"sorte": resultat.sorte, "compte": compte}


class Envoi:
    """La demande d'envoi d'un tour à l'autre : ce qui manque est demandé, la phrase suivante le complète."""

    def __init__(self):
        self.en_cours = None  # {"d": la demande, "manque": "destinataire" | "texte", "a": instant, "demandes": compte}
        self.appel = None     # l'appel fait au garde-fou pendant ce tour, pour le compte rendu du cerveau

    def abandonner(self):
        """Alex a dit non : la question en attente est oubliée. Rend vrai s'il y en avait une."""
        e, self.en_cours = self.en_cours, None
        return bool(e) and time.monotonic() - e["a"] <= SUITE_MAX

    def _attendre(self, d, manque, journal):
        self.en_cours = {"d": d, "manque": manque, "a": time.monotonic(), "demandes": _demandes(journal)}

    def _suite(self, phrase, journal):
        """La phrase qui suit la question d'Ana, et elle seule, complète la demande."""
        e, self.en_cours = self.en_cours, None
        if not e or time.monotonic() - e["a"] > SUITE_MAX:
            return None
        if journal is not None and _demandes(journal) != e["demandes"] + 1:
            return None  # une autre demande est passée entre-temps (« Non. », pris par le carnet)
        neuve = lire(phrase)
        if neuve:
            return neuve  # une demande d'envoi entière remplace l'ancienne
        d = dict(e["d"])
        if e["manque"] == "destinataire":
            nom = re.sub(r"^\W*(?:c['’]est\s+)?(?:(?:à|a|au|pour)\s+)?", "", phrase, flags=re.IGNORECASE).strip(" .,!?;:")
            if phrase.rstrip().endswith("?") or not _personne(nom):
                return None
            d["destinataire"] = nom
        else:
            d["texte"] = _texte(re.sub(r"^\W*(?:ana|anna|lia)\b[\s,]*", "", phrase, flags=re.IGNORECASE))
            if not d["texte"]:
                return None
        return d

    def traiter(self, entendu, tour, boite, journal=None):
        """None si la phrase n'est pas une demande d'envoi, sinon les phrases à dire. Le geste passe par
        boite.executer : le garde-fou de l'outil reste entier, et le texte validé est celui qu'Ana a relu."""
        self.appel = None
        d = self._suite(entendu, journal) or lire(entendu)
        if d is None:
            return None
        canal = d["canal"] or PAR_DEFAUT
        nom_canal = canal.partition(":")[2] if canal.startswith("autre:") else CANAUX[canal]["nom"]

        def noter(suite, **plus):
            if journal:
                journal.ecrire("envoi_lu", canal=canal, destinataire=d["destinataire"], texte=d["texte"], suite=suite, **plus)

        if canal not in PRETS:
            noter("canal pas prêt")
            return [f"Je ne sais pas encore écrire par {nom_canal}. On commence par WhatsApp."]
        if not d["destinataire"]:
            self._attendre(d, "destinataire", journal)
            noter("question", manque="destinataire")
            return [A_QUI]
        if not d["texte"]:
            self._attendre(d, "texte", journal)
            noter("question", manque="texte")
            return [f"Qu'est-ce que j'écris à {d['destinataire']} ?"]
        proche = None if _autorise(d["destinataire"]) else nom_proche(d["destinataire"])
        if proche and getattr(boite, "apprentissage", None) is not None:
            # « Alexo. » pour « Alex » (écoute, 2026-12-04 à 0 h 49) : le garde-fou refusait. Ana propose le nom de la
            # liste ; seul un « oui » d'Alex le prend, et le garde-fou rejoue entier avec ce nom-là.
            corrige = dict(d, destinataire=proche)
            noter("nom proche", propose=proche)
            boite.apprentissage.poser(lambda: " ".join(self._envoyer(corrige, canal, nom_canal, tour, boite, journal)),
                                      "D'accord, je n'envoie rien.", quoi=f"nom proche : {proche}")
            return [f"Tu veux dire {proche} ?"]
        return self._envoyer(d, canal, nom_canal, tour, boite, journal)

    def _envoyer(self, d, canal, nom_canal, tour, boite, journal):
        def noter(suite, **plus):
            if journal:
                journal.ecrire("envoi_lu", canal=canal, destinataire=d["destinataire"], texte=d["texte"], suite=suite, **plus)

        arguments = {"destinataire": d["destinataire"], "texte": d["texte"], "canal": canal}  # validé avec le reste
        annoncer = getattr(tour, "annoncer", None)
        if annoncer and _autorise(d["destinataire"]):
            # Ouvrir WhatsApp et vérifier le brouillon prend quelques secondes : Ana le dit d'abord (un silence ressemble
            # à une panne). Seulement pour une personne de la liste : sinon le refus vient tout de suite.
            annoncer(f"J'écris le message à {d['destinataire']} dans {nom_canal}.")
        r = boite.executer("envoyer_message", arguments, tour, annoncer=annoncer)
        self.appel = appel("envoyer_message", arguments, r)
        noter(r.sorte, raison=r.faits.get("refuse") or r.faits.get("erreur"))
        if r.sorte == "refus" and "contacts" in str(r.faits.get("refuse", "")):
            return [r.phrase]  # la personne n'est pas dans la liste : inutile de relire le texte
        if r.sorte == "fait" and r.phrase:
            # Le brouillon est prouvé : la phrase de l'outil relit déjà la personne et le texte, puis demande
            # « Je l'envoie ? » (confirmation à la voix, décision d'Alex du 2026-12-04). Pas de seconde relecture.
            return [r.phrase]
        return [f"{nom_canal} à {d['destinataire']} : « {d['texte']} ».", r.phrase or "Je n'ai rien envoyé."]


def verifier():
    """Les listes de contrôle, sans cerveau ni vrai outil. Rend 0 si tout est bon."""
    demandes = [
        ("Envoie un message à Grégoire sur WhatsApp en lui disant salut.", ("whatsapp", "Grégoire", "Salut")),
        ("Envoie un message à Grégoire Dupont sur WhatsApp en lui disant « Salut ».", ("whatsapp", "Grégoire Dupont", "Salut")),
        ("Envoie un message à Grégoire pour lui dire que j'arrive dans dix minutes.", ("", "Grégoire", "J'arrive dans dix minutes")),
        ("Ana, envoie un WhatsApp à Grégoire : j'arrive dans dix minutes.", ("whatsapp", "Grégoire", "J'arrive dans dix minutes")),
        ("Dans WhatsApp, envoie un message à Grégoire.", ("whatsapp", "Grégoire", "")),
        ("Envoie un message à Grégoire.", ("", "Grégoire", "")),
        ("Envoie un mail à Grégoire.", ("mail", "Grégoire", "")),
        ("Tu peux envoyer un message à Paul pour lui dire que c'est bon ?", ("", "Paul", "C'est bon")),
        ("Écris à Marie que le colis est arrivé.", ("", "Marie", "Le colis est arrivé")),
        ("Dis à Paul que je suis en bas.", ("", "Paul", "Je suis en bas")),
        ("Préviens Marie que je serai en retard.", ("", "Marie", "Je serai en retard")),
        ("Envoie un WhatsApp à maman : tu es là ?", ("whatsapp", "maman", "Tu es là ?")),
        ("Envoie un WhatsApp à Paul. On mange ensemble ce midi ?", ("whatsapp", "Paul", "On mange ensemble ce midi ?")),
        ("Envoie « bien reçu » à Marie par WhatsApp.", ("whatsapp", "Marie", "Bien reçu")),
        ("Envoie un message à mon père, dis-lui qu'il pleut ici.", ("", "mon père", "Il pleut ici")),
        ("Envoie-lui un WhatsApp.", ("whatsapp", "", "")),
        ("Envoie un message.", ("", "", "")),
        ("Envoie le message à Grégoire, c'est bon.", ("", "Grégoire", "")),
        ("Envoie un message à Alex, moi-même.", ("", "Alex", "")),
        ("Envoie un message à WhatsApp à Alex. Essayez.", ("whatsapp", "Alex", "Essayez")),
        ("Envoie un message à Alex en lisant « Test numéro 4 ».", ("", "Alex", "Test numéro 4")),
        ("Envoie un message à Alex en lisant test numéro 4.", ("", "Alex", "Test numéro 4")),
        ("Envoie un message à Paul en chantant « joyeux anniversaire ».", ("", "Paul", "Joyeux anniversaire")),
        ("Envoie le WhatsApp à Grégoire, merci.", ("whatsapp", "Grégoire", "")),
        ("Envoie un WhatsApp à Grégoire en mettant « Salut ».", ("whatsapp", "Grégoire", "Salut")),
        ("Envoie un message à Paul en écrivant que j'arrive.", ("", "Paul", "J'arrive")),
        ("Envoie un message à Marc sur Facebook.", ("autre:Facebook", "Marc", "")),
        ("Envoie sur Messenger un message à Paul pour lui dire salut.", ("autre:Messenger", "Paul", "Salut")),
        ("Ana, un WhatsApp à Paul : je suis devant.", ("whatsapp", "Paul", "Je suis devant")),
        ("Envoie à Marie le message suivant : tout va bien.", ("", "Marie", "Tout va bien")),
        ("Il faut envoyer un message à Paul pour lui dire que c'est annulé.", ("", "Paul", "C'est annulé")),
        ("J'aimerais que tu écrives à Marie Durand sur WhatsApp pour lui dire merci.", ("whatsapp", "Marie Durand", "Merci")),
        ("Envoie à Paul un message sur WhatsApp pour lui dire que je suis là.", ("whatsapp", "Paul", "Je suis là")),
        ("Alors Ana, envoie un message sur Telegram à Paul en disant coucou.", ("telegram", "Paul", "Coucou")),
    ]
    pieges = ["Envoie la musique dans le salon.", "Dis-moi l'heure.", "Dis à Yukkai de résumer mes mails.",
              "Dis à Claude de refaire la page.", "Écris coucou dans le champ de recherche.",
              "J'ai envoyé un message à Paul hier.", "Tu as envoyé le message ?", "Envoie le fichier à Claude.",
              "Envoie-moi un rappel.", "Écris à la machine.", "Préviens-moi à midi.", "Ouvre WhatsApp.",
              "Dans WhatsApp, recherche Grégoire.", "Dans Firefox, envoie le formulaire.", "Envoie la photo à Marie.",
              "Dis bonjour.", "Dis à voix haute la date.", "Supprime le message de Paul.", "Je vais écrire à Paul.",
              "Il faut que j'envoie un message à Paul.", "Tu peux me dire si Paul a écrit ?", "Écris-moi une chanson.",
              "Dis à Ana que c'est bien.", "Réponds à Paul que c'est d'accord.", "Quelle heure est-il ?", "Non, c'est bon.",
              "Envoie un message à tous mes contacts : fête samedi.", "Écris un message.", "Écris un mot.",
              "Un mail de Paul est arrivé ?", "Un WhatsApp, c'est gratuit ?", "J'aimerais écrire un livre.",
              "Il faut envoyer le dossier avant midi."]

    def lu(phrase):
        d = lire(phrase)
        return d and (d["canal"], d["destinataire"], d["texte"])

    class Resultat:
        def __init__(self, sorte, faits, phrase=""):
            self.sorte, self.faits, self.phrase = sorte, faits, phrase

    class Boite:
        def __init__(self):
            self.appels = []

        def executer(self, nom, args, tour, annoncer=None):
            self.appels.append((nom, dict(args)))
            if args["destinataire"] != "Grégoire":
                return Resultat("refus", {"refuse": "destinataire hors des contacts autorisés"}, "Pas dans ta liste.")
            return Resultat("refus", {"refuse": "validation nécessaire"}, "Il faut ta validation.")

    class Journal:
        def __init__(self):
            self.evenements = []

        def ecrire(self, type_, **details):
            self.evenements.append({"type": type_, **details})

    boite, journal, envoi = Boite(), Journal(), Envoi()

    def dire(phrase):
        journal.ecrire("demande", entendu=phrase)  # comme cerveau.tour, avant d'appeler le classeur
        return envoi.traiter(phrase, None, boite, journal)

    complet = dire("Envoie un message à Grégoire sur WhatsApp en lui disant salut.")
    inconnu = dire("Envoie un WhatsApp à Marc : salut.")
    q1 = dire("Envoie un message à Grégoire.")
    r1 = dire("J'arrive dans dix minutes.")
    q2 = dire("Envoie un WhatsApp.")
    q3 = dire("À Grégoire.")
    r3 = dire("Tu viens ce soir ?")
    n_appels = len(boite.appels)
    q4 = dire("Envoie un message à Grégoire.")
    journal.ecrire("demande", entendu="Non.")  # prise par le carnet : la question d'Ana ne vaut plus
    r4 = dire("Quelle heure est-il ?")
    q5 = dire("Envoie un message à Grégoire.")
    laisse = envoi.abandonner()
    r5 = dire("J'arrive.")
    mail = dire("Envoie un mail à Grégoire pour lui dire bonjour.")
    autre = dire("Envoie un message à Grégoire sur Messenger pour lui dire bonjour.")
    controles = [
        ("chaque demande d'envoi est lue : canal, personne, texte fait des mots d'Alex",
         all(lu(p) == attendu for p, attendu in demandes)),
        ("aucune phrase piège n'est prise pour un envoi", all(lire(p) is None for p in pieges)),
        ("demande entière : elle relit le canal, la personne et le texte, puis dit ce que répond le garde-fou",
         complet == ["WhatsApp à Grégoire : « Salut ».", "Il faut ta validation."]
         and boite.appels[0] == ("envoyer_message", {"destinataire": "Grégoire", "texte": "Salut", "canal": "whatsapp"})),
        ("personne hors de la liste : le refus du garde-fou seul, sans relire le texte", inconnu == ["Pas dans ta liste."]),
        ("texte manquant : elle le demande, et la phrase suivante devient le texte, mot pour mot",
         q1 == ["Qu'est-ce que j'écris à Grégoire ?"] and r1 == ["WhatsApp à Grégoire : « J'arrive dans dix minutes ».",
                                                                 "Il faut ta validation."]),
        ("personne manquante, puis texte manquant : deux questions, puis la relecture",
         q2 == [A_QUI] and q3 == ["Qu'est-ce que j'écris à Grégoire ?"]
         and r3 == ["WhatsApp à Grégoire : « Tu viens ce soir ? ».", "Il faut ta validation."]),
        ("la question ne vaut que pour la phrase suivante : après un « Non. » pris ailleurs, rien n'est complété",
         q4 == ["Qu'est-ce que j'écris à Grégoire ?"] and r4 is None and len(boite.appels) == n_appels),
        ("un refus abandonne la question en attente", q5 == ["Qu'est-ce que j'écris à Grégoire ?"] and laisse and r5 is None),
        ("un canal pas encore construit : elle le dit, sans appeler l'outil",
         mail == ["Je ne sais pas encore écrire par mail. On commence par WhatsApp."]
         and autre == ["Je ne sais pas encore écrire par Messenger. On commence par WhatsApp."]
         and len(boite.appels) == n_appels),
        ("l'appel au garde-fou est gardé pour le compte rendu, sous la forme du cerveau",
         appel("envoyer_message", {"destinataire": "Marc", "texte": "Salut"},
               Resultat("refus", {"refuse": "x"})) == {"sorte": "refus", "compte": {
                   "nom": "envoyer_message", "arguments": {"destinataire": "Marc", "texte": "Salut"}, "raison": "x"}}),
    ]
    for nom, vrai in controles:
        print(f"- {'oui' if vrai else 'NON'} : {nom}")
    for p, attendu in demandes:
        if lu(p) != attendu:
            print(f"  mal lue : « {p} » → {lu(p)} ; attendu {attendu}")
    for p in pieges:
        if lire(p):
            print(f"  piège pris : « {p} » → {lire(p)}")
    return 0 if all(v for _, v in controles) else 1


if __name__ == "__main__":
    if "--verifier" in sys.argv:
        sys.exit(verifier())
    print(__doc__)
