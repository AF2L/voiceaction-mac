// Branche l'écran sur le serveur de Lia : la même adresse que le module Boîte (GET /inbox?wait=25, avec ETag ;
// le serveur garde la demande jusqu'à un changement, donc ce que Lia fait s'affiche tout de suite).
// Le serveur dit :
//   « lia »     ce que fait Lia (même forme que pour le module : mood, text, start, seconds, words, level, after) ;
//   « docs »    la Boîte (le nombre de nouveaux documents ; un nouveau document avec une image s'affiche 6 s) ;
//   « flash »   une vidéo plein écran (l'image ou le GIF que Lia montre) ;
//   « travail » pour l'écran seulement : qui travaille, sur quoi, les étapes, l'avancement.
// Tout ce qui arrive est posé en texte (ecran.js), jamais en HTML : un mail peut en contenir.
import { etat, changerMode, parler, poser } from "./ecran.js";

const HUMEURS = { idle: null, listening: "ecoute", thinking: "reflechit", speaking: "parle", happy: "contente", puzzled: "interloquee", embarrassed: "genee", asleep: "endormie" };
const ETATS_ETAPE = ["fait", "encours", ""];
const attendre = (ms) => new Promise((r) => setTimeout(r, ms));
const adresse = (u) => (typeof u === "string" && /^(https?:\/\/|\/)/.test(u) ? u : "");
const texte = (t, n = 300) => (typeof t === "string" ? t.slice(0, n) : "");
const HUMEUR_MAX = 12000; // une humeur passagère venue du serveur ne dure jamais plus (ms)

