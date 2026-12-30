// Visage E · « Corps » : Lia en corps entier, à partir du set de 12 vidéos d'Alex (Yukkai, Seedance, 2026-11-29),
// détourées par Vision d'Apple et assemblées en une seule vidéo (avatar/fabriquer-corps.sh → lia-corps.mp4 et
// lia-corps.json). Chaque vidéo y est à l'endroit puis à l'envers ; elles commencent et finissent toutes dans la
// même pose (sauf « dort » et « réveil »), donc l'écran passe de l'une à l'autre sans saut.
// Ce qu'elle fait :
// - au repos : elle attend, et de temps en temps s'assoit (la météo glisse sous elle et devient son banc),
//   s'adosse (la météo se dresse en pilier contre son épaule), lance une petite lumière (une icône dans sa main)
//   ou fait la pitre ; elle salue à l'arrivée et au réveil ;
// - elle écoute (écoute, validation), parle (tant que sa voix s'entend), réfléchit (Claude travaille),
//   danse (musique), s'endort la nuit et se réveille le matin ;
// - un changement pressé (tu parles, elle répond) passe en fondu rapide ; sinon elle finit son geste ;
// - ses lumières prennent la couleur de l'humeur et s'allument avec sa voix, comme le visage « avatar ».
// Le visage pose sur #scene : data-geste (assise, adossee, jongle) et des positions (--banc-x…) que la feuille
// de style utilise pour placer la météo et l'icône autour d'elle.

const HUMEURS = {
  repos: { couleur: [61, 220, 151], teinte: 0.45, halo: 0.1 },
  ecoute: { couleur: [95, 214, 255], teinte: 0.3, halo: 0.2 },
  parle: { couleur: [61, 220, 151], teinte: 0.45, halo: 0.16 },
  reflechit: { couleur: [167, 139, 250], teinte: 0.75, halo: 0.18 },
  contente: { couleur: [255, 209, 102], teinte: 0.5, halo: 0.18 },
  interloquee: { couleur: [230, 251, 255], teinte: 0.5, halo: 0.18 },
  genee: { couleur: [255, 143, 171], teinte: 0.6, halo: 0.16 },
  endormie: { couleur: [47, 122, 95], teinte: 0.7, halo: 0 },
};
// FPS, N (images par clip) : lus dans le JSON du jeu (par défaut ceux du set du 2026-11-29 : 24 images/s, 193 images).
const FONDU = 0.45; // secondes ; un jeu peut en donner un autre (« fondu » dans son JSON)
const VARIATIONS = [["assise", 3], ["adossee", 3], ["jongle", 3], ["pitre", 1]];
const BAS_MUR = 49.5; // cqw : le pilier s'arrête au-dessus des puces du repos

const VERT = `attribute vec2 a;varying vec2 v;void main(){v=vec2(a.x*.5+.5,.5-a.y*.5);gl_Position=vec4(a,0.,1.);}`;
const FRAG = `
precision mediump float;
varying vec2 v;
uniform sampler2D uA, uB;
uniform float uMix;     // 0 : le lecteur A ; 1 : le lecteur B (le fondu passe de l'un à l'autre)
uniform vec4 uDst;      // où l'image se pose dans le cadre (x, y, largeur, hauteur, de 0 à 1)
uniform vec3 uCol;      // la couleur de l'humeur
uniform float uTeinte, uLum, uHalo, uNuit, uPas;
vec3 couleur(sampler2D t, vec2 s){ return texture2D(t, vec2(s.x, clamp(s.y, 0., .998) * .5)).rgb; }
float masque(sampler2D t, vec2 s){ return texture2D(t, vec2(s.x, .5 + clamp(s.y, .002, 1.) * .5)).r; }
vec4 lire(sampler2D t, vec2 s){ float a = smoothstep(.1, .9, masque(t, s)); return vec4(couleur(t, s) * a, a); }
void main(){
  vec2 s = (v - uDst.xy) / uDst.zw;
  if (s.x < 0. || s.x > 1. || s.y < 0. || s.y > 1.) { gl_FragColor = vec4(0.); return; }
  vec4 P = uMix < .001 ? lire(uA, s) : uMix > .999 ? lire(uB, s) : mix(lire(uA, s), lire(uB, s), uMix);
  float a = P.a * smoothstep(0., .015, s.y) * smoothstep(0., .012, s.x) * smoothstep(1., .988, s.x); // bords adoucis
  vec3 c = P.a > .002 ? P.rgb / P.a : vec3(0.);
  // ses lumières : les pixels cyan vifs (les yeux, les lignes) prennent la couleur de l'humeur
  float mx = max(c.r, max(c.g, c.b));
  float cyan = smoothstep(.12, .32, (c.g + c.b) * .5 - c.r) * smoothstep(.35, .75, mx);
  c = mix(c, uCol * (.55 + .75 * mx), cyan * uTeinte);
  c += uCol * cyan * uLum * .9;                       // elles s'allument avec la voix
  // le halo : le masque adouci autour d'elle (celui du lecteur le plus visible)
  float h = 0.;
  for (int i = 0; i < 8; i++) {
    float ang = float(i) * .785398;
    vec2 q = s + vec2(cos(ang) * uPas, sin(ang) * uPas * .5625);
    h += uMix < .5 ? masque(uA, q) : masque(uB, q);
  }
  h = h / 8. * (1. - a);
  vec3 halo = uCol * h * uHalo * (1. - uNuit);
  vec3 nuit = vec3(dot(c, vec3(.3, .59, .11))) * vec3(.85, .24, .17) * .45;
  c = mix(c, nuit, uNuit);
  gl_FragColor = vec4(c * a + halo, a + h * uHalo * .6 * (1. - uNuit));
}`;

