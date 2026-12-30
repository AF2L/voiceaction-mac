// Visage D · « Avatar » : le personnage d'Alex, le visage de Lia (choisi le 2026-11-28). Sa fiche et ses deux
// vidéos Gemini (calme, et en train de parler), détourées par Vision d'Apple (avatar/fabriquer-avatar.sh).
// Chaque vidéo porte le personnage en haut et son masque en bas ; la carte graphique (WebGL) les assemble à
// chaque image : le personnage se pose sur le fond de l'écran, sans boîte.
// Ce qui vit :
// - la vidéo calme : respiration, clignements, regard ; l'humeur choisit le morceau joué (sourire, yeux
//   fermés…), rejoué à l'endroit puis à l'envers pour que la boucle ne saute jamais ;
// - quand sa voix s'entend, elle passe en fondu sur la vidéo où elle parle (sa bouche bouge), et revient à la
//   vidéo calme dans les silences ;
// - ses lumières (yeux, lignes du cou et du buste) prennent la couleur de l'humeur et s'allument avec sa voix ;
// - un halo autour d'elle quand elle parle, un balancement quand la musique joue, du rouge sombre la nuit.
// Limite : la bouche bouge quand elle parle, mais ne dit pas les syllabes exactes.

const HUMEURS = {
  repos: { couleur: [61, 220, 151], teinte: 0.45, halo: 0.12 },
  ecoute: { couleur: [95, 214, 255], teinte: 0.3, halo: 0.22 },
  parle: { couleur: [61, 220, 151], teinte: 0.45, halo: 0.18 },
  reflechit: { couleur: [167, 139, 250], teinte: 0.75, halo: 0.2 },
  contente: { couleur: [255, 209, 102], teinte: 0.5, halo: 0.2 },
  interloquee: { couleur: [230, 251, 255], teinte: 0.5, halo: 0.2 },
  genee: { couleur: [255, 143, 171], teinte: 0.6, halo: 0.18 },
  endormie: { couleur: [47, 122, 95], teinte: 0.7, halo: 0 },
};
// Les morceaux de la vidéo calme d'origine (secondes) joués selon l'humeur ; le fichier contient la vidéo à
// l'endroit (0 → 10 s) puis à l'envers (10 → 20 s : l'instant t du fichier montre l'instant 20 − t de l'original).
const DUREE = 10;
const MORCEAUX = { calme: [5.0, 10.0], sourire: [2.2, 5.0] };
const YEUX_FERMES = 1.2; // le clignement le plus long (images 29 à 31 de la vidéo d'origine)
const SILENCE = 0.35; // secondes sans voix avant de revenir à la vidéo calme
// Cadrages, en part de l'image du personnage (680 × 720) : x, y, largeur, hauteur.
const CADRAGES = { buste: [0, 0, 1, 1], tete: [0.06, 0.02, 0.82, 0.73] };

