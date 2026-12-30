"""Le cerveau : Qwen3.5-4B (décision D23) par llama.cpp. Il propose ; le code décide (outils.Boite).

Un tour : la phrase d'Alex → le cerveau répond ou appelle des outils → le code les contrôle et les
exécute → le cerveau formule le résultat. Les phrases partent vers la voix dès qu'elles sont complètes.
Les pannes et les refus sont dits par le code, avec des phrases fixées d'avance.

Règle de provenance (leçon du 2026-11-27, en direct) : laissé libre, le cerveau répondait de mémoire
aux phrases à plusieurs questions et inventait l'heure ou les jours avant Noël. Désormais, chaque
nombre d'une phrase doit se trouver dans un résultat d'outil de cette demande, ou dans la question
d'Alex. Sinon, la phrase est retenue et le cerveau doit repasser par ses outils (appel d'outil
obligatoire). Le code ne juge pas le sens de la demande : il contrôle d'où viennent les chiffres dits.
"""
import json
import re
import time
import unicodedata
import urllib.request

import reglages
from nombres import nombres_dits
from outils import REPONDRE, Tour, parle_de_musique

FIN_DE_PHRASE = re.compile(r"(.+?[.!?…])(\s+|$)", re.S)
SECOURS = "Je n'ai pas bien compris, tu peux répéter ?"
CHIFFRE_DOUTEUX = "Je préfère ne pas te donner un chiffre que je n'ai pas vérifié."
ACTION_DOUTEUSE = "Je n'ai rien fait : je n'ai pas su quoi faire de ta demande. Redis-la-moi autrement."
# Une phrase qui annonce une action n'est dite que si un outil a vraiment agi dans la demande : le cerveau avait dit
# « Je lance la musique pour toi ! » et « Je lance la recherche de… sur Spotify » sans rien lancer (2026-11-29).
# Même principe que pour les chiffres : le code contrôle ce qui est affirmé, le sens reste au modèle.
ANNONCE_ACTION = re.compile(
    r"\b(je (lance|mets|demarre|cherche|recherche|ouvre|envoie|cree|note|programme|regle|baisse|monte|joue|"
    r"m'en occupe)|j'ai (lance|mis|demarre|cherche|recherche|ouvert|envoye|cree|note|programme|regle|baisse|monte|"
    r"joue)|c'est (lance|parti|fait|note|ouvert|envoye|cree|programme)|la musique (reprend|est lancee|joue)|"
    r"(a ete|est) (lance|lancee|cree|creee|envoye|ouvert|ouverte|programme|note))\b")


# Parler au passé d'un geste vraiment fait à la demande d'avant est permis quand Alex pose une question : « Tu as
# bien lancé le minuteur ? ». Sans cela, « j'ai lancé un minuteur par erreur » était retenu trois fois, et Lia
# finissait par dire « je n'ai rien fait », ce qui était faux (2026-11-29, 23 h 40).
ANNONCE_PRESENT = re.compile(r"\b(je (lance|mets|demarre|cherche|recherche|ouvre|envoie|cree|note|programme|regle|"
                             r"baisse|monte|joue|m'en occupe|vais)|la musique (reprend|joue))\b")
QUESTION = re.compile(r"\?\s*$|^\W*(pourquoi|est ce que|est-ce que|tu as|t'as|as tu|as-tu|qu'est ce|qu'est-ce)\b")


def _simple(texte):
    t = unicodedata.normalize("NFD", str(texte).lower()).replace("’", "'")
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


class Retenue(Exception):
    """Une phrase est retenue : un chiffre qu'aucun outil n'a fourni (« chiffre »), ou une action annoncée alors
    qu'aucun outil n'a agi (« action »)."""

    def __init__(self, phrase, raison="chiffre"):
        super().__init__(phrase)
        self.raison = raison


