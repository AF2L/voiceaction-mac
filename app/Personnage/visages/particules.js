// Visage C · « Particules » : un visage fait de 1 400 grains de lumière. Chaque grain rejoint sa place sur
// le contour des yeux, des sourcils, de la bouche et du visage ; la voix les fait vibrer, la réflexion les
// fait tourner, l'endormissement les laisse retomber. Le plus « design », le plus futuriste des trois.

const HUMEURS = {
  repos: { ouvert: 0.85, sourire: 0.3, sourcil: 0, souci: 0, rieur: 0, o: 0, tourne: 0, chute: 0, couleur: [61, 220, 151] },
  ecoute: { ouvert: 1.05, sourire: 0.15, sourcil: 0.6, souci: 0, rieur: 0, o: 0, tourne: 0, chute: 0, couleur: [95, 214, 255] },
  parle: { ouvert: 0.9, sourire: 0.3, sourcil: 0.2, souci: 0, rieur: 0, o: 0, tourne: 0, chute: 0, couleur: [61, 220, 151] },
  reflechit: { ouvert: 0.7, sourire: 0, sourcil: 0.3, souci: 0.3, rieur: 0, o: 0, tourne: 1, chute: 0, couleur: [167, 139, 250] },
  contente: { ouvert: 0.5, sourire: 1, sourcil: 0.3, souci: 0, rieur: 1, o: 0, tourne: 0, chute: 0, couleur: [255, 209, 102] },
  interloquee: { ouvert: 1.2, sourire: -0.2, sourcil: 0.9, souci: 0, rieur: 0, o: 1, tourne: 0, chute: 0, couleur: [230, 251, 255] },
  genee: { ouvert: 0.6, sourire: -0.3, sourcil: -0.1, souci: 1, rieur: 0, o: 0, tourne: 0, chute: 0, couleur: [255, 143, 171] },
  endormie: { ouvert: 0, sourire: 0.1, sourcil: 0, souci: 0, rieur: 0, o: 0, tourne: 0, chute: 1, couleur: [47, 122, 95] },
};

const N = 1400;