const VERT = `attribute vec2 a;varying vec2 v;void main(){v=vec2(a.x*.5+.5,.5-a.y*.5);gl_Position=vec4(a,0.,1.);}`;
const FRAG = `
precision mediump float;
varying vec2 v;
uniform sampler2D uCalme, uParle;
uniform float uMix;     // 0 : la vidéo calme ; 1 : la vidéo où elle parle
uniform vec4 uSrc;      // le morceau de l'image montré (x, y, largeur, hauteur, de 0 à 1)
uniform vec4 uDst;      // où il se pose dans le cadre (x, y, largeur, hauteur, de 0 à 1)
uniform vec3 uCol;      // la couleur de l'humeur
uniform float uTeinte, uLum, uHalo, uNuit, uBalance, uPas;
vec3 couleur(sampler2D t, vec2 s){ return texture2D(t, vec2(s.x, clamp(s.y, 0., .998) * .5)).rgb; }
float masque(sampler2D t, vec2 s){ return texture2D(t, vec2(s.x, .5 + clamp(s.y, .002, 1.) * .5)).r; }
vec3 couleurM(vec2 s){ vec3 c = couleur(uCalme, s); return uMix > .001 ? mix(c, couleur(uParle, s), uMix) : c; }
float masqueM(vec2 s){ float m = masque(uCalme, s); return uMix > .001 ? mix(m, masque(uParle, s), uMix) : m; }
void main(){
  vec2 p = (v - uDst.xy) / uDst.zw;
  p.x += uBalance * (1. - p.y);                       // elle se balance (la tête plus que les épaules)
  if (p.x < 0. || p.x > 1. || p.y < 0. || p.y > 1.) { gl_FragColor = vec4(0.); return; }
  vec2 s = uSrc.xy + p * uSrc.zw;
  vec3 c = couleurM(s);
  float a = smoothstep(.1, .9, masqueM(s));
  a *= smoothstep(1., .8, p.y);                       // le bas du buste se fond dans l'écran
  // ses lumières : les pixels cyan vifs (les yeux, les lignes) prennent la couleur de l'humeur
  float mx = max(c.r, max(c.g, c.b));
  float cyan = smoothstep(.12, .32, (c.g + c.b) * .5 - c.r) * smoothstep(.35, .75, mx);
  vec3 vive = uCol * (.55 + .75 * mx);
  c = mix(c, vive, cyan * uTeinte);
  c += uCol * cyan * uLum * .9;                       // elles s'allument avec la voix
  // le halo : le masque adouci autour d'elle (la vidéo calme suffit)
  float h = 0.;
  for (int i = 0; i < 8; i++) {
    float ang = float(i) * .785398;
    h += masque(uCalme, s + vec2(cos(ang), sin(ang)) * uPas);
  }
  h = h / 8. * (1. - a) * smoothstep(1., .7, p.y);
  vec3 halo = uCol * h * uHalo;
  vec3 nuit = vec3(dot(c, vec3(.3, .59, .11))) * vec3(.85, .24, .17) * .45;
  c = mix(c, nuit, uNuit);
  halo *= 1. - uNuit;
  gl_FragColor = vec4(c * a + halo, a + h * uHalo * .6);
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
  const U = {}; for (const n of ["uCalme", "uParle", "uMix", "uSrc", "uDst", "uCol", "uTeinte", "uLum", "uHalo", "uNuit", "uBalance", "uPas"]) U[n] = gl.getUniformLocation(prog, n);
  gl.uniform1i(U.uCalme, 0);
  gl.uniform1i(U.uParle, 1);

  // Une vidéo, cachée dans le cadre (une vidéo hors de la page peut être mise en pause par le navigateur),
  // chargée en entier (2 Mo) avant de jouer : elle peut sauter d'un moment à l'autre même si le petit serveur
  // ne sait pas envoyer un morceau de fichier.
  let arretee = false;
  function source(fichier, unite) {
    const s = { video: document.createElement("video"), tex: gl.createTexture(), adresse: "", neuve: false, chargee: false, unite };
    const v = s.video;
    v.muted = true; v.playsInline = true; v.preload = "auto"; v.setAttribute("aria-hidden", "true");
    v.style.cssText = "position:absolute;left:0;top:0;width:2px;height:2px;opacity:0.01;pointer-events:none";
    canvas.parentElement?.append(v);
    gl.activeTexture(gl.TEXTURE0 + unite);
    gl.bindTexture(gl.TEXTURE_2D, s.tex);
    for (const [k, val] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, val);
    if (v.requestVideoFrameCallback) { const cb = () => { s.neuve = true; v.requestVideoFrameCallback(cb); }; v.requestVideoFrameCallback(cb); }
    v.addEventListener("loadeddata", () => { s.neuve = true; });
    fetch(new URL(`../avatar/${fichier}`, import.meta.url))
      .then((r) => { if (!r.ok) throw new Error(`vidéo du personnage ${fichier} : ${r.status}`); return r.blob(); })
      .then((b) => { if (arretee) return; s.adresse = URL.createObjectURL(b); v.src = s.adresse; if (unite === 0) v.play().catch(() => {}); })
      .catch((e) => console.error(e));
    return s;
  }
  const calme = source("lia-aller-retour.mp4", 0);
  const parle = source("lia-parle.mp4", 1);
  parle.video.loop = true; // elle aussi est à l'endroit puis à l'envers : la boucle entière ne saute pas

  // la nouvelle image d'une vidéo, envoyée à la carte graphique seulement quand elle a changé
  function envoyer(s) {
    if (s.video.readyState < 2 || !(s.neuve || !s.video.requestVideoFrameCallback)) return;
    gl.activeTexture(gl.TEXTURE0 + s.unite);
    gl.bindTexture(gl.TEXTURE_2D, s.tex);
    gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGB, gl.RGB, gl.UNSIGNED_BYTE, s.video);
    s.neuve = false; s.chargee = true;
  }

  const video = calme.video;
  const aller = (t) => { if (!video.seeking) video.currentTime = t + 0.01; };
  // Joue le morceau [a, b] de l'original à l'endroit, puis à l'envers, sans fin.
  function boucler([a, b]) {
    if (video.paused) video.play().catch(() => {});
    const t = video.currentTime, endroit = t < DUREE;
    if (endroit && t >= b) aller(2 * DUREE - b);
    else if (!endroit && t >= 2 * DUREE - a) aller(a);
    else if (endroit && t < a - 0.1) aller(a);
    else if (!endroit && t < 2 * DUREE - b - 0.1) aller(2 * DUREE - b);
  }
  function piloter(humeur, mode) {
    if (!calme.adresse) return;
    if (humeur === "endormie") {
      if (!video.paused) video.pause();
      if (Math.abs(video.currentTime - YEUX_FERMES) > 0.06) aller(YEUX_FERMES);
      return;
    }
    video.playbackRate = humeur === "reflechit" ? 0.7 : mode === "musique" ? 1.15 : 1;
    boucler(humeur === "contente" ? MORCEAUX.sourire : MORCEAUX.calme);
  }

  // Le cadrage vient de la feuille de style (--cadrage : tete ou buste), sinon de la forme du cadre.
  let cadrage = null, cleCadrage = "";
  function lireCadrage(mode) {
    const cle = `${mode}:${canvas.width}x${canvas.height}`;
    if (cle === cleCadrage && cadrage) return cadrage;
    cleCadrage = cle;
    const voulu = getComputedStyle(canvas.parentElement || canvas).getPropertyValue("--cadrage").trim();
    const src = CADRAGES[voulu] || (canvas.width / canvas.height > 1.2 ? CADRAGES.tete : CADRAGES.buste);
    // « contenir » : le personnage entier dans le cadre, posé en bas et centré
    const ratioSrc = (src[2] * 680) / (src[3] * 720), ratioCadre = canvas.width / canvas.height;
    const w = ratioSrc < ratioCadre ? ratioSrc / ratioCadre : 1, h = ratioSrc < ratioCadre ? 1 : ratioCadre / ratioSrc;
    cadrage = { src, dst: [(1 - w) / 2, 1 - h, w, h] };
    return cadrage;
  }

  const p = { couleur: [...HUMEURS.repos.couleur], teinte: HUMEURS.repos.teinte, halo: HUMEURS.repos.halo, nuit: 0, lum: 0, mix: 0, voix: -99 };
  function dessiner({ humeur, niveau, parle: enParole, regard, T, mode, nuit }) {
    const cible = HUMEURS[humeur] || HUMEURS.repos;
    p.couleur = p.couleur.map((x, i) => x + (cible.couleur[i] - x) * 0.08);
    p.teinte += (cible.teinte - p.teinte) * 0.08;
    p.halo += ((enParole ? cible.halo + 0.55 * niveau : cible.halo) - p.halo) * 0.25;
    p.nuit += ((nuit ? 1 : 0) - p.nuit) * 0.08;
    p.lum += ((enParole ? niveau : 0) - p.lum) * 0.5;
    piloter(humeur, mode);

    // La bouche : la vidéo où elle parle, tant que sa voix s'entend (et un peu après)
    if (enParole && niveau > 0.06) p.voix = T;
    const voulu = parle.chargee || parle.video.readyState >= 2 ? (T - p.voix < SILENCE ? 1 : 0) : 0;
    p.mix += (voulu - p.mix) * 0.22;
    if (p.mix < 0.002) p.mix = 0;
    if (parle.adresse) {
      if (voulu && parle.video.paused) parle.video.play().catch(() => {});
      else if (!voulu && !p.mix && !parle.video.paused) parle.video.pause();
    }

    envoyer(calme);
    if (p.mix > 0 || !parle.chargee) envoyer(parle);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    if (!calme.chargee) return;
    const { src, dst } = lireCadrage(mode);
    // elle bouge un peu : vers où elle regarde, et elle hoche la tête sur sa voix
    const dx = regard.x * 0.008, dy = -p.lum * 0.012;
    gl.uniform1f(U.uMix, parle.chargee ? p.mix : 0);
    gl.uniform4f(U.uSrc, ...src);
    gl.uniform4f(U.uDst, dst[0] + dx, dst[1] + dy, dst[2], dst[3]);
    gl.uniform3f(U.uCol, ...p.couleur.map((x) => x / 255));
    gl.uniform1f(U.uTeinte, p.teinte);
    gl.uniform1f(U.uLum, p.lum);
    gl.uniform1f(U.uHalo, p.halo);
    gl.uniform1f(U.uNuit, p.nuit);
    gl.uniform1f(U.uBalance, mode === "musique" ? Math.sin(T * 4.4) * 0.025 : 0);
    gl.uniform1f(U.uPas, 0.035 * src[2]);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
  function arreter() {
    arretee = true;
    for (const s of [calme, parle]) {
      s.video.pause(); s.video.removeAttribute("src"); s.video.load(); s.video.remove();
      if (s.adresse) URL.revokeObjectURL(s.adresse);
    }
  }
  // pour les essais : où en est la bouche
  function etatBouche() { return { mix: +p.mix.toFixed(2), parle: !parle.video.paused, tParle: +parle.video.currentTime.toFixed(2), tCalme: +video.currentTime.toFixed(2) }; }
  // en veille (le visage « lia » montre le corps entier) : ses vidéos s'arrêtent ; le prochain dessin relance la vidéo calme
  function veille() { calme.video.pause(); parle.video.pause(); p.mix = 0; }
  return { dessiner, arreter, veille, etatBouche, echelle: Math.min(devicePixelRatio || 1, 1.5) };
}