class TexteEnFlux:
    """Lit la valeur de « texte » dans les arguments d'un appel « repondre », au fil de leur arrivée."""

    ECHAPPES = {"n": " ", "t": " ", "r": " ", '"': '"', "\\": "\\", "/": "/"}

    def __init__(self):
        self.brut, self.lu = "", 0

    def ajouter(self, morceau):
        self.brut += morceau
        m = re.search(r'"texte"\s*:\s*"', self.brut)
        if not m:
            return ""
        i, sortie = m.end(), []
        while i < len(self.brut) and self.brut[i] != '"':
            c = self.brut[i]
            if c == "\\":
                if i + 1 >= len(self.brut) or (self.brut[i + 1] == "u" and i + 6 > len(self.brut)):
                    break  # échappement pas encore arrivé en entier
                if self.brut[i + 1] == "u":
                    sortie.append(chr(int(self.brut[i + 2:i + 6], 16)))
                    i += 6
                    continue
                sortie.append(self.ECHAPPES.get(self.brut[i + 1], self.brut[i + 1]))
                i += 2
                continue
            sortie.append(c)
            i += 1
        texte = "".join(sortie)
        nouveau, self.lu = texte[self.lu:], len(texte)
        return nouveau


class Parleur:
    """Envoie à la voix chaque phrase complète, trois au plus, après le contrôle de provenance des chiffres."""

    def __init__(self, parler, chiffres_permis, actions_permises=None, phrases_max=3):
        self.parler, self.chiffres_permis, self.actions_permises = parler, chiffres_permis, actions_permises
        self.reste, self.restantes = "", phrases_max

    def _dire(self, phrase):
        if not self.chiffres_permis(phrase):
            raise Retenue(phrase)
        if self.actions_permises and not self.actions_permises(phrase):
            raise Retenue(phrase, "action")
        self.parler(phrase)
        self.restantes -= 1

    def ajouter(self, texte):
        self.reste += texte
        while self.restantes > 0 and (m := FIN_DE_PHRASE.match(self.reste)):
            self.reste = self.reste[m.end():]
            self._dire(m.group(1).strip())

    def finir(self):
        if self.restantes > 0 and self.reste.strip():
            self._dire(self.reste.strip())
        self.reste, self.restantes = "", 0


def _flux(messages, outils, obliger, sur_contenu=None, sur_texte=None):
    """Demande au cerveau, en continu. Rend (texte libre, appels d'outils).

    sur_contenu : reçoit le texte libre au fil de l'eau. sur_texte : idem pour le texte d'un « repondre ».
    """
    donnees = {"messages": messages, "max_tokens": reglages.LONGUEUR_MAX, "stream": True, **reglages.REGLAGES_CERVEAU}
    if outils:  # sans outils : il ne peut que parler (dernier passage)
        donnees |= {"tools": outils, "tool_choice": "required" if obliger else "auto", "parallel_tool_calls": True}
    req = urllib.request.Request(f"http://{reglages.HOTE}:{reglages.PORT_CERVEAU}/v1/chat/completions",
                                 data=json.dumps(donnees).encode(), headers={"Content-Type": "application/json"})
    texte, appels, lecteur = "", {}, TexteEnFlux()
    with urllib.request.urlopen(req, timeout=120) as r:
        for ligne in r:
            ligne = ligne.decode().strip()
            if not ligne.startswith("data: ") or ligne == "data: [DONE]":
                continue
            delta = json.loads(ligne[6:])["choices"][0].get("delta", {})
            for a in delta.get("tool_calls") or []:
                index = a.get("index", 0)
                appel = appels.setdefault(index, {"id": "", "nom": "", "arguments": ""})
                appel["id"] = a.get("id") or appel["id"]
                f = a.get("function", {})
                appel["nom"] += f.get("name") or ""
                appel["arguments"] += f.get("arguments") or ""
                if sur_texte and index == 0 and appel["nom"] == REPONDRE and f.get("arguments"):
                    sur_texte(lecteur.ajouter(f["arguments"]))
            morceau = delta.get("content") or ""
            texte += morceau
            if sur_contenu and morceau:
                sur_contenu(morceau)
    return texte.strip(), list(appels.values())


def _arguments(appel):
    try:
        args = json.loads(appel["arguments"] or "{}")
        return args if isinstance(args, dict) else {}
    except json.JSONDecodeError:
        return {}


def chauffer(boite):
    """Une première demande à vide : le cerveau lit sa consigne et ses outils une fois pour toutes.

    Sans elle, la première vraie question relit tout à froid (environ deux secondes de plus).
    """
    _flux([{"role": "system", "content": reglages.CONSIGNE}, {"role": "user", "content": "Bonjour."}],
          boite.schemas(sans_repondre=True), obliger=False)


