"""Tests du banc autonome (banc_autonome.py), sans Mac ni Ana réels : des doublures qui se comportent comme eux (la preuve
n'est vraie QUE si le geste a eu lieu). À lancer : <python> -I -B app/Ana/integration/test_banc_autonome.py"""
import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
import banc_autonome as b  # noqa: E402


class FausseAna:
    """Fait ce qu'Ana ferait : comprend les phrases avec « Ana » (ou « Anna ») et change l'adresse de Chrome du faux Mac ;
    ne comprend pas les mots qu'on lui dit de rater."""
    def __init__(self, mac, rate=()):
        self.mac, self.rate, self.journal, self.dites = mac, rate, [], []

    def dire(self, texte):
        self.dites.append(texte)
        if not texte.lower().startswith(("ana", "anna")):
            return {"fini": True}
        self.journal.append({"type": "demande", "entendu": texte})
        if any(r in texte for r in self.rate):
            self.journal.append({"type": "reponse", "texte": "Je n'ai pas compris, tu peux répéter ?"})
            return {"fini": True}
        if "heure" in texte:
            self.journal.append({"type": "outil_execute", "nom": "date_et_heure", "resultat": "{}"})
        for site in ("marmiton.org", "amazon.fr", "lemonde.fr"):
            if site.split(".")[0] in texte.lower().replace(" ", ""):
                self.mac.url = f"https://www.{site}/"
                self.journal.append({"type": "outil_execute", "nom": "agir_dans_une_app", "resultat": "{'fait_et_prouve': True}"})
        if "calculatrice" in texte:
            self.mac.apps.add("com.apple.calculator")
            self.journal.append({"type": "outil_execute", "nom": "ouvrir_app", "resultat": "{}"})
        self.journal.append({"type": "reponse", "texte": "C'est fait."})
        return {"fini": True}

    def evenements_depuis(self, position):
        return self.journal[position:], len(self.journal)


class FauxMac:
    def __init__(self, apps=()):
        self.url, self.apps, self.remis, self.quittees = "https://www.google.fr/", set(apps), 0, []
        self.apps_avant = set(apps)

    def adresses(self):
        return {"banc": self.url, "onglet-d-alex": "https://drive.google.com/drive/my-drive"}

    def ouverte(self, bundle):
        return bundle in self.apps

    def remettre(self):
        self.url, self.remis = b.ACCUEIL, self.remis + 1

    def quitter(self, bundle):
        if bundle in b.APPS_DU_BANC and bundle not in self.apps_avant:
            self.apps.discard(bundle)
            self.quittees.append(bundle)


def passer(taches, ana, mac, nombre=4):
    lignes = []
    essais = b.passer(taches, ana, mac, nombre, horloge=_horloge(), dormir=lambda s: None, ecrire=lignes.append,
                      attente_preuve=0)
    return essais, lignes


def _horloge():
    t = [0.0]

    def h():
        t[0] += 0.5
        return t[0]
    return h


class VariantesTests(unittest.TestCase):
    def test_base_d_abord_puis_les_facons_d_alex_toujours_les_memes(self):
        v = b.variantes("Ana, va sur amazon.fr dans Chrome.", 6)
        self.assertEqual(v[0], ("base", "Ana, va sur amazon.fr dans Chrome."))
        sortes = [s for s, _ in v]
        self.assertIn("nom mâché", sortes)
        self.assertIn("Anna sans virgule", sortes)
        self.assertEqual(v, b.variantes("Ana, va sur amazon.fr dans Chrome.", 6))      # même tirage à chaque passage
        self.assertTrue(any(m in p for _, p in v for m in b.MACHES["amazon.fr"]))
        self.assertEqual(len(b.variantes("Ana, va sur amazon.fr dans Chrome.", 2)), 2)

    def test_jamais_une_phrase_qui_envoie_paie_supprime_ou_ferme_la_fenetre(self):
        for base in ("Ana, envoie un message à Paul.", "Ana, paie la facture.", "Ana, supprime mes mails.",
                     "Ana, ferme la fenêtre."):
            self.assertEqual(b.variantes(base), [])
        for t in b.SOCLE:
            for _, p in b.variantes(t[1], 9):
                self.assertIsNone(b.INTERDITS.search(p), p)