export function creer(canvas) {
  const gl = canvas.getContext("webgl", { alpha: true, premultipliedAlpha: true, antialias: false });
  if (!gl) throw new Error("WebGL indisponible");
  const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s)); return s; };
  const prog = gl.createProgram();
  gl.attachShader(prog, sh(gl.VERTEX_SHADER, VERT)); gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FRAG)); gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
  gl.useProgram(prog);
  const buf = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, buf);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const loc = gl.getAttribLocation(prog, "a"); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
  const U = {}; for (const n of ["uA", "uB", "uMix", "uDst", "uCol", "uTeinte", "uLum", "uHalo", "uNuit", "uPas"]) U[n] = gl.getUniformLocation(prog, n);
  gl.uniform1i(U.uA, 0);
  gl.uniform1i(U.uB, 1);
  const scene = canvas.closest("#scene");
  // Le jeu de clips : data-jeu sur #scene (« anna » : les essais du 2026-12-01), sinon le set « corps ».
  const jeu = scene?.dataset.jeu || "corps";
  let FPS = 24, N = 193, S = N / FPS, FIN = (N - 1) / FPS; // un morceau du fichier, la dernière image
  const existe = (role) => !!info?.ordre.includes(role); // ce jeu a-t-il ce clip ?
  // Plusieurs vidéos pour un même rôle (2026-12-01, Alex : « elle répète toujours le même geste ») : « parle »,
  // « parle-2 », « parle-3 »… sont des variantes du rôle « parle ». Chaque fois, une autre que la précédente.
  const role = (clip) => String(clip || "").replace(/-\d+$/, "");
  const derniereDe = {};
  function variante(act) {
    const toutes = info.ordre.filter((c) => role(c) === act);
    const choix = toutes.length > 1 ? toutes.filter((c) => c !== derniereDe[act]) : toutes;
    return (derniereDe[act] = choix[Math.floor(Math.random() * choix.length)] || act);
  }

  // Deux lecteurs de la même vidéo (pour les fondus), cachés dans le cadre : une vidéo hors de la page peut
  // être mise en pause par le navigateur. La vidéo est chargée en entier (17 Mo) avant de jouer : elle peut
  // ainsi sauter d'un moment à l'autre même si le petit serveur ne sait pas envoyer un morceau de fichier.
  let arretee = false, info = null, adresse = "";
  function lecteur(unite) {
    const l = { video: document.createElement("video"), tex: gl.createTexture(), unite, neuve: false, chargee: false, cible: null, seg: null, file: [] };
    const v = l.video;
    v.muted = true; v.playsInline = true; v.preload = "auto"; v.setAttribute("aria-hidden", "true");
    v.style.cssText = "position:absolute;left:0;top:0;width:2px;height:2px;opacity:0.01;pointer-events:none";
    canvas.parentElement?.append(v);
    gl.activeTexture(gl.TEXTURE0 + unite);
    gl.bindTexture(gl.TEXTURE_2D, l.tex);
    for (const [k, val] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, val);
    // l.cible : le moment demandé par un saut ; tant qu'il n'est pas atteint, l'image affichée est l'ancienne
    if (v.requestVideoFrameCallback) {
      const cb = (_, meta) => { l.neuve = true; if (l.cible !== null && meta.mediaTime > l.cible - 0.06 && meta.mediaTime < l.cible + 1) l.cible = null; v.requestVideoFrameCallback(cb); };
      v.requestVideoFrameCallback(cb);
    }
    v.addEventListener("seeked", () => { l.cible = null; l.neuve = true; });
    v.addEventListener("loadeddata", () => { l.neuve = true; });
    return l;
  }
  const lecteurs = [lecteur(0), lecteur(1)];
  let actif = 0, fondu = null;

  // ─── Où on en est dans le fichier ───
  // Le morceau 2k est la vidéo k à l'endroit, le morceau 2k + 1 la même à l'envers (son instant u montre
  // l'instant 8,0 − u de la vidéo).
  const tempsFichier = (clip, sens, t) => (2 * info.ordre.indexOf(clip) + (sens < 0 ? 1 : 0)) * S + (sens > 0 ? t : FIN - t) + 0.5 / FPS;
  function lire(l) {
    if (!info) return null;
    const i = Math.floor(l.video.currentTime * FPS + 0.001), seg = Math.floor(i / N), j = i % N;
    const clip = info.ordre[seg >> 1];
    if (!clip) return null;
    const sens = seg % 2 ? -1 : 1;
    return { clip, sens, t: sens > 0 ? j / FPS : (N - 1 - j) / FPS, image: sens > 0 ? j : N - 1 - j };
  }
  const D = (clip, act, de = 0, a = FIN, sens = 1) => ({ clip, act, de, a, sens });
  function lancer(l, s, forcer = false) {
    l.seg = s;
    const pos = lire(l);
    // le morceau suivant commence souvent là où le précédent s'arrête (à l'endroit puis à l'envers) : pas de saut ;
    // une pose tenue déjà prête sur ce lecteur (preparerRepos) : pas de saut non plus, le fondu part tout de suite
    const pret = pos && pos.clip === s.clip && pos.sens === s.sens && Math.abs(pos.t - s.de) < 0.07;
    if (!pret || (forcer && !(s.fige && l.cible === null && l.video.paused))) {
      l.cible = tempsFichier(s.clip, s.sens, s.de);
      l.video.currentTime = l.cible;
    }
    if (s.fige) { l.video.pause(); return; } // une pose tenue : l'image reste
    if (l.video.paused) l.video.play().catch(() => {});
  }
  function fini(l) {
    const pos = lire(l), s = l.seg;
    if (!pos || !s || l.cible !== null || s.fige) return false;
    if (pos.clip !== s.clip || pos.sens !== s.sens) return true; // déjà dans le morceau d'après
    return s.sens > 0 ? pos.t >= s.a - 0.5 / FPS : pos.t <= s.a + 0.5 / FPS;
  }
  function reste(l) {
    const pos = lire(l), s = l.seg;
    if (!pos || !s) return 0;
    return Math.max(0, (s.a - pos.t) * s.sens) + l.file.reduce((n, x) => n + Math.abs(x.a - x.de), 0);
  }

  // ─── Ce qu'elle fait ───
  function activite(mode, humeur, parlant) {
    const act = (() => {
      if (mode === "nuit" || humeur === "endormie") return "dort";
      if (humeur === "reflechit") return "reflechit";
      if ((humeur === "genee" || humeur === "interloquee") && existe("genee")) return "genee"; // échec, pas compris
      if (mode === "ecoute" || mode === "valider") return "ecoute";
      if (mode === "parle") return parlant ? "parle" : "repos";
      if (mode === "musique") return "danse";
      return "repos";
    })();
    return act === "repos" || existe(act) ? act : "repos"; // un jeu sans ce clip : elle reste au repos
  }
  let attentes = 0, salut = true, derniere = "", force = "";
  // data-variations sur #scene (« jongle pitre ») : seulement celles-là. Lia seule dans un coin du Mac (coin.html)
  // n'a ni météo ni carte pour s'asseoir ou s'adosser.
  const permises = scene?.dataset.variations?.split(/\s+/);
  const variations = permises ? VARIATIONS.filter(([n]) => permises.includes(n)) : VARIATIONS;
  function tirer() {
    const choix = variations.length > 1 ? variations.filter(([n]) => n !== derniere) : variations;
    let r = Math.random() * choix.reduce((n, [, p]) => n + p, 0);
    for (const [n, p] of choix) { r -= p; if (r <= 0) return n; }
    return choix[0][0];
  }
  // La suite de morceaux à jouer pour une activité ; vient = la vidéo qui se termine.
  function programme(act, vient) {
    if (vient === "dort" && act !== "dort") { salut = true; return [D("reveil", act)]; }
    if (act === "dort") return vient === "dort" ? [D("dort", act, FIN, 6.6, -1), D("dort", act, 6.6, FIN)] : [D("dort", act)];
    if (act !== "repos") return [D(variante(act), act)];
    if (!existe("attente")) { const r = info.repos || { clip: info.ordre[0], t: 0 }; return [{ ...D(r.clip, act, r.t, r.t), fige: true }]; }
    if (salut && existe("salut")) { salut = false; return [D("salut", act)]; }
    if (attentes < 2 && !force) { attentes++; return [D("attente", act)]; }
    attentes = 0;
    const v = (derniere = force || tirer());
    force = "";
    const A = info.ancres[v];
    // assise, adossée : elle reste un moment (le morceau où elle est assise ou adossée, rejoué à l'envers puis à l'endroit)
    if (v === "assise" || v === "adossee") {
      const a = A.debut / FPS + 0.3, z = A.fin / FPS - 0.3;
      return [D(v, act, 0, z), D(v, act, z, a, -1), D(v, act, a, FIN)];
    }
    return [D(v, act)];
  }
  function fondreVers(file, T) {
    const vers = 1 - actif, l = lecteurs[vers];
    l.file = file.slice(1);
    lancer(l, file[0], true);
    fondu = { vers, debut: null, demande: T };
  }
  // Pendant un geste, l'autre lecteur attend déjà sur la pose de repos : quand elle se tait, le fondu vers le repos part
  // tout de suite, au lieu de chercher d'abord cette image dans la vidéo (0,6 s de plus, verifier-levres.py, 2026-12-01).
  function preparerRepos(act) {
    if (fondu || act === "repos" || existe("attente")) return;
    const autre = lecteurs[1 - actif], r = info.repos || { clip: info.ordre[0], t: 0 };
    const cible = tempsFichier(r.clip, 1, r.t);
    if (autre.cible !== null || Math.abs(autre.video.currentTime - cible) < 0.5 / FPS) return;
    autre.video.pause();
    autre.cible = cible;
    autre.video.currentTime = cible;
  }
  function piloter(mode, humeur, parlant, T) {
    if (!info || !adresse) return;
    const l = lecteurs[actif];
    const act = activite(mode, humeur, parlant);
    preparerRepos(act);
    if (!l.seg) { l.file = programme(act, ""); lancer(l, l.file.shift(), true); return; }
    if (!fondu && l.seg.act !== act) {
      if (l.seg.fige) { fondreVers(programme(act, ""), T); return; }
      const vrai = l.seg.clip, clip = role(vrai); // la vidéo jouée, et son rôle (parle-2 → parle)
      const presse = act === "ecoute" || act === "parle" || act === "reflechit" || act === "genee" || clip === "parle" || clip === "genee" || clip === "reflechit"
        || (["assise", "adossee", "jongle"].includes(clip) && mode !== "repos") || (clip === "dort" && act !== "repos");
      // (pressée, elle ne passe pas par le réveil : si tu lui parles la nuit, elle écoute tout de suite)
      // Une activité pressée coupe aussi un geste qu'elle finissait déjà (2026-12-01 : le mode « parle » arrive une
      // fraction de seconde avant sa voix, donc « repos » d'abord ; sans ça, sa réponse attendait la fin du clip).
      // et quand elle se tait, la vidéo « parle » s'arrête tout de suite, même presque finie (sa bouche bougeait jusqu'à
      // 1 s de plus, verifier-levres.py ; Alex : « que ça se coupe au moment où elle arrête »)
      if (presse && (reste(l) > 1.0 || (clip === "parle" && act !== "parle"))) { fondreVers(act === "repos" && existe("attente") ? [D("attente", act)] : programme(act, ""), T); return; }
      // sinon elle finit son geste : plus de pose tenue, la vidéo en cours va jusqu'à sa fin
      if (!l.seg.coupe) {
        const pos = lire(l);
        l.file = [];
        if (pos && pos.clip === vrai) lancer(l, { ...D(vrai, l.seg.act, pos.t, FIN), coupe: true });
        else l.seg.coupe = true;
      }
    }
    if (fondu) {
      const n = lecteurs[fondu.vers];
      if (fondu.debut === null && ((n.cible === null && n.chargee) || T - fondu.demande > 1.5)) fondu.debut = T;
      if (fondu.debut !== null && T - fondu.debut >= (info.fondu || FONDU)) {
        l.video.pause(); l.seg = null; l.file = [];
        actif = fondu.vers; fondu = null;
      }
      return;
    }
    if (fini(l)) {
      const vient = l.seg.clip;
      const suite = l.file.length ? l.file.shift() : (l.file = programme(act, vient)).shift();
      if (suite.fige) fondreVers([suite], T); // vers la pose tenue : en fondu, sans saut
      else lancer(l, suite);
    }
  }

  // la nouvelle image d'une vidéo, envoyée à la carte graphique seulement quand elle a changé
  function envoyer(l) {
    if (l.video.readyState < 2 || !(l.neuve || !l.video.requestVideoFrameCallback)) return;
    gl.activeTexture(gl.TEXTURE0 + l.unite);
    gl.bindTexture(gl.TEXTURE_2D, l.tex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, l.video);
    l.neuve = false; l.chargee = true;
  }

  // L'image (9:16) contenue dans le cadre, posée en bas et centrée.
  function poseImage() {
    const ratio = info.largeur / info.hauteur, cadre = canvas.width / canvas.height;
    const w = ratio < cadre ? ratio / cadre : 1, h = ratio < cadre ? 1 : cadre / ratio;
    return [(1 - w) / 2, 1 - h, w, h];
  }

  // ─── Les gestes : ce que l'écran pose autour d'elle (au repos seulement) ───
  const poses = {};
  function poser(nom, valeur) {
    const v = `${valeur.toFixed(2)}cqw`;
    if (poses[nom] !== v) { poses[nom] = v; scene?.style.setProperty(nom, v); }
  }
  function poserGeste(mode, dst) {
    if (!scene) return;
    const l = lecteurs[fondu ? fondu.vers : actif], pos = l.seg ? lire(l) : null;
    let geste = "";
    const r = canvas.getBoundingClientRect(), sc = scene.getBoundingClientRect(), cqw = sc.width / 100;
    const X = (fx) => (r.left - sc.left + (dst[0] + fx * dst[2]) * r.width) / cqw;
    const Y = (fy) => (r.top - sc.top + (dst[1] + fy * dst[3]) * r.height) / cqw;
    if (mode === "repos" && pos && !fondu) {
      if (pos.clip === "assise") {
        const A = info.ancres.assise;
        if (pos.t >= A.debut / FPS - 0.7 && pos.t <= A.fin / FPS + 0.25) geste = "assise";
        poser("--banc-x", X(A.hanche - 0.16)); poser("--banc-y", Y(A.rebord)); poser("--banc-g", X(0.9) - X(A.hanche - 0.16));
      } else if (pos.clip === "adossee") {
        const A = info.ancres.adossee;
        if (pos.t >= A.debut / FPS - 0.5 && pos.t <= A.fin / FPS + 0.2) geste = "adossee";
        poser("--mur-x", X(A.mur)); poser("--mur-y", Y(A.epaule - 0.03)); poser("--mur-h", Math.min(Y(0.9), BAS_MUR) - Y(A.epaule - 0.03));
      } else if (pos.clip === "jongle") {
        const L = info.ancres.jongle.lumiere[pos.image];
        if (L) { geste = "jongle"; poser("--jouet-x", X(L[0])); poser("--jouet-y", Y(L[1])); }
      }
    }
    if ((scene.dataset.geste || "") !== geste) scene.dataset.geste = geste;
  }

  fetch(new URL(`../avatar/lia-${jeu}.json`, import.meta.url))
    .then((r) => { if (!r.ok) throw new Error(`lia-${jeu}.json : ${r.status}`); return r.json(); })
    .then((j) => {
      info = j; FPS = j.fps || 24; N = j.images || 193; S = N / FPS; FIN = (N - 1) / FPS;
      return fetch(new URL(`../avatar/lia-${jeu}.mp4`, import.meta.url));
    })
    .then((r) => { if (!r.ok) throw new Error(`lia-${jeu}.mp4 : ${r.status}`); return r.blob(); })
    .then((b) => { if (arretee) return; adresse = URL.createObjectURL(b); for (const l of lecteurs) l.video.src = adresse; })
    .catch((e) => console.error(e));

  const p = { couleur: [...HUMEURS.repos.couleur], teinte: HUMEURS.repos.teinte, halo: HUMEURS.repos.halo, nuit: 0, lum: 0, mix: 0 };
  function dessiner({ humeur, niveau, parle: enParole, T, mode, nuit }) {
    const cible = HUMEURS[humeur] || HUMEURS.repos;
    p.couleur = p.couleur.map((x, i) => x + (cible.couleur[i] - x) * 0.08);
    p.teinte += (cible.teinte - p.teinte) * 0.08;
    p.halo += ((enParole ? cible.halo + 0.45 * niveau : cible.halo) - p.halo) * 0.25;
    p.nuit += ((nuit ? 1 : 0) - p.nuit) * 0.08;
    p.lum += ((enParole ? niveau : 0) - p.lum) * 0.5;
    // Elle parle tant que l'écran est en « parle » : de sa première phrase jusqu'à la fin de sa réponse (le programme
    // l'annonce), sans s'arrêter dans les blancs entre deux phrases. Alex, 2026-12-01 : « laisse une vidéo entière où
    // elle parle, et que ça se coupe au moment où elle arrête, mais pas de coupure au milieu ».
    piloter(mode, humeur, mode === "parle", T);
    // après une veille (le buste était montré), le lecteur en cours repart
    for (const i of fondu ? [actif, fondu.vers] : [actif]) { const l = lecteurs[i]; if (adresse && l.seg && !l.seg.fige && l.video.paused) l.video.play().catch(() => {}); }
    // le fondu : le poids du lecteur B
    const vers = fondu ? fondu.vers : actif;
    const avance = fondu && fondu.debut !== null ? Math.min(1, (T - fondu.debut) / (info.fondu || FONDU)) : fondu ? 0 : 1;
    const poidsB = vers === 1 ? avance : 1 - avance;
    p.mix = fondu ? poidsB : actif;

    for (const l of lecteurs) if (!l.video.paused || !l.chargee || l.neuve) envoyer(l);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    if (!info || !lecteurs[actif].chargee) return;
    const dst = poseImage();
    poserGeste(mode, dst);
    gl.uniform1f(U.uMix, lecteurs[1].chargee ? p.mix : 0);
    gl.uniform4f(U.uDst, ...dst);
    gl.uniform3f(U.uCol, ...p.couleur.map((x) => x / 255));
    gl.uniform1f(U.uTeinte, info.sansTeinte ? 0 : p.teinte);
    gl.uniform1f(U.uLum, info.sansTeinte ? 0 : p.lum);
    gl.uniform1f(U.uHalo, p.halo);
    gl.uniform1f(U.uNuit, p.nuit);
    gl.uniform1f(U.uPas, 0.018);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
  function arreter() {
    arretee = true;
    for (const l of lecteurs) { l.video.pause(); l.video.removeAttribute("src"); l.video.load(); l.video.remove(); }
    if (adresse) URL.revokeObjectURL(adresse);
    if (scene) { delete scene.dataset.geste; for (const n of Object.keys(poses)) scene.style.removeProperty(n); }
  }
  // pour les essais : ce qu'elle joue
  function etatCorps() {
    const l = lecteurs[actif], pos = lire(l);
    return { actif, fondu: !!fondu, clip: pos?.clip, sens: pos?.sens, t: pos ? +pos.t.toFixed(2) : null, act: l.seg?.act, file: l.file.map((s) => s.clip), geste: scene?.dataset.geste || "" };
  }
  // pour les essais : le prochain geste du repos (assise, adossee, jongle, pitre), sans attendre le hasard
  function forcer(nom) { force = nom; }
  // en veille (le visage « lia » montre le buste) : ses vidéos s'arrêtent ; le prochain dessin les relance
  function veille() { for (const l of lecteurs) l.video.pause(); }
  return { dessiner, arreter, veille, etatCorps, forcer, echelle: Math.min(devicePixelRatio || 1, 1.5) };
}
