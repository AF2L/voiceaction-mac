// L'écran de Lia : un état (ce qu'il faut montrer) et ce qui le dessine.
// Le Mac enverra cet état (même forme que l'objet « lia » de la Boîte, plus le mode et son contenu) ;
// en attendant, demo.js le remplit. Rien ici ne parle au réseau.

const scene = document.getElementById("scene");
const $ = (s) => scene.querySelector(s);
const MODES = ["repos", "ecoute", "parle", "travail", "musique", "document", "nuit", "valider"];

// L'humeur de Lia par défaut dans chaque mode (le Mac peut en donner une autre).
const HUMEUR_DU_MODE = { repos: "repos", ecoute: "ecoute", parle: "parle", travail: "reflechit", musique: "contente", document: "repos", nuit: "endormie", valider: "ecoute" };
const MOT_DU_MODE = { ecoute: "Je t'écoute…", travail: "Je garde un œil sur Claude" };
// Visage « lia » : la forme de Lia dans chaque mode (choix d'Alex du 2026-11-29 : les deux, selon l'écran).
// Le corps entier quand elle a la place et qu'elle est le sujet ; le buste quand les mots ou le contenu
// prennent l'écran (sa bouche suit sa voix, son visage reste lisible en petit).
const FORME_DU_MODE = { repos: "corps", ecoute: "corps", travail: "corps", musique: "corps", nuit: "corps", parle: "avatar", document: "avatar", valider: "avatar" };
const formeDe = (nom, mode) => (nom === "lia" ? FORME_DU_MODE[mode] : nom);

// Le texte vient du Mac, parfois tiré d'un mail : jamais en HTML, toujours en texte.
function remplir(parent, items, fabriquer) {
  parent.replaceChildren(...items.map(fabriquer));
}
function element(tag, texte, classe) {
  const e = document.createElement(tag);
  e.textContent = texte;
  if (classe) e.className = classe;
  return e;
}

// Couleurs : fond, trois taches, accent. La musique prend celles de sa pochette ; le repos suit l'heure.
const PALETTES = {
  matin: ["#120b07", "#9c4f27", "#c98a3c", "#5b2b4a", "#ffb35c"],
  jour: ["#05100d", "#0f5a42", "#134a63", "#2a1f4a", "#3ddc97"],
  soir: ["#0a0816", "#3b2a7a", "#7a2f6b", "#1d3a6b", "#b9a5ff"],
  ecoute: ["#040a13", "#0d3d66", "#0f6a7a", "#1a2a5c", "#5fd6ff"],
  parle: ["#04100c", "#0f5a42", "#0d4f5c", "#1d2f4a", "#3ddc97"],
  travail: ["#07071a", "#2e2a7a", "#1a4a7a", "#4a1f6b", "#a78bfa"],
  document: ["#050505", "#151515", "#151515", "#151515", "#3ddc97"],
  nuit: ["#000000", "#000000", "#000000", "#000000", "#b53a2c"],
  valider: ["#120c04", "#6b4310", "#3a2a10", "#4a1f2a", "#f0a52a"],
};

export const etat = {
  mode: "repos",
  humeur: null, // null : celle du mode
  visage: "lia", // le personnage d'Alex : corps entier ou buste selon l'écran (2026-11-29) ; « lumiere » en secours
  diffusion: false,
  heure: null, // null : l'heure du Mac
  phrase: "",
  mots: [], // début de chaque mot, en secondes
  niveaux: [], // volume de la voix toutes les 50 ms
  debutParole: 0, // performance.now() du début
  boucle: true, // démonstration : la phrase recommence ; branché sur le serveur : elle est dite une fois
  mot: null, // le petit mot sous le visage, à la place de celui du mode (« Je réfléchis… »)
  puces: [{ fort: "14 h", texte: "Client Exemple" }, { fort: "2", pastille: true, texte: "nouveaux dans la Boîte" }, { fort: "♪", texte: "Lumière du soir" }],
  musique: { titre: "Lumière du soir", artiste: "Les Ondes Calmes", pochette: "demo/pochette-1.jpg" },
  document: { titre: "Capture du site, version 2", de: "De Claude · il y a 1 min", image: "demo/capture-site.jpg", video: "" },
  travail: { qui: "Claude travaille", quoi: "Prépare le devis Client Exemple", etapes: [["Lu tes mails sur Client Exemple", "fait"], ["Retrouvé le client dans la base clients", "fait"], ["Rédige le devis", "encours"], ["Mise en page et PDF", ""]], avance: 0.62, depuis: "depuis 12 min" },
};