export function brancher(base) {
  if (!/^https?:\/\//.test(base)) throw new Error("adresse du serveur invalide : " + base);
  base = base.replace(/\/+$/, "");
  etat.boucle = false;
  etat.puces = [];
  const vus = { lia: "", flash: new Set(), docs: new Set() };
  let premier = true, fond = "repos", jeton = 0, lienPerdu = false, rates = 0;
  const plusTard = (ms, f) => setTimeout(f, Math.max(0, ms));

  // Revenir à l'écran de fond (le repos, ou le travail en cours), avec une humeur.
  // Une humeur se voit tout de suite (gênée : le geste d'échec). Sans humeur, on attend que l'écran ait glissé vers
  // le fond : sinon, le temps du glissement (écran « écoute » sans humeur), le corps repartait sur un geste d'écoute
  // entier avant le repos (2026-12-01, essai verifier-repos.py).
  function auFond(humeur = null) {
    const mon = jeton;
    etat.mot = null;
    if (humeur) etat.humeur = humeur;
    changerMode(fond).then(() => { if (jeton === mon) etat.humeur = humeur; });
  }

  // Montrer un document ou une vidéo un moment, puis revenir au fond, sauf si autre chose est arrivé entre-temps.
  function montrer(doc, ms) {
    const mon = ++jeton;
    etat.document = doc; etat.humeur = null; etat.mot = null;
    changerMode("document");
    plusTard(ms, () => { if (jeton === mon) auFond(); });
  }

  function prendreDocs(docs) {
    const nouveaux = docs.filter((d) => d && d.new);
    const n = nouveaux.length;
    etat.puces = [{ fort: String(n), pastille: true, texte: n === 0 ? "rien de nouveau dans la Boîte" : n === 1 ? "nouveau dans la Boîte" : "nouveaux dans la Boîte" }];
    if (nouveaux[0]) etat.puces.push({ fort: "", texte: texte(nouveaux[0].title, 80) });
    for (const d of docs) {
      if (!d || !d.id || vus.docs.has(d.id)) continue;
      vus.docs.add(d.id);
      if (!premier && d.new && adresse(d.image)) montrer({ titre: texte(d.title, 120), de: `De ${texte(d.from, 40) || "l'équipe"} · à l'instant`, image: d.image, video: "" }, 6000);
    }
    poser();
  }

  function prendreTravail(t) {
    if (t && texte(t.quoi)) {
      etat.travail = {
        qui: texte(t.qui, 60) || "Claude travaille", quoi: texte(t.quoi, 160), depuis: texte(t.depuis, 40),
        etapes: (Array.isArray(t.etapes) ? t.etapes : []).slice(0, 6).map((e) => [texte(e && e[0], 120), ETATS_ETAPE.includes(e && e[1]) ? e[1] : ""]),
        avance: Math.max(0, Math.min(1, Number(t.avance) || 0)),
      };
      if (fond !== "travail") { fond = "travail"; if (etat.mode === "repos") changerMode("travail"); }
      poser();
    } else if (fond === "travail") {
      fond = "repos";
      if (etat.mode === "travail") changerMode("repos");
    }
  }

  function prendreLia(l) {
    if (!l || !l.id || l.id === vus.lia) return;
    vus.lia = l.id;
    const mon = ++jeton;
    if (l.mood === "speaking" && texte(l.text, 1000)) {
      const delai = (Date.parse(l.start) || Date.now()) - Date.now();
      const secondes = Math.min(120, Number(l.seconds) || 0);
      parler({
        phrase: texte(l.text, 1000), debut: performance.now() + delai, duree: secondes,
        niveaux: Array.isArray(l.level) ? l.level.slice(0, 2400).map(Number) : [],
        mots: Array.isArray(l.words) ? l.words.slice(0, 300).map(Number) : [],
      });
      const fin = delai + (secondes || etat.niveaux.length * 0.05) * 1000;
      if (fin < 0) return; // déjà dite
      // une phrase annoncée bien en avance (le téléphone : 1 s) : elle réfléchit d'ici là ; jamais au milieu d'une
      // réponse (la phrase suivante arrive 0,1 s avant son son : sans ça, elle repassait par « réfléchit » entre deux phrases)
      if (delai > 600 && etat.mode !== "parle") { etat.humeur = "reflechit"; etat.mot = "Je réfléchis…"; changerMode("ecoute"); }
      // L'humeur « réfléchit » reste jusqu'à ce que l'écran soit passé en « parle » : sans ça, le temps du glissement
      // (écran « écoute » sans humeur), le corps entier refaisait un geste d'écoute avant de parler (2026-12-01).
      // un quart de seconde avant la voix : le temps que le corps passe à « parle » (verifier-levres.py) ; la même
      // phrase reçue de nouveau (sa vraie durée et son volume) ne repasse pas par le changement de mode
      plusTard(delai - 250, () => {
        if (jeton !== mon) return;
        etat.mot = null;
        if (etat.mode === "parle") { etat.humeur = null; return; }
        changerMode("parle").then(() => { if (jeton === mon) etat.humeur = null; });
      });
      plusTard(fin + 3000, () => { if (jeton === mon) auFond(l.after in HUMEURS ? HUMEURS[l.after] : "contente"); });
      plusTard(fin + 15000, () => { if (jeton === mon && etat.mode === fond) etat.humeur = null; });
      return;
    }
    if (l.mood === "listening") { etat.humeur = null; etat.mot = null; changerMode("ecoute"); return; }
    if (l.mood === "thinking") { etat.humeur = "reflechit"; etat.mot = texte(l.text, 80) || "Je réfléchis…"; changerMode("ecoute"); return; }
    const humeur = l.mood in HUMEURS ? HUMEURS[l.mood] : null;
    auFond(humeur);
    // Une humeur passagère (contente, interloquée, gênée) ne reste jamais : le serveur renvoie au repos après
    // quelques secondes, et s'il ne le fait pas, l'écran y revient seul. Le 2026-12-01, le programme s'était
    // arrêté juste après un échec : le coin a rejoué le geste d'échec en boucle (Alex : « ce n'est pas une pose fixe »).
    if (humeur && humeur !== "endormie") plusTard(HUMEUR_MAX, () => { if (jeton === mon && etat.humeur === humeur) auFond(null); });
  }

  // Le programme de voix ne répond plus (arrêté, ou Mac en veille) : retour au repos, sans garder un geste en cours.
  function perdu() {
    if (lienPerdu) return;
    lienPerdu = true;
    vus.lia = "";
    jeton++;
    auFond(null);
  }

  function prendreFlash(f) {
    if (!f || !f.id || vus.flash.has(f.id)) return;
    vus.flash.add(f.id);
    const jusqua = Date.parse(f.until);
    if (!(jusqua ? Date.now() < jusqua : !premier) || !adresse(f.video)) return; // trop tard, ou déjà là au démarrage
    montrer({ titre: texte(f.title, 120), de: "", image: "", video: f.video }, 5500);
  }

  const lien = (ok) => { document.querySelector(".lien").hidden = ok; etat.lien = ok; };

  (async () => {
    let etag = "";
    for (;;) {
      const debut = performance.now();
      let r;
      // Deux échecs de suite (environ 5 s) : le programme ne répond plus, elle revient au repos (perdu).
      const echec = async () => { lien(false); if (++rates >= 2) perdu(); await attendre(5000); };
      try { r = await fetch(`${base}/inbox?wait=25`, { headers: etag ? { "If-None-Match": etag } : {}, cache: "no-store" }); }
      catch { await echec(); continue; }
      if (r.status === 304) { lien(true); rates = 0; if (performance.now() - debut < 1000) await attendre(5000); continue; } // un serveur qui ne garde pas la demande
      if (!r.ok) { await echec(); continue; }
      let boite;
      try { boite = await r.json(); } catch { await echec(); continue; }
      etag = r.headers.get("ETag") || "";
      lien(true);
      rates = 0;
      etat.micro = typeof boite.micro === "boolean" ? boite.micro : null; // le bouton Micro du menu (null : pas de mot de réveil)
      lienPerdu = false;
      prendreDocs(Array.isArray(boite.docs) ? boite.docs : []);
      prendreTravail(boite.travail);
      prendreLia(boite.lia);
      prendreFlash(boite.flash);
      premier = false;
      await attendre(250); // jamais plus de quatre demandes par seconde
    }
  })();
}
