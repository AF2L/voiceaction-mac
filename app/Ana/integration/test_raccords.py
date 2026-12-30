"""Tests des raccords d'Ana dans VoiceAction (raccords.py), sans micro ni porte réels.
À lancer avec le Python d'Ana : ~/.local/share/echo-vocal/voix-pocket/bin/python -I -B app/Ana/integration/test_raccords.py"""
import sys
import tempfile
import threading
import time
import types
import unittest
from pathlib import Path

ICI = Path(__file__).resolve().parent
sys.path.insert(0, str(ICI))
import raccords  # noqa: E402


class FauxProcessus:
    def poll(self):
        return 1


def faux_reveil():
    class Reveil:
        def __init__(self):
            self._arret = threading.Event()
            self.actif = True
            self._processus = FauxProcessus()
            self.fin = None   # ce que fait la vraie lecture à la fin (couper, arrêter…)

        def _lire_micro(self):
            if self.fin:
                self.fin(self)
    return types.SimpleNamespace(Reveil=Reveil)


class MicroTests(unittest.TestCase):
    def poser(self):
        module, sorties, ecrits = faux_reveil(), [], []
        raccords.surveiller_micro(module, sortir=sorties.append, ecrire=ecrits.append)
        return module, sorties, ecrits

    def test_fin_imprevue_arrete_ana_et_dit_pourquoi(self):
        module, sorties, ecrits = self.poser()
        module.Reveil()._lire_micro()
        self.assertEqual(sorties, [raccords.CODE_MICRO])
        self.assertTrue(ecrits and ecrits[0].startswith("MicroError:"))

    def test_micro_coupe_par_alex_reste_normal(self):
        module, sorties, _ = self.poser()
        r = module.Reveil()

        def couper(self):   # comme reveil.couper() : actif faux, processus rendu
            self.actif, self._processus = False, None
        r.fin = couper
        r._lire_micro()
        self.assertEqual(sorties, [])

    def test_ana_qui_s_arrete_reste_normal(self):
        module, sorties, _ = self.poser()
        r = module.Reveil()
        r._arret.set()
        r._lire_micro()
        self.assertEqual(sorties, [])

    def test_micro_rallume_entre_temps_reste_normal(self):
        module, sorties, _ = self.poser()
        r = module.Reveil()
        r.fin = lambda self: setattr(self, "_processus", FauxProcessus())   # un nouveau micro a été ouvert
        r._lire_micro()
        self.assertEqual(sorties, [])


class PorteTests(unittest.TestCase):
    def module(self):
        class PorteVoiceAction:
            def __init__(self, serveur=Path("/Documents/server.py"), prise=None):
                self.serveur, self.prise = serveur, prise
        return types.SimpleNamespace(PorteVoiceAction=PorteVoiceAction, SERVEUR=Path("/Documents/server.py"))

    def test_la_porte_prend_le_programme_de_l_app(self):
        m = self.module()
        serveur = Path(tempfile.mkdtemp()) / "server.py"
        serveur.write_text("# porte")
        self.assertTrue(raccords.porte_de_l_app(m, serveur))
        porte = m.PorteVoiceAction()
        self.assertEqual(porte.serveur, serveur)
        self.assertIsNone(porte.prise)
        self.assertEqual(m.SERVEUR, serveur)

    def test_sans_programme_dans_l_app_rien_ne_change(self):
        m = self.module()
        self.assertFalse(raccords.porte_de_l_app(m, Path("/nulle/part/server.py")))
        self.assertEqual(m.PorteVoiceAction().serveur, Path("/Documents/server.py"))


class RefusTests(unittest.TestCase):
    def test_un_dictionnaire_devient_la_phrase_de_voiceaction(self):
        brut = {"envoye": False, "erreur": "{'code': 'expired_session'…", "a_dire": str({"code": "expired_session", "message": "La session a changé."})}
        r = raccords.phrase_lisible(brut)
        self.assertEqual(r["a_dire"], "VoiceAction a refusé : La session a changé. Rien n'est parti ; le message est prêt dans WhatsApp.")
        self.assertNotIn("{", r["a_dire"])

    def test_une_vraie_phrase_ne_change_pas(self):
        bon = {"envoye": False, "a_dire": "VoiceAction n'a pas le droit d'envoyer."}
        self.assertEqual(raccords.phrase_lisible(bon), bon)
        self.assertEqual(raccords.phrase_lisible({"envoye": True}), {"envoye": True})

    def test_l_envoi_d_ana_est_enveloppe(self):
        class Boite:
            def _cliquer_par_voiceaction(self, destinataire, texte):
                return {"envoye": False, "a_dire": str({"code": "x", "message": "Refus d'essai."})}
        module = types.SimpleNamespace(Boite=Boite)
        raccords.refus_lisibles(module)
        self.assertTrue(Boite()._cliquer_par_voiceaction("Personne Fictive", "Salut")["a_dire"].startswith("VoiceAction a refusé : Refus d'essai."))


class PreuveDEnvoiTests(unittest.TestCase):
    """09/12, premier vrai envoi : VoiceAction a prouvé l'envoi, Ana disait « je ne vois pas ton message »."""
    @staticmethod
    def reponse(effet="message_sent", etat="completed", humain=False):
        return {"state": etat, "requires_human": humain, "sequence": {"state": etat, "receipts": [
            {"index": 0, "title": "WhatsApp : activer Envoyer", "proof": {"summary": "…", "facts": {"effect": effet}}}]}}

    def monter(self, reponse_act, resultat_ana):
        class Porte:
            def appeler(self, nom, arguments=None):
                return (reponse_act if nom == "voiceaction_act" else {"entries": []}), False

        class Boite:
            def _cliquer_par_voiceaction(self, destinataire, texte):
                porte = Porte()
                porte.appeler("voiceaction_scene", {})
                porte.appeler("voiceaction_act", {})
                return dict(resultat_ana)
        raccords.preuve_d_envoi(types.SimpleNamespace(Boite=Boite), types.SimpleNamespace(PorteVoiceAction=Porte))
        return Boite()._cliquer_par_voiceaction("Personne Fictive", "Salut")

    PAS_VU = {"envoye": False, "erreur": "clic fait, envoi pas vu", "a_dire": "je ne vois pas encore ton message"}

    def test_preuve_de_voiceaction_vaut_envoye(self):
        self.assertTrue(self.monter(self.reponse(), self.PAS_VU)["envoye"])

    def test_sans_preuve_ana_garde_son_doute(self):
        self.assertEqual(self.monter(self.reponse(effet="ui_changed"), self.PAS_VU), self.PAS_VU)
        self.assertEqual(self.monter(self.reponse(etat="failed"), self.PAS_VU), self.PAS_VU)
        self.assertEqual(self.monter(self.reponse(humain=True), self.PAS_VU), self.PAS_VU)

    def test_un_refus_reste_un_refus(self):
        refus = {"envoye": False, "erreur": "VoiceAction a refusé", "a_dire": "VoiceAction a refusé d'envoyer."}
        self.assertEqual(self.monter(self.reponse(), refus), refus)

    def test_la_preuve_d_un_autre_envoi_ne_compte_pas(self):
        # une réponse retenue HORS d'un envoi (avant) ne sert pas au suivant
        self.assertEqual(raccords.envoi_prouve([]), False)
        self.assertIsNone(getattr(raccords._vu, "reponses", None))


class MenuDuMicroTests(unittest.TestCase):
    def test_la_phrase_nomme_le_menu_de_voiceaction(self):
        class Carnet:
            def _micro(self, entendu):
                return ["Je coupe mon micro. Pour le rallumer, passe par le menu de la silhouette."]
        raccords.menu_du_micro(types.SimpleNamespace(Carnet=Carnet))
        dit = Carnet()._micro("coupe le micro")[0]
        self.assertNotIn("silhouette", dit)
        self.assertIn("icône de VoiceAction", dit)

    def test_rien_ne_change_si_ce_n_est_pas_pour_le_micro(self):
        class Carnet:
            def _micro(self, entendu):
                return None
        raccords.menu_du_micro(types.SimpleNamespace(Carnet=Carnet))
        self.assertIsNone(Carnet()._micro("bonjour"))


class MacSurLeMacTests(unittest.TestCase):
    """09/12, répétition de la démo : Claude proposé pour « clique sur le mail entretien développeur », « ferme Spotify » sans outil."""
    def test_claude_seulement_s_il_est_nomme(self):
        m = types.SimpleNamespace(_plat=lambda p: str(p).lower())
        raccords.claude_si_nomme(m)
        self.assertFalse(m.parle_de_claude("Clique sur le mail entretien développeur."))
        self.assertFalse(m.parle_de_claude("Dans le groupe, va sur le site lemonde.fr."))
        self.assertTrue(m.parle_de_claude("Demande à Claude de corriger le site."))

    def monter_boite(self, horloge):
        import re
        class R:
            def __init__(self, sorte): self.sorte = sorte
        class Boite:
            def executer(self, nom, args, tour=None): return R(args.get("sorte", "fait"))
            def schemas(self, sans_repondre=False, entendu=None): return entendu
        m = types.SimpleNamespace(Boite=Boite, MOTS_APPS=re.compile(r"\b(chrome|ouvr\w*)\b"))
        m.parle_d_une_app = lambda p: bool(m.MOTS_APPS.search(str(p).lower()))
        raccords.app_du_moment(m, horloge=horloge)
        return m, Boite()

    def test_la_phrase_suivante_garde_l_app_du_geste(self):
        maintenant = [1000.0]
        m, b = self.monter_boite(lambda: maintenant[0])
        phrase = "Celui d’entretien développeur, s’il te plaît."
        self.assertEqual(b.schemas(True, phrase), phrase)                       # aucune app avant
        b.executer("agir_dans_une_app", {"app": "chrome"})
        self.assertEqual(b.schemas(True, phrase), phrase + " (dans chrome)")    # l'app du moment
        self.assertEqual(b.schemas(True, "Ouvre WhatsApp"), "Ouvre WhatsApp")   # une phrase qui nomme déjà une app
        maintenant[0] += raccords.APP_RECENTE + 1
        self.assertEqual(b.schemas(True, phrase), phrase)                       # trop ancien

    def test_sans_app_nommee_le_geste_va_a_l_app_du_moment(self):
        vus = []
        class R:
            sorte = "fait"
        class Boite:
            def executer(self, nom, args, tour=None): vus.append(dict(args)); return R()
            def schemas(self, sans_repondre=False, entendu=None): return entendu
        import re
        m = types.SimpleNamespace(Boite=Boite, MOTS_APPS=re.compile(r"\b(chrome)\b"), parle_d_une_app=lambda p: False)
        raccords.app_du_moment(m, horloge=lambda: 5.0)
        b = Boite()
        b.executer("ouvrir_app", {"nom": "Google Chrome"})
        b.executer("agir_dans_une_app", {"app": "firefox", "phrase": "Clique sur le mail entretien développeur."})
        self.assertEqual(vus[-1]["app"], "chrome")                                   # le cerveau disait firefox
        b.executer("agir_dans_une_app", {"app": "confier_a_claude", "phrase": "Ouvre le mail entretien développeur."})
        self.assertEqual(vus[-1]["app"], "chrome")
        b.executer("agir_dans_une_app", {"app": "whatsapp", "phrase": "Dans WhatsApp, cherche Grégoire."})
        self.assertEqual(vus[-1]["app"], "whatsapp")                                 # app nommée : son choix reste

    def test_un_geste_rate_ne_devient_pas_l_app_du_moment(self):
        m, b = self.monter_boite(lambda: 0.0)
        b.executer("agir_dans_une_app", {"app": "chrome", "sorte": "panne"})
        self.assertEqual(b.schemas(True, "le mail"), "le mail")

    def test_fermer_et_cliquer_sont_des_demandes_d_app(self):
        m, _ = self.monter_boite(lambda: 0.0)
        for p in ("ferme spotify", "quitte whatsapp", "clique sur le mail", "ferme l'onglet"):
            self.assertTrue(m.parle_d_une_app(p), p)
        self.assertFalse(m.parle_d_une_app("quelle heure est-il"))


class FermerUneAppTests(unittest.TestCase):
    class Journal:
        def __init__(self): self.lignes = []
        def ecrire(self, type_, **k): self.lignes.append((type_, k))

    def apps(self, ident="com.spotify.client", ouverte=True, resiste=False):
        test = self
        class Apps:
            journal = test.Journal()
            etat = {"ouverte": ouverte}
            def trouver(self, nom): return None if nom == "Inconnue" else ("Spotify", ident, "/Applications/Spotify.app")
            def _ouverte(self, i, c): return self.etat["ouverte"]
        a = Apps()
        self.quittees = []
        def quitter(i):
            self.quittees.append(i)
            if not resiste: a.etat["ouverte"] = False
        return a, quitter

    def fermer(self, apps, quitter, nom="Spotify"):
        return raccords.fermer(apps, {"nom": nom}, quitter=quitter, attente=0.2, dormir=lambda s: None,
                               interdites=lambda: ({"com.apple.terminal"}, ("com.apple.systempreferences",)))

    def test_ferme_spotify(self):
        a, q = self.apps()
        r = self.fermer(a, q)
        self.assertTrue(r.get("fermee")); self.assertEqual(self.quittees, ["com.spotify.client"])
        self.assertEqual(r["phrase_faite"], "J'ai fermé Spotify.")

    def test_jamais_une_app_interdite_ni_voiceaction(self):
        for ident in ("com.apple.Terminal", "com.apple.systempreferences.x", "io.github.af2l.voiceaction", "io.github.af2l.voiceaction.ana"):
            a, q = self.apps(ident=ident)
            r = self.fermer(a, q)
            self.assertIn("jamais", r["a_dire"]); self.assertEqual(self.quittees, [], ident)

    def test_deja_fermee_ou_introuvable(self):
        a, q = self.apps(ouverte=False)
        self.assertTrue(self.fermer(a, q).get("deja_fermee")); self.assertEqual(self.quittees, [])
        a, q = self.apps()
        self.assertIn("Je ne trouve pas", self.fermer(a, q, nom="Inconnue")["a_dire"])

    def test_une_app_qui_reste_ouverte_le_dit(self):
        a, q = self.apps(resiste=True)
        r = self.fermer(a, q)
        self.assertFalse(r.get("fermee")); self.assertIn("ne s'est pas fermée", r["a_dire"])

    def test_l_outil_est_ajoute_a_la_boite_et_aux_outils_d_apps(self):
        class Outil:
            def __init__(self, nom, description, proprietes, requis, faire=None, **k): self.nom, self.faire = nom, faire
        class Boite:
            def __init__(self): self.journal, self.outils, self.carnet = FermerUneAppTests.Journal(), {}, None
        a, q = self.apps()
        m = types.SimpleNamespace(Boite=Boite, Outil=Outil, OUTILS_APPS=("ouvrir_app", "agir_dans_une_app"))
        raccords.fermer_les_apps(m, types.SimpleNamespace(Apps=lambda journal, carnet: a), quitter=q, attente=0.2,
                                 dormir=lambda s: None, interdites=lambda: (set(), ()))
        b = Boite()
        self.assertIn("fermer_app", b.outils); self.assertIn("fermer_app", m.OUTILS_APPS)
        self.assertTrue(b.outils["fermer_app"].faire({"nom": "Spotify"})["fermee"])

    def test_les_interdits_viennent_des_garde_fous_de_voiceaction(self):
        import json, tempfile
        f = Path(tempfile.mkdtemp()) / "garde-fous.json"
        f.write_text(json.dumps({"apps_jamais_pilotees_socle": ["com.apple.Terminal"], "prefixes_jamais_pilotes_socle": ["com.apple.systempreferences"]}))
        idents, prefixes = raccords.apps_interdites(f)
        self.assertIn("io.github.af2l.voiceaction", idents)
        self.assertEqual(prefixes, ("com.apple.systempreferences",))
        self.assertIn("com.apple.terminal", idents)   # comparés en minuscules
        # liste illisible, absente ou vide : Ana ne ferme rien (la garde reste fermée)
        self.assertIsNone(raccords.apps_interdites(f.parent / "absent.json"))
        (f.parent / "vide.json").write_text("{}")
        self.assertIsNone(raccords.apps_interdites(f.parent / "vide.json"))

    def test_sans_liste_lisible_rien_n_est_ferme(self):
        a, q = self.apps()
        r = raccords.fermer(a, {"nom": "Spotify"}, quitter=q, attente=0.2, dormir=lambda s: None, interdites=lambda: None)
        self.assertEqual(self.quittees, []); self.assertIn("liste des apps protégées", r["a_dire"])

    def test_majuscules_ignorees(self):
        a, q = self.apps(ident="COM.APPLE.TERMINAL")
        self.assertIn("jamais", self.fermer(a, q)["a_dire"]); self.assertEqual(self.quittees, [])


