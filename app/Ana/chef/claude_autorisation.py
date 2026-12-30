#!/usr/bin/env python3
"""Le relais d'autorisation des travaux de Claude (partie 5) : un tout petit serveur MCP, lancé par Claude Code.

Claude Code l'appelle (--permission-prompt-tool mcp__lia__autoriser) chaque fois qu'un outil hors de la liste
permise doit être autorisé, en particulier chaque commande du terminal. Le relais transmet la demande à Lia,
sur le Mac seulement (127.0.0.1, avec le secret de ce travail), qui la montre sur le téléphone d'Alex avec la
commande en entier, et attend sa décision à l'empreinte. Sans réponse claire : refus.
Contrat de Claude Code : un seul bloc de texte, {"behavior": "allow"} ou {"behavior": "deny", "message": "…"}.
Protocole MCP par l'entrée et la sortie standard, un message JSON par ligne.
"""
import json
import os
import sys
import urllib.request

ENVOYER = {
    "name": "envoyer_a_alex",
    "description": ("Envoie à Alex un texte, ou un fichier (capture, page HTML, audio, document) de ton dossier "
                    "de travail ou du dossier temporaire : il le verra dans la Boîte de son téléphone."),
    "inputSchema": {"type": "object", "properties": {
        "titre": {"type": "string", "description": "Titre court et clair"},
        "texte": {"type": "string", "description": "Un message, ou ce qui accompagne le fichier"},
        "chemin": {"type": "string", "description": "Chemin du fichier à envoyer (facultatif)"}},
        "required": ["titre"]},
}

OUTIL = {
    "name": "autoriser",
    "description": "Demande à Alex, sur son téléphone, d'autoriser un outil de Claude (par exemple une commande).",
    "inputSchema": {"type": "object", "properties": {
        "tool_name": {"type": "string"}, "input": {"type": "object"}, "tool_use_id": {"type": "string"}},
        "required": ["tool_name", "input"]},
}


def poster(chemin, donnees, attente):
    corps = json.dumps({"travail": os.environ.get("LIA_TRAVAIL", ""), "secret": os.environ.get("LIA_SECRET", ""),
                        **donnees}).encode()
    req = urllib.request.Request(os.environ.get("LIA_PORTE", "http://127.0.0.1:8194") + chemin,
                                 data=corps, headers={"Content-Type": "application/json"}, method="POST")
    with urllib.request.urlopen(req, timeout=attente) as r:
        return json.load(r)


def demander_a_lia(outil, entree):
    try:
        reponse = poster("/claude/autorisation", {"outil": outil, "entree": entree}, 900)
    except Exception as e:  # noqa: BLE001 — sans Lia, on refuse
        return {"behavior": "deny", "message": f"Lia ne répond pas ({type(e).__name__}) : commande refusée."}
    if reponse.get("decision") == "allow":
        return {"behavior": "allow"}
    return {"behavior": "deny", "message": str(reponse.get("message") or "Refusé.")}


def repondre(ident, resultat=None, erreur=None):
    message = {"jsonrpc": "2.0", "id": ident}
    message["error" if erreur else "result"] = erreur or resultat
    sys.stdout.write(json.dumps(message, ensure_ascii=False) + "\n")
    sys.stdout.flush()


def main():
    for ligne in sys.stdin:
        try:
            message = json.loads(ligne)
        except json.JSONDecodeError:
            continue
        methode, ident = message.get("method"), message.get("id")
        if ident is None:
            continue  # une notification (par exemple notifications/initialized) : rien à rendre
        if methode == "initialize":
            version = (message.get("params") or {}).get("protocolVersion", "2025-06-18")
            repondre(ident, {"protocolVersion": version, "capabilities": {"tools": {}},
                             "serverInfo": {"name": "lia", "version": "1.0"}})
        elif methode == "tools/list":
            repondre(ident, {"tools": [OUTIL, ENVOYER]})
        elif methode == "tools/call":
            params = message.get("params") or {}
            arguments = params.get("arguments") or {}
            if params.get("name") == "envoyer_a_alex":
                try:
                    reponse = poster("/claude/boite", {k: str(arguments.get(k, "")) for k in ("titre", "texte", "chemin")}, 60)
                except Exception as e:  # noqa: BLE001
                    reponse = {"erreur": f"Lia ne répond pas ({type(e).__name__})"}
                texte = (f"Envoyé à Alex : {reponse.get('envoye')}" if "envoye" in reponse
                         else f"Pas envoyé : {reponse.get('erreur', 'raison inconnue')}")
                repondre(ident, {"content": [{"type": "text", "text": texte}], "isError": "envoye" not in reponse})
                continue
            if params.get("name") != "autoriser":
                repondre(ident, erreur={"code": -32602, "message": "outil inconnu"})
                continue
            decision = demander_a_lia(str(arguments.get("tool_name", "")), arguments.get("input") or {})
            repondre(ident, {"content": [{"type": "text", "text": json.dumps(decision, ensure_ascii=False)}]})
        elif methode == "ping":
            repondre(ident, {})
        else:
            repondre(ident, erreur={"code": -32601, "message": "méthode inconnue"})


if __name__ == "__main__":
    main()