// ─── Couleurs ───
function poserCouleurs([c0, c1, c2, c3, accent]) {
  for (const [k, v] of Object.entries({ "--c0": c0, "--c1": c1, "--c2": c2, "--c3": c3, "--accent": accent })) scene.style.setProperty(k, v);
}
function paletteDuMoment(date) {
  const h = date.getHours();
  return h >= 6 && h < 11 ? PALETTES.matin : h >= 11 && h < 17 ? PALETTES.jour : PALETTES.soir;
}

// Les couleurs d'une pochette : trois teintes dominantes (petit regroupement), la plus vive pour l'accent.
export async function couleursDe(src) {
  const img = new Image();
  img.src = src;
  await img.decode();
  const c = document.createElement("canvas");
  c.width = c.height = 32;
  const x = c.getContext("2d", { willReadFrequently: true });
  x.drawImage(img, 0, 0, 32, 32);
  const d = x.getImageData(0, 0, 32, 32).data;
  const px = [];
  for (let i = 0; i < d.length; i += 4) px.push([d[i], d[i + 1], d[i + 2]]);
  let centres = [px[0], px[Math.floor(px.length / 2)], px[px.length - 1]];
  for (let n = 0; n < 8; n++) {
    const s = centres.map(() => [0, 0, 0, 0]);
    for (const p of px) {
      let k = 0, best = Infinity;
      centres.forEach((q, j) => { const dd = (p[0] - q[0]) ** 2 + (p[1] - q[1]) ** 2 + (p[2] - q[2]) ** 2; if (dd < best) { best = dd; k = j; } });
      s[k][0] += p[0]; s[k][1] += p[1]; s[k][2] += p[2]; s[k][3]++;
    }
    centres = s.map((v, j) => (v[3] ? [v[0] / v[3], v[1] / v[3], v[2] / v[3]] : centres[j]));
  }
  const hex = (r, g, b) => "#" + [r, g, b].map((v) => Math.round(Math.max(0, Math.min(255, v))).toString(16).padStart(2, "0")).join("");
  const sat = ([r, g, b]) => Math.max(r, g, b) - Math.min(r, g, b);
  const vif = [...centres].sort((a, b) => sat(b) - sat(a))[0];
  const accent = vif.map((v) => v + (255 - v) * 0.35);
  const sombre = centres.reduce((a, b) => (a[0] + a[1] + a[2] < b[0] + b[1] + b[2] ? a : b)).map((v) => v * 0.18);
  return [hex(...sombre), hex(...centres[0].map((v) => v * 0.8)), hex(...centres[1].map((v) => v * 0.8)), hex(...centres[2].map((v) => v * 0.8)), hex(...accent)];
}

// ─── Texte ───
const JOURS = ["dimanche", "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi"];
const MOIS = ["janvier", "février", "mars", "avril", "mai", "juin", "juillet", "août", "septembre", "octobre", "novembre", "décembre"];
function poserHeure() {
  const d = etat.heure ? new Date(etat.heure) : new Date();
  $(".h-heure").textContent = `${d.getHours()} h ${String(d.getMinutes()).padStart(2, "0")}`;
  $(".h-date").textContent = `${JOURS[d.getDay()]} ${d.getDate()} ${MOIS[d.getMonth()]}`;
  return d;
}