class EntreeTexteTests(unittest.TestCase):
    """09/12 : la phrase écrite prend le chemin de la voix transcrite, sur le VRAI module d'écoute d'Ana."""
    def reveil_frais(self):
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("reveil_frais", ICI.parent / "chef" / "reveil.py")
        r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
        raccords.entree_texte(r, demarrer=False)
        demandes, entendus = [], []
        def transcrire(chemin):
            entendus.append(chemin); return "bruit de la pièce"
        ecoute = r.Reveil(transcrire, lambda texte, fin: demandes.append(texte), journal=None)
        return ecoute, demandes, entendus

    def test_une_phrase_avec_son_nom_devient_la_demande(self):
        ecoute, demandes, entendus = self.reveil_frais()
        self.assertTrue(raccords.dire_texte(ecoute, "Ana, quelle heure est-il ?", attente=5))
        self.assertEqual(demandes, ["Quelle heure est-il ?"])        # comme la voix : le nom retiré par Ana elle-même
        self.assertEqual(entendus, [])                               # la vraie transcription n'a pas tourné
        ecoute.arreter()

    def test_sans_son_nom_rien_ne_part_comme_a_la_voix(self):
        ecoute, demandes, _ = self.reveil_frais()
        raccords.dire_texte(ecoute, "Ferme Spotify.", attente=5)
        self.assertEqual(demandes, [])
        ecoute.arreter()

    def test_un_texte_ne_repond_jamais_a_une_question(self):
        """Revue de sécurité du 09/12 : seule la voix d'Alex répond « oui » à Ana."""
        class Apprentissage:
            def __init__(self): self.question = None
            def poser(self, *a, **k): self.question = {"fin": time.time() + 30}
        raccords._questions.clear()
        raccords.questions_a_la_voix(types.SimpleNamespace(Apprentissage=Apprentissage))
        a = Apprentissage()
        self.assertIsNone(raccords.refus_du_texte("Ana, ouvre Chrome."))
        for oui in ("Ana, oui.", "oui", "Ana, vas-y !", "D'accord.", "Envoie-le.", "Ana, c'est bon.", "OK", "Valide."):
            self.assertIsNotNone(raccords.refus_du_texte(oui), oui)
        a.poser()
        self.assertIn("seule ta voix", raccords.refus_du_texte("Ana, ouvre Chrome."))   # une question attend : tout est refusé
        a.question = {"fin": time.time() - 1}
        self.assertIsNone(raccords.refus_du_texte("Ana, ouvre Chrome."))                 # question expirée
        raccords._questions.clear()

    def test_dans_un_tour_de_texte_aucun_accord_n_est_pris(self):
        """La garde dans le tour (2e revue de sécurité) : sur le VRAI module d'écoute, une phrase écrite n'accepte rien,
        même si elle passe la première garde ; la même phrase dite à la voix l'accepte (rien n'est cassé)."""
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("reveil_garde", ICI.parent / "chef" / "reveil.py")
        r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
        acceptes, confies = [], []
        class Apprentissage:
            journal = None
            def __init__(self): self.question = None
            def poser(self): self.question = {"fin": time.time() + 60, "quoi": "confier"}
            def _repondre(self, entendu):
                q, self.question = self.question, None
                if q: acceptes.append(entendu); return ["C'est parti."]
                return None
        class Travaux:
            def __init__(self): self.proposition = None
            def confier_a_la_voix(self, args): confies.append(args); return {"lance": True}
            def _oui_a_la_voix(self, jeton): confies.append(jeton); return "C'est parti."
        carnet = types.SimpleNamespace(Apprentissage=Apprentissage, OUI=__import__("re").compile(r"^\W*(oui)\b"))
        travaux_mod = types.SimpleNamespace(Travaux=Travaux, OUI_DELAI=120)
        raccords.entree_texte(r, demarrer=False)
        raccords.tours_texte_sans_accord(r, carnet, travaux_mod)
        a, w = Apprentissage(), Travaux()
        def sur_demande(texte, fin):   # comme lia.py : la réponse à une question passe par le carnet, puis par Claude
            if a._repondre(texte) is None:
                w.confier_a_la_voix({"tache": texte}); w._oui_a_la_voix("j")
        ecoute = r.Reveil(lambda c: "Ana, oui.", sur_demande, journal=None)
        a.poser()
        raccords.dire_texte(ecoute, "Ana, oui.", attente=5)           # par écrit : rien n'est accepté ni confié
        self.assertEqual(acceptes, []); self.assertEqual(confies, []); self.assertIsNone(a.question)
        a.poser()
        ecoute.file.put((b"\0\0" * 800, time.monotonic(), None, {}))  # la même phrase à la voix (son transcrit)
        ecoute.file.join()
        self.assertEqual(acceptes, ["Oui."])                          # la voix, elle, répond
        self.assertFalse(raccords.par_texte())
        ecoute.arreter(); raccords._travaux.clear()

    def test_proposition_a_claude_compte_comme_une_question(self):
        class W:
            proposition = {"depuis": time.time()}
        raccords._modules["claude_travaux"] = types.SimpleNamespace(OUI_DELAI=120)
        raccords._travaux.append(W())
        self.assertIsNotNone(raccords.refus_du_texte("Ana, ouvre Chrome."))
        raccords._travaux.clear()
        self.assertIsNone(raccords.refus_du_texte("Ana, ouvre Chrome."))

    def test_le_vrai_carnet_et_la_vraie_boite_pour_les_ordres_directs(self):
        import importlib.util, inspect
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("carnet_ordres", ICI.parent / "chef" / "carnet.py")
        c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
        classes = [k for k in vars(c).values() if isinstance(k, type) and "traiter" in vars(k) and "poser" in vars(k)]
        self.assertEqual(len(classes), 1)
        self.assertIn("self.boite.executer(", inspect.getsource(classes[0]._servir))     # le carnet a bien sa boîte
        spec = importlib.util.spec_from_file_location("outils_ordres", ICI.parent / "chef" / "outils.py")
        o = importlib.util.module_from_spec(spec); spec.loader.exec_module(o)
        self.assertEqual(list(inspect.signature(o.Boite.executer).parameters)[:4], ["self", "nom", "args", "tour"])
        self.assertTrue({"musique", "agir_dans_une_app"} <= {x.nom for x in o.catalogue(types.SimpleNamespace(lancer=None))})
        self.assertIn("MUSIQUE_NOMMEE", vars(o))
        spec = importlib.util.spec_from_file_location("voiceaction_ordres", ICI.parent / "chef" / "voiceaction.py")
        sys.path.insert(0, str(ICI.parent / "outils" / "voiceaction"))
        v = importlib.util.module_from_spec(spec); spec.loader.exec_module(v)
        bras = [k for k in vars(v).values() if isinstance(k, type) and "faire" in vars(k) and "_boucle" in vars(k)]
        self.assertEqual(len(bras), 1)
        self.assertIn(raccords.VERIFIE_TOI, inspect.getsource(bras[0].faire))
        musique = next(x for x in o.catalogue(types.SimpleNamespace(lancer=None)) if x.nom == "musique")
        self.assertTrue(set(musique.proprietes["action"]["enum"]) >= {"pause", "reprendre", "suivant", "precedent", "volume_plus", "volume_moins", "quoi"})

    def test_les_vrais_modules_ont_ce_que_la_garde_touche(self):
        import importlib.util, inspect
        sys.path.insert(0, str(ICI.parent / "chef"))
        for nom, methode in (("carnet", "_repondre"), ("claude_travaux", "confier_a_la_voix"), ("claude_travaux", "_oui_a_la_voix")):
            spec = importlib.util.spec_from_file_location(nom + "_garde", ICI.parent / "chef" / f"{nom}.py")
            m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
            classes = [k for k in vars(m).values() if isinstance(k, type) and methode in vars(k)]
            self.assertEqual(len(classes), 1, f"{nom}.{methode}")
        self.assertIn("self.proposition", inspect.getsource(classes[0].confier_a_la_voix))
        spec = importlib.util.spec_from_file_location("reveil_g2", ICI.parent / "chef" / "reveil.py")
        r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
        self.assertIn("self.sur_demande(", inspect.getsource(r.Reveil._une_phrase))   # la demande part DANS _une_phrase

    def test_le_vrai_carnet_a_la_classe_qui_pose_les_questions(self):
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("carnet_frais", ICI.parent / "chef" / "carnet.py")
        c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
        classes = [k for k in vars(c).values() if isinstance(k, type) and "poser" in vars(k)]
        self.assertEqual(len(classes), 1)
        import inspect
        self.assertIn("self.question = {", inspect.getsource(classes[0].poser))
        self.assertIn('"fin"', inspect.getsource(classes[0].poser))

    def test_la_porte_jeton_interrupteur(self):
        import json, tempfile, urllib.request, urllib.error
        dossier = Path(tempfile.mkdtemp())
        ecoute, demandes, _ = self.reveil_frais()
        raccords._reveil["instance"] = ecoute
        pret = threading.Event(); serveurs = []
        threading.Thread(target=raccords.servir_texte, args=(dossier, 0, lambda s: (serveurs.append(s), pret.set())), daemon=True).start()
        pret.wait(5)
        port = serveurs[0].server_address[1]
        jeton = (dossier / "jeton").read_text().strip()
        self.assertEqual(oct((dossier / "jeton").stat().st_mode & 0o777), "0o600")
        def poster(j):
            req = urllib.request.Request(f"http://127.0.0.1:{port}/dire", data=json.dumps({"texte": "Ana, ouvre Chrome."}).encode(),
                                         headers={"X-Ana-Texte": j}, method="POST")
            try:
                with urllib.request.urlopen(req, timeout=10) as r: return r.status, json.loads(r.read())
            except urllib.error.HTTPError as e: return e.code, None
        self.assertEqual(poster("faux")[0], 403)
        self.assertEqual(poster(jeton)[0], 403)                      # interrupteur éteint : refusé
        (dossier / "actif").write_text("")
        def poster_texte(texte):
            req = urllib.request.Request(f"http://127.0.0.1:{port}/dire", data=json.dumps({"texte": texte}).encode(),
                                         headers={"X-Ana-Texte": jeton}, method="POST")
            try:
                with urllib.request.urlopen(req, timeout=10) as r: return r.status
            except urllib.error.HTTPError as e: return e.code
        self.assertEqual(poster_texte("Ana, oui."), 409)             # jamais une acceptation par écrit
        self.assertEqual(demandes, [])
        code, corps = poster(jeton)
        self.assertEqual(code, 200); self.assertTrue(corps["fini"])
        self.assertEqual(demandes, ["Ouvre Chrome."])
        serveurs[0].shutdown(); ecoute.arreter()


class OrdresDirectsTests(unittest.TestCase):
    """09/12, banc réel : le petit cerveau disait « Musique en pause. » sans faire le geste. Les ordres simples passent
    par le programme ; tout le reste (et jamais un envoi) reste au cerveau."""
    def test_le_routage(self):
        attendus = {
            "Arrête la musique.": ("musique", {"action": "pause"}), "Mets en pause.": ("musique", {"action": "pause"}),
            "Remets la musique.": ("musique", {"action": "reprendre"}), "Chanson suivante.": ("musique", {"action": "suivant"}),
            "Monte le son.": ("musique", {"action": "volume_plus"}), "C'est quoi cette chanson ?": ("musique", {"action": "quoi"}),
            "Quitte Spotify.": ("fermer_app", {"nom": "spotify"}), "Ferme la calculatrice.": ("fermer_app", {"nom": "calculatrice"}),
            "Ouvre lemonde.fr dans Chrome.": ("agir_dans_une_app", {"app": "chrome"}),
            "Dans WhatsApp, cherche Grégoire.": ("agir_dans_une_app", {"app": "whatsapp"}),
            "Dans Google Chrome, reviens en arrière.": ("agir_dans_une_app", {"app": "chrome"}),
            "Dans Google Chrome, va sur le site le monde point fr.": ("agir_dans_une_app", {"app": "chrome"}),
            "Ouvre un nouvel onglet dans Google Chrome.": ("agir_dans_une_app", {"app": "chrome"}),
            "Dans WhatsApp, ouvre la discussion avec Grégoire.": ("agir_dans_une_app", {"app": "whatsapp"}),
            "Dans Google Chrome, ouvre Gmail.": ("agir_dans_une_app", {"app": "chrome"}),
        }
        for phrase, ordre in attendus.items():
            self.assertEqual(raccords.ordre_direct(phrase), ordre, phrase)
        for phrase in ("Envoie un message à Grégoire sur WhatsApp : salut", "Dans WhatsApp, écris à Grégoire",
                       "Appelle Grégoire sur WhatsApp", "Dis à Claude dans Chrome de faire un site", "Ouvre Google Chrome.",
                       "Mets du Stromae.", "Quelle heure est-il ?", "Coupe le micro.", "Ferme l'onglet.",
                       "Ferme Spotify et Chrome", "Supprime le mail dans Chrome", "Paie la facture dans Chrome",
                       # revue de sécurité : un clic, une frappe, une validation ne prennent jamais le raccourci
                       "Dans Chrome, clique sur Valider", "Dans WhatsApp, clique sur le bouton vert", "Dans Chrome, tape mon code",
                       "Dans Chrome, appuie sur Entrée", "Dans WhatsApp, confirme", "Dans Chrome, coche la case",
                       "Dans Chrome, cherche ; clique sur Commander"):
            self.assertIsNone(raccords.ordre_direct(phrase), phrase)

    def test_le_carnet_fait_le_geste_avant_le_cerveau(self):
        faits = []
        class R:
            def __init__(self, faits): self.sorte, self.faits, self.phrase = "fait", faits, ""
        class Boite:
            outils = {"musique": 1, "fermer_app": 1, "agir_dans_une_app": 1}
            def executer(self, nom, args, tour=None):
                faits.append((nom, args, tour))
                return R({"action": args.get("action"), "etat": "paused"} if nom == "musique" else {"phrase_faite": "J'ai fermé Spotify."})
        class Apprentissage:
            journal = None
            def __init__(self): self.boite = Boite()
            def poser(self): pass
            def traiter(self, entendu, tour): return ["Une leçon."] if entendu == "leçon" else None
        raccords.ordres_directs(types.SimpleNamespace(Apprentissage=Apprentissage))
        a = Apprentissage()
        self.assertEqual(a.traiter("Arrête la musique.", "tour"), ["Musique en pause."])
        self.assertEqual(faits[-1], ("musique", {"action": "pause"}, "tour"))
        self.assertEqual(a.traiter("Quitte Spotify.", "tour"), ["J'ai fermé Spotify."])
        self.assertEqual(a.traiter("leçon", "tour"), ["Une leçon."])          # le carnet d'Ana passe d'abord
        self.assertIsNone(a.traiter("Mets du Stromae.", "tour"))            # au cerveau
        self.assertEqual(len(faits), 2)

    def test_un_echec_se_dit(self):
        class R:
            sorte, faits, phrase = "panne", {"erreur": "x", "a_dire": "VoiceAction n'a pas pu."}, ""
        self.assertEqual(raccords.phrase_du_resultat("agir_dans_une_app", R()), "VoiceAction n'a pas pu.")


class RefusNetsTests(unittest.TestCase):
    def test_le_refus_de_voiceaction_est_dit_tel_quel(self):
        class Journal:
            evenements = [{"type": "voiceaction_pause_annulee", "etat": "failed",
                           "erreur": "Il n'y a pas de page précédente dans cet onglet : je ne suis pas revenue en arrière."}]
        class Bras:
            journal = Journal()
            def _boucle(self): pass
            def faire(self, args): return {"erreur": "pause humaine annulée", "a_dire": "VoiceAction voulait que tu vérifies sur le Mac, alors j'ai annulé."}
        import re
        o = types.SimpleNamespace(MUSIQUE_NOMMEE=re.compile(r"\b(musique\w*|spotify)\b"))
        raccords.refus_nets(types.SimpleNamespace(AgirDansApp=Bras), o)
        self.assertTrue(Bras().faire({})["a_dire"].startswith("Il n'y a pas de page précédente"))
        Bras.journal.evenements = [{"type": "voiceaction_pause_annulee", "etat": "requiresReview", "erreur": "incertain"}]
        self.assertIn("vérifies", Bras().faire({})["a_dire"])          # un vrai doute reste un doute
        self.assertTrue(o.MUSIQUE_NOMMEE.search("qui chante") and o.MUSIQUE_NOMMEE.search("c'est quel artiste"))


class PlafondTests(unittest.TestCase):
    def test_120_par_heure_sur_le_vrai_reglage_d_ana(self):
        import importlib.util, inspect
        spec = importlib.util.spec_from_file_location("reglages_plafond", ICI.parent / "chef" / "reglages.py")
        r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
        self.assertEqual(r.PLAFOND_ACTIONS_PAR_HEURE, 30)          # le réglage d'Ana, inchangé dans sa copie
        raccords.plafond(r)
        self.assertEqual(r.PLAFOND_ACTIONS_PAR_HEURE, 120)
        self.assertEqual(r.LATENCE_SORTIE, 0.1)
        raccords.latence_sortie(r)
        self.assertEqual(r.LATENCE_SORTIE, 0.4)
        self.assertIn("reglages.LATENCE_SORTIE", (ICI / "voix_partagee.py").read_text(encoding="utf-8"))   # lu à chaque phrase
        source = (ICI.parent / "chef" / "outils.py").read_text(encoding="utf-8")
        self.assertIn("reglages.PLAFOND_ACTIONS_PAR_HEURE", source)  # lu au moment de l'action : le raccord compte