export function creer(canvas) {
  const c = canvas.getContext("2d");
  const grains = Array.from({ length: N }, (_, i) => ({ x: 0, y: 0, vx: 0, vy: 0, k: i, r: Math.random(), phase: Math.random() * 6.28 }));
  const p = structuredClone(HUMEURS.repos);
  let cligne = 0, prochain = 2, pret = false;

  // La place de chaque grain : une courbe du visage et un endroit sur cette courbe.
  // Répartition : contour 30 %, yeux 2 × 17 %, sourcils 2 × 6 %, bouche 24 %.
  function place(i, u, ouvert, niveau, parle, T) {
    const f = i / N;
    const a = (i * 0.618034) % 1; // position le long de la courbe, bien répartie
    if (f < 0.3) { // le contour du visage, discret
      const ang = a * Math.PI * 2;
      return [Math.cos(ang) * 150 * u, Math.sin(ang) * 118 * u + 6 * u, 0.25];
    }
    if (f < 0.64) { // les yeux
      const s = f < 0.47 ? -1 : 1;
      const ex = s * 62 * u, ey = -18 * u;
      if (p.rieur > 0.5) { const ang = Math.PI * (1.15 + 0.7 * a); return [ex + Math.cos(ang) * 22 * u, ey + 14 * u + Math.sin(ang) * 22 * u, 1]; }
      const h = Math.max(1.5 * u, 28 * u * ouvert), w = 15 * u;
      const ang = a * Math.PI * 2, rr = Math.sqrt((i * 0.754877) % 1); // l'œil est plein : des grains partout dedans
      return [ex + Math.cos(ang) * w * rr, ey + Math.sin(ang) * h * rr, 1];
    }
    if (f < 0.76) { // les sourcils
      const s = f < 0.7 ? -1 : 1, ex = s * 62 * u, t = a * 2 - 1;
      const by = -66 * u - p.sourcil * 10 * u;
      const pente = s * t * p.souci * 8 * u; // gênée : le bout intérieur monte
      return [ex + t * 22 * u, by - (1 - t * t) * 6 * u + pente, 0.8];
    }
    // la bouche : deux lèvres ; un « o » quand elle est interloquée
    const ouv = parle ? (3 + niveau * 34) * u : p.o * 11 * u;
    if (p.o > 0.5 && !parle) { const ang = a * Math.PI * 2; return [Math.cos(ang) * 11 * u, 62 * u + Math.sin(ang) * 12 * u, 1]; }
    const t = a * 2 - 1, haut = ((i * 0.38) % 1) < 0.5;
    const mw = (32 + p.sourire * 8) * u, coin = -p.sourire * 12 * u * t * t;
    const y = haut ? -ouv * 0.35 * (1 - t * t) : (ouv + p.sourire * 12 * u) * (1 - t * t);
    return [t * mw, 62 * u + y + coin + p.sourire * 4 * u, 1];
  }

  function dessiner({ humeur, niveau, parle, regard, T, mode, nuit }) {
    const W = canvas.width, H = canvas.height, u = Math.min(W / 400, H / 250);
    const cible = HUMEURS[humeur] || HUMEURS.repos;
    for (const k in cible) {
      if (k === "couleur") p.couleur = p.couleur.map((v, i) => v + (cible.couleur[i] - v) * 0.06);
      else p[k] += (cible[k] - p[k]) * 0.1;
    }
    if (T > prochain) { cligne = 1; prochain = T + 2.5 + Math.random() * 3.5; }
    cligne = Math.max(0, cligne - 0.16);
    const ouvert = p.ouvert * (1 - Math.sin(Math.min(cligne, 1) * Math.PI));
    const col = nuit ? [181, 58, 44] : p.couleur.map(Math.round);
    const cx = W / 2 + regard.x * 6 * u, cy = H / 2 + Math.sin(T * 1.3) * 1.5 * u + (mode === "musique" ? Math.sin(T * 4.4) * 5 * u : 0);
    if (!pret) { for (const g of grains) { g.x = cx + (Math.random() - 0.5) * W; g.y = cy + (Math.random() - 0.5) * H; } pret = true; }
    c.clearRect(0, 0, W, H);
    c.globalCompositeOperation = "lighter";
    for (const g of grains) {
      let [tx, ty, poids] = place(g.k, u, ouvert, niveau, parle, T);
      if (p.tourne > 0.05) { const ang = T * 0.8 + g.r * 6.28, rr = (40 + g.r * 90) * u; tx = tx * (1 - p.tourne) + Math.cos(ang) * rr * p.tourne; ty = ty * (1 - p.tourne) + Math.sin(ang) * rr * 0.6 * p.tourne; }
      if (p.chute > 0.05) ty += p.chute * (40 + g.r * 60) * u;
      const vib = (parle ? niveau * 3.5 : 0.6) * u;
      tx += cx + Math.sin(T * 3 + g.phase) * vib;
      ty += cy + Math.cos(T * 2.6 + g.phase) * vib;
      g.vx = (g.vx + (tx - g.x) * 0.08) * 0.78;
      g.vy = (g.vy + (ty - g.y) * 0.08) * 0.78;
      g.x += g.vx; g.y += g.vy;
      const taille = (0.9 + g.r * 1.3) * u * (poids < 0.5 ? 0.8 : 1);
      c.fillStyle = `rgba(${col[0]},${col[1]},${col[2]},${(poids < 0.5 ? 0.22 : 0.62) * (0.6 + 0.4 * Math.sin(T * 2 + g.phase))})`;
      c.fillRect(g.x - taille, g.y - taille, taille * 2, taille * 2);
    }
    c.globalCompositeOperation = "source-over";
  }
  return { dessiner };
}
