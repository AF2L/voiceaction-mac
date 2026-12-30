// Visage B · « Relief » : un vrai visage en trois dimensions, calculé par la carte graphique (WebGL), sans
// image ni bibliothèque. Une tête lisse comme de la porcelaine, des yeux brillants qui regardent, des
// paupières qui clignent, des sourcils et une bouche qui bougent, une lumière de la couleur de son humeur.
// Ce n'est le visage de personne : une tête dessinée par des formes douces (sphères et ellipses fondues).

const HUMEURS = {
  repos: { ouvert: 0.85, sourire: 0.3, sourcil: 0, souci: 0, rieur: 0, bouche: 0, joues: 0, haut: 0, couleur: [0.24, 0.86, 0.59] },
  ecoute: { ouvert: 1.0, sourire: 0.15, sourcil: 0.7, souci: 0, rieur: 0, bouche: 0.06, joues: 0, haut: 0.05, couleur: [0.37, 0.84, 1.0] },
  parle: { ouvert: 0.9, sourire: 0.3, sourcil: 0.25, souci: 0, rieur: 0, bouche: 0, joues: 0, haut: 0, couleur: [0.24, 0.86, 0.59] },
  reflechit: { ouvert: 0.72, sourire: 0, sourcil: 0.35, souci: 0.35, rieur: 0, bouche: 0, joues: 0, haut: 0.35, couleur: [0.65, 0.55, 0.98] },
  contente: { ouvert: 0.85, sourire: 1, sourcil: 0.35, souci: 0, rieur: 0.4, bouche: 0.12, joues: 0.7, haut: 0, couleur: [1.0, 0.82, 0.4] },
  interloquee: { ouvert: 1.12, sourire: -0.25, sourcil: 1, souci: 0, rieur: 0, bouche: 0.35, joues: 0, haut: 0.1, couleur: [0.9, 0.98, 1.0] },
  genee: { ouvert: 0.62, sourire: -0.35, sourcil: -0.1, souci: 1, rieur: 0, bouche: 0, joues: 1, haut: -0.45, couleur: [1.0, 0.56, 0.67] },
  endormie: { ouvert: 0, sourire: 0.1, sourcil: 0, souci: 0, rieur: 0, bouche: 0, joues: 0, haut: -0.2, couleur: [0.18, 0.48, 0.37] },
};

