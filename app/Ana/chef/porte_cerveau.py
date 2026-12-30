"""La porte du cerveau pour l'Echo : une adresse au format OpenAI (POST /v1/chat/completions).

Ce que TECHO5 envoie (lu dans son code le 2026-11-28, lib/llm/llm.go et feature/assistant) : sa propre
consigne en anglais (avec l'heure exacte), la conversation, et SES outils (minuteurs, alarmes, volume,
radio, météo, agenda…), sans flux, température 0,2, avec une clé « Bearer ». C'est lui qui exécute ses
outils et qui nous rappelle avec leurs résultats, jusqu'à six fois par demande.

Notre porte se place entre les deux :
- elle ajoute notre consigne (Lia, en français) et nos outils : Yukkai, Claude, calcul, jours avant une
  date, et l'envoi de message, toujours bloqué tant que la validation sur l'iPhone n'existe pas ;
- elle exécute elle-même nos outils (le modèle propose, le code décide) ;
- elle renvoie à l'Echo les appels de SES outils, pour qu'il les exécute ;
- elle garde la règle des chiffres : chaque nombre dit doit venir de la conversation (la consigne de
  l'Echo et ses résultats d'outils compris), d'un de nos outils, ou de la question.
La clé est rangée dans ~/.config/echo-vocal/, lisible par Alex seul, jamais dans le projet.
"""
import hmac
import http.server
import json
import time
import urllib.request
import uuid

import nombres
import outils as outils_lia
import reglages
from cerveau import CHIFFRE_DOUTEUX, SECOURS

NOS_OUTILS_POUR_ECHO = {"date_et_heure", "jours_avant", "calculer", "demander_yukkai", "confier_a_claude",
                        "envoyer_message"}  # le reste (minuteur, musique, météo, agenda) : l'Echo a les siens

CONSIGNE_ECHO = (
    "\n\nEn plus de ce qui précède : tu t'appelles Ana, tu es l'assistante vocale d'Alex et tu es une IA. Tu "
    "réponds toujours en français, avec naturel et chaleur, et tu tutoies Alex. Tu n'as pas de corps : tu "
    "n'agis que par tes outils. Écris les nombres et les heures en chiffres (21:05, 312) : le programme les "
    "dit en lettres, sans faute. Tes outils à toi, en plus de ceux de l'appareil : demander_yukkai pour les "
    "clients, devis et factures ; confier_a_claude pour les gros travaux (mails, documents, sites, "
    "code) ; envoyer_message ; calculer pour tout calcul ; jours_avant pour le nombre de jours avant une date. "
    "Ne fais jamais un calcul de tête. N'annonce jamais une action sans avoir appelé l'outil. Ne dis jamais ce "
    "que contient un mail, un message ou l'agenda sans l'avoir lu avec l'outil prévu dans cette même demande."
)


def _nombres_permis(messages, executes):
    """Les nombres qu'une réponse peut dire : ceux de la personne qui parle (rôle « user ») et des résultats
    d'outils (rôle « tool », et les nôtres), plus l'heure vraie. Jamais ceux de la consigne de TECHO5 ni des
    réponses passées : « réponds en 1 à 2 phrases » a laissé passer « deux jours avant Noël » (2026-11-28)."""
    permis = set()
    for m in messages:
        if m.get("role") not in ("user", "tool"):
            continue
        texte = m.get("content") or ""
        if isinstance(texte, list):  # contenu en morceaux (format OpenAI récent)
            texte = " ".join(str(p.get("text", "")) for p in texte if isinstance(p, dict))
        if str(texte).startswith("[Message du programme"):
            # Nos propres corrections citent la phrase refusée (« Il reste encore 10 jours… ») : ses nombres seraient
            # devenus permis à la tentative suivante (vu le 2026-11-29 à 18:14).
            continue
        permis |= nombres.nombres_dits(texte) | nombres.nombres_anglais(texte)  # TECHO5 peut parler anglais
    for faits in executes:  # nos outils parlent français : pas de lecture « à l'anglaise » (15:35 → 3 h 35)
        permis |= nombres.nombres_dits(json.dumps(faits, ensure_ascii=False))
    # L'heure ne compte que si l'outil date_et_heure a été appelé dans cette demande (dans « executes ») :
    # permise d'office, à 15 h 35 elle rendait « trois jours avant Noël » permis (2026-11-28).
    return permis


