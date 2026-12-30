// Lia seule, dans un coin de l'écran du Mac (app « Lia dans le coin », dossier coin-mac/).
// Adresse : coin.html             le personnage définitif (jeu « anna », 2026-12-01), seulement les nouvelles vidéos
//                                 (Alex : « je ne veux pas voir les anciennes vidéos ici ») ; sans serveur, une
//                                 démonstration : repos, écoute, cherche, parle, échec, en boucle
//           coin.html?serveur=…   branchée sur le serveur de Lia (source.js) : elle suit ce que fait Lia
//           coin.html?mode=…      un mode fixe (repos, ecoute, parle, travail, musique, document, nuit, valider)
//           coin.html?demo=0      sans la démonstration
import { etat, demarrer, changerMode, parler, visageActuel, MODES } from "./ecran.js";

const q = new URLSearchParams(location.search);
etat.visage = "corps"; // le corps entier seul (le buste sera refait)
etat.puces = [];
etat.sansGlissement = true; // on ne voit que le personnage : les modes changent sans glissement
// lu par visages/corps.js ; jamais l'ancien set ici. ?jeu=essai-… : seulement pour les essais (verifier-variantes.py).
document.querySelector("#scene").dataset.jeu = /^essai-[\w-]+$/.test(q.get("jeu") || "") ? q.get("jeu") : "anna";
if (MODES.includes(q.get("mode"))) etat.mode = q.get("mode");
const serveur = q.has("serveur") ? q.get("serveur") || location.origin : null;

await demarrer();
if (serveur) (await import("./source.js")).brancher(serveur);
else if (q.get("demo") !== "0" && !q.get("mode")) demo();

// Démonstration (sans serveur) : elle passe par ses 4 clips d'essai, pour les voir en vrai sur le Mac.
async function demo() {
  const voix = await (await fetch(new URL("demo/voix-lia.json", import.meta.url))).json();
  const pause = (ms) => new Promise((r) => setTimeout(r, ms));
  etat.boucle = false; // la phrase est dite une fois par tour
  for (;;) {
    etat.humeur = null; await changerMode("repos"); await pause(4000);
    await changerMode("ecoute"); await pause(8000);
    etat.humeur = "reflechit"; await changerMode("travail"); await pause(8000);
    etat.humeur = null; await changerMode("parle"); parler({ phrase: voix.texte, niveaux: voix.niveaux }); // la voix part une fois l'écran prêt
    await pause(voix.niveaux.length * 50 + 2500);
    etat.humeur = "genee"; await changerMode("repos"); await pause(7000);
  }
}

// ─── Le voyant (2026-12-01) : ce qu'elle fait, d'un coup d'œil, à côté de sa tête ───
// Seulement branchée sur son programme. ?voyant=<état> : un état imposé (pour les captures).
const MOTS_VOYANT = { attend: "J'attends", ecoute: "J'écoute", reflechit: "Je réfléchis", parle: "Je parle",
  "micro-coupe": "Micro coupé", eteinte: "Éteinte" };
function etatVoyant() {
  if (q.get("voyant") in MOTS_VOYANT) return q.get("voyant");
  if (etat.lien === false) return "eteinte";
  if (etat.micro === false) return "micro-coupe";
  if (etat.mode === "parle") return "parle";
  if (etat.humeur === "reflechit") return "reflechit";
  if (etat.mode === "ecoute" || etat.mode === "valider") return "ecoute";
  return "attend";
}
function voyant() {
  const v = document.querySelector(".voyant");
  if (!v) return;
  v.hidden = false;
  let avant = "";
  const poser = () => {
    const e = etatVoyant();
    if (e !== avant) {
      avant = e;
      v.dataset.etat = e;
      v.querySelector(".v-mot").textContent = MOTS_VOYANT[e];
      v.setAttribute("aria-label", MOTS_VOYANT[e]);
      v.title = MOTS_VOYANT[e];
    }
  };
  poser();
  setInterval(poser, 150);
}

// pour les essais (et l'app, qui lit son état)
window.lia = { etat, changerMode, parler, visageActuel };

// ─── La souris est-elle sur elle ? ───
// L'app (coin-mac) donne la place de la souris quand elle passe sur la fenêtre. On regarde si le dessin est
// opaque à cet endroit, juste après l'avoir fait (après, le navigateur l'efface). Sur elle : l'app laisse la
// prendre et la déplacer ; à côté d'elle : les clics passent aux fenêtres dessous.
let sonde = null, surElle = false;
function signaler(v) {
  if (v === surElle) return;
  surElle = v;
  try { webkit.messageHandlers.survol.postMessage(v); } catch (_) { /* hors de l'app */ }
}
function lire() {
  const c = document.querySelector("canvas.visage");
  const gl = c?.getContext("webgl"); // le même contexte que corps.js
  if (!gl) return;
  const r = c.getBoundingClientRect();
  const px = Math.round(((sonde[0] - r.left) * c.width) / r.width), py = Math.round(((r.bottom - sonde[1]) * c.height) / r.height);
  const R = 4; // un petit carré autour de la pointe de la souris : plus facile à attraper
  const x0 = Math.max(0, px - R), y0 = Math.max(0, py - R);
  const w = Math.min(c.width, px + R + 1) - x0, h = Math.min(c.height, py + R + 1) - y0;
  if (w <= 0 || h <= 0) return signaler(false);
  const px4 = new Uint8Array(w * h * 4);
  gl.readPixels(x0, y0, w, h, gl.RGBA, gl.UNSIGNED_BYTE, px4);
  let opaque = 0;
  for (let i = 3; i < px4.length; i += 4) opaque = Math.max(opaque, px4[i]);
  signaler(opaque > 60);
}
const visage = visageActuel();
if (visage) {
  const dessiner = visage.dessiner;
  visage.dessiner = (e) => { dessiner(e); if (sonde) lire(); };
}
window.liaSonde = (x, y) => { sonde = x === null || x === undefined ? null : [x, y]; if (!sonde) signaler(false); };
window.liaSurElle = () => surElle;

// le voyant, en dernier : ses mots (MOTS_VOYANT) doivent être définis avant (sinon l'erreur arrêtait tout le script)
if (serveur) voyant();