const VERT = `attribute vec2 a;void main(){gl_Position=vec4(a,0.,1.);}`;
const FRAG = `
precision highp float;
uniform vec2 uRes; uniform float uT;
uniform float uOuvert, uBouche, uSourire, uSourcil, uSouci, uRieur, uJoues, uNuit;
uniform vec2 uRegard; uniform vec2 uTete; uniform vec3 uCol;

float sdE(vec3 p, vec3 r){ float k0=length(p/r); float k1=length(p/(r*r)); return k0*(k0-1.)/k1; }
float smin(float a,float b,float k){ float h=clamp(.5+.5*(b-a)/k,0.,1.); return mix(b,a,h)-k*h*(1.-h); }
float smax(float a,float b,float k){ return -smin(-a,-b,k); }

float mat;
float boucheD(vec3 p){
  vec3 m = p - vec3(0., -.40, .66);
  m.y -= uSourire * 1.25 * m.x * m.x;
  return sdE(m, vec3(.16 + .03*uSourire, .012 + .12*uBouche, .13));
}
float map(vec3 p){
  vec3 q = vec3(abs(p.x), p.y, p.z);
  float d = sdE(p - vec3(0., .05, 0.), vec3(.78, .95, .74));
  d = smin(d, sdE(p - vec3(0., -.40, .08), vec3(.50, .47, .56)), .25);
  d = smin(d, sdE(q - vec3(.34, -.17, .43), vec3(.24, .19, .2)), .18);
  d = smin(d, sdE(p - vec3(0., -.09, .735), vec3(.045, .075, .05)), .07);
  d = smax(d, -sdE(q - vec3(.29, .13, .68), vec3(.17, .13, .1)), .08);
  // sourcils : relevés, ou le bout intérieur qui monte quand elle est gênée
  float by = .34 + .07*uSourcil + (.29 - q.x) * .5 * uSouci;
  d = smin(d, sdE(q - vec3(.29, by, .63), vec3(.15, .032, .06)), .05);
  d = smax(d, -boucheD(p), .03);
  mat = 1.;
  // les yeux
  vec3 e = q - vec3(.29, .13, .58);
  float oeil = length(e) - .135;
  // paupière du haut : une coque qui descend ; paupière du bas : remonte quand elle sourit des yeux
  float coque = abs(length(e) - .148) - .013;
  float h = mix(-.15, .16, clamp(uOuvert, 0., 1.2));
  float haut = max(max(coque, h - e.y), -e.z - .03);
  float bas = max(max(coque, e.y - (-.15 + .13*uRieur)), -e.z - .03);
  float pau = min(haut, bas);
  d = smin(d, pau, .02);
  if (oeil < d) { d = oeil; mat = 2.; }
  return d;
}
vec3 normale(vec3 p){ vec2 k = vec2(1., -1.) * .0015; return normalize(k.xyy*map(p+k.xyy) + k.yyx*map(p+k.yyx) + k.yxy*map(p+k.yxy) + k.xxx*map(p+k.xxx)); }
mat3 rot(vec2 a){ float cy=cos(a.x), sy=sin(a.x), cx=cos(a.y), sx=sin(a.y);
  return mat3(cy,0.,-sy, 0.,1.,0., sy,0.,cy) * mat3(1.,0.,0., 0.,cx,sx, 0.,-sx,cx); }

void main(){
  vec2 uv = (gl_FragCoord.xy - .5*uRes) / uRes.y;
  mat3 R = rot(uTete);
  vec3 ro = R * vec3(0., -.05, 3.3);
  vec3 rd = R * normalize(vec3(uv * 1.7, -2.2));
  float t = 1.8, d = 1.;
  for (int i = 0; i < 90; i++) { vec3 p = ro + rd*t; d = map(p); if (d < .0012 || t > 5.) break; t += d * .9; }
  if (t > 5. || d > .01) { gl_FragColor = vec4(0.); return; }
  vec3 p = ro + rd*t; map(p); float m = mat;
  vec3 n = normale(p), v = -rd;
  vec3 L = normalize(R * vec3(-.55, .65, .85));
  float dif = clamp(dot(n, L) * .55 + .45, 0., 1.);       // lumière qui « traverse » un peu, comme la porcelaine
  float rim = pow(1. - clamp(dot(n, v), 0., 1.), 2.6);
  float ao = 0.; for (int k = 1; k <= 4; k++) { float h = .025 * float(k); ao += (h - map(p + n*h)) / h; } ao = clamp(1. - ao*.22, 0., 1.);
  vec3 col;
  if (m > 1.5) {
    vec3 q = vec3(abs(p.x), p.y, p.z); vec3 e = normalize(q - vec3(.29, .13, .58));
    vec3 vise = normalize(vec3(sign(p.x) * uRegard.x * .35, uRegard.y * .3 + .02, 1.)); // côté gauche : en miroir
    float a = dot(e, vise);
    float iris = smoothstep(.875, .89, a), pupille = smoothstep(.965, .975, a);
    float stries = .75 + .25 * sin(atan(e.y, e.x) * 22.);
    vec3 blanc = vec3(.93, .95, .95);
    col = mix(blanc, uCol * (.55 + .45*stries) * (.6 + .4*smoothstep(.89, .96, a)), iris);
    col = mix(col, vec3(.02, .03, .03), pupille);
    col *= .65 + .35*dif;
    float spec = pow(clamp(dot(reflect(-L, n), v), 0., 1.), 60.);
    col += vec3(1.) * spec * 1.1 + uCol * iris * .25;
  } else {
    vec3 peau = mix(vec3(.93, .95, .94), uCol, .1);
    vec3 q = vec3(abs(p.x), p.y, p.z);
    float joue = exp(-dot(q - vec3(.36, -.2, .55), q - vec3(.36, -.2, .55)) * 40.) * uJoues;
    peau = mix(peau, vec3(1., .62, .72), joue * .55);
    col = peau * (.28 + .78*dif) * ao;
    float spec = pow(clamp(dot(reflect(-L, n), v), 0., 1.), 24.);
    col += spec * .18;
    float dedans = smoothstep(.02, -.03, boucheD(p));               // l'intérieur de la bouche
    col = mix(col, vec3(.16, .05, .07) * (.6 + .4*dif), dedans * smoothstep(.0, .02, uBouche + .005));
  }
  col += uCol * rim * .85;                                           // la lumière de son humeur, sur le contour
  col = mix(col, col * vec3(.75, .2, .15) * .55, uNuit);
  col = pow(col, vec3(.95));
  gl_FragColor = vec4(col, 1.);
}`;