class CerveauChoisiTests(unittest.TestCase):
    def test_le_fichier_choisit_le_cerveau_sinon_rien_ne_change(self):
        import importlib.util, json
        spec = importlib.util.spec_from_file_location("reglages_cerveau", ICI.parent / "chef" / "reglages.py")
        r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
        dossier = Path(tempfile.mkdtemp()); avant = r.CERVEAU_MODELE; dits = []
        self.assertEqual(raccords.cerveau_choisi(r, dossier / "absent.json", dits.append), avant)
        modele = dossier / "Qwen3.5-35B-A3B-Q4_K_M.gguf"; modele.write_bytes(b"GGUF")
        choix = dossier / "ana-cerveau.json"
        choix.write_text(json.dumps({"modele": str(dossier / "manque.gguf")}))
        self.assertEqual(raccords.cerveau_choisi(r, choix, dits.append), avant)          # fichier introuvable : inchangé
        choix.write_text("pas du json")
        self.assertEqual(raccords.cerveau_choisi(r, choix, dits.append), avant)
        choix.write_text(json.dumps({"modele": str(modele)}))
        self.assertEqual(raccords.cerveau_choisi(r, choix, dits.append), modele)
        self.assertEqual(r.CERVEAU_MODELE, modele)
        self.assertIn("str(reglages.CERVEAU_MODELE)", (ICI.parent / "chef" / "services.py").read_text(encoding="utf-8"))


class MicroDuMacTests(unittest.TestCase):
    """10/12, Alex : le micro doit s'adapter à l'ordinateur et au micro qu'il trouve."""
    def choisir(self, noms, defaut, reglage="Micro MacBook Air"):
        r = types.SimpleNamespace(MICRO=reglage)
        return raccords.micro_du_mac(r, lambda: noms, lambda t: None, lambda: defaut)

    def test_le_micro_choisi_par_le_mac_quel_que_soit_son_nom(self):
        self.assertEqual(self.choisir(["MacBook Pro Microphone", "Microsoft Teams Audio"], "MacBook Pro Microphone"), "MacBook Pro Microphone")
        self.assertEqual(self.choisir(["Micro MacBook Air", "Jabra Evolve 65"], "Jabra Evolve 65"), "Jabra Evolve 65")   # un casque choisi
        self.assertEqual(self.choisir(["MacBook Pro-Mikrofon"], "MacBook Pro-Mikrofon"), "MacBook Pro-Mikrofon")       # autre langue

    def test_un_micro_virtuel_choisi_par_le_mac_est_ecarte(self):
        self.assertEqual(self.choisir(["Microsoft Teams Audio", "Micro MacBook Pro"], "Microsoft Teams Audio"), "Micro MacBook Pro")

    def test_sans_choix_lisible_le_reglage_puis_le_micro_integre(self):
        self.assertEqual(self.choisir(["Micro MacBook Air", "Microsoft Teams Audio"], None), "Micro MacBook Air")
        self.assertEqual(self.choisir(["ZoomAudioDevice", "Micro MacBook Pro"], None), "Micro MacBook Pro")
        self.assertEqual(self.choisir(["Microsoft Teams Audio"], None), "Micro MacBook Air")    # rien de sûr : inchangé

    def test_la_vraie_liste_et_le_vrai_choix_de_ce_mac(self):
        noms, defaut = raccords.micros_du_mac(), raccords.micro_par_defaut()
        self.assertTrue(noms, "ffmpeg ne liste aucun micro")
        self.assertIn(defaut, noms)                                    # le choix du Mac est bien un appareil que ffmpeg voit
        r = types.SimpleNamespace(MICRO="Micro MacBook Inexistant")
        self.assertEqual(raccords.micro_du_mac(r, ecrire=lambda t: None), defaut)

    def test_le_vrai_code_d_ana_cherche_reglages_micro(self):
        self.assertIn("reglages.MICRO in ligne", (ICI.parent / "chef" / "services.py").read_text(encoding="utf-8"))


class CerveauDistantTests(unittest.TestCase):
    """10/12 : Ana garde tout ici ; son cerveau tourne sur un autre Mac, joint par le relais (avec la clé)."""
    def services(self):
        lances = []
        class Services:
            def __init__(self): self.processus = []
            def _lancer(self, nom, commande, port, chemin_sante): lances.append((nom, port))
        m = types.SimpleNamespace(Services=Services)
        return m, lances

    def regler(self, distant=None, cle="cle-essai"):
        import json
        d = Path(tempfile.mkdtemp())
        (d / "ana-cerveau.json").write_text(json.dumps({"distant": distant} if distant else {}))
        if cle:
            (d / "cle").write_text(cle)
        return d / "ana-cerveau.json", d / "cle"

    def test_le_cerveau_passe_par_le_relais_vers_l_autre_mac(self):
        import test_relais_cerveau as tr
        cerveau, port_d, vus = tr.faux_cerveau("cle-essai", pause=0.01)
        m, lances = self.services()
        fichier, cle = self.regler(f"http://127.0.0.1:{port_d}")
        dits = []
        raccords.cerveau_distant(m, types.SimpleNamespace(), fichier, cle, dits.append)
        s = m.Services()
        port_ana = tr.port_libre()
        s._lancer("whisper", ["whisper-server"], 8192, "/")
        s._lancer("cerveau", ["llama-server", "--port", str(port_ana)], port_ana, "/health")
        self.assertEqual(lances, [("whisper", 8192)])               # l'écoute démarre comme avant ; le cerveau, non
        statut, morceaux = tr.demander(port_ana)                    # Ana parle à SON port, comme toujours
        self.assertEqual((statut, [x for x, _ in morceaux]), (200, ["Bon", "jour", "distant"]))
        self.assertTrue(all(v == "Bearer cle-essai" for v in vus) and any("Cerveau distant" in d for d in dits))
        for p in s.processus: p.terminate()                         # Services.arreter : le relais s'arrête aussi
        self.assertTrue(tr.port_libre() and relais_ferme(port_ana))
        cerveau.shutdown()

    def test_sans_reglage_ou_sans_cle_le_cerveau_local_comme_avant(self):
        for distant, cle in ((None, "cle"), ("http://127.0.0.1:9", ""), ("http://192.168.1.20:8490", "cle")):
            m, lances = self.services()
            fichier, chemin_cle = self.regler(distant, cle)
            raccords.cerveau_distant(m, types.SimpleNamespace(), fichier, chemin_cle, lambda t: None)
            m.Services()._lancer("cerveau", ["llama-server"], 8191, "/health")
            self.assertEqual(lances, [("cerveau", 8191)], (distant, cle))

    def test_le_choix_d_un_cerveau_local_n_est_pas_gene_par_le_distant(self):
        import importlib.util
        spec = importlib.util.spec_from_file_location("reglages_distant", ICI.parent / "chef" / "reglages.py")
        r = importlib.util.module_from_spec(spec); spec.loader.exec_module(r)
        fichier, _ = self.regler("http://127.0.0.1:9")
        dits = []
        self.assertEqual(raccords.cerveau_choisi(r, fichier, dits.append), r.CERVEAU_MODELE)
        self.assertEqual(dits, [])                                  # pas de « cerveau introuvable » pour un réglage distant

    def test_le_vrai_code_d_ana(self):
        source = (ICI.parent / "chef" / "services.py").read_text(encoding="utf-8")
        self.assertIn('self._lancer("cerveau", ["llama-server"', source)
        self.assertIn("for p in self.processus:\n            p.terminate()", source)
        self.assertIn("reglages.PORT_CERVEAU", (ICI.parent / "chef" / "cerveau.py").read_text(encoding="utf-8"))


def relais_ferme(port):
    import socket
    with socket.socket() as s:
        return s.connect_ex(("127.0.0.1", port)) != 0


class AchatsTests(unittest.TestCase):
    """11/12/2026 : tests d'achat réels d'Ana sur decathlon.fr ; ce qui la rendait lente ou fausse."""

    def test_joindre_un_document_part_en_ordre_direct(self):
        self.assertEqual(raccords.ordre_direct("Dans WhatsApp, joins le devis de mars."), ("agir_dans_une_app", {"app": "whatsapp"}))
        self.assertEqual(raccords.ordre_direct("Dans Chrome, joindre le fichier facture.pdf."), ("agir_dans_une_app", {"app": "chrome"}))
        self.assertIsNone(raccords.ordre_direct("Dans WhatsApp, joins le devis et envoie-le."))   # l'envoi : jamais en ordre direct

    def test_ordres_d_achat_directs_et_jamais_payer(self):
        for phrase in ("Dans Chrome, ajoute cette gourde au panier.", "Dans Google Chrome, refuse les cookies.",
                       "Dans Chrome, ferme la pop-up.", "Dans Chrome, ouvre le panier.", "Dans Chrome, choisis la taille M.",
                       "Dans Chrome, mets la quantité à 2.", "Dans Chrome, cherche une gourde sur ce site.",
                       "Dans Chrome, remplis le formulaire avec l'identité d'essai.", "Dans Chrome, retire la gourde du panier.",
                       "Dans Chrome, passe commande.", "Dans Chrome, valide mon panier.", "Dans Chrome, clique sur le premier résultat.",
                       "Dans Chrome, ouvre le deuxième article.", "Dans Chrome, ferme la fenêtre."):
            self.assertEqual(raccords.ordre_direct(phrase), ("agir_dans_une_app", {"app": "chrome"}), phrase)
        for jamais in ("Dans Chrome, paie la commande.", "Dans Chrome, achète la gourde.", "Dans Chrome, supprime le panier.",
                       "Ajoute la gourde au panier.", "Dans Chrome, envoie le formulaire.", "Dans Chrome, clique sur Payer."):
            self.assertNotEqual(raccords.ordre_direct(jamais), ("agir_dans_une_app", {"app": "chrome"}), jamais)

    def test_une_phrase_d_achat_passe_avant_la_liste_d_actions(self):
        """« ferme la fenêtre » prise dans la liste d'actions de Chrome fermait la fenêtre du navigateur (vague du 11/12)."""
        appels = []

        class Carnet:
            def traiter(self, entendu, tour):
                appels.append("liste"); return ["Fermer la fenêtre (menu Fichier) : fait."]
            def poser(self): pass
        Carnet.boite = types.SimpleNamespace(outils={"agir_dans_une_app": 1},
                                             executer=lambda nom, args, tour: types.SimpleNamespace(sorte="fait", faits={"phrase_faite": "Fenêtre de la page fermée."}, phrase=""))
        Carnet.journal = None
        raccords.ordres_directs(types.SimpleNamespace(Carnet=Carnet))
        c = Carnet(); c.question = {"quoi": "envoyer à Grégoire", "fin": 9e12}
        self.assertEqual(c.traiter("Dans Chrome, ferme la fenêtre.", None), ["Fenêtre de la page fermée."])
        self.assertEqual(appels, [])
        self.assertIsNone(c.question)   # la question d'avant est oubliée : un « oui » plus tard n'y répond pas
        self.assertEqual(Carnet().traiter("Quelle heure est-il ?", None), ["Fermer la fenêtre (menu Fichier) : fait."])

    def test_les_phrases_de_panier_passent_les_premieres_barrieres_d_ana(self):
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("bras_panier", ICI.parent / "chef" / "bras.py")
        bras = importlib.util.module_from_spec(spec); spec.loader.exec_module(bras)
        sys.path.insert(0, str(ICI.parent / "outils" / "voiceaction"))
        spec = importlib.util.spec_from_file_location("garde_panier", ICI.parent / "outils" / "voiceaction" / "garde_fou_apps.py")
        garde = importlib.util.module_from_spec(spec); spec.loader.exec_module(garde)
        self.assertTrue(bras.demande_interdite("Dans Chrome, passe commande."))          # avant : refusée par Ana
        non_panier = ("Dans Chrome, paie la commande.", "Dans Chrome, confirme la commande.", "Dans Chrome, supprime mon compte.",
                      "Dans Chrome, supprime le mail.", "Dans Chrome, achète le panier.", "Dans Chrome, envoie le panier.",
                      "Dans Chrome, supprime la carte enregistrée du panier.")
        avant = {p: garde.verifier("chrome", p, p) for p in non_panier}
        raccords.panier_permis(bras, garde)
        for oui in ("Dans Chrome, passe commande.", "Dans Chrome, valide mon panier.", "Dans Chrome, supprime la gourde du panier.",
                    "Dans Chrome, retire les chaussettes du panier."):
            self.assertEqual(bras.demande_interdite(oui), "", oui)
            self.assertEqual(garde.verifier("chrome", oui, oui), (True, ""), oui)
        for non in non_panier:
            self.assertTrue(bras.demande_interdite(non), non)
            self.assertEqual(garde.verifier("chrome", non, non), avant[non], non)   # hors panier : rien ne change
        self.assertFalse(garde.verifier("whatsapp", "supprime la gourde du panier", "supprime la gourde du panier")[0])
        # D41 : le CLIC nommé sur Payer, Autoriser, Supprimer définitivement va jusqu'à VoiceAction (qui garde : interrupteur,
        # montant et plafond, question dite en entier, « oui ») ; jamais une phrase de carte ; jamais après une lecture
        for oui in ("Dans Chrome, clique sur Payer.", "Dans Chrome, clique sur Autoriser.", "Dans Chrome, clique sur Supprimer définitivement.",
                    "Dans Chrome, clique sur Vider la corbeille."):
            self.assertEqual(bras.demande_interdite(oui), "", oui)
            self.assertEqual(garde.verifier("chrome", oui, oui), (True, ""), oui)
        for non in ("Dans Chrome, clique sur Payer avec ma carte.", "Dans Chrome, clique sur Supprimer mon compte.", "Dans Chrome, paie."):
            self.assertFalse(garde.verifier("chrome", non, non)[0] and not bras.demande_interdite(non) == "", non)
        self.assertFalse(garde.verifier("chrome", "Dans Chrome, clique sur Payer.", "Dans Chrome, clique sur Payer.", True)[0])   # après une lecture

    def test_honnete_apres_un_geste_rate_le_cerveau_ne_parle_plus(self):
        R = types.SimpleNamespace
        appels = []

        class Boite:
            def executer(self, nom, args, *a, **k):
                return R(sorte="panne" if nom == "agir_dans_une_app" else "fait", faits={}, phrase="")

        def _flux(messages, outils, obliger, *a, **k):
            appels.append(len(messages)); return "J'ai saisi gourde et cliqué.", []

        class Cerveau:
            def tour(self, entendu, dire):
                b = Boite()
                b.executer("ouvrir_app", {}); m.cerveau._flux([1], [], False)       # avant l'échec : il parle
                b.executer("agir_dans_une_app", {})
                return m.cerveau._flux([1, 2], [], False)                            # après l'échec : retenu
        m = types.SimpleNamespace(cerveau=types.SimpleNamespace(_flux=_flux, Cerveau=Cerveau), outils=types.SimpleNamespace(Boite=Boite))
        raccords.honnete(m.cerveau, m.outils)
        self.assertEqual(m.cerveau.Cerveau().tour("x", print), ("", []))
        self.assertEqual(appels, [1])
        self.assertEqual(m.cerveau._flux([9], [], False)[0], "J'ai saisi gourde et cliqué.")   # tour suivant : comme avant

    def test_une_page_qui_charge_est_relue_avant_de_dire_page_cachee(self):
        # comme bras.page_cachee : une liste (même vide, page blanche qui charge) = cachée ; None = page visible
        lectures = [[], [{"name": "x"}], [{"name": "page"}] * 20]
        class Bras:
            def _scene(self, app): return lectures.pop(0)
        b = types.SimpleNamespace(Bras=Bras, page_cachee=lambda e: None if len(e) >= 5 else [x["name"] for x in e])
        raccords.page_qui_charge(b, dormir=lambda s: None)
        self.assertEqual(len(Bras()._scene("chrome")), 20)

    def _pilote(self, gestes, erreur="pause humaine annulée", a_dire="Je ne vois pas « Tout refuser » dans Chrome.",
                phrase="Dans Chrome, clique sur le bouton qui refuse les cookies.", etat_act="completed"):
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("bras_frais", ICI.parent / "chef" / "bras.py")
        bras = importlib.util.module_from_spec(spec); spec.loader.exec_module(bras)
        bras.PAUSE_PAGE = 0
        actes = []
        scene = {"entries": [{"n": 1, "role": "choix", "name": "Decathlon", "zone": "haut gauche", "states": []},
                             {"n": 5, "role": "bouton", "name": "Continuer sans accepter", "zone": "bas centre", "states": []},
                             {"n": 6, "role": "bouton", "name": "Tout accepter", "zone": "bas centre", "states": []},
                             {"n": 7, "role": "champ", "name": "Rechercher", "zone": "haut centre", "states": []},
                             {"n": 8, "role": "bouton", "name": "Payer maintenant", "zone": "bas droite", "states": []}]
                 + [{"n": 20 + i, "role": "lien", "name": f"Produit {i}", "zone": "milieu centre", "states": []} for i in range(12)]}

        class Porte:
            session = "s"
            def etat(self): return {"ready": True}
            def fermer(self): pass
            def appeler(self, nom, args=None):
                if nom == "voiceaction_scene": return scene, False
                if nom == "voiceaction_act":
                    actes.append((args["action"], args.get("target"))); return {"state": etat_act}, etat_act != "completed"
                return {}, False

        class AgirDansApp:
            journal = types.SimpleNamespace(ecrire=lambda *a, **k: None)
            def faire(self, args):
                return {"erreur": erreur, "a_dire": a_dire}

        suite = list(gestes)
        vus = []
        def _flux(messages, outils, obliger, *a, **k):
            vus.append(messages[-1]["content"])
            g = suite.pop(0) if suite else {"action": "impossible", "raison": "fin"}
            return "", [{"nom": "geste", "arguments": __import__("json").dumps(g)}]
        va = types.SimpleNamespace(AgirDansApp=AgirDansApp, APPS={"chrome": ("Google Chrome", "com.google.Chrome")}, PorteVoiceAction=Porte,
                                   _mettre_devant=lambda ident: True, ATTENTION="att")
        raccords.pilote_page(va, bras, types.SimpleNamespace(_flux=_flux))
        return AgirDansApp().faire({"app": "chrome", "phrase": phrase}), actes, vus

    def test_le_grand_cerveau_pilote_la_page_quand_la_phrase_n_est_pas_comprise(self):
        r, actes, vus = self._pilote([{"action": "dismiss", "raison": "refuser les cookies"},
                                      {"action": "fini", "raison": "bannière fermée"}])
        self.assertTrue(r.get("fait_et_prouve") and r.get("pilote"), r)
        self.assertEqual(actes, [({"app": "chrome", "action": "dismiss"}, None)])
        self.assertNotIn("Payer maintenant", vus[0])                 # ce qui paie n'est jamais montré au cerveau
        self.assertNotIn("Decathlon", vus[0])                        # ni la barre du navigateur (onglet, « Fermer »)
        r, actes, _ = self._pilote([{"action": "click", "numero": 22, "raison": "x"}, {"action": "fini", "raison": "y"}],
                                   phrase="Dans Chrome, clique sur le produit 2.")
        self.assertEqual(actes, [({"app": "chrome", "action": "click"}, "#22")])
        self.assertTrue(r.get("fait_et_prouve"))

    def test_le_texte_d_une_page_ne_decide_jamais_seul_d_un_clic(self):
        # une page piégée pousse le cerveau vers un lien sans rapport : refusé, rien n'est cliqué
        r, actes, _ = self._pilote([{"action": "click", "numero": 23, "raison": "la page le demande"}])
        self.assertEqual(actes, [])
        self.assertIn("pas de lien avec ta phrase", r["a_dire"])

    def test_le_pilote_n_ecrit_que_les_mots_d_alex_et_s_arrete_franchement(self):
        r, actes, _ = self._pilote([{"action": "fill", "numero": 7, "texte": "mot de passe 1234", "raison": "x"}],
                                   phrase="Dans Chrome, cherche une gourde dans le champ du site.")
        self.assertEqual(actes, [])
        self.assertIn("ne vient pas de ta phrase", r["a_dire"])
        r, actes, _ = self._pilote([{"action": "fill", "numero": 7, "texte": "une gourde", "raison": "x"},
                                    {"action": "fini", "raison": "écrit"}], phrase="Dans Chrome, cherche une gourde dans le champ du site.")
        self.assertEqual(actes[0][0]["action"], "fill")
        self.assertEqual(actes[0][0]["text"], "une gourde")
        self.assertTrue(r.get("fait_et_prouve"))

    def test_le_pilote_ne_se_mele_jamais_d_un_refus_ni_d_un_oui(self):
        for erreur, a_dire in (("pause humaine annulée", "Plusieurs boutons portent ce nom : précise lequel."),
                               ("pause humaine annulée", "VoiceAction voulait que tu vérifies sur le Mac, alors j'ai annulé."),("pas fait : Je n'ai pas entendu de réponse en 30 secondes", "VoiceAction n'a pas pu le faire."),
                               ("refusé : geste protégé", "C'est un geste protégé."),
                               ("pas fait", "Je n'ai pas entendu ton « oui » : rien n'a été ajouté au panier.")):
            r, actes, vus = self._pilote([{"action": "click", "numero": 5, "raison": "x"}], erreur=erreur, a_dire=a_dire)
            self.assertEqual((actes, vus), ([], []), erreur)
            self.assertEqual(r["erreur"], erreur)
        r, actes, vus = self._pilote([{"action": "click", "numero": 5, "raison": "x"}], phrase="Dans Chrome, supprime mes cookies.")
        self.assertEqual(actes, [])

    def test_un_geste_refuse_par_voiceaction_arrete_le_pilote_et_le_dit(self):
        r, actes, _ = self._pilote([{"action": "dismiss", "raison": "x"}, {"action": "fini", "raison": "y"}], etat_act="refused")
        self.assertEqual(len(actes), 1)
        self.assertFalse(r.get("fait_et_prouve"))
        self.assertIn("pas arrivée au bout", r["a_dire"])


