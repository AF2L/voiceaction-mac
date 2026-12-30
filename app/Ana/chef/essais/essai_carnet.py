#!/usr/bin/env python3
"""Essai du carnet de leçons de Lia (chef/carnet.py), sans la voix ni Spotify.

Usage : ~/.local/share/echo-vocal/voix-pocket/bin/python -I chef/essais/essai_carnet.py

Le carnet est un fichier d'essai, jamais celui d'Alex. La musique et les apps sont remplacées par des doublures.
A. Le fichier : une leçon se retient, se retrouve après relecture, s'oublie ; lisible par Alex seul ; une copie
   du jour est faite avant un changement ; un nom trop court ou trop courant est refusé.
B. Apprendre : « Retiens que…, c'est… » pose la question et ne retient rien avant le « oui » ; « non » ne retient
   rien ; une autre phrase annule la question (un « oui » plus tard ne retient rien) ; « Korn avec un K » ;
   « retiens ça comme… » retient la dernière musique lancée ; un surnom d'app ; une phrase que Lia ne sait pas
   retenir reçoit une aide, pas une fausse promesse.
C. Se servir : « Mets … » avec un nom appris lance la musique sans le cerveau ; « comme … » lance un artiste
   proche ; « ouvre … » ouvre l'app apprise ; une phrase sans nom appris part au cerveau.
D. Oublier et lister : « qu'est-ce que tu as retenu ? », « oublie … », « oublie ça » juste après, et « oublie ça »
   sans leçon récente part au cerveau ; « oublie tout » demande confirmation.
E. « Ajoute Grégoire à ma liste de contacts autorisés » : réponse fixe du programme (pas à la voix), rien n'est écrit.
"""
import os
import stat
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import commun  # noqa: E402

sys.path.insert(0, str(commun.CHEF))


class Journal:
    def __init__(self):
        self.evenements = []

    def ecrire(self, type_, **champs):
        self.evenements.append({"type": type_, **champs})


class Resultat:
    def __init__(self, sorte, faits, phrase=""):
        self.sorte, self.faits, self.phrase = sorte, faits, phrase


class FausseBoite:
    def __init__(self):
        self.appels = []

    def executer(self, nom, args, tour=None):
        self.appels.append((nom, args))
        if nom == "musique":
            return Resultat("fait", {}, f"Je mets {args['recherche']}.")
        return Resultat("fait", {"app": "Calculatrice"})


class FausseMusique:
    dernier = None
    connus = {"korn": {"nom": "Korn", "adresse": "spotify:artist:korn", "artiste": "Korn"},
              "daft punk": {"nom": "Daft Punk", "adresse": "spotify:artist:daft", "artiste": "Daft Punk"}}

    def trouver_pour_lecon(self, nom):
        return self.connus.get(nom.lower()) or {"a_dire": f"Je ne trouve pas {nom} sur Spotify, alors je ne retiens rien."}


class FaussesApps:
    def connue(self, nom):
        return ("Calculatrice", "calculatrice") if "calculatrice" in nom.lower() else None