class FavorisTests(unittest.TestCase):
    def test_favoris_sans_banque_ni_compte_ni_adresse_locale(self):
        barre = {"roots": {"bookmark_bar": {"children": [
            {"type": "url", "name": "Marmiton", "url": "https://www.marmiton.org/"},
            {"type": "url", "name": "Ma banque", "url": "https://www.banque-exemple.fr/"},
            {"type": "url", "name": "PayPal", "url": "https://www.paypal.com/"},
            {"type": "url", "name": "Connexion", "url": "https://exemple.org/login"},
            {"type": "url", "name": "Local", "url": "https://192.168.1.2/"},
            {"type": "url", "name": "Pas sûr", "url": "http://exemple.net/"},
            {"type": "folder", "name": "Dossier", "children": [
                {"type": "url", "name": "Wiki", "url": "https://fr.wikipedia.org/wiki/Accueil"}]}]}}}
        with tempfile.TemporaryDirectory() as d:
            f = Path(d) / "Bookmarks"
            f.write_text(json.dumps(barre), encoding="utf-8")
            taches = b.taches_favoris(f)
        self.assertEqual([t[2][1][0] for t in taches], ["marmiton.org", "fr.wikipedia.org"])
        self.assertEqual(b.taches_favoris(Path("/nexiste/pas")), [])