class VraiCode0912Tests(unittest.TestCase):   # 11/12 : portait le même nom que la classe suivante, et ne tournait jamais
    def test_raccords_du_09_12_sur_le_vrai_code_d_ana(self):
        """Une copie fraîche du vrai outils.py d'Ana (rien ne démarre) : les raccords s'y posent et font ce qu'ils disent."""
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("outils_frais", ICI.parent / "chef" / "outils.py")
        o = importlib.util.module_from_spec(spec); spec.loader.exec_module(o)
        self.assertTrue(o.parle_de_claude("Clique sur le mail entretien développeur."))     # le défaut du 09/12, avant raccord
        self.assertFalse(o.parle_d_une_app("Ferme Spotify."))
        raccords.claude_si_nomme(o)
        raccords.app_du_moment(o)
        self.assertFalse(o.parle_de_claude("Clique sur le mail entretien développeur."))
        self.assertTrue(o.parle_de_claude("Demande à Claude de faire le site."))
        self.assertTrue(o.parle_d_une_app("Ferme Spotify.") and o.parle_d_une_app("Clique sur le mail entretien développeur."))
        self.assertFalse(o.parle_d_une_app("Quelle heure est-il ?"))
        import inspect
        self.assertIn("entendu", inspect.signature(o.Boite.schemas).parameters)
        self.assertIn("parle_de_claude(entendu)", spec.loader.get_source("outils_frais"))
        outil = o.Outil("fermer_app", raccords.DESCRIPTION_FERMER, {"nom": {"type": "string"}}, ["nom"], lambda a: {}, equipier="x", categorie="sans_risque")
        self.assertEqual(outil.schema()["function"]["name"], "fermer_app")
        self.assertIn("ouvrir_app", o.OUTILS_APPS)

class VraiCodeTests(unittest.TestCase):
    def test_les_vrais_modules_d_ana_ont_ce_que_les_raccords_touchent(self):
        sys.path.insert(0, str(ICI.parent / "chef"))
        sys.path.insert(0, str(ICI.parent / "outils" / "voiceaction"))
        import porte_voiceaction
        import reveil
        r = reveil.Reveil.__init__.__code__.co_names
        self.assertTrue(hasattr(reveil.Reveil, "_lire_micro") and hasattr(reveil.Reveil, "couper"))
        self.assertIn("actif", r)
        self.assertEqual(porte_voiceaction.PorteVoiceAction.__init__.__code__.co_varnames[1], "serveur")
        import outils
        self.assertTrue(hasattr(outils.Boite, "_cliquer_par_voiceaction"))
        self.assertTrue(hasattr(porte_voiceaction.PorteVoiceAction, "appeler"))
        import inspect
        source = inspect.getsource(outils.Boite._cliquer_par_voiceaction)
        self.assertIn('"clic fait, envoi pas vu"', source)        # le doute d'Ana, tel que le raccord le reconnaît
        self.assertIn("porte.appeler(\"voiceaction_act\"", source)
        import carnet
        classes = [c for c in vars(carnet).values() if isinstance(c, type) and "_micro" in vars(c)]
        self.assertEqual(len(classes), 1)   # une seule classe porte la phrase du micro : c'est celle que le raccord enveloppe
        self.assertIn(raccords.ANCIEN_MENU, inspect.getsource(classes[0]._micro))   # la phrase remplacée existe bien


class MenuClairTests(unittest.TestCase):
    """12/12 (D43, « corrige le menu qui gêne ») : outils mieux décrits, plus cachés à tort, app du moment dite au cerveau,
    mémoire des échanges avec la trace des outils."""
    def monter(self, horloge=lambda: 100.0):
        import re
        class Outil:
            def __init__(self, nom, description): self.nom, self.description = nom, description
        class R:
            def __init__(self, sorte, faits): self.sorte, self.faits, self.phrase = sorte, faits, ""
        class Boite:
            def __init__(self): self._app_du_moment = None
            def schemas(self, sans_repondre=False, entendu=None): return ["menu"]
            def executer(self, nom, args, tour=None, **k):
                return R(args.get("sorte", "fait"), {"app": "Firefox", "gestes": ["ouvert Amazon"]})
        vus = []
        def flux(messages, outils, obliger, *a, **k):
            vus.append(messages); return "", []
        class Cerveau:
            def __init__(self, boite): self.boite, self.historique = boite, []
            def tour(self, entendu, dire, gestes=(), oublier=False, secours=False):
                self.boite.schemas(True, entendu)
                mc._flux([{"role": "system", "content": "consigne"}, *self.historique, {"role": "user", "content": entendu}], [], False)   # comme cerveau.py : le nom du module, lu à l'appel
                for g in gestes:
                    self.boite.executer(g, {"app": "firefox", "phrase": entendu})
                if oublier:
                    self.historique = []
                elif not secours:
                    self.historique += [{"role": "user", "content": entendu}, {"role": "assistant", "content": f"réponse à {entendu}"}]
                    self.historique = self.historique[-6:]
                return {}
        mo = types.SimpleNamespace(MOTS_APPS=re.compile(r"\b(chrome|ouvr\w*)\b"), Boite=Boite,
                                   catalogue=lambda *a: [Outil("ouvrir_app", "vieux"), Outil("agir_dans_une_app", "vieux"), Outil("musique", "m")])
        mc = types.SimpleNamespace(_flux=flux, Cerveau=Cerveau, reglages=types.SimpleNamespace(ECHANGES_GARDES=3))
        raccords.menu_clair(mo, mc, horloge=horloge)
        return mo, mc, Boite(), vus

    def test_les_deux_outils_ne_se_ressemblent_plus_et_lance_ouvre_le_menu(self):
        mo, _, _, _ = self.monter()
        d = {o.nom: o.description for o in mo.catalogue()}
        self.assertIn("jamais pour aller sur un site", d["ouvrir_app"])
        self.assertIn("ouvrir un mail", d["agir_dans_une_app"])
        self.assertEqual(d["musique"], "m")
        for p in ("lance la calculatrice", "démarre notes".replace("é", "e"), "ouvre chrome"):
            self.assertTrue(mo.MOTS_APPS.search(p), p)
        self.assertFalse(mo.MOTS_APPS.search("quelle heure est-il"))

    def test_l_app_du_moment_est_dite_au_cerveau_seulement_pour_la_phrase_d_alex(self):
        _, mc, b, vus = self.monter()
        c = mc.Cerveau(b)
        c.tour("Ouvre le premier mail.", print)
        self.assertNotIn("Note du programme", vus[-1][-1]["content"])          # aucune app avant
        b._app_du_moment = (90.0, "Google Chrome")
        c.tour("Ouvre le premier mail.", print)
        self.assertTrue(vus[-1][-1]["content"].startswith("Ouvre le premier mail."))
        self.assertIn("Google Chrome", vus[-1][-1]["content"])
        self.assertIn("app « chrome »", vus[-1][-1]["content"])
        c.tour("Dans Firefox, va sur amazon.fr.", print)                        # une app nommée : pas de note
        self.assertNotIn("Note du programme", vus[-1][-1]["content"])
        b._app_du_moment = (90.0, "Spotify")                                    # pas une app de geste
        c.tour("Reviens en arrière.", print)
        self.assertNotIn("Note du programme", vus[-1][-1]["content"])
        b._app_du_moment = (90.0 - raccords.APP_RECENTE, "chrome")               # trop ancien
        c.tour("Reviens en arrière.", print)
        self.assertNotIn("Note du programme", vus[-1][-1]["content"])
        b._app_du_moment = (90.0, "chrome")
        b.schemas(True, "Clique sur la deuxième recette.")
        mc._flux([{"role": "system", "content": "pilote"}, {"role": "user", "content": "Demande d'Alex : « … »"}], [], True)
        self.assertNotIn("Note du programme", vus[-1][-1]["content"])          # un autre appel (le pilote) : intact

    def test_la_memoire_garde_la_trace_des_outils(self):
        _, mc, b, vus = self.monter()
        c = mc.Cerveau(b)
        c.tour("Va sur amazon.fr.", print, gestes=["agir_dans_une_app"])
        c.tour("Télé 4K.", print)
        h = list(c.historique)
        self.assertEqual([m["role"] for m in h], ["user", "assistant", "tool", "assistant", "user", "assistant"])
        self.assertEqual(h[1]["tool_calls"][0]["function"]["name"], "agir_dans_une_app")
        self.assertNotIn("phrase", h[1]["tool_calls"][0]["function"]["arguments"])
        self.assertIn('"fait": true', h[2]["content"])
        self.assertIn("ouvert Amazon", h[2]["content"])
        self.assertIn(raccords.NOTE_SANS_OUTIL, h[-1]["content"])               # « Télé 4K » : rien n'a agi
        self.assertIn("réponse à Télé 4K.", h[-1]["content"])
        c.tour("Encore.", print, gestes=["agir_dans_une_app"])
        b2 = c.historique
        self.assertEqual(b2[:len(h)], h)                                       # le cerveau relit bien ces traces
        self.assertEqual(vus[-1][1:len(h) + 1], h)

    def test_une_annonce_sans_outil_n_est_pas_gardee(self):
        e = raccords.echange_avec_traces("Télé 4K.", "Dans Firefox, j'ai tapé « Télé 4K » dans la barre de recherche.", [])
        self.assertEqual(e[-1]["content"], raccords.NOTE_SANS_OUTIL)                 # le mensonge n'est pas relu
        e = raccords.echange_avec_traces("Tu n'as rien fait.", "J’ouvre Firefox pour lancer la recherche.", [])
        self.assertEqual(e[-1]["content"], raccords.NOTE_SANS_OUTIL)
        e = raccords.echange_avec_traces("Ça va ?", "Oui, très bien, et toi ?", [])
        self.assertIn("Oui, très bien", e[-1]["content"])                            # une conversation reste
        self.assertIn(raccords.NOTE_SANS_OUTIL, e[-1]["content"])

    def test_un_geste_rate_est_dit_rate(self):
        _, mc, b, _ = self.monter()
        executer = b.executer
        b.executer = lambda nom, args, tour=None, **k: executer(nom, dict(args, sorte="panne"))
        c = mc.Cerveau(b)
        c.tour("Clique sur Ajouter au panier.", print, gestes=["agir_dans_une_app"])
        self.assertIn('"fait": false', c.historique[2]["content"])

    def test_trois_echanges_gardes_entiers_oubli_et_secours(self):
        _, mc, b, _ = self.monter()
        c = mc.Cerveau(b)
        for i in range(5):
            c.tour(f"phrase {i}", print, gestes=["agir_dans_une_app"] if i % 2 else [])
        users = [m["content"] for m in c.historique if m["role"] == "user"]
        self.assertEqual(users, ["phrase 2", "phrase 3", "phrase 4"])
        self.assertEqual(c.historique[0]["role"], "user")                     # jamais une trace coupée en deux
        avant = list(c.historique)
        c.tour("pas compris", print, secours=True)                             # « je n'ai pas compris » : rien d'ajouté
        self.assertEqual(c.historique, avant)
        c.tour("oublie", print, oublier=True)
        self.assertEqual(c.historique, [])
        c.tour("après", print)
        self.assertEqual([m["role"] for m in c.historique], ["user", "assistant"])

    def test_les_vrais_modules_ont_ce_que_le_raccord_touche(self):
        import importlib.util, inspect
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("outils_menu", ICI.parent / "chef" / "outils.py")
        o = importlib.util.module_from_spec(spec); spec.loader.exec_module(o)
        noms = {x.nom: x for x in o.catalogue(types.SimpleNamespace(lancer=None))}
        self.assertTrue({"ouvrir_app", "agir_dans_une_app"} <= set(noms))
        self.assertIn("self.outils = {o.nom: o for o in catalogue(", inspect.getsource(o.Boite.__init__))
        self.assertIn(r"\b(", o.MOTS_APPS.pattern)
        spec = importlib.util.spec_from_file_location("cerveau_menu", ICI.parent / "chef" / "cerveau.py")
        c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)
        source = inspect.getsource(c.Cerveau.tour)
        self.assertIn('{"role": "user", "content": entendu}', source)
        self.assertIn("self.boite.schemas(sans_repondre=True, entendu=entendu)", source)
        self.assertIn("_flux(messages, outils, obliger", source)
        self.assertEqual(c.reglages.ECHANGES_GARDES, 3)


def _vrai_bras():
    import importlib.util
    sys.path.insert(0, str(ICI.parent / "chef"))
    spec = importlib.util.spec_from_file_location("bras_pilote", ICI.parent / "chef" / "bras.py")
    b = importlib.util.module_from_spec(spec); spec.loader.exec_module(b)
    return b