function poserContenu() {
  const t = etat.travail;
  $(".t-qui").textContent = t.qui;
  $(".t-quoi").textContent = t.quoi;
  remplir($(".t-etapes"), t.etapes, ([e, c]) => element("li", e, c));
  $(".a-plein").style.strokeDashoffset = String(326.7 * (1 - t.avance));
  $(".t-pourcent").textContent = `${Math.round(t.avance * 100)} %`;
  $(".t-depuis").textContent = t.depuis;
  $(".m-titre").textContent = etat.musique.titre;
  $(".m-artiste").textContent = etat.musique.artiste;
  for (const s of [".pochette", ".fond-pochette"]) if ($(s).getAttribute("src") !== etat.musique.pochette) $(s).src = etat.musique.pochette;
  $(".d-titre").textContent = etat.document.titre;
  $(".d-de").textContent = etat.document.de;
  for (const s of [".fond-document", ".fond-document-flou"]) if ($(s).getAttribute("src") !== etat.document.image) $(s).src = etat.document.image;
  // une vidéo plein écran (l'image ou le GIF que Lia montre) à la place de l'image du document
  const v = $(".fond-video"), video = etat.mode === "document" ? etat.document.video || "" : "";
  scene.dataset.video = video ? "1" : "0";
  if (video && v.getAttribute("src") !== video) { v.src = video; v.currentTime = 0; }
  if (video) v.play().catch(() => {}); else v.pause();
  $(".etat-mot").textContent = etat.mot ?? (MOT_DU_MODE[etat.mode] || "");
  remplir($(".puces"), etat.puces, (p) => {
    const li = document.createElement("li");
    li.append(element("b", p.fort, p.pastille ? "pastille" : ""), document.createTextNode(p.texte));
    return li;
  });
}
export function poser() { poserContenu(); }

// La phrase, coupée en mots, et le début de chaque mot réparti sur les moments où la voix s'entend.
// L'écran ne montre que la phrase en cours (« les mots d'abord ») : les phrases sont repérées ici.
let lesMots = [], lesPhrases = [], phraseMontree = -1;
function poserPhrase() {
  const mots = etat.phrase.trim().split(/\s+/).filter(Boolean);
  lesMots = mots;
  lesPhrases = [];
  let debut = 0;
  mots.forEach((m, i) => { if (/[.!?…]$/.test(m) || i === mots.length - 1) { lesPhrases.push([debut, i]); debut = i + 1; } });
  phraseMontree = -1;
  if (etat.mots.length !== mots.length) {
    const audibles = [];
    etat.niveaux.forEach((v, i) => { if (v > 0.08) audibles.push(i * 0.05); });
    const total = mots.reduce((s, m) => s + m.length, 0) || 1;
    let cumul = 0;
    etat.mots = mots.map((m) => { const k = Math.min(audibles.length - 1, Math.floor((cumul / total) * audibles.length)); cumul += m.length; return audibles[k] ?? 0; });
  }
}

// ─── Mode : la mise en page change, les éléments glissent (View Transitions quand le navigateur sait) ───
export async function changerMode(mode) {
  if (!MODES.includes(mode)) return;
  const faire = async () => {
    etat.mode = mode;
    scene.dataset.mode = mode;
    scene.dataset.visage = formeDe(etat.visage, mode); // « lia » : corps entier ou buste, dans le même glissement
    poserContenu();
    if (mode === "musique") poserCouleurs(await couleursDe(etat.musique.pochette).catch(() => PALETTES.jour));
    else if (mode === "repos") poserCouleurs(paletteDuMoment(poserHeure()));
    else poserCouleurs(PALETTES[mode]);
  };
  // etat.sansGlissement (le coin du Mac : on n'y voit que le personnage) : pas de glissement, le mode change tout de
  // suite (le glissement retardait la bouche de 0,3 s et figeait le dessin pendant ce temps, 2026-12-01).
  if (!etat.sansGlissement && document.startViewTransition && !matchMedia("(prefers-reduced-motion: reduce)").matches) await document.startViewTransition(faire).finished.catch(() => {});
  else await faire();
}