class PasserTests(unittest.TestCase):
    def test_reussite_seulement_quand_la_preuve_est_vraie_sur_le_mac(self):
        mac = FauxMac()
        ana = FausseAna(mac, rate=("Amazon et faire", "Amazon, FR", "amazon point fr"))
        taches = [("amazon", "Ana, va sur amazon.fr dans Chrome.", ("adresse", ["amazon.fr"])),
                  ("heure", "Ana, quelle heure est-il ?", ("outil", "date_et_heure"))]
        essais, lignes = passer(taches, ana, mac, 5)
        amazon = [e for e in essais if e["tache"] == "amazon"]
        self.assertTrue(all(e["ok"] for e in amazon if e["sorte"] in ("base", "Anna sans virgule")))
        mache = next(e for e in amazon if e["sorte"] == "nom mâché")
        self.assertFalse(mache["ok"])
        self.assertEqual(mache["cause"], "question posée")
        self.assertGreaterEqual(mac.remis, len(essais))               # remis à zéro avant chaque phrase
        self.assertTrue(any(e["ok"] for e in essais if e["tache"] == "heure"))

    def test_une_page_deja_la_ne_compte_pas(self):
        mac = FauxMac()
        mac.url = "https://www.amazon.fr/"
        ana = FausseAna(mac, rate=("amazon", "Amazon"))
        essais, _ = passer([("amazon", "Ana, va sur amazon.fr dans Chrome.", ("adresse", ["amazon.fr"]))], ana, mac, 2)
        self.assertFalse(any(e["ok"] for e in essais))                 # remis sur une AUTRE adresse avant la phrase

    def test_app_deja_ouverte_par_alex_laissee_et_app_du_banc_refermee(self):
        mac = FauxMac(apps={"com.apple.calculator"})
        essais, lignes = passer([("calculatrice", "Ana, ouvre la calculatrice.", ("ouverte", "com.apple.calculator"))],
                                FausseAna(mac), mac, 3)
        self.assertEqual(essais, [])
        self.assertIn("déjà ouverte", lignes[0])
        self.assertEqual(mac.quittees, [])                             # jamais une app d'Alex
        mac = FauxMac()
        essais, _ = passer([("calculatrice", "Ana, ouvre la calculatrice.", ("ouverte", "com.apple.calculator"))],
                           FausseAna(mac), mac, 3)
        self.assertTrue(essais and all(e["ok"] for e in essais if e["sorte"] == "base"))
        self.assertGreaterEqual(len(mac.quittees), 1)                 # refermée entre deux phrases : la preuve vaut

    def test_causes(self):
        self.assertEqual(b.cause([], False, {"erreur": "jeton"}), "entrée de texte : jeton")
        self.assertEqual(b.cause([], False, {"fini": True}), "pas réveillée (« Ana » non reconnu)")
        self.assertEqual(b.cause([{"type": "demande"}], False, {}), "rien fait (aucun outil)")
        self.assertTrue(b.cause([{"type": "demande"}, {"type": "outil_execute", "nom": "agir_dans_une_app",
                                                         "resultat": "{'fait_et_prouve': False}"}], False, {}).startswith("geste raté"))
        self.assertIsNone(b.cause([], True, {}))
        self.assertTrue(b.cause([{"type": "demande"}, {"type": "outil_execute", "nom": "agir_dans_une_app", "resultat":
                                 "{'erreur': 'pause', 'a_dire': 'attendu ksuite.infomaniak.com, vu login.infomaniak.com/fr/login'}"}],
                                False, {}).startswith("le site demande une connexion"))

    def test_rapport(self):
        mac = FauxMac()
        essais, _ = passer([("amazon", "Ana, va sur amazon.fr dans Chrome.", ("adresse", ["amazon.fr"]))],
                           FausseAna(mac, rate=("Amazon et faire",)), mac, 4)
        texte = b.rapport(essais, "12/12/2026 23:00", 600, Path("/films/banc.mov"))
        self.assertIn("## Par façon de dire", texte)
        self.assertIn("## Causes des échecs", texte)
        self.assertIn("banc.mov", texte)

    def test_un_onglet_d_alex_deja_ouvert_ne_prouve_rien(self):
        # Drive est déjà ouvert dans un onglet d'Alex : la phrase ratée ne doit pas compter comme réussie
        mac = FauxMac()
        essais, _ = passer([("drive", "Ana, va sur drive.google.com dans Chrome.", ("adresse", ["drive.google.com"]))],
                           FausseAna(mac, rate=("drive",)), mac, 2)
        self.assertFalse(any(e["ok"] for e in essais))

    def test_second_chrome_arrete_le_banc(self):
        vrai = b.subprocess.run

        class Sortie:
            stdout = ("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\n"
                      "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome --user-data-dir=/x/ms-playwright-mcp/y\n"
                      "/Applications/Google Chrome.app/Contents/Frameworks/Google Chrome Helper --type=renderer\n")
        try:
            b.subprocess.run = lambda *a, **k: Sortie()
            self.assertIn("playwright", b.chrome_en_double())
            with self.assertRaises(b.ArretDuBanc):
                b.MacReel().verifier()
            Sortie.stdout = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome\n"
            self.assertEqual(b.chrome_en_double(), "")
        finally:
            b.subprocess.run = vrai

    def test_adresse_decodee(self):
        self.assertIn("crepe", b.adresse_decodee("https://www.marmiton.org/recettes/recherche.aspx?aqt=cr%C3%AApes"))


class AnaQuiNavigue(FausseAna):
    """Comme Ana sur Amazon : chercher, trier, ouvrir un produit change l'adresse ; « les avis » rate."""
    def dire(self, texte):
        self.dites.append(texte)
        self.journal.append({"type": "demande", "entendu": texte})
        t = texte.lower()
        if "télé" in t:
            self.mac.url = "https://www.amazon.fr/s?k=tele+4k"
        elif "trie" in t:
            self.mac.url += "&s=price-asc-rank"
        elif "premier produit" in t:
            self.mac.url = "https://www.amazon.fr/dp/B0TEST"
        else:
            self.journal.append({"type": "reponse", "texte": "Je n'ai pas trouvé les avis."})
            return {"fini": True}
        self.journal.append({"type": "outil_execute", "nom": "agir_dans_une_app", "resultat": "{'fait_et_prouve': True}"})
        return {"fini": True}