def main():
    import carnet as c

    dossier = Path(tempfile.mkdtemp(prefix="lia-carnet-essai-"))
    chemin = dossier / "carnet.json"
    journal = Journal()
    controles = []

    # A. Le fichier
    k = c.Carnet(journal, chemin)
    k.retenir("ma musique du matin", "musique", "Daft Punk", "spotify:artist:daft")
    relu = c.Carnet(journal, chemin)
    controles += [
        ("A. une leçon retenue se retrouve après relecture du fichier",
         (relu.trouver("Ma musique du matin") or (None, {}))[1].get("nom") == "Daft Punk"),
        ("A. elle se retrouve dans une phrase (« Mets ma musique du matin, s'il te plaît »)",
         bool(relu.dans("Mets ma musique du matin, s'il te plaît."))),
        ("A. pas dans une phrase qui n'en parle pas", relu.dans("Mets de la musique ce matin.") is None),
        ("A. le fichier est lisible par Alex seul", stat.S_IMODE(os.stat(chemin).st_mode) == 0o600),
        ("A. un nom trop court ou trop courant est refusé", k.retenir("ça", "musique", "X", "y") is None
         and k.retenir("la musique", "musique", "X", "y") is None),
    ]
    k.retenir("le son du soir", "musique", "Korn", "spotify:artist:korn")
    copie = dossier / "copies" / f"{time.strftime('%Y-%m-%d')}.json"
    controles.append(("A. une copie du jour est faite avant un changement", copie.exists()))
    k.oublier("son du soir")
    controles.append(("A. une leçon oubliée ne se retrouve plus", c.Carnet(journal, chemin).trouver("le son du soir") is None))

    # B. Apprendre
    k = c.Carnet(journal, dossier / "carnet-b.json")
    boite, musique = FausseBoite(), FausseMusique()
    a = c.Apprentissage(k, boite, journal, musique, FaussesApps())
    r = a.traiter("Retiens que ma musique du matin, c'est Daft Punk.", None)
    controles.append(("B. « Retiens que… » pose la question, sans rien retenir encore",
                      bool(r) and "Daft Punk" in r[0] and "Je retiens ?" in r[0] and not k.lecons))
    r = a.traiter("Oui.", None)
    controles.append(("B. après « oui », la leçon est retenue", r == ["C'est retenu."] and "musique du matin" in k.lecons))
    a.traiter("Retiens que le truc du soir, c'est Korn.", None)
    r = a.traiter("Non.", None)
    controles.append(("B. après « non », rien n'est retenu", "truc du soir" not in k.lecons and "ne retiens rien" in r[0]))
    a.traiter("Retiens que le truc du soir, c'est Korn.", None)
    autre = a.traiter("Il est quelle heure ?", None)
    plus_tard = a.traiter("Oui.", None)
    controles.append(("B. une autre phrase annule la question : le « oui » d'après ne retient rien",
                      autre is None and plus_tard in (None, ["Je t'écoute."]) and "truc du soir" not in k.lecons))
    # Un merci n'est pas un « oui » (vu par la session écran le 2026-12-03 : « OK, merci Ana. » recevait « Je t'écoute. »).
    mercis = ["OK, merci Ana.", "Parfait, merci.", "D'accord, merci.", "Ok merci."]
    pris = [p for p in mercis if a.traiter(p, None) is not None]
    import fin_echange
    controles.append(("B. « OK, merci Ana. », « Parfait, merci. » : le carnet ne répond plus « Je t'écoute. » ; la route des "
                      f"fins d'échange les prend ensuite (« Avec plaisir. »){' — encore pris : ' + str(pris) if pris else ''}",
                      not pris and all((fin_echange.lire(p.replace(" Ana", "")) or {}).get("famille") == "merci" for p in mercis)))
    controles.append(("B. un vrai « oui » ou « d'accord » dit seul reçoit toujours « Je t'écoute. », et « Non merci. » « D'accord. »",
                      a.traiter("Oui.", None) == ["Je t'écoute."] and a.traiter("D'accord.", None) == ["Je t'écoute."]
                      and a.traiter("Non merci.", None) == ["D'accord."]))
    a.traiter("Retiens que le truc du midi, c'est Korn.", None)
    r_merci = a.traiter("OK, merci.", None)
    controles.append(("B. à une question d'Ana, « OK, merci. » reste un oui : la leçon est retenue",
                      r_merci == ["C'est retenu."] and "truc du midi" in k.lecons))
    r = a.traiter("Retiens que corne, c'est Korn avec un K.", None)
    a.traiter("Oui.", None)
    controles.append(("B. « Korn avec un K » : la leçon vise Korn", k.lecons.get("corne", {}).get("cible") == "spotify:artist:korn"))
    r = a.traiter("Retiens que le machin, c'est Zzzyx.", None)
    controles.append(("B. un nom introuvable sur Spotify n'est pas retenu, et Lia le dit",
                      "ne retiens rien" in r[0] and "machin" not in k.lecons and a.question is None))
    r = a.traiter("Retiens ça comme mon son du soir.", None)
    controles.append(("B. « retiens ça comme… » sans musique lancée : Lia dit qu'il n'y a rien à retenir",
                      "rien lancé" in r[0] and "son du soir" not in k.lecons))
    musique.dernier = {"nom": "ZITTI E BUONI", "adresse": "spotify:track:zb", "artiste": "Måneskin"}
    r = a.traiter("Retiens ça comme mon son du soir.", None)
    a.traiter("Ouais.", None)
    controles.append(("B. « retiens ça comme… » retient la dernière musique lancée",
                      "Måneskin" in r[0] and k.lecons.get("son du soir", {}).get("cible") == "spotify:track:zb"))
    a.traiter("Retiens que la calculette de course, c'est Calculatrice.", None)
    a.traiter("Oui", None)
    controles.append(("B. un surnom d'app est retenu comme une app",
                      k.lecons.get("calculette de course", {}).get("sorte") == "app"))
    # L'écoute écrit parfois « Anna retient que… » pour « Ana, retiens que… » (essai_fond du 2026-12-02) : sans cela, la
    # phrase partait au cerveau, qui ouvrait Firefox et disait « c'est noté » sans rien retenir.
    r = a.traiter("Anna retient que mon navigateur c'est Calculatrice.", None)
    question_posee = bool(r) and "Je retiens ?" in r[0] and "navigateur" not in k.lecons
    a.traiter("Oui.", None)
    controles.append(("B. « Anna retient que mon navigateur c'est… » (mal écrit par l'écoute) : la question est posée, "
                      "puis retenu après « oui »", question_posee and k.lecons.get("navigateur", {}).get("sorte") == "app"))
    k.oublier("navigateur")
    r = a.traiter("Retiens que j'ai rendez-vous demain.", None)
    controles.append(("B. « Retiens que j'ai rendez-vous demain » : une aide, pas une fausse promesse",
                      r == [c.AIDE]))

    cas_nom = {"Dis-moi Anna, retiens que le truc, c'est Korn.": "retiens que le truc, c'est Korn.",
               "Oui, Ana.": "Oui.", "Mets ma musique du matin, Anna ?": "Mets ma musique du matin?",
               "Ana, qu'est-ce que tu as retenu ?": "qu'est-ce que tu as retenu ?", "Ana ?": "Ana ?",
               "Mets du Santana.": "Mets du Santana."}
    controles += [(f"B. son nom est retiré de « {dit} »", c.sans_nom(dit) == attendu) for dit, attendu in cas_nom.items()]
    a.traiter("Dis-moi Anna, retiens que le bidule, c'est Korn.", None)
    a.traiter("Oui, Ana.", None)
    controles.append(("B. « Dis-moi Anna, retiens que… » puis « Oui, Ana. » : la leçon est retenue", "bidule" in k.lecons))
    k.oublier("bidule")

    # C. Se servir
    boite.appels.clear()
    r = a.traiter("Mets ma musique du matin.", None)
    controles.append(("C. « Mets ma musique du matin » lance la musique sans le cerveau",
                      boite.appels == [("musique", {"action": "jouer_artiste", "recherche": "ma musique du matin"})] and bool(r)))
    boite.appels.clear()
    a.traiter("Mets un truc comme ma musique du matin.", None)
    controles.append(("C. « comme ma musique du matin » lance un artiste proche",
                      boite.appels[:1] == [("musique", {"action": "jouer_similaire", "recherche": "ma musique du matin"})]))
    boite.appels.clear()
    r = a.traiter("Ouvre la calculette de course.", None)
    controles.append(("C. « Ouvre la calculette de course » ouvre l'app apprise",
                      boite.appels == [("ouvrir_app", {"nom": "la calculette de course"})] and r == ["J'ouvre Calculatrice."]))
    boite.appels.clear()
    controles.append(("C. une phrase sans nom appris part au cerveau",
                      a.traiter("Mets du Måneskin.", None) is None and not boite.appels))
    controles.append(("C. un nom appris dit sans ordre simple part au cerveau",
                      a.traiter("J'adore ma musique du matin.", None) is None and not boite.appels))

    # D. Oublier et lister
    r = a.traiter("Qu'est-ce que tu as retenu ?", None)
    controles.append(("D. « Qu'est-ce que tu as retenu ? » : Lia dit ses leçons",
                      "musique du matin" in r[0] and "Daft Punk" in r[0] and "Korn" in r[0]))
    r = a.traiter("Oublie corne.", None)
    controles.append(("D. « Oublie corne » : la leçon est oubliée", "corne" not in k.lecons and "oublié" in r[0]))
    a.traiter("Mets ma musique du matin.", None)
    r = a.traiter("Oublie ça.", None)
    controles.append(("D. « Oublie ça » juste après s'en être servi : cette leçon est oubliée",
                      "musique du matin" not in k.lecons and bool(r)))
    controles.append(("D. « Oublie ça » sans leçon récente part au cerveau", a.traiter("Oublie ça.", None) is None))
    r = a.traiter("Oublie tout ce que tu as retenu.", None)
    encore = bool(k.lecons)
    a.traiter("Oui.", None)
    controles.append(("D. « Oublie tout » demande confirmation, puis oublie tout",
                      "toutes mes leçons" in r[0] and encore and not k.lecons))
    vide = c.Apprentissage(c.Carnet(journal, dossier / "vide.json"), boite, journal, musique, FaussesApps())
    controles.append(("D. carnet vide : « Je n'ai encore rien retenu »",
                      vide.traiter("Qu'as-tu retenu ?", None) == ["Je n'ai encore rien retenu."]))
    # E. La liste de contacts autorisés ne se change pas à la voix (essai d'Alex à la vraie voix, 2026-12-02 à 16 h 15)
    changer = ["Tu peux ajouter Grégoire dans ma liste de contacts autorisés ?", "Ajoute Marc à mes contacts autorisés.",
               "Ana, mets Grégoire dans la liste des contacts de confiance, s'il te plaît.",
               "Enlève Marc de ma liste de contacts.", "Est-ce que tu peux rajouter Élodie aux contacts autorisés ?"]
    autres = ["Envoie un message à Grégoire.", "Qui est dans ma liste de contacts autorisés ?",
              "J'ai ajouté Grégoire à mes contacts autorisés.", "Ajoute du lait à ma liste de courses.",
              "Grégoire n'est pas dans ma liste de contacts autorisés.", "Mets un minuteur de dix minutes."]
    rates = [p for p in changer if vide.traiter(p, None) != [c.CONTACTS_A_LA_MAIN]]
    pris = [p for p in autres if vide.traiter(p, None) == [c.CONTACTS_A_LA_MAIN]]
    controles += [
        (f"E. {len(changer)} demandes de changer la liste de contacts autorisés : réponse fixe, « pas à la voix »"
         + (f" — ratées : {rates}" if rates else ""), not rates),
        (f"E. {len(autres)} phrases voisines (envoyer, demander qui y est, raconter, une autre liste) ne sont pas prises"
         + (f" — prises : {pris}" if pris else ""), not pris),
        ("E. rien n'est écrit dans la liste, et le journal le note",
         any(e["type"] == "contacts_a_la_voix" and e.get("fait") is False for e in journal.evenements)),
    ]
    details = f"Dossier d'essai : {dossier}\nDernières phrases : {r}"
    return commun.ecrire_resultat("essai_carnet", controles, details)


if __name__ == "__main__":
    sys.exit(main())