def _demander_au_modele(messages, outils, obliger):
    donnees = {"messages": messages, "max_tokens": reglages.LONGUEUR_MAX, **reglages.REGLAGES_CERVEAU}
    if outils:  # sans outils : il ne peut que parler (dernier passage)
        donnees |= {"tools": outils, "tool_choice": "required" if obliger else "auto"}
    req = urllib.request.Request(f"http://{reglages.HOTE}:{reglages.PORT_CERVEAU}/v1/chat/completions",
                                 data=json.dumps(donnees).encode(), headers={"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=55) as r:  # l'Echo abandonne au bout de 60 secondes
        return json.load(r)["choices"][0]["message"]


def repondre(corps, boite, journal):
    """Une demande de l'Echo → le message à lui rendre (des mots, ou des appels de ses outils)."""
    messages = [dict(m) for m in corps.get("messages", [])]
    outils_echo = corps.get("tools") or []
    noms_echo = {t.get("function", {}).get("name") for t in outils_echo}
    nos_outils = [s for s in boite.schemas(sans_repondre=True)
                  if s["function"]["name"] in NOS_OUTILS_POUR_ECHO and s["function"]["name"] not in noms_echo]
    if messages and messages[0].get("role") == "system":
        messages[0]["content"] = str(messages[0].get("content") or "") + CONSIGNE_ECHO
    else:
        messages.insert(0, {"role": "system", "content": reglages.CONSIGNE})
    derniere = next((m.get("content") for m in reversed(messages) if m.get("role") == "user"), "")
    journal.ecrire("echo_demande", entendu=derniere, outils_echo=sorted(n for n in noms_echo if n))

    executes, phrases_fixes, obliger, retenues = [], [], False, 0
    # La règle de deux vaut pour toute la demande ; la phrase entendue sert à la musique et au garde-fou de Claude.
    tour = outils_lia.Tour(entendu=derniere if isinstance(derniere, str) else " ".join(
        str(p.get("text", "")) for p in derniere if isinstance(p, dict)))
    directes = boite.apprentissage.traiter(tour.entendu, tour)  # le carnet passe avant le cerveau (carnet.py)
    if directes is not None:
        reponse = nombres.pour_l_oreille(" ".join(directes))
        journal.ecrire("echo_reponse", texte=reponse, par="carnet")
        return {"role": "assistant", "content": reponse}
    try:  # Un message ne se prépare que par la route d'envoi d'Ana sur le Mac (envoi.py) ; le cerveau ne voit plus
        import envoi  # l'outil d'envoi depuis le 2026-12-04 (il inventait des textes). Par l'Echo : rien ne part.
        demande_envoi = envoi.lire(tour.entendu) is not None
    except Exception:  # noqa: BLE001
        demande_envoi = False
    if demande_envoi:
        reponse = "Je n'ai rien envoyé : pour un message, demande-le à Ana sur le Mac."
        journal.ecrire("echo_reponse", texte=reponse, par="envoi_refuse")
        return {"role": "assistant", "content": reponse}
    for _ in range(reglages.TOURS_OUTILS_MAX):
        message = _demander_au_modele(messages, outils_echo + nos_outils, obliger)
        appels = message.get("tool_calls") or []
        appels_echo = [a for a in appels if a.get("function", {}).get("name") in noms_echo]
        nos_appels = [a for a in appels if a.get("function", {}).get("name") not in noms_echo]
        if appels_echo:  # ses outils : c'est l'Echo qui les exécute
            if nos_appels:
                journal.ecrire("echo_appels_ecartes", noms=[a["function"]["name"] for a in nos_appels])
            journal.ecrire("echo_outils_renvoyes", noms=[a["function"]["name"] for a in appels_echo])
            return {"role": "assistant", "content": message.get("content") or "", "tool_calls": appels_echo}
        if nos_appels:
            messages.append({"role": "assistant", "content": message.get("content") or "", "tool_calls": nos_appels})
            attend = False
            for i, a in enumerate(nos_appels):
                a["id"] = a.get("id") or f"lia{i}"
                try:
                    args = json.loads(a["function"].get("arguments") or "{}")
                except json.JSONDecodeError:
                    args = {}
                r = boite.executer(a["function"]["name"], args if isinstance(args, dict) else {}, tour)
                if r.sorte == "fait":
                    executes.append(r.faits)
                    if r.phrase:  # phrase fixée par l'outil pour un geste prouvé (musique)
                        phrases_fixes.append(r.phrase)
                    else:
                        attend = True
                elif r.phrase:
                    phrases_fixes.append(r.phrase)
                else:
                    attend = True
                messages.append({"role": "tool", "tool_call_id": a["id"], "content": json.dumps(r.faits, ensure_ascii=False)})
            if not attend:  # refus ou équipier pas branché : la phrase est fixée par le code
                break
            obliger = False
            continue
        texte = (message.get("content") or "").strip()
        dits = nombres.nombres_dits(texte)
        if dits and not dits <= _nombres_permis(messages, executes):
            journal.ecrire("phrase_retenue", phrase=texte, raison="chiffre sans source", par="echo")
            retenues += 1
            if obliger or retenues >= 3:
                phrases_fixes.append(CHIFFRE_DOUTEUX)
                break
            if executes:  # les faits sont là, mal recopiés : on les lui redonne
                consigne = (f"[Message du programme, pas d'Alex] Ta phrase « {texte} » n'a pas été dite : un de ses "
                            f"nombres ne vient pas des faits trouvés. Les faits trouvés sont : "
                            f"{json.dumps(executes, ensure_ascii=False)}. Réponds avec eux, nombres écrits en chiffres "
                            "et recopiés tels quels ; s'il te manque un fait, appelle l'outil.")
            else:
                consigne = (f"[Message du programme, pas d'Alex] Ta phrase « {texte} » n'a pas été dite : ses "
                            "chiffres ne viennent de rien de connu. Appelle les outils qui donnent ces faits, puis réponds.")
                obliger = True
            messages.append({"role": "user", "content": consigne})
            continue
        if texte:
            phrases_fixes.append(texte)
        break
    if not phrases_fixes and executes:  # les faits sont là, aucune réponse n'est passée : un dernier passage
        messages.append({"role": "user", "content": (
            "[Message du programme, pas d'Alex] Réponds maintenant avec les résultats des outils ci-dessus, en "
            "recopiant leurs nombres et leurs heures tels quels.")})
        texte = (_demander_au_modele(messages, [], False).get("content") or "").strip()
        dits = nombres.nombres_dits(texte)
        phrases_fixes.append(texte if not dits or dits <= _nombres_permis(messages, executes) else CHIFFRE_DOUTEUX)
    reponse = nombres.pour_l_oreille(" ".join(phrases_fixes)) or SECOURS
    journal.ecrire("echo_reponse", texte=reponse)
    return {"role": "assistant", "content": reponse}


def porte_cerveau(boite, journal, cle):
    """Le serveur de la porte : POST /v1/chat/completions, avec la clé ; GET /v1/models."""

    class Porte(http.server.BaseHTTPRequestHandler):
        server_version = "lia"

        def log_message(self, *_):  # le journal de Lia suffit ; rien sur l'écran
            pass

        def _json(self, statut, donnees):
            corps = json.dumps(donnees, ensure_ascii=False).encode()
            self.send_response(statut)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(corps)))
            self.end_headers()
            self.wfile.write(corps)

        def _cle_valide(self):
            recue = self.headers.get("Authorization", "")
            return hmac.compare_digest(recue.encode(), f"Bearer {cle}".encode())

        def do_GET(self):
            if not self._cle_valide():
                return self._json(401, {"error": {"message": "clé absente ou fausse"}})
            if self.path.rstrip("/") in ("/v1/models", "/models"):
                return self._json(200, {"object": "list", "data": [{"id": "lia", "object": "model"}]})
            self._json(404, {"error": {"message": "adresse inconnue"}})

        def do_POST(self):
            if not self._cle_valide():
                journal.ecrire("echo_cle_refusee", adresse=self.client_address[0])
                return self._json(401, {"error": {"message": "clé absente ou fausse"}})
            if self.path.rstrip("/") not in ("/v1/chat/completions", "/chat/completions"):
                return self._json(404, {"error": {"message": "adresse inconnue"}})
            longueur = int(self.headers.get("Content-Length") or 0)
            if not 0 < longueur <= 4 << 20:
                return self._json(413, {"error": {"message": "demande trop grosse"}})
            try:
                corps = json.loads(self.rfile.read(longueur))
                message = repondre(corps, boite, journal)
            except Exception as e:  # une panne se dit à l'Echo, elle ne fait pas tomber la porte
                journal.ecrire("echo_erreur", erreur=str(e))
                return self._json(500, {"error": {"message": "le cerveau a eu un problème"}})
            fin = "tool_calls" if message.get("tool_calls") else "stop"
            self._json(200, {"id": f"lia-{uuid.uuid4().hex[:12]}", "object": "chat.completion",
                             "created": int(time.time()), "model": corps.get("model") or "lia",
                             "choices": [{"index": 0, "message": message, "finish_reason": fin}]})

    return http.server.ThreadingHTTPServer((reglages.HOTE_PORTES, reglages.PORT_PORTE_CERVEAU), Porte)