class ParcoursTests(unittest.TestCase):
    def test_etapes_enchainees_arret_au_premier_rate_et_deux_versions(self):
        mac = FauxMac()
        ana = AnaQuiNavigue(mac)
        parcours = [p for p in b.PARCOURS if p[0] == "amazon-tele"]
        lignes = []
        essais = b.passer_parcours(parcours, ana, mac, horloge=_horloge(), dormir=lambda s: None, ecrire=lignes.append,
                                   attente_preuve=0)
        propre = [e for e in essais if e["sorte"] == "propre"]
        self.assertEqual([e["ok"] for e in propre], [True, True, True, False])
        self.assertEqual(len([e for e in essais if e["sorte"] == "comme Alex"]), 4)
        self.assertTrue(any(p.startswith("Anna, du coup") for p in ana.dites))
        self.assertGreaterEqual(mac.remis, 2)                           # remis à zéro avant chaque version, pas entre étapes
        texte = b.rapport(essais, "13/12/2026 01:30", 600)
        self.assertIn("## Parcours", texte)
        self.assertIn("| amazon-tele | acheter | propre | 3/4 | non |", texte)

    def test_un_premier_pas_rate_arrete_le_parcours(self):
        mac = FauxMac()
        ana = FausseAna(mac, rate=("Wikip",))
        essais = b.passer_parcours([p for p in b.PARCOURS if p[0] == "wikipedia-eiffel"], ana, mac, horloge=_horloge(),
                                   dormir=lambda s: None, ecrire=lambda s: None, attente_preuve=0, versions=("propre",))
        self.assertEqual(len(essais), 1)
        self.assertFalse(essais[0]["ok"])

    def test_aucun_parcours_n_achete_n_envoie_ni_ne_joue_de_video(self):
        for ident, but, etapes in b.PARCOURS:
            for k, (phrase, _) in enumerate(etapes):
                for p in (phrase, b.comme_alex(phrase, k == 0)):
                    self.assertIsNone(b.INTERDITS.search(p), p)
                    self.assertNotRegex(p.lower(), r"panier|commande|vid[ée]o|achète|paie")


class BancDesMenusTests(unittest.TestCase):
    def test_page_servie_sur_la_machine_seulement_et_preuves_dans_l_adresse(self):
        import urllib.request
        serveur = b.servir_les_pages(port=0)
        try:
            hote, port = serveur.server_address
            self.assertEqual(hote, "127.0.0.1")
            page = urllib.request.urlopen(f"http://127.0.0.1:{port}/menus.html", timeout=5).read().decode("utf-8")
        finally:
            serveur.shutdown()
        for preuve in ("tri-", "livraison", "quantite-", "plus-", "onglet-avis", "#cat-jardin", "#marque-alpha"):
            self.assertIn(preuve, page)
        self.assertNotRegex(page.lower(), r"panier|payer|commander|envoyer")          # rien ne quitte la page

    def test_parcours_des_menus_partent_de_la_page_d_essai(self):
        mac = FauxMac()
        allees = []
        mac.aller = allees.append
        b.passer_parcours([p for p in b.PARCOURS_MENUS if p[0] == "menus-tri"], FausseAna(mac), mac, horloge=_horloge(),
                          dormir=lambda s: None, ecrire=lambda s: None, attente_preuve=0, versions=("propre",))
        self.assertEqual(allees, [b.PAGE_MENUS])
        for ident, but, etapes, *depart in b.PARCOURS_MENUS:
            for phrase, _ in etapes:
                self.assertIsNone(b.INTERDITS.search(phrase), phrase)


if __name__ == "__main__":
    unittest.main()