// ─── Voix : le volume à l'instant, depuis le son joué ou depuis la phrase simulée ───
const audio = new Audio();
// debut : le moment (performance.now()) où la voix commence ; mots : le début de chaque mot, s'il est connu ;
// duree : la durée de la phrase quand le volume n'est pas donné.
export function parler({ phrase, niveaux = [], son, mots = [], debut = performance.now(), duree = 0 }) {
  etat.phrase = phrase;
  etat.niveaux = niveaux.length ? niveaux : Array.from({ length: Math.ceil(duree / 0.05) }, (_, i) => 0.35 + 0.3 * Math.abs(Math.sin(i * 0.9)));
  etat.mots = mots;
  poserPhrase();
  etat.debutParole = debut;
  if (son) { audio.src = son; audio.currentTime = 0; audio.play().catch(() => {}); }
}
function tempsParole() {
  if (!audio.paused && audio.src) return audio.currentTime;
  const t = (performance.now() - etat.debutParole) / 1000;
  const duree = etat.niveaux.length * 0.05;
  if (!etat.boucle) return t; // dite une fois : avant le début, t est négatif ; après la fin, plus grand que la durée
  return duree ? t % (duree + 1.6) : 0;
}
function niveauVoix(t) {
  const i = Math.floor(t / 0.05), f = t / 0.05 - i;
  const a = etat.niveaux[i] || 0, b = etat.niveaux[i + 1] || 0;
  return a + (b - a) * f;
}

// ─── Visage : un des dessins (lumiere, relief, particules) ou le personnage (avatar, corps, ou lia : les deux), chargé à la demande ───
let visage = null, visageNom = "";
async function chargerVisage(nom) {
  if (nom === visageNom && visage) return;
  visageNom = nom;
  visage?.arreter?.(); // le personnage arrête sa vidéo
  visage = null;
  scene.dataset.visage = formeDe(nom, etat.mode); // la feuille de style donne au personnage des cadres plus grands
  const ancien = $(".visage");
  const neuf = ancien.cloneNode(); // un canvas neuf : un dessin 2D et un dessin 3D ne partagent pas le même
  ancien.replaceWith(neuf);
  const m = await import(`./visages/${nom}.js`);
  if (nom === visageNom) visage = m.creer(neuf);
}
export function choisirVisage(nom) { etat.visage = nom; return chargerVisage(nom); }
// pour les essais : le visage chargé (avatar : etatBouche ; corps : etatCorps, forcer)
export function visageActuel() { return visage; }

function ajusterCanvas(c, echelle = Math.min(devicePixelRatio || 1, 2)) {
  const w = Math.round(c.clientWidth * echelle), h = Math.round(c.clientHeight * echelle);
  if (w && h && (c.width !== w || c.height !== h)) { c.width = w; c.height = h; }
}

// Le regard : de petits mouvements d'yeux, au hasard, comme quelqu'un de vivant.
const regard = { x: 0, y: 0, vx: 0, vy: 0, prochain: 0 };
function bougerRegard(now) {
  if (now > regard.prochain) { regard.vx = (Math.random() - 0.5) * 0.9; regard.vy = (Math.random() - 0.5) * 0.5; regard.prochain = now + 900 + Math.random() * 2600; }
  regard.x += (regard.vx - regard.x) * 0.12;
  regard.y += (regard.vy - regard.y) * 0.12;
}