export function creer(canvas) {
  const gl = canvas.getContext("webgl", { premultipliedAlpha: false, alpha: true, antialias: true });
  if (!gl) throw new Error("WebGL indisponible");
  const sh = (type, src) => { const s = gl.createShader(type); gl.shaderSource(s, src); gl.compileShader(s); if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s)); return s; };
  const prog = gl.createProgram();
  gl.attachShader(prog, sh(gl.VERTEX_SHADER, VERT)); gl.attachShader(prog, sh(gl.FRAGMENT_SHADER, FRAG)); gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
  gl.useProgram(prog);
  const buf = gl.createBuffer(); gl.bindBuffer(gl.ARRAY_BUFFER, buf);
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array([-1, -1, 3, -1, -1, 3]), gl.STATIC_DRAW);
  const loc = gl.getAttribLocation(prog, "a"); gl.enableVertexAttribArray(loc); gl.vertexAttribPointer(loc, 2, gl.FLOAT, false, 0, 0);
  const U = {}; for (const n of ["uRes", "uT", "uOuvert", "uBouche", "uSourire", "uSourcil", "uSouci", "uRieur", "uJoues", "uNuit", "uRegard", "uTete", "uCol"]) U[n] = gl.getUniformLocation(prog, n);
  gl.enable(gl.BLEND); gl.blendFunc(gl.SRC_ALPHA, gl.ONE_MINUS_SRC_ALPHA);

  const p = structuredClone(HUMEURS.repos);
  let cligne = 0, prochain = 2;
  function dessiner({ humeur, niveau, parle, regard, T, mode, nuit }) {
    const cible = HUMEURS[humeur] || HUMEURS.repos;
    for (const k in cible) {
      if (k === "couleur") p.couleur = p.couleur.map((v, i) => v + (cible.couleur[i] - v) * 0.08);
      else p[k] += (cible[k] - p[k]) * 0.12;
    }
    if (T > prochain) { cligne = 1; prochain = T + 2.5 + Math.random() * 3.5; }
    cligne = Math.max(0, cligne - 0.16);
    const ferme = Math.sin(Math.min(cligne, 1) * Math.PI);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT);
    gl.uniform2f(U.uRes, canvas.width, canvas.height);
    gl.uniform1f(U.uT, T);
    gl.uniform1f(U.uOuvert, p.ouvert * (1 - ferme));
    gl.uniform1f(U.uBouche, parle ? 0.04 + niveau * 0.9 : p.bouche);
    gl.uniform1f(U.uSourire, p.sourire);
    gl.uniform1f(U.uSourcil, p.sourcil);
    gl.uniform1f(U.uSouci, p.souci);
    gl.uniform1f(U.uRieur, p.rieur);
    gl.uniform1f(U.uJoues, p.joues);
    gl.uniform1f(U.uNuit, nuit ? 1 : 0);
    gl.uniform2f(U.uRegard, regard.x, regard.y + p.haut);
    const danse = mode === "musique" ? Math.sin(T * 4.4) * 0.06 : 0;
    gl.uniform2f(U.uTete, Math.sin(T * 0.5) * 0.1 + regard.x * 0.12 + danse, Math.sin(T * 0.37) * 0.04 - regard.y * 0.06 - p.haut * 0.1 + Math.abs(danse) * 0.5);
    gl.uniform3f(U.uCol, ...p.couleur);
    gl.drawArrays(gl.TRIANGLES, 0, 3);
  }
  return { dessiner, echelle: Math.min(devicePixelRatio || 1, 1.5) };
}