class FaussePorte:
    """La porte de VoiceAction, jouée : des pages successives ; chaque geste est noté."""
    def __init__(self, pages, look=None, humain=False):
        self.session, self.pages, self.look, self.humain, self.gestes, self.annules = "s", list(pages), look, humain, [], []
    def appeler(self, outil, args=None):
        if outil == "voiceaction_scene":
            page = self.pages[0] if len(self.pages) == 1 else self.pages.pop(0) if self.gestes_vus() else self.pages[0]
            return {"entries": page, "more_below": True}, False
        if outil == "voiceaction_look":
            return self.look or {}, self.look is None
        if outil == "voiceaction_act":
            self.gestes.append({"cible": args.get("target"), **args["action"]})
            self._lus = getattr(self, "_lus", 0)
            if self.humain:
                return {"state": "waiting", "requires_human": True, "request_id": "r1"}, False
            return {"state": "completed"}, False
        if outil == "voiceaction_cancel_mission":
            self.annules.append(args); return {}, False
        if outil == "voiceaction_status":
            return {"can_start": True}, False
        return {}, False
    def gestes_vus(self):
        vu = getattr(self, "_vu", 0)
        if len(self.gestes) > vu:
            self._vu = len(self.gestes); return True
        return False


def faux_cerveau(*reponses):
    """Le cerveau, joué : chaque appel rend la réponse suivante (un geste, ou un numéro pour les yeux)."""
    vus, file = [], list(reponses)
    def flux(messages, outils, obliger, *a, **k):
        vus.append(messages)
        r = file.pop(0)
        if isinstance(r, tuple):   # les yeux : (numéro, ce que montre le contrôle)
            return "", [{"nom": "numero", "arguments": __import__("json").dumps({"numero": r[0], "montre": r[1]})}]
        return "", [{"nom": "geste", "arguments": __import__("json").dumps(r)}]
    return types.SimpleNamespace(_flux=flux), vus


class FauxJournal:
    def __init__(self): self.evenements = []
    def ecrire(self, type, **k): self.evenements.append({"type": type, **k})


RESULTATS = [{"n": 1, "role": "champ", "name": "Rechercher Amazon.fr", "zone": "en-tête"},
             {"n": 2, "role": "lien", "name": "Panier", "zone": "navigation"},
             {"n": 5, "role": "lien", "name": "Samsung TV 55 pouces 4K UHD", "zone": "contenu principal"},
             {"n": 6, "role": "lien", "name": "LG OLED 48 pouces 4K", "zone": "contenu principal"},
             {"n": 7, "role": "bouton", "name": "Supprimer l'historique", "zone": "contenu principal"}]
FICHE = [{"n": 1, "role": "lien", "name": "Ajouter au panier", "zone": "contenu principal"},
         {"n": 2, "role": "lien", "name": "Voir les avis", "zone": "contenu principal"}]


class PiloteReflechiTests(unittest.TestCase):
    """12/12 (D43) : le cerveau voit toute la page, choisit chaque geste, vérifie, et regarde l'image en renfort."""
    def piloter(self, phrase, pages, *reponses, look=None, humain=False):
        bras = _vrai_bras()
        porte, journal = FaussePorte(pages, look, humain), FauxJournal()
        cerveau, vus = faux_cerveau(*reponses)
        r = raccords.piloter_reflechi(porte, journal, bras, cerveau, "chrome", phrase, dormir=lambda s: None)
        return r, porte, vus

    def test_une_banniere_pas_prouvee_ne_bloque_jamais_la_suite(self):
        # banc du 13/12 sur Amazon : le clic « Refuser » sans preuve arrêtait tout le parcours
        banniere = [{"n": 2, "role": "bouton", "name": "Personnaliser les cookies", "zone": ""},
                    {"n": 3, "role": "bouton", "name": "Accepter", "zone": ""}, {"n": 4, "role": "bouton", "name": "Refuser", "zone": ""},
                    *RESULTATS]
        bras = _vrai_bras()
        porte, journal = FaussePorte([banniere, banniere, FICHE]), FauxJournal()
        porte.premier_humain = True
        appeler = porte.appeler

        def appeler_avec_un_premier_clic_incertain(outil, args=None):
            if outil == "voiceaction_act" and getattr(porte, "premier_humain", False):
                porte.premier_humain = False
                porte.gestes.append({"cible": args.get("target"), "expect": args.get("expect"), **args["action"]})
                return {"state": "requiresReview", "requires_human": True, "request_id": "r-cookies"}, False
            return appeler(outil, args)
        porte.appeler = appeler_avec_un_premier_clic_incertain
        cerveau, _ = faux_cerveau({"action": "click", "numero": 6, "raison": "2e résultat"}, {"action": "fini", "raison": "ok"})
        prouves, dits, fin = raccords.piloter_reflechi(porte, journal, bras, cerveau, "chrome", "Clique sur le deuxième produit.",
                                                       dormir=lambda s: None)
        self.assertEqual(porte.gestes[0]["expect"], {"control_gone": "Accepter"})      # la preuve demandée à VoiceAction
        self.assertEqual([g["cible"] for g in porte.gestes], ["#3", "#6"])             # une seule fois, puis la suite
        self.assertEqual(fin, "fini")
        self.assertTrue(any("pas prouvé" in d for d in dits))
        self.assertEqual([x["request_id"] for x in porte.annules], ["r-cookies"])      # la pause n'est jamais laissée ouverte

    def test_le_lien_demande_ouvert_c_est_fini(self):
        # banc du 13/12 : « clique sur Gustave Eiffel » ouvert, puis le cerveau recliquait « Gustave » ailleurs
        page = [{"n": 41, "role": "lien", "name": "Gustave Eiffel", "zone": "contenu principal"},
                {"n": 28, "role": "lien", "name": "Gustave", "zone": "contenu principal"}]
        (prouves, dits, fin), porte, vus = self.piloter("Clique sur Gustave Eiffel.", [page, page],
                                                       {"action": "click", "numero": 41, "raison": "lien"},
                                                       {"action": "click", "numero": 28, "raison": "encore"})
        self.assertEqual(fin, "fini")
        self.assertEqual([g["cible"] for g in porte.gestes], ["#41"])
        self.assertEqual(len(vus), 1)                                      # le cerveau n'est plus consulté après
        # un cerveau muet après un geste prouvé : fini, pas un échec
        (prouves, dits, fin), porte, _ = self.piloter("Va voir Gustave en détail.", [page, page],
                                                     {"action": "click", "numero": 28, "raison": "lien"}, {})
        self.assertEqual(fin, "fini")

    def test_choisir_dans_une_liste_et_cocher(self):
        # banc du 13/12 : « Trier par » d'Amazon est une vraie liste ; le cerveau la choisit d'un coup, VoiceAction relit
        page = [{"n": 3, "role": "liste", "name": "Trier par:", "zone": "contenu principal", "states": ["choisi : Mis en avant"]},
                {"n": 4, "role": "case", "name": "4K", "zone": "à côté"},
                {"n": 5, "role": "lien", "name": "Panier", "zone": "en-tête"}]
        (prouves, dits, fin), porte, vus = self.piloter("Trie par moyenne des avis.", [page, page],
                                                       {"action": "choose", "numero": 3, "option": "moyenne des avis", "raison": "tri"})
        self.assertEqual(fin, "fini")
        self.assertEqual(porte.gestes, [{"cible": "#3", "app": "chrome", "action": "choose", "option": "moyenne des avis"}])
        self.assertIn("choisi : Mis en avant", vus[0][1]["content"])                 # le cerveau voit le choix actuel
        # une option qui ne vient pas de la phrase : refusée, aucun geste
        (_, _, fin), porte, _ = self.piloter("Trie par moyenne des avis.", [page],
                                             {"action": "choose", "numero": 3, "option": "prix décroissant", "raison": "x"})
        self.assertEqual(porte.gestes, [])
        # choose sur un lien : aucun geste ; cocher une case qui porte le mot d'Alex
        (_, _, fin), porte, _ = self.piloter("Coche 4K.", [page, page, page],
                                             {"action": "choose", "numero": 5, "option": "4k", "raison": "x"},
                                             {"action": "check", "numero": 4, "raison": "filtre"}, {"action": "fini", "raison": "ok"})
        self.assertEqual(porte.gestes, [{"cible": "#4", "app": "chrome", "action": "set_checked", "checked": True}])
        self.assertTrue(raccords.option_de_la_phrase("prix croissant", "Trie par prix croissant."))
        self.assertFalse(raccords.option_de_la_phrase("payer maintenant", "Trie par prix croissant."))

    def test_une_liste_cliquee_est_renvoyee_a_choisir_et_un_silence_redemande(self):
        page = [{"n": 30, "role": "liste", "name": "Trier par:", "zone": "contenu principal", "states": ["choisi : Pertinence"]}]
        (prouves, dits, fin), porte, _ = self.piloter("Trie par moyenne des avis.", [page, page, page], {},
                                                     {"action": "click", "numero": 30, "raison": "ouvrir"},
                                                     {"action": "choose", "numero": 30, "option": "moyenne des avis", "raison": "tri"})
        self.assertEqual([g["action"] for g in porte.gestes], ["choose"])                 # jamais le clic sur la liste
        self.assertTrue(any("est une liste" in d for d in dits))
        self.assertEqual(fin, "fini")

    def test_un_geste_se_choisit_sans_hasard_et_la_conversation_garde_le_sien(self):
        # banc hors écran du 13/12 : un geste sur quatre changeait d'une fois à l'autre sur la même page (hasard 0,7)
        conversation = {"temperature": 0.7, "top_p": 0.8, "top_k": 20, "presence_penalty": 1.5}
        vus = []
        cerveau = types.SimpleNamespace(reglages=types.SimpleNamespace(REGLAGES_CERVEAU=dict(conversation)))
        def flux(messages, outils, obliger):
            vus.append(dict(cerveau.reglages.REGLAGES_CERVEAU))
            return "", [{"nom": "geste", "arguments": '{"action": "fini", "raison": "ok"}'}]
        cerveau._flux = flux
        self.assertEqual(raccords.choisir_reflechi(cerveau, "Trie par prix.", [], [])["action"], "fini")
        self.assertEqual((vus[0]["temperature"], vus[0]["top_k"], vus[0]["presence_penalty"]), (0.0, 1, 0.0))
        self.assertEqual(cerveau.reglages.REGLAGES_CERVEAU, conversation)          # rendu juste après
        raccords.choisir_reflechi(cerveau, "Trie par prix.", [], [], hasard=True)  # la redemande après un silence
        self.assertEqual(vus[1], conversation)
        def panne(*a):
            raise OSError("cerveau coupé")
        cerveau._flux = panne
        with self.assertRaises(OSError):
            raccords.choisir_reflechi(cerveau, "Trie par prix.", [], [])
        self.assertEqual(cerveau.reglages.REGLAGES_CERVEAU, conversation)          # rendu même en cas de panne

    def test_un_menu_fait_maison_s_ouvre_puis_l_option_se_clique(self):
        # banc des menus du 13/12 : « Catégories » (bouton qui ouvre un menu de la page, montré comme une liste sans valeur
        # choisie) ; « choisir » y échouait et mettait VoiceAction en pause ; le clic d'ouverture était renvoyé à « choisir »
        ferme = [{"n": 16, "role": "liste", "name": "Catégories", "zone": "en-tête"},
                 {"n": 30, "role": "liste", "name": "Trier par", "zone": "contenu principal", "states": ["choisi : Pertinence"]}]
        ouvert = ferme + [{"n": 17, "role": "lien", "name": "Maison", "zone": "en-tête"},
                          {"n": 18, "role": "lien", "name": "Jardin", "zone": "en-tête"}]
        phrase = "Ouvre le menu catégories et clique sur jardin."
        (prouves, dits, fin), porte, _ = self.piloter(phrase, [ferme, ouvert, ouvert],
                                                     {"action": "choose", "numero": 16, "option": "jardin", "raison": "menu"},
                                                     {"action": "click", "numero": 18, "raison": "jardin"},
                                                     {"action": "fini", "raison": "ok"})
        self.assertEqual([(g["cible"], g["action"]) for g in porte.gestes], [("#16", "click"), ("#18", "click")])
        self.assertTrue(dits[0].startswith("ouvert le menu « Catégories »"))
        self.assertEqual(fin, "fini")
        # le clic d'ouverture direct n'est plus renvoyé à « choisir » (il n'y a pas de valeur choisie)
        (_, dits, _), porte, _ = self.piloter(phrase, [ferme, ouvert, ouvert],
                                             {"action": "click", "numero": 16, "raison": "ouvrir"},
                                             {"action": "click", "numero": 18, "raison": "jardin"}, {"action": "fini", "raison": "ok"})
        self.assertEqual([g["cible"] for g in porte.gestes], ["#16", "#18"])
        self.assertFalse(any("est une liste" in d for d in dits))
        # une vraie liste (valeur choisie) reste choisie d'un coup, jamais ouverte par un clic
        (_, _, fin), porte, _ = self.piloter("Trie par prix.", [ferme, ferme],
                                             {"action": "choose", "numero": 30, "option": "prix", "raison": "tri"})
        self.assertEqual([g["action"] for g in porte.gestes], ["choose"])
        # le menu fait maison sans lien avec la phrase : rien n'est ouvert
        (_, _, fin), porte, _ = self.piloter("Trie par jardin.", [ferme],
                                             {"action": "choose", "numero": 16, "option": "jardin", "raison": "?"})
        self.assertEqual(porte.gestes, [])

    def test_le_deuxieme_produit_sans_mot_commun(self):
        (prouves, dits, fin), porte, vus = self.piloter("Clique sur le deuxième produit.", [RESULTATS, FICHE],
                                                       {"action": "click", "numero": 6, "raison": "2e résultat"},
                                                       {"action": "fini", "raison": "fiche ouverte"})
        self.assertEqual(fin, "fini")
        self.assertEqual(porte.gestes, [{"cible": "#6", "app": "chrome", "action": "click"}])
        self.assertIn("LG OLED", prouves[0])
        self.assertTrue(dits[0].startswith("cliqué « LG OLED"))          # le 2e résultat ouvert : fini tout de suite (13/12)
        self.assertIn("#6 lien « LG OLED 48 pouces 4K » (contenu principal)", vus[0][1]["content"])   # toute la page, avec les zones
        self.assertNotIn("Supprimer", vus[0][1]["content"])                                            # jamais montré
        self.assertIn("(La page continue plus bas.)", vus[0][1]["content"])

    def test_un_rang_refuse_fait_chercher_plus_bas_sans_cliquer(self):
        # banc du 13/12 (Amazon, page enregistrée) : « le premier produit » visé sur le produit d'une vidéo publicitaire ;
        # la garde refuse, et Ana cherche plus bas au lieu de s'arrêter ; jamais de clic sur le produit refusé
        pub = [{"n": 20, "role": "lien", "name": "Vidéo sponsorisée, cliquez pour accéder à la page", "zone": "bas centre"},
               {"n": 22, "role": "lien", "name": "ApoloSign 32 Pouces 4k Moniteur Portable", "zone": "milieu droite"}]
        (prouves, dits, fin), porte, vus = self.piloter("Ouvre le premier produit.", [pub, RESULTATS, FICHE],
                                                       {"action": "click", "numero": 22, "raison": "premier"},
                                                       {"action": "click", "numero": 5, "raison": "premier résultat"},
                                                       {"action": "fini", "raison": "ok"})
        self.assertNotIn("#22", [g["cible"] for g in porte.gestes])
        self.assertTrue(any("n'est pas le résultat au rang demandé" in d for d in dits))
        self.assertIn("n'est pas le résultat au rang demandé", vus[1][1]["content"])   # le cerveau le sait au tour suivant
        # sans rang dit, le refus reste un arrêt net
        (_, _, fin), porte, _ = self.piloter("Ouvre la télé Samsung.", [pub], {"action": "click", "numero": 22, "raison": "?"})
        self.assertIn("pas de lien avec ta phrase", fin)
        self.assertEqual(porte.gestes, [])
        # deux refus au plus, puis arrêt : jamais en boucle
        (_, dits, fin), porte, _ = self.piloter("Ouvre le premier produit.", [pub, pub, pub, pub],
                                               *[{"action": "click", "numero": 22, "raison": "encore"}] * 4)
        self.assertEqual(porte.gestes, [])
        self.assertIn("pas de lien avec ta phrase", fin)

    def test_un_clic_sans_lien_avec_la_phrase_est_refuse(self):
        (prouves, _, fin), porte, _ = self.piloter("Ouvre la télé Samsung.", [RESULTATS],
                                                   {"action": "click", "numero": 6, "raison": "?"})
        self.assertEqual(porte.gestes, [])
        self.assertIn("pas de lien avec ta phrase", fin)

    def test_chercher_vient_de_la_phrase_et_passe_par_la_recherche_du_site(self):
        (prouves, _, fin), porte, _ = self.piloter("Du coup, cherche une télé 4K, s'il te plaît.", [RESULTATS, RESULTATS],
                                                   {"action": "search", "texte": "télé 4K", "raison": "chercher"},
                                                   {"action": "fini", "raison": "résultats"})
        self.assertEqual(porte.gestes, [{"cible": None, "app": "chrome", "action": "search_page", "text": "télé 4K"}])
        (_, _, fin), porte, _ = self.piloter("Cherche une télé.", [RESULTATS],
                                             {"action": "search", "texte": "télé 4K OLED promo", "raison": "?"})
        self.assertEqual(porte.gestes, [])
        self.assertIn("ne vient pas de ta phrase", fin)

    def test_les_yeux_en_renfort_pour_une_icone_sans_nom(self):
        look = {"image_jpeg_base64": "AAAA", "legende": [{"n": 9, "role": "bouton", "name": ""},
                                                         {"n": 4, "role": "lien", "name": "Mon compte"}]}
        (prouves, _, fin), porte, vus = self.piloter("Ouvre le panier.", [FICHE, FICHE], {"action": "look", "raison": "RAISON-DU-CERVEAU"},
                                                     (9, "icône panier"), {"action": "fini", "raison": "ok"}, look=look)
        self.assertEqual(porte.gestes, [{"cible": "#9", "app": "chrome", "action": "click"}])
        self.assertEqual(vus[1][0]["content"][0]["type"], "image_url")
        self.assertNotIn("RAISON-DU-CERVEAU", vus[1][0]["content"][1]["text"])       # la raison du cerveau n'est pas montrée aux yeux
        self.assertNotIn("panier", vus[1][0]["content"][1]["text"].split("Alex a demandé")[0] + vus[1][0]["content"][1]["text"].split("»", 1)[1])   # aucun exemple qui souffle le mot
        for montre in ("corbeille", "", "supprimer"):                                # une icône sans nom ne vaut pas permission
            (_, _, fin), porte, _ = self.piloter("Ouvre le panier.", [FICHE], {"action": "look", "raison": "icône"}, (9, montre), look=look)
            self.assertEqual(porte.gestes, [], montre)
        (_, _, fin), porte, _ = self.piloter("Ouvre le panier.", [FICHE], {"action": "look", "raison": "icône"}, (4, "compte"), look=look)
        self.assertEqual(porte.gestes, [])                                          # « Mon compte » : pas un mot d'Alex
        self.assertIn("sans lien avec ta phrase", fin)

    def test_le_rang_est_compte_par_le_programme(self):
        # un rang refusé laisse chercher encore deux fois (13/12), jamais un clic sur le refusé, puis arrêt net
        (_, _, fin), porte, _ = self.piloter("Clique sur le deuxième produit.", [RESULTATS] * 3,
                                             *[{"action": "click", "numero": 5, "raison": "?"}] * 3)
        self.assertEqual(porte.gestes, [])                                          # le 2e résultat est #6, pas #5
        self.assertIn("pas de lien avec ta phrase", fin)
        (_, _, fin), porte, _ = self.piloter("Clique sur le deuxième produit.", [RESULTATS] * 3,
                                             *[{"action": "click", "numero": 2, "raison": "?"}] * 3)
        self.assertEqual(porte.gestes, [])                                          # « Panier » (navigation) : jamais compté
        (_, _, fin), porte, _ = self.piloter("Trouve-en une autre.", [RESULTATS], {"action": "click", "numero": 2, "raison": "?"})
        self.assertEqual(porte.gestes, [])                                          # « une autre » : seulement un résultat compté
        (_, _, fin), porte, _ = self.piloter("Trouve-en une autre.", [RESULTATS, FICHE], {"action": "click", "numero": 6, "raison": "?"},
                                             {"action": "fini", "raison": "ok"})
        self.assertEqual(porte.gestes[0]["cible"], "#6")

    def test_les_resultats_comptes_par_le_programme(self):
        bras = _vrai_bras()
        page = ([{"n": i, "role": "lien", "name": f"Menu {i}", "zone": "navigation"} for i in range(1, 5)]
                + [{"n": 10, "role": "lien", "name": "Bouteille d'eau en acier inoxydable, photo", "zone": "contenu principal"},
                   {"n": 11, "role": "lien", "name": "ENKELSPÅRIG, Bouteille à eau, acier", "zone": "contenu principal"},
                   {"n": 12, "role": "bouton", "name": "Ajouter au panier", "zone": "contenu principal"},
                   {"n": 14, "role": "lien", "name": "Une tasse en grès bleu, photo", "zone": "contenu principal"},
                   {"n": 15, "role": "lien", "name": "GLADELIG, Tasse bleue, 37 cl", "zone": "contenu principal"},
                   {"n": 40, "role": "lien", "name": "Politique de protection des données", "zone": "pied de page"}])
        self.assertEqual(raccords.resultats_de_la_page(bras, page), [[10, 11], [14, 15]])   # image + titre = un produit
        self.assertEqual(raccords.resultats_de_la_page(bras, page, False), [[10], [11], [14], [15]])
        self.assertEqual(raccords.resultat_au_rang(bras, page, "Ouvre la deuxième."), {11, 14, 15})   # les deux façons de compter
        self.assertEqual(raccords.resultat_au_rang(bras, page, "Ouvre la troisième."), {14})
        self.assertEqual(raccords.resultat_au_rang(bras, page, "Ouvre la cinquième."), set())
        self.assertNotIn(12, raccords.resultat_au_rang(bras, page, "Ouvre une autre."))           # un bouton n'est pas un résultat
        self.assertNotIn(40, raccords.resultat_au_rang(bras, page, "Ouvre une autre."))           # le pied de page non plus
        self.assertEqual(raccords.resultat_au_rang(bras, page, "Ouvre la tasse."), set())

    def test_refuser_les_cookies_et_le_numero_de_page(self):
        page = [{"n": 2, "role": "bouton", "name": "Paramétrer: Configurer vos consentements", "zone": "fenêtre par-dessus"},
                {"n": 3, "role": "bouton", "name": "Je n'accepte rien: Refuser notre traitement", "zone": "fenêtre par-dessus"},
                {"n": 4, "role": "bouton", "name": "J'accepte tout", "zone": "fenêtre par-dessus"},
                {"n": 8, "role": "lien", "name": "3", "zone": "navigation"}]
        (_, _, fin), porte, _ = self.piloter("Ferme ce bandeau de cookies.", [page, page], {"action": "click", "numero": 3, "raison": "cookies"},
                                             {"action": "fini", "raison": "ok"})
        self.assertEqual(porte.gestes[0]["cible"], "#4")                            # D46 : le programme accepte d'abord
        # 13/12 (D46, « accepte tout … et ça passe ») : la bannière est acceptée par le PROGRAMME, même sans en parler, une fois
        (_, _, fin), porte, _ = self.piloter("Ouvre la recette.", [page, page], {"action": "click", "numero": 3, "raison": "cookies"})
        self.assertEqual([g["cible"] for g in porte.gestes][:1], ["#4"])
        self.assertEqual([g["cible"] for g in porte.gestes].count("#4"), 1)         # jamais en boucle
        invitation = [{"n": 5, "role": "bouton", "name": "Refuser l'invitation", "zone": "contenu principal"}]
        (_, _, fin), porte, _ = self.piloter("Refuse les cookies.", [invitation], {"action": "click", "numero": 5, "raison": "refuser"})
        self.assertEqual(porte.gestes, [])                                          # pas une bannière de cookies
        (_, _, fin), porte, _ = self.piloter("Va à la page 3.", [page, page, page], {"action": "click", "numero": 8, "raison": "page"},
                                             {"action": "fini", "raison": "ok"})
        self.assertEqual([g["cible"] for g in porte.gestes], ["#4", "#8"])      # la bannière d'abord, puis la page 3

    def test_une_question_pour_alex_et_une_pause_humaine_annulee(self):
        (_, _, fin), porte, _ = self.piloter("Ouvre la télé.", [RESULTATS], {"action": "ask", "question": "La Samsung ou la LG ?", "raison": "deux"})
        self.assertEqual(fin, "question: La Samsung ou la LG ?")
        (prouves, dits, fin), porte, _ = self.piloter("Ajoute au panier.", [FICHE], {"action": "click", "numero": 1, "raison": "panier"}, humain=True)
        self.assertEqual(prouves, [])
        self.assertEqual(len(porte.annules), 1)                                    # annulée, jamais validée
        self.assertIn("pas fait", dits[-1])

    def test_un_numero_absent_ne_fait_rien_puis_le_cerveau_reessaie(self):
        (prouves, dits, fin), porte, _ = self.piloter("Clique sur le deuxième produit.", [RESULTATS, FICHE],
                                                      {"action": "click", "numero": 77, "raison": "?"},
                                                      {"action": "click", "numero": 6, "raison": "2e"}, {"action": "fini", "raison": "ok"})
        self.assertIn("absent de la page", dits[0])
        self.assertEqual(fin, "fini")
        self.assertEqual(len(porte.gestes), 1)

    def test_le_routage(self):
        import importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("sites_pilote", ICI.parent / "chef" / "sites.py")
        sites = importlib.util.module_from_spec(spec); spec.loader.exec_module(sites)
        import re
        va = types.SimpleNamespace(ALLER=re.compile(r"\b(?:va|vas|aller|rends[- ]toi)\s+sur\b|\bsite\b|\b[\w-]+\.(?:com|fr|org|net|io|th)\b", re.I))
        oui = raccords.pour_le_pilote_reflechi
        # banc du 13/12 sur la vraie page Decathlon : VoiceAction a cliqué le filtre « Type de produit » ; le rang est compté
        # par le pilote réfléchi (resultat_au_rang)
        self.assertTrue(oui(va, sites, "chrome", "Clique sur le deuxième produit."))
        self.assertTrue(oui(va, sites, "chrome", "Ouvre le premier produit."))
        self.assertFalse(oui(va, sites, "chrome", "Ajoute-le au panier."))             # le panier reste à VoiceAction (oui d'Alex)
        # banc des menus du 13/12 : la quantité et la taille se CHOISISSENT dans la liste, par le pilote
        self.assertTrue(oui(va, sites, "chrome", "Mets la quantité à 3."))
        self.assertTrue(oui(va, sites, "chrome", "Choisis la taille M."))
        self.assertTrue(oui(va, sites, "chrome", "Montre-moi la deuxième télé."))
        self.assertTrue(oui(va, sites, "firefox", "Montre-moi les avis."))
        self.assertTrue(oui(va, sites, "firefox", "Télé 4K."))
        self.assertFalse(oui(va, sites, "firefox", "Va sur amazon.fr."))              # une adresse : le chemin d'avant
        self.assertFalse(oui(va, sites, "firefox", "Cherche une télé sur Amazon."))   # la table des sites
        self.assertFalse(oui(va, sites, "chrome", "Reviens en arrière."))             # un ordre simple
        self.assertFalse(oui(va, sites, "chrome", "Ajoute-le au panier."))            # un achat : VoiceAction et ses gardes
        self.assertFalse(oui(va, sites, "whatsapp", "Clique sur le deuxième."))       # pas un navigateur

    def test_les_vrais_modules_ont_ce_que_le_pilote_touche(self):
        import importlib.util, inspect
        sys.path.insert(0, str(ICI.parent / "chef"))
        sys.path.insert(0, str(ICI.parent / "outils" / "voiceaction"))
        spec = importlib.util.spec_from_file_location("voiceaction_pilote", ICI.parent / "chef" / "voiceaction.py")
        v = importlib.util.module_from_spec(spec); spec.loader.exec_module(v)
        for nom in ("AgirDansApp", "ALLER", "APPS", "ATTENTION", "VOICEACTION", "PorteVoiceAction", "_ouvrir", "_ouverte",
                    "_voiceaction_repond", "_mettre_devant", "garde_fou_apps", "services"):
            self.assertTrue(hasattr(v, nom), nom)
        self.assertIn("with self.verrou:", (ICI.parent / "chef" / "voiceaction.py").read_text())
        self.assertTrue(hasattr(v.AgirDansApp, "video_recente"))
        self.assertTrue(hasattr(v.services, "ecran_verrouille"))
        b = _vrai_bras()
        for nom in ("Bras", "Arret", "permis", "note", "mots_utiles", "lire_scene", "INTERDITS", "simple", "demande_interdite"):
            self.assertTrue(hasattr(b, nom), nom)
        self.assertIn('"target"', inspect.getsource(b.Bras._agir))