class Cerveau:
    def __init__(self, boite, journal):
        self.boite, self.journal = boite, journal
        self.historique: list[dict] = []
        self.geste_precedent = False  # la demande d'avant a-t-elle vraiment fait un geste ?
        self.fiches = None  # le classeur de fiches (fiches.py), posé par lia.py ; None : comme avant

    def tour(self, entendu, dire):
        """Mène une demande jusqu'au bout. Rend le compte rendu du tour (pour le journal et les essais)."""
        dit: list[str] = []
        compte = {"entendu": entendu, "outils_executes": [], "outils_refuses": [], "pannes": [],
                  "premiere_phrase": None, "retenues": []}

        def parler(phrase):
            dit.append(phrase)
            dire(phrase)
            compte["premiere_phrase"] = compte["premiere_phrase"] or time.perf_counter()

        def chiffres_permis(phrase):
            """Chaque nombre de la phrase doit venir d'un résultat d'outil de ce tour, ou de la question d'Alex."""
            dits = nombres_dits(phrase)
            if not dits:
                return True
            permis = nombres_dits(entendu)
            for o in compte["outils_executes"]:
                permis |= nombres_dits(json.dumps(o["resultat"], ensure_ascii=False))
            return dits <= permis

        def actions_permises(phrase):
            """Une phrase qui annonce une action n'est permise que si un outil a agi dans cette demande."""
            if compte["outils_executes"] or not ANNONCE_ACTION.search(_simple(phrase)):
                return True
            return (self.geste_precedent and not ANNONCE_PRESENT.search(_simple(phrase))
                    and bool(QUESTION.search(_simple(entendu))))

        tour = Tour(entendu=entendu, annoncer=parler)  # la règle de deux vaut pour toute la demande
        self.journal.ecrire("demande", entendu=entendu)
        # Le carnet passe avant le cerveau : répondre à une question de Lia (oui, non), apprendre, oublier, ou
        # lancer une chose apprise. Ces phrases-là ne dépendent pas du petit modèle (carnet.py).
        directes = self.boite.apprentissage.traiter(entendu, tour)
        if directes is not None:
            for phrase in directes:
                parler(phrase)
            compte["reponse"], compte["par_le_carnet"] = " ".join(dit), True
            self.journal.ecrire("reponse", texte=compte["reponse"], par="carnet")
            self.historique += [{"role": "user", "content": entendu},
                                {"role": "assistant", "content": compte["reponse"]}]
            self.historique = self.historique[-2 * reglages.ECHANGES_GARDES:]
            if self.boite.apprentissage.vient_d_oublier:
                # Une leçon oubliée doit l'être aussi dans les derniers échanges : après « oublie ma musique du
                # matin », le cerveau remettait Daft Punk de mémoire (essai du 2026-11-29, 22 h 42).
                self.historique, self.boite.apprentissage.vient_d_oublier = [], False
            return compte
        # Les fiches (fiches.py, session « écran », 2026-12-02) passent après le carnet et avant le cerveau libre : le
        # programme repère les fiches possibles, le petit cerveau en choisit une dans une grille, et le geste passe par
        # boite.executer (le garde-fou des outils reste entier). Une panne ici ne casse rien : la demande continue.
        par_fiche = None
        if self.fiches is not None:
            try:
                par_fiche = self.fiches.traiter(entendu, tour, self.boite, self.journal)
            except Exception as e:  # noqa: BLE001 - le chemin d'avant reste là
                self.journal.ecrire("fiche_en_panne", erreur=str(e))
        if par_fiche is not None:
            for phrase in par_fiche:
                parler(phrase)
            compte["reponse"], compte["par_une_fiche"] = " ".join(dit), True
            self.journal.ecrire("reponse", texte=compte["reponse"], par="fiche")
            self.historique += [{"role": "user", "content": entendu},
                                {"role": "assistant", "content": compte["reponse"]}]
            self.historique = self.historique[-2 * reglages.ECHANGES_GARDES:]
            self.geste_precedent = bool(getattr(self.fiches, "a_agi", False))  # une question posée n'est pas un geste
            # Les gestes faits par une fiche (envoi à la voix, ouvrir un élément…) vont dans le compte comme ceux du
            # cerveau : les essais et le contrôle des annonces les voient (proposé par la session écran, 2026-12-03).
            for o in getattr(self.fiches, "outils", None) or ():
                rang = {"refus": "outils_refuses", "fait": "outils_executes"}.get(o.get("sorte"), "pannes")
                compte[rang].append(o.get("compte") or {"nom": o.get("nom"), "arguments": o.get("arguments", {})})
            return compte
        messages = [{"role": "system", "content": reglages.CONSIGNE}, *self.historique,
                    {"role": "user", "content": entendu}]
        obliger = False
        for _ in range(reglages.TOURS_OUTILS_MAX):
            parleur = Parleur(parler, chiffres_permis, actions_permises)
            # Obligé (après une phrase retenue), il ne peut qu'aller chercher des faits : « repondre » n'est
            # pas proposé, sinon il redit la même phrase sans rien vérifier (vu le 2026-11-27).
            outils = self.boite.schemas(sans_repondre=True, entendu=entendu)
            try:
                texte, appels = _flux(messages, outils, obliger, sur_contenu=parleur.ajouter)
                actions = [a for a in appels if a["nom"] != REPONDRE]
                if not actions:  # il parle : texte libre, ou « repondre » quand il était obligé
                    for a in appels:
                        parleur.ajouter(str(_arguments(a).get("texte", "")) + " ")
                    parleur.finir()
                else:
                    for a in appels:
                        if a["nom"] == REPONDRE:  # parler avant d'avoir les faits : retenu
                            self.journal.ecrire("reponse_retenue", texte=_arguments(a).get("texte", ""))
            except Retenue as e:
                if e.raison == "action":
                    # Une action annoncée sans outil : la phrase n'est pas dite. Pas d'obligation d'appeler un outil :
                    # forcé, le cerveau en prendrait un au hasard (un minuteur pour « Jum'Aneskin », 2026-11-29).
                    compte["retenues"].append(str(e))
                    self.journal.ecrire("phrase_retenue", phrase=str(e), raison="action annoncée sans outil")
                    if len(compte["retenues"]) >= 3:
                        parler(ACTION_DOUTEUSE)
                        break
                    # La phrase parle de musique : on nomme l'outil. Pour « Mets un morceau de corne ? », il avait
                    # annoncé trois fois « je mets des morceaux de corne » sans l'appeler (2026-11-29, 21 h 58).
                    indice = (" Ici, Alex parle de musique : c'est l'outil musique, avec le nom qu'il a dit."
                              if parle_de_musique(entendu) else "")
                    messages.append({"role": "user", "content": (
                        f"[Message du programme, pas d'Alex] Ta phrase « {e} » n'a pas été dite : elle annonce une "
                        "action, mais aucun outil n'a agi dans cette demande. Appelle l'outil qui fait cette action ; "
                        "s'il n'y en a pas, dis à Alex, sans rien promettre, que tu ne peux pas encore le faire."
                        + indice)})
                    continue
                # Un chiffre sans outil : la phrase n'est pas dite, le cerveau doit repasser par ses outils.
                compte["retenues"].append(str(e))
                self.journal.ecrire("phrase_retenue", phrase=str(e), raison="chiffre sans outil")
                if obliger or len(compte["retenues"]) >= 3:  # il n'y arrive pas : pas de chiffre inventé
                    parler(CHIFFRE_DOUTEUX)
                    break
                faits = [o["resultat"] for o in compte["outils_executes"]]
                if faits:
                    # Les faits sont là, mais il les a mal recopiés (« quinze pour mille », « trente-un deux ») :
                    # on les lui redonne, sans l'obliger à rappeler un outil (il tournerait en rond).
                    consigne = (f"[Message du programme, pas d'Alex] Ta phrase « {e} » n'a pas été dite : un de ses "
                                "nombres ne vient pas des faits trouvés. Les faits trouvés sont : "
                                f"{json.dumps(faits, ensure_ascii=False)}. Réponds à Alex avec eux, nombres écrits "
                                "en chiffres et recopiés tels quels ; s'il te manque un fait, appelle l'outil.")
                else:
                    # L'appel d'outil « obligatoire » n'est pas toujours tenu par llama.cpp (défaut connu du
                    # 2026-11-15) : on lui dit aussi en clair quelle phrase est bloquée, et pourquoi.
                    consigne = (f"[Message du programme, pas d'Alex] Ta phrase « {e} » n'a pas été dite : ses "
                                "chiffres ne viennent d'aucun outil de cette demande. Appelle maintenant les outils "
                                "qui donnent ces faits (date_et_heure, jours_avant, calculer…), puis réponds à Alex "
                                "avec leurs résultats.")
                    obliger = True
                messages.append({"role": "user", "content": consigne})
                continue
            obliger = False
            if not actions:
                break
            for i, a in enumerate(actions):
                a["id"] = a["id"] or f"appel{i}"
                a["args"] = _arguments(a)
            messages.append({"role": "assistant", "content": texte, "tool_calls": [
                {"id": a["id"], "type": "function", "function": {"name": a["nom"], "arguments": a["arguments"] or "{}"}}
                for a in actions]})
            attend_le_cerveau = False
            for a in actions:
                self.journal.ecrire("outil_propose", nom=a["nom"], arguments=a["args"])
                if a["nom"] == "envoyer_message":  # jamais par le cerveau, même hors menu (texte « oui », 2026-12-04)
                    r = self.boite._refus(a["nom"], a["args"], "un message ne part que d'une demande dictée par Alex",
                                          "Je n'ai rien préparé. Pour envoyer un message, dis par exemple : envoie un "
                                          "message à Grégoire : j'arrive.")
                else:
                    r = self.boite.executer(a["nom"], a["args"], tour, annoncer=dire)
                if r.sorte == "refus":
                    compte["outils_refuses"].append({"nom": a["nom"], "arguments": a["args"],
                                                     "raison": r.faits["refuse"]})
                elif r.sorte == "fait":
                    compte["outils_executes"].append({"nom": a["nom"], "arguments": a["args"], "resultat": r.faits})
                    attend_le_cerveau = attend_le_cerveau or not r.phrase  # phrase fixée par l'outil : déjà dite
                else:
                    compte["pannes"].append({"nom": a["nom"], "arguments": a["args"], "faits": r.faits})
                    attend_le_cerveau = attend_le_cerveau or not r.phrase
                if r.phrase:
                    parler(r.phrase)
                messages.append({"role": "tool", "tool_call_id": a["id"],
                                 "content": json.dumps(r.faits, ensure_ascii=False)})
            if not attend_le_cerveau:  # tout a été dit par le code (refus ou outil pas branché)
                break
        if not dit and compte["outils_executes"]:
            # Les faits sont là, mais aucune réponse n'est passée : un dernier passage, sans outils, pour qu'il
            # réponde avec eux (comme TECHO5 en fin de tours). Toujours sous la règle des chiffres.
            messages.append({"role": "user", "content": (
                "[Message du programme, pas d'Alex] Réponds maintenant à Alex avec les résultats des outils "
                "ci-dessus, en recopiant leurs nombres et leurs heures tels quels.")})
            parleur = Parleur(parler, chiffres_permis)
            try:
                _flux(messages, [], False, sur_contenu=parleur.ajouter)
                parleur.finir()
            except Retenue as e:
                compte["retenues"].append(str(e))
                self.journal.ecrire("phrase_retenue", phrase=str(e), raison="chiffre sans outil, dernier passage")
                parler(CHIFFRE_DOUTEUX)
        if not dit:
            parler(SECOURS)
            self.journal.ecrire("secours", entendu=entendu)
        compte["reponse"] = " ".join(dit)
        self.journal.ecrire("reponse", texte=compte["reponse"])
        self.geste_precedent = bool(compte["outils_executes"])
        if compte["reponse"] != SECOURS:  # une demande ratée ne doit pas déteindre sur la suivante
            self.historique += [{"role": "user", "content": entendu},
                                {"role": "assistant", "content": compte["reponse"]}]
            self.historique = self.historique[-2 * reglages.ECHANGES_GARDES:]
        return compte