// ─── Les dessins qui bougent : ruban, ondes, mots ───
function dessinerRuban(niveau, T) {
  const c = $(".ruban"); ajusterCanvas(c, 1);
  const x = c.getContext("2d"), W = c.width, H = c.height;
  x.clearRect(0, 0, W, H);
  const col = getComputedStyle(scene).getPropertyValue("--accent").trim() || "#3ddc97";
  for (let k = 0; k < 3; k++) {
    x.beginPath();
    for (let px = 0; px <= W; px += 6) {
      const u = px / W, env = Math.sin(Math.PI * u) * (0.55 + 0.45 * Math.sin(u * 7 + k * 1.3));
      const y = H / 2 + Math.sin(u * 13 * (1 + k * 0.33) + T * (1.6 + k * 0.7)) * (H * 0.06 + H * 0.38 * niveau) * env;
      px ? x.lineTo(px, y) : x.moveTo(px, y);
    }
    x.strokeStyle = col; x.globalAlpha = 0.9 - k * 0.26; x.lineWidth = (3.2 - k) * (W / 1280);
    x.shadowColor = col; x.shadowBlur = 14 * (W / 1280); x.stroke();
  }
  x.globalAlpha = 1; x.shadowBlur = 0;
}
function dessinerOndes(T) {
  const c = $(".onde"); ajusterCanvas(c, 1);
  const x = c.getContext("2d"), W = c.width, H = c.height;
  x.clearRect(0, 0, W, H);
  const r = $(".visage-cadre").getBoundingClientRect(), s = scene.getBoundingClientRect();
  const cx = ((r.left + r.width / 2 - s.left) / s.width) * W, cy = ((r.top + r.height / 2 - s.top) / s.height) * H;
  const col = getComputedStyle(scene).getPropertyValue("--accent").trim();
  for (let i = 0; i < 4; i++) {
    const p = (T * 0.35 + i / 4) % 1; // les ondes viennent vers Lia : elle écoute
    x.beginPath(); x.arc(cx, cy, (0.18 + 0.32 * (1 - p)) * W, 0, 7);
    x.strokeStyle = col; x.globalAlpha = 0.35 * p; x.lineWidth = W / 640; x.stroke();
  }
  x.globalAlpha = 1;
}
function allumerMots(t) {
  let i = 0;
  while (i < etat.mots.length - 1 && etat.mots[i + 1] <= t) i++;
  const fin = etat.niveaux.length * 0.05;
  const n = Math.max(0, lesPhrases.findIndex(([a, b]) => i >= a && i <= b));
  if (n !== phraseMontree && lesPhrases[n]) { // une nouvelle phrase : on remplace le texte affiché
    phraseMontree = n;
    const [a, b] = lesPhrases[n];
    $(".phrase").replaceChildren(...lesMots.slice(a, b + 1).flatMap((m, k) => (k ? [document.createTextNode(" "), element("span", m)] : [element("span", m)])));
  }
  const spans = $(".phrase").children, a = lesPhrases[n] ? lesPhrases[n][0] : 0;
  for (let k = 0; k < spans.length; k++) spans[k].className = t > fin ? "dit" : a + k < i ? "dit" : a + k === i ? "maintenant" : "";
}

// ─── La boucle : une image par rafraîchissement de l'écran ───
let lissé = 0, derniereMinute = -1;
function image(now) {
  const T = now / 1000;
  const d = new Date();
  if (d.getMinutes() !== derniereMinute) { derniereMinute = d.getMinutes(); poserHeure(); }
  const parle = etat.mode === "parle";
  const t = parle ? tempsParole() : 0;
  const brut = parle ? niveauVoix(t) : 0;
  lissé += (brut - lissé) * 0.45;
  bougerRegard(now);
  if (visage) {
    const c = $(".visage"); ajusterCanvas(c, visage.echelle ?? undefined);
    const humeur = etat.humeur || (parle && t > etat.niveaux.length * 0.05 ? "contente" : HUMEUR_DU_MODE[etat.mode]);
    visage.dessiner({ humeur, niveau: lissé, parle: parle && t >= 0 && t <= etat.niveaux.length * 0.05, regard, T, mode: etat.mode, nuit: etat.mode === "nuit" });
  }
  if (parle) { dessinerRuban(lissé, T); allumerMots(t); }
  if (etat.mode === "ecoute") dessinerOndes(T);
  requestAnimationFrame(image);
}

export function demarrer() {
  scene.dataset.diffusion = etat.diffusion ? "1" : "0";
  poserHeure();
  poserContenu();
  poserPhrase();
  return chargerVisage(etat.visage).then(() => changerMode(etat.mode)).then(() => requestAnimationFrame(image));
}
export { MODES };