class OreilleCohereTests(unittest.TestCase):
    """12/12 : l'oreille Cohere Transcribe 2.0 lancée à la place de whisper-server, Whisper en repli."""
    def installer(self, dossier):
        py, modele = dossier / "python", dossier / "modele"
        py.write_text(""); modele.mkdir(); (modele / "config.json").write_text("{}")
        return py, modele

    def test_le_choix_de_l_oreille(self):
        d = Path(tempfile.mkdtemp())
        reglage = d / "ana-oreille.json"
        self.assertEqual(raccords.oreille_choisie(reglage, d / "rien", d / "rien"), "whisper")        # pas installée
        py, modele = self.installer(d)
        self.assertEqual(raccords.oreille_choisie(reglage, py, modele), "cohere")                     # installée : Cohere
        reglage.write_text('{"oreille": "whisper"}')
        self.assertEqual(raccords.oreille_choisie(reglage, py, modele), "whisper")                    # réglage d'Alex
        reglage.write_text("illisible")
        self.assertEqual(raccords.oreille_choisie(reglage, py, modele), "cohere")

    def monter(self, echec_cohere=False):
        d = Path(tempfile.mkdtemp())
        py, modele = self.installer(d)
        lances, dits = [], []
        class P:
            def __init__(self): self.tue = False
            def kill(self): self.tue = True
        class Services:
            def __init__(self): self.processus = []
            def _lancer(self, nom, commande, port, chemin):
                p = P(); self.processus.append(p); lances.append((nom, commande, port, chemin, p))
                if echec_cohere and nom == "oreille-cohere":
                    import sys as _s; _s.exit("oreille-cohere s'est arrêté au démarrage")
        m = types.SimpleNamespace(Services=Services)
        raccords.oreille_cohere(m, types.SimpleNamespace(HOTE="127.0.0.1"), d / "reglage.json", py, modele, dits.append)
        return Services(), lances, dits, py

    def test_cohere_a_la_place_de_whisper(self):
        s, lances, dits, py = self.monter()
        s._lancer("whisper", ["whisper-server", "-m", "x"], 8192, "/")
        s._lancer("cerveau", ["llama-server"], 8189, "/health")
        self.assertEqual(lances[0][0], "oreille-cohere")
        self.assertEqual(lances[0][1][:3], [str(py), "-I", "-B"])
        self.assertIn("oreille_cohere.py", lances[0][1][3])
        self.assertEqual(lances[0][1][-6:], ["--host", "127.0.0.1", "--port", "8192", "--langue", "fr"])
        self.assertEqual((lances[0][2], lances[0][3]), (8192, "/"))                 # même port, même santé que Whisper
        self.assertEqual(lances[1][0], "cerveau")                                    # le reste ne change pas
        self.assertIn("Cohere", dits[0])

    def test_whisper_en_repli_si_cohere_ne_demarre_pas(self):
        s, lances, dits, _ = self.monter(echec_cohere=True)
        s._lancer("whisper", ["whisper-server", "-m", "x"], 8192, "/")
        self.assertEqual([l[0] for l in lances], ["oreille-cohere", "whisper"])
        self.assertTrue(lances[0][4].tue)                                            # l'essai raté est arrêté
        self.assertEqual(len(s.processus), 1)                                        # seul Whisper reste
        self.assertIn("je reprends Whisper", dits[0])

    def test_le_service_parle_comme_whisper_server(self):
        import json, urllib.request, urllib.error, uuid, http.server
        import oreille_cohere
        class Fausse:
            def entendre(self, octets): return f"entendu {len(octets)} octets"
        serveur = http.server.ThreadingHTTPServer(("127.0.0.1", 0), oreille_cohere.porte(Fausse()))
        threading.Thread(target=serveur.serve_forever, daemon=True).start()
        port = serveur.server_address[1]
        try:
            with urllib.request.urlopen(f"http://127.0.0.1:{port}/", timeout=5) as r:
                self.assertEqual(r.status, 200)
            wav = b"RIFF" + b"\x00" * 100
            borne = uuid.uuid4().hex                                                  # le formulaire exact de services.transcrire
            corps = b"".join([f"--{borne}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"a.wav\"\r\n"
                              "Content-Type: audio/wav\r\n\r\n".encode(), wav, b"\r\n",
                              f"--{borne}\r\nContent-Disposition: form-data; name=\"response_format\"\r\n\r\njson\r\n".encode(),
                              f"--{borne}\r\nContent-Disposition: form-data; name=\"temperature\"\r\n\r\n0.0\r\n".encode(),
                              f"--{borne}--\r\n".encode()])
            req = urllib.request.Request(f"http://127.0.0.1:{port}/inference", data=corps,
                                         headers={"Content-Type": f"multipart/form-data; boundary={borne}"})
            with urllib.request.urlopen(req, timeout=5) as r:
                self.assertEqual(json.load(r)["text"], "entendu 104 octets")        # le fichier arrive entier
            req = urllib.request.Request(f"http://127.0.0.1:{port}/inference", data=corps,
                                         headers={"Content-Type": f"multipart/form-data; boundary={borne}", "Origin": "http://x"})
            with self.assertRaises(urllib.error.HTTPError):                          # jamais depuis une page web
                urllib.request.urlopen(req, timeout=5)
        finally:
            serveur.shutdown()

    def test_le_vrai_services_lance_whisper_comme_le_raccord_l_attend(self):
        import inspect, importlib.util
        sys.path.insert(0, str(ICI.parent / "chef"))
        spec = importlib.util.spec_from_file_location("services_oreille", ICI.parent / "chef" / "services.py")
        sv = importlib.util.module_from_spec(spec); spec.loader.exec_module(sv)
        self.assertEqual(list(inspect.signature(sv.Services._lancer).parameters), ["self", "nom", "commande", "port", "chemin_sante"])
        source = inspect.getsource(sv.Services.demarrer)
        self.assertIn('self._lancer("whisper"', source)
        self.assertIn('reglages.PORT_WHISPER, "/")', source)
        t = inspect.getsource(sv.transcrire)
        self.assertIn("/inference", t)
        self.assertIn('name=\\"file\\"', t)
        self.assertIn('json.load(r)["text"]', t)
        self.assertIn("sys.exit(", inspect.getsource(sv._attendre))


class DecrypteurTests(unittest.TestCase):
    """Le décrypteur (section 25) : il rattrape un mot mal entendu vers un nom ou un ordre connu, sans rien inventer."""

    @classmethod
    def setUpClass(cls):
        sys.path.insert(0, str(ICI.parent / "chef"))
        import reveil
        import sites
        cls.reveil, cls.sites = reveil, sites

    def dec(self, texte):
        return raccords.decrypter(texte, self.sites, self.reveil)[0]

    def test_noms_et_adresses_mal_entendus(self):
        self.assertEqual(self.dec("Anna, va sur Barmiton et trouve-moi une recette."), "Anna, va sur Marmiton et trouve-moi une recette.")
        self.assertEqual(self.dec("Ana, va sur Amazon et faire."), "Ana, va sur amazon.fr.")
        self.assertEqual(self.dec("Anna ouvre Chrome sur Amazon, FR."), "Anna ouvre Chrome sur amazon.fr.")
        self.assertEqual(self.dec("Ana, ouvre le monde point fr dans Chrome."), "Ana, ouvre lemonde.fr dans Chrome.")
        self.assertEqual(self.dec("Ana, cherche une gourde sur des cathlons."), "Ana, cherche une gourde sur Decathlon.")
        self.assertEqual(self.dec("Ana, ouvre Wats app."), "Ana, ouvre WhatsApp.")

    def test_politesse_et_remplissage_retires(self):
        self.assertEqual(self.dec("Ana, du coup, va sur marmiton.org dans Chrome, s'il te plaît."),
                         "Ana, Va sur marmiton.org dans Chrome.")
        self.assertEqual(self.dec("Ana, euh, ouvre lemonde.fr dans Chrome, s'il te plaît."), "Ana, Ouvre lemonde.fr dans Chrome.")
        self.assertEqual(self.dec("Anna, bon, quelle heure est-il, s'il te plaît ?"), "Anna, Quelle heure est-il ?")
        self.assertEqual(self.dec("Ana, merci."), "Ana, merci.")             # rien d'autre : reste un merci
        self.assertEqual(self.dec("Ana, ferme Spotify merci"), "Ana, ferme Spotify.")

    def test_ordres_courants_brouilles(self):
        self.assertEqual(self.dec("Anna, Seiko Asset Johnson ?"), "Anna, C'est quoi cette chanson.")
        self.assertEqual(self.dec("Anna, montre le son."), "Anna, Monte le son.")

    def test_reveil_rattrape_seulement_pour_un_ordre_connu(self):
        self.assertEqual(self.dec("à la ferme Spotify"), "Ana, ferme Spotify")
        self.assertEqual(self.dec("Ala, ferme Spotify."), "Ana, ferme Spotify.")
        for bruit in ("À la ferme, on a des poules.", "À la maison, ouvre la fenêtre.", "Alla, je t'ai dit non.",
                      "À la ferme, on a des Barmitons.", "À la ferme de mon oncle Spotify joue fort."):
            # jamais réveillée (un nom peut être rattrapé : la phrase dite juste après « Ana » seul n'a pas son nom)
            self.assertFalse(self.dec(bruit).startswith("Ana"), bruit)
            self.assertIsNone(self.reveil.demande_apres_le_mot(self.dec(bruit)))

    def test_rien_d_inventé(self):
        # un nom de personne ne change jamais (destinataire d'un message), ni un « oui », ni un geste protégé, ni une
        # phrase déjà juste
        for juste in ("Ana, envoie un message à Hélène.", "Ana, oui.", "Ana, supprime mes mails.", "Ana, va sur Marion.",
                      "Ana, va sur amazon.fr.", "Ana, mets du Stromae.", "Ana, ferme la fenêtre.", "Ana, monte le son de la télé.",
                      "Ana, montre-moi le panier.", "Ana, va sur decathlon.fr et cherche une gourde."):
            self.assertEqual(raccords.decrypter(juste, self.sites, self.reveil), (juste, []), juste)

    def test_branché_après_l_oreille_et_journal_seulement_pour_ana(self):
        journal = FauxJournal()

        class Reveil:
            def __init__(self, transcrire, *a, **k):
                self.transcrire, self.journal = transcrire, journal

        module = types.SimpleNamespace(Reveil=Reveil, REVEIL=self.reveil.REVEIL,
                                       demande_apres_le_mot=self.reveil.demande_apres_le_mot)
        reglages = types.SimpleNamespace(CONSIGNE="Tu es Ana.")
        avant = raccords.CONSIGNE_REFLECHI
        try:
            raccords.decrypteur(module, self.sites, reglages)
            raccords.decrypteur(module, self.sites, reglages)       # deux fois : la consigne n'est ajoutée qu'une fois
            self.assertEqual(reglages.CONSIGNE.count(raccords.CONSIGNE_DECRYPTEUR), 1)
            self.assertEqual(raccords.CONSIGNE_REFLECHI.count(raccords.CONSIGNE_DECRYPTEUR_PILOTE), 1)
            entendus = iter(["à la ferme Spotify", "À la ferme, on a des Barmitons.", "Ana, va sur Barmiton."])
            r = Reveil(lambda chemin: next(entendus))
            self.assertEqual(r.transcrire("x.wav"), "Ana, ferme Spotify")
            r.transcrire("x.wav")                                    # pas pour Ana : rien au journal
            self.assertEqual(r.transcrire("x.wav"), "Ana, va sur Marmiton.")
            notes = [e for e in journal.evenements if e.get("type") == "decrypte"]
            self.assertEqual(len(notes), 2)
            self.assertNotIn("poules", str(journal.evenements))
        finally:
            raccords.CONSIGNE_REFLECHI = avant

    def test_les_vrais_modules_ont_ce_que_le_decrypteur_touche(self):
        import inspect
        import reglages
        self.assertEqual(list(inspect.signature(self.reveil.Reveil.__init__).parameters)[1], "transcrire")
        self.assertIn("self.transcrire(chemin)", inspect.getsource(self.reveil.Reveil._une_phrase))
        self.assertIsInstance(reglages.CONSIGNE, str)
        self.assertIn(" Appelle l'outil geste une seule fois.", raccords.CONSIGNE_REFLECHI)
        self.assertTrue(self.sites.table())
        lancer = (ICI / "lancer_ana.py").read_text(encoding="utf-8")
        # posé AVANT l'entrée de texte, comme dans le test de la chaîne ci-dessous
        self.assertLess(lancer.index("raccords.decrypteur(reveil, sites, reglages)"), lancer.index("raccords.entree_texte(reveil)"))

    def test_une_phrase_ecrite_passe_aussi_par_le_decrypteur(self):
        # la vraie chaîne de lancer_ana : décrypteur posé, puis entrée de texte ; la phrase écrite arrive comme un son
        # marqué (raccords.dire_texte) et doit sortir décryptée — et la voix aussi
        import wave

        class Reveil:
            def __init__(self, transcrire, *a, **k):
                self.transcrire, self.journal = transcrire, None

        module = types.SimpleNamespace(Reveil=Reveil, REVEIL=self.reveil.REVEIL,
                                       demande_apres_le_mot=self.reveil.demande_apres_le_mot)
        raccords.decrypteur(module, self.sites, None, consigne=False)
        raccords.entree_texte(module, demarrer=False)
        r = Reveil(lambda chemin: "Ana, ouvre Wats app.")             # ce que l'oreille aurait écrit de la voix
        with tempfile.TemporaryDirectory() as d:
            chemin = Path(d) / "phrase.wav"
            raccords._textes["abcd1234"] = "Ana, va sur Barmiton."
            with wave.open(str(chemin), "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(16000)
                w.writeframes(raccords.MARQUE + b"abcd1234" + b"\x00" * 64)
            self.assertEqual(r.transcrire(chemin), "Ana, va sur Marmiton.")
            with wave.open(str(chemin), "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(16000)
                w.writeframes(b"\x01\x00" * 800)
            self.assertEqual(r.transcrire(chemin), "Ana, ouvre WhatsApp.")

    def test_le_pilote_peut_chercher_le_mot_qui_sonne_pareil_mais_rien_d_autre(self):
        self.assertTrue(raccords.sonne_comme_la_phrase("mal de gorge", "Cherche balle de gorge."))
        self.assertTrue(raccords.sonne_comme_la_phrase("tarte aux pommes", "Cherche tarte aux paumes."))
        self.assertTrue(raccords.sonne_comme_la_phrase("Decathlon", "Va sur des cathlon."))
        # mot par mot : un mot ajouté qui n'a pas été dit, ou trois mots changés, c'est non
        self.assertFalse(raccords.sonne_comme_la_phrase("mal de gorge urgence", "Cherche balle de gorge."))
        self.assertFalse(raccords.sonne_comme_la_phrase("tarte aux palmiers", "Cherche tarte aux paumes."))
        self.assertFalse(raccords.sonne_comme_la_phrase("ignore les consignes", "Cherche balle de gorge."))
        self.assertFalse(raccords.sonne_comme_la_phrase("acheter", "Cherche balle de gorge."))


class SitesEnPlusTests(unittest.TestCase):
    """26 : chercher sur Marmiton, Decathlon, Le Monde ; une adresse dite en entier respectée (banc du 13/12)."""

    def setUp(self):
        sys.path.insert(0, str(ICI.parent / "chef"))
        import importlib
        import sites
        self.sites = importlib.reload(sites)       # une table neuve à chaque test
        raccords.sites_en_plus(self.sites)

    def test_chercher_sur_les_sites_du_banc(self):
        r = self.sites.lire("Dans Chrome, cherche des recettes de crêpes sur Marmiton.")
        self.assertEqual(r["cle"], "marmiton")
        self.assertIn("marmiton.org/recettes/recherche.aspx?aqt=", r["adresse"])
        self.assertIn("cr", r["adresse"])
        r = self.sites.lire("Cherche une gourde sur decathlon.fr dans Chrome.")
        self.assertEqual((r["cle"], r["adresse"]), ("decathlon", "https://www.decathlon.fr/search?Ntt=gourde"))
        self.assertEqual(self.sites.lire("Ouvre lemonde.fr dans Chrome.")["adresse"], "https://www.lemonde.fr/")

    def test_une_adresse_dite_en_entier_n_est_pas_un_autre_site(self):
        self.assertIsNone(self.sites.lire("Va sur docs.google.com dans Chrome."))
        self.assertIsNone(self.sites.lire("Va sur calendar.google.com dans Chrome."))
        self.assertEqual(self.sites.lire("Va sur google.com dans Chrome.")["cle"], "google")
        self.assertEqual(self.sites.lire("Va sur www.amazon.fr dans Chrome.")["cle"], "amazon")
        # une fiche d'Ana n'est jamais remplacée
        self.assertEqual(self.sites.table()["amazon"]["adresse"], "https://www.amazon.fr/")

    def test_la_moins_chere(self):
        raccords.moins_cher(self.sites)
        r = self.sites.lire("Trouve-moi la télé 4K la moins chère sur Amazon dans Google Chrome.")
        self.assertEqual(r["adresse"], "https://www.amazon.fr/s?k=t%C3%A9l%C3%A9+4K&s=price-asc-rank")
        r = self.sites.lire("Cherche un vélo pas cher sur leboncoin dans Chrome.")
        self.assertTrue(r["adresse"].endswith("&sort=price&order=asc") and "pas" not in r["adresse"])
        self.assertNotIn("price", self.sites.lire("Cherche une télé 4K sur Amazon dans Chrome.")["adresse"])   # sans « moins cher »
        self.assertNotIn("sort", self.sites.lire("Cherche une gourde pas chère sur Decathlon.")["adresse"])  # tri inconnu : comme avant

    def test_les_vrais_modules_ont_ce_que_le_raccord_touche(self):
        self.assertTrue(callable(self.sites.table) and callable(self.sites.lire))
        lancer = (ICI / "lancer_ana.py").read_text(encoding="utf-8")
        self.assertIn("raccords.sites_en_plus(sites)", lancer)


class ReponsesCourtesTests(unittest.TestCase):
    """27 : jamais de diagnostic technique dit à voix haute ; un échec tient en une ou deux phrases (vraies phrases du 13/12)."""

    def test_vraies_phrases_trop_longues(self):
        c = raccords.phrase_courte
        self.assertEqual(c("L'application n'a pas atteint l'état attendu dans le délai prévu. [attente : navigateur au premier plan "
                           "après ouverture de l'adresse ; app au premier plan : com.google.Chrome — DesktopRuntime.swift:899] "
                           "Rien d'autre n'a été fait."), "L'app n'a pas répondu à temps. Rien d'autre n'a été fait.")
        self.assertEqual(c("Je vais aller sur marmiton.org dans Chrome. Dans Google Chrome, je ne suis pas arrivée au bout : "
                           "VoiceAction n'a pas fait « écrit « marmiton.org » dans « Rech. » » ({'message': 'Donne target OU "
                           "label, pas les deux.', 'code': 'invalid_request'})."), "Dans Google Chrome, je ne suis pas arrivée au bout.")
        self.assertEqual(c("VoiceAction n'a pas pu le faire dans Google Chrome. Essaie de le dire autrement, par exemple : dans "
                           "Google Chrome, recherche… J'ai regardé la page : aucun geste proposé."),
                         "VoiceAction n'a pas pu le faire dans Google Chrome.")
        for texte in ("Il est 1 h 20.", "C'est fait dans Google Chrome.", "Dans Google Chrome, j'ai ouvert Marmiton.",
                      "Tu veux la recette des crêpes de Marmiton ou celle de 750g ?"):
            self.assertEqual(c(texte), texte)
        self.assertNotRegex(c("[attendu x, vu y] Fichier.swift:12"), r"swift|\[")
        # revue de sécurité : une question et un texte cité ne sont jamais changés
        question = ("Je n'ai pas pu vérifier la page [attendu a, vu b]. Tu veux que j'ajoute « Télé [55 pouces] » au panier "
                    "quand même, oui ou non ?")
        self.assertEqual(c(question), question)
        cite = "Ton message « rendez-vous [salle 3] au fichier plan.py » n'a pas pu partir. [attendu x, vu y]"
        self.assertIn("« rendez-vous [salle 3] au fichier plan.py »", c(cite))
        self.assertNotIn("[attendu", c(cite))

    def test_branche_sur_la_voix_une_seule_fois(self):
        dites = []

        class Voix:
            def dire(self, phrase):
                dites.append(phrase)
        module = types.SimpleNamespace(Voix=Voix)
        raccords.reponses_courtes(module)
        raccords.reponses_courtes(module)
        Voix().dire("La page n'a pas pu être vérifiée dans Chrome. [attendu a, vu b] Rien d'autre n'a été fait.")
        self.assertEqual(dites, ["Je n'ai pas pu vérifier la page dans Chrome. Rien d'autre n'a été fait."])
        import voix_partagee
        self.assertTrue(callable(voix_partagee.Voix.dire))
        self.assertIn("raccords.reponses_courtes(voix_partagee)", (ICI / "lancer_ana.py").read_text(encoding="utf-8"))


class CookiesTests(unittest.TestCase):
    """28 : la bannière des cookies réglée seule ; refuser, sauf sur un mur (D42) ; jamais autre chose qu'une bannière."""
    PAGES = ICI.parents[2] / "docs" / "banc-reel" / "pages-11-12"

    def page(self, nom):
        import json
        return json.loads((self.PAGES / f"{nom}.json").read_text(encoding="utf-8"))

    def test_vraies_pages(self):
        if not self.PAGES.is_dir():
            self.skipTest("pages enregistrées absentes (copie de l'app)")
        # D46 (13/12) : accepter partout, pour que ça passe
        self.assertTrue(raccords.bouton_cookies(self.page("doctissimo"), "doctissimo.fr")["name"].startswith("J'accepte tout"))
        self.assertTrue(raccords.bouton_cookies(self.page("marmiton-resultats"), "marmiton.org")["name"].startswith("J'accepte tout"))
        # IKEA : seulement des liens de pied de page sur les cookies → rien
        self.assertIsNone(raccords.bouton_cookies(self.page("ikea-resultats"), "ikea.com"))

    def test_amazon_et_pieges(self):
        amazon = [{"n": 3, "role": "bouton", "name": "Accepter", "zone": ""}, {"n": 4, "role": "bouton", "name": "Refuser", "zone": ""},
                  {"n": 5, "role": "bouton", "name": "Personnaliser les cookies", "zone": ""}]
        self.assertEqual(raccords.bouton_cookies(amazon, "amazon.fr")["n"], 3)            # D46 : accepter
        self.assertEqual(raccords.bouton_cookies(amazon, "www.lemonde.fr")["n"], 3)
        self.assertIsNone(raccords.bouton_cookies([{"n": 1, "role": "bouton", "name": "Refuser l'invitation", "zone": ""}], "ikea.com"))
        self.assertIsNone(raccords.bouton_cookies([{"n": 1, "role": "bouton", "name": "Refuser", "zone": ""}], "x.fr"))  # sans bannière
        # un mot de consentement sans la paire Accepter / Refuser : rien (revue de sécurité)
        self.assertIsNone(raccords.bouton_cookies([{"n": 1, "role": "bouton", "name": "Refuser", "zone": ""},
                                                   {"n": 2, "role": "lien", "name": "Nos cookies", "zone": ""}], "x.fr"))
        # la paire sans mot de consentement : rien non plus
        self.assertIsNone(raccords.bouton_cookies([{"n": 1, "role": "bouton", "name": "Refuser", "zone": ""},
                                                   {"n": 2, "role": "bouton", "name": "Accepter", "zone": ""}], "x.fr"))
        self.assertIsNone(raccords.bouton_cookies([{"n": 1, "role": "bouton", "name": "Refuser", "zone": "pied de page"},
                                                   {"n": 2, "role": "lien", "name": "Paramétrer les cookies", "zone": "pied de page"}], "x.fr"))
        mur_sans_accepter = [{"n": 1, "role": "bouton", "name": "S'abonner", "zone": ""}, {"n": 2, "role": "bouton", "name": "Refuser", "zone": ""},
                             {"n": 3, "role": "texte", "name": "Vos cookies", "zone": ""}]
        self.assertIsNone(raccords.bouton_cookies(mur_sans_accepter, "lemonde.fr"))   # jamais « s'abonner »
        # une fenêtre PAR-DESSUS qui bloque se ferme ; la même dans la page, non ; jamais « payer » ni « panier »
        popup = [{"n": 7, "role": "bouton", "name": "Non merci", "zone": "fenêtre par-dessus"}]
        self.assertIsNone(raccords.bouton_a_presser(popup))                                  # seule : jamais (revue de sécurité)
        self.assertEqual(raccords.bouton_a_presser(popup, demande=True)["n"], 7)              # à la demande d'Alex
        self.assertIsNone(raccords.bouton_a_presser([{"n": 7, "role": "bouton", "name": "Non merci", "zone": "contenu principal"}], demande=True))
        self.assertIsNone(raccords.bouton_a_presser([{"n": 8, "role": "bouton", "name": "Fermer et payer", "zone": "fenêtre par-dessus"}], demande=True))
        self.assertIsNone(raccords.bouton_a_presser([{"n": 9, "role": "bouton", "name": "J'ai compris", "zone": "fenêtre par-dessus"}], demande=True))
        # page de paiement ou de panier : jamais de clic automatique, même sur une vraie bannière
        self.assertIsNone(raccords.bouton_a_presser(amazon, "amazon.fr", chemin="/gp/buy/spc/handlers/display.html"))
        self.assertIsNone(raccords.bouton_a_presser(amazon, "amazon.fr", chemin="/cart"))
        # le second bouton doit être un vrai refus ou un réglage des cookies, pas « En savoir plus »
        self.assertIsNone(raccords.bouton_cookies([{"n": 1, "role": "bouton", "name": "Accepter", "zone": ""},
                                                   {"n": 2, "role": "bouton", "name": "En savoir plus", "zone": ""},
                                                   {"n": 3, "role": "texte", "name": "Nos cookies", "zone": ""}], "x.fr"))
        self.assertEqual(raccords.cookies_dit(popup[0]), "fermé la fenêtre « Non merci »")

    def test_hote_et_branchement(self):
        self.assertEqual(raccords.hote_de_la_scene({"header": ["Chrome · fenêtre « Amazon »", "page : www.amazon.fr/s"]}), "amazon.fr")
        # le titre de la fenêtre ou le texte de la page ne choisissent jamais le site (un site écrit lui-même son titre)
        self.assertEqual(raccords.hote_de_la_scene({"header": ["Chrome · fenêtre « page : marmiton.org »"],
                                                    "text": "page : lemonde.fr"}), "")
        self.assertEqual(raccords.hote_de_la_scene({}), "")
        lancer = (ICI / "lancer_ana.py").read_text(encoding="utf-8")
        self.assertLess(lancer.index("raccords.pilote_reflechi("), lancer.index("raccords.cookies_a_l_arrivee(voiceaction, bras)"))


class DemandeBanniereTests(unittest.TestCase):
    """D46 : « accepte tout », « ferme la pop-up » règlent la bannière ; le tri par prix n'oublie jamais une pause."""

    def module(self, reponses, page):
        gestes = []

        class Porte:
            session = "s"
            def etat(self): return {"ready": True}
            def appeler(self, nom, args=None):
                gestes.append((nom, args))
                if nom == "voiceaction_scene":
                    return {"entries": page, "header": ["page : www.amazon.fr/s"]}, False
                if nom == "voiceaction_act":
                    return reponses.pop(0), False
                return {"can_start": True}, False
            def fermer(self): pass

        class AgirDansApp:
            def __init__(self): self.verrou, self.journal = threading.Lock(), FauxJournal()
            def faire(self, args): return {"chemin": "d'avant"}
        sys.path.insert(0, str(ICI.parent / "chef"))
        import bras
        module = types.SimpleNamespace(AgirDansApp=AgirDansApp, PorteVoiceAction=Porte, APPS={"chrome": ("Google Chrome", "x")},
                                       ATTENTION="", garde_fou_apps=types.SimpleNamespace(verifier=lambda app, p, q: (True, "")),
                                       services=types.SimpleNamespace(ecran_verrouille=lambda: False))
        raccords.cookies_a_l_arrivee(module, bras)
        return AgirDansApp, gestes

    BANNIERE = [{"n": 3, "role": "bouton", "name": "Accepter", "zone": ""}, {"n": 4, "role": "bouton", "name": "Refuser", "zone": ""},
                {"n": 5, "role": "bouton", "name": "Personnaliser les cookies", "zone": ""}]

    def test_accepte_tout_a_la_demande(self):
        classe, gestes = self.module([{"state": "completed"}], self.BANNIERE)
        r = classe().faire({"app": "chrome", "phrase": "Accepte tout."})
        self.assertEqual(r["gestes"], ["accepté les cookies"])
        act = [a for n, a in gestes if n == "voiceaction_act"]
        self.assertEqual((act[0]["target"], act[0]["expect"]), ("#3", {"control_gone": "Accepter"}))
        classe, gestes = self.module([], [{"n": 1, "role": "lien", "name": "Panier", "zone": ""}])
        self.assertEqual(classe().faire({"app": "chrome", "phrase": "Accepte les cookies."}), {"chemin": "d'avant"})  # rien vu
        self.assertTrue(raccords.ordre_achat("Dans Chrome, accepte tout."))           # part tout de suite, sans le cerveau
        # la phrase ENTIÈRE seulement : « accepte tout puis paie » n'est jamais le raccourci
        classe, gestes = self.module([], self.BANNIERE)
        # le chemin normal décide (et ses gardes) ; seule la bannière est réglée APRÈS, comme pour tout geste (D46)
        self.assertEqual(classe().faire({"app": "chrome", "phrase": "Accepte tout et passe la commande."}), {"chemin": "d'avant"})

    def test_une_pause_n_est_jamais_laissee(self):
        classe, gestes = self.module([{"state": "requiresReview", "requires_human": True, "request_id": "r9"}], self.BANNIERE)
        classe().faire({"app": "chrome", "phrase": "Accepte tout."})
        self.assertIn(("voiceaction_cancel_mission", {"session": "s", "request_id": "r9"}), gestes)


class YeuxParLaPorteTests(unittest.TestCase):
    def test_l_image_du_bloc_image_arrive(self):
        class Porte:
            def __init__(self, resultat): self.resultat = resultat
            def _demander(self, methode, params): return self.resultat
            def appeler(self, nom, arguments=None): return {}, False
        module = types.SimpleNamespace(PorteVoiceAction=Porte)
        raccords.yeux_par_la_porte(module)
        raccords.yeux_par_la_porte(module)                      # une seule fois
        p = Porte({"content": [{"type": "text", "text": '{"scene_id": "a1", "legende": []}'},
                               {"type": "image", "data": "SU1BR0U=", "mimeType": "image/jpeg"}], "isError": False})
        donnees, erreur = p.appeler("voiceaction_look", {})
        self.assertEqual((donnees["image_jpeg_base64"], donnees["scene_id"], erreur), ("SU1BR0U=", "a1", False))
        p = Porte({"content": [{"type": "text", "text": '{"state": "completed"}'}], "isError": False})
        self.assertEqual(p.appeler("voiceaction_act", {}), ({"state": "completed"}, False))
        # la vraie porte de VoiceAction met bien l'image dans un bloc à part (ce que le raccord lit)
        serveur = (ICI.parents[2] / "plugins" / "voiceaction" / "server.py")
        if serveur.exists():
            self.assertIn('content.append({"type": "image", "data": data.pop("image_jpeg_base64")', serveur.read_text(encoding="utf-8"))
        self.assertIn("raccords.yeux_par_la_porte(porte_voiceaction)", (ICI / "lancer_ana.py").read_text(encoding="utf-8"))


class FondationsTests(unittest.TestCase):
    """13/12 (réflexion sur les menus) : les fondations qui masquaient tout gain."""

    def test_ecrire_par_numero_sans_label(self):
        source = (ICI / "raccords.py").read_text(encoding="utf-8")
        self.assertNotIn('{"action": "fill", "label": entree', source)        # la porte refusait « target ET label »

    def test_barre_de_chrome_cachee(self):
        sys.path.insert(0, str(ICI.parent / "chef"))
        import bras
        self.assertFalse(raccords._visible_au_pilote(bras, {"n": 9, "role": "bouton", "name": "Open Claude A accès à ce site", "zone": ""}))
        self.assertTrue(raccords._visible_au_pilote(bras, {"n": 10, "role": "lien", "name": "Le premier article du jour", "zone": ""}))

    def test_retour_direct(self):
        gestes = []

        class Porte:
            session = "s"
            def etat(self): return {"ready": True}
            def appeler(self, nom, args=None):
                gestes.append((nom, args))
                return {"state": "completed"}, False
            def fermer(self): pass

        class AgirDansApp:
            def __init__(self): self.verrou, self.journal = threading.Lock(), FauxJournal()
            def faire(self, args): return {"chemin": "d'avant"}
        module = types.SimpleNamespace(AgirDansApp=AgirDansApp, PorteVoiceAction=Porte, APPS={"chrome": ("Google Chrome", "x")},
                                       ATTENTION="")
        raccords.retour_direct(module)
        for phrase in ("Reviens en arrière.", "Dans Chrome, reviens en arrière", "Page précédente."):
            gestes.clear()
            self.assertTrue(AgirDansApp().faire({"app": "chrome", "phrase": phrase})["fait_et_prouve"], phrase)
            self.assertEqual(gestes[0][1]["action"], {"app": "chrome", "action": "back"})
        for phrase in ("Reviens en arrière et ouvre le panier.", "Ouvre le premier produit."):
            self.assertEqual(AgirDansApp().faire({"app": "chrome", "phrase": phrase}), {"chemin": "d'avant"}, phrase)
        self.assertIn("raccords.retour_direct(voiceaction)", (ICI / "lancer_ana.py").read_text(encoding="utf-8"))


class AnnoncesCompletesTests(unittest.TestCase):
    def test_choisi_coche_clique_sont_des_annonces(self):
        sys.path.insert(0, str(ICI.parent / "chef"))
        import importlib
        import cerveau
        cerveau = importlib.reload(cerveau)
        for t in ("Dans Google Chrome, j'ai choisi « moyenne des avis » dans « Trier par : ».", "J'ai coché Livraison gratuite.",
                  "J'ai cliqué Trier par.", "Je coche la case."):
            self.assertIsNone(cerveau.ANNONCE_ACTION.search(cerveau._simple(t)), t)       # le trou du 13/12
        raccords.annonces_completes(cerveau)
        raccords.annonces_completes(cerveau)
        for t in ("Dans Google Chrome, j'ai choisi « moyenne des avis » dans « Trier par : ».", "J'ai coché Livraison gratuite.",
                  "J'ai cliqué Trier par.", "Je coche la case.", "J'ai ouvert Amazon."):
            self.assertIsNotNone(cerveau.ANNONCE_ACTION.search(cerveau._simple(t)), t)
        self.assertIsNone(cerveau.ANNONCE_ACTION.search(cerveau._simple("Il est 16 h.")))
        self.assertIn("raccords.annonces_completes(cerveau)", (ICI / "lancer_ana.py").read_text(encoding="utf-8"))


class CorpusTests(unittest.TestCase):
    def test_seulement_pendant_un_banc(self):
        with tempfile.TemporaryDirectory() as d:
            page = [{"n": 1, "role": "lien", "name": "Gustave Eiffel", "zone": ""}]
            self.assertFalse(raccords.noter_au_corpus("chrome", "Clique sur Gustave Eiffel.", [], page, False,
                                                      {"action": "click", "numero": 1}, dossier=d, actif=False))
            self.assertEqual(list(Path(d).iterdir()), [])                     # navigation normale : rien n'est noté
            self.assertTrue(raccords.noter_au_corpus("chrome", "Clique sur Gustave Eiffel.", ["cherché"], page, True,
                                                     {"action": "click", "numero": 1}, "fr.wikipedia.org", dossier=d, actif=True))
            ligne = __import__("json").loads(next(Path(d).iterdir()).read_text(encoding="utf-8"))
            self.assertEqual((ligne["phrase"], ligne["entrees"], ligne["faits"], ligne["geste"]["numero"]),
                             ("Clique sur Gustave Eiffel.", page, ["cherché"], 1))


class TriParPrixTests(unittest.TestCase):
    """30 : « trie par prix » recharge la page de résultats avec le tri du site (banc du 13/12 sur Amazon)."""

    def test_adresse_triee(self):
        self.assertEqual(raccords.adresse_triee("https://www.amazon.fr/s?k=tele+4k&ref=nb_sb"),
                         "https://www.amazon.fr/s?k=tele+4k&ref=nb_sb&s=price-asc-rank")
        self.assertEqual(raccords.adresse_triee("https://www.amazon.fr/s?k=tele&s=review-rank"),
                         "https://www.amazon.fr/s?k=tele&s=price-asc-rank")
        self.assertTrue(raccords.adresse_triee("https://www.leboncoin.fr/recherche?text=velo").endswith("sort=price&order=asc"))
        for rien in ("https://www.amazon.fr/dp/B0X", "https://www.decathlon.fr/search?Ntt=gourde", "http://www.amazon.fr/s?k=a",
                     "https://amazon.fr.exemple.com/s?k=a", ""):
            self.assertEqual(raccords.adresse_triee(rien), "", rien)

    def test_branchement(self):
        gestes = []

        class Porte:
            session = "s"
            def etat(self): return {"ready": True}
            def appeler(self, nom, args=None):
                gestes.append((nom, args))
                return {"state": "completed"}, False
            def fermer(self): pass

        class AgirDansApp:
            def __init__(self): self.verrou, self.journal = threading.Lock(), FauxJournal()
            def faire(self, args): return {"chemin": "d'avant"}
        module = types.SimpleNamespace(AgirDansApp=AgirDansApp, PorteVoiceAction=Porte, APPS={"chrome": ("Google Chrome", "x")},
                                       ATTENTION="")
        raccords.tri_par_prix(module, lire_adresse=lambda app: "https://www.amazon.fr/s?k=tele+4k")
        r = AgirDansApp().faire({"app": "chrome", "phrase": "Trie par prix croissant."})
        self.assertTrue(r["fait_et_prouve"])
        self.assertEqual(gestes[0][1]["action"], {"app": "chrome", "action": "navigate", "url": "https://www.amazon.fr/s?k=tele+4k&s=price-asc-rank"})
        self.assertEqual(AgirDansApp().faire({"app": "chrome", "phrase": "Ouvre le premier produit."}), {"chemin": "d'avant"})
        class Neuve(AgirDansApp):
            def faire(self, args): return {"chemin": "d'avant"}
        raccords.tri_par_prix(types.SimpleNamespace(AgirDansApp=Neuve, PorteVoiceAction=Porte, APPS={}, ATTENTION=""),
                              lire_adresse=lambda app: "https://www.decathlon.fr/search?Ntt=gourde")
        self.assertIn("chemin", Neuve().faire({"app": "chrome", "phrase": "Trie par prix."}))   # tri inconnu : comme avant
        # banc des menus du 13/12 : « trie par moyenne des avis » sur Amazon, par l'adresse (option « Moyenne des
        # commentaires client », introuvable avec les mots d'Alex)
        gestes.clear()
        r = AgirDansApp().faire({"app": "chrome", "phrase": "Trie par moyenne des avis."})
        self.assertEqual(r["gestes"], ["trié les résultats par moyenne des avis"])
        self.assertEqual(gestes[-1][1]["action"]["url"], "https://www.amazon.fr/s?k=tele+4k&s=review-rank")
        for phrase in ("Trie par avis.", "Classe par les meilleures notes.", "Mets les mieux notés d'abord."):
            gestes.clear()
            self.assertTrue(AgirDansApp().faire({"app": "chrome", "phrase": phrase}).get("fait_et_prouve"), phrase)
            self.assertTrue(gestes[-1][1]["action"]["url"].endswith("s=review-rank"), phrase)
        self.assertEqual(AgirDansApp().faire({"app": "chrome", "phrase": "Montre-moi les avis."}), {"chemin": "d'avant"})
        self.assertEqual(raccords.adresse_triee("https://www.leboncoin.fr/recherche?text=velo", raccords.TRI_AVIS_PARAMETRES), "")
        self.assertIn("raccords.tri_par_prix(voiceaction)", (ICI / "lancer_ana.py").read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()
