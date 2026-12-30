// Visage A · « Lumière » : le style choisi par Alex (traits lumineux), en plus vivant. Des paupières qui
// descendent et clignent, des pupilles qui regardent, des reflets, des sourcils qui parlent, deux lèvres qui
// suivent la voix, des joues qui rosissent. Toutes les humeurs passent de l'une à l'autre en douceur.
// Dessin 2D (canvas) : léger, fluide même sur une petite carte graphique.

const HUMEURS = {
  repos: { ouvert: 0.82, sourcil: 0, asym: 0, sourire: 0.25, rieur: 0, joues: 0, bas: 0, o: 0, vague: 0, dort: 0, couleur: [61, 220, 151] },
  ecoute: { ouvert: 1.05, sourcil: 0.45, asym: 0, sourire: 0.15, rieur: 0, joues: 0, bas: 0, o: 0, vague: 0, dort: 0, couleur: [95, 214, 255] },
  parle: { ouvert: 0.9, sourcil: 0.15, asym: 0, sourire: 0.3, rieur: 0, joues: 0, bas: 0, o: 0, vague: 0, dort: 0, couleur: [61, 220, 151] },
  reflechit: { ouvert: 0.72, sourcil: 0.2, asym: 0.55, sourire: 0, rieur: 0, joues: 0, bas: -1, o: 0, vague: 0, dort: 0, couleur: [167, 139, 250] },
  contente: { ouvert: 0.4, sourcil: 0.3, asym: 0, sourire: 1, rieur: 1, joues: 0.6, bas: 0, o: 0, vague: 0, dort: 0, couleur: [255, 209, 102] },
  interloquee: { ouvert: 1.2, sourcil: 0.6, asym: -0.8, sourire: -0.1, rieur: 0, joues: 0, bas: 0, o: 1, vague: 0, dort: 0, couleur: [230, 251, 255] },
  genee: { ouvert: 0.6, sourcil: -0.35, asym: 0, sourire: -0.15, rieur: 0, joues: 1, bas: 1, o: 0, vague: 1, dort: 0, couleur: [255, 143, 171] },
  endormie: { ouvert: 0, sourcil: -0.1, asym: 0, sourire: 0.1, rieur: 0, joues: 0, bas: 0.4, o: 0, vague: 0, dort: 1, couleur: [47, 122, 95] },
};

export function creer(canvas) {
  const c = canvas.getContext("2d");
  const p = structuredClone(HUMEURS.repos); // l'humeur affichée, qui rejoint la voulue petit à petit
  let cligne = 0, prochainCligne = 2;

  function dessiner({ humeur, niveau, parle, regard, T, mode, nuit }) {
    const W = canvas.width, H = canvas.height;
    const u = Math.min(W / 400, H / 250);
    const cible = HUMEURS[humeur] || HUMEURS.repos;
    for (const k in cible) {
      if (k === "couleur") p.couleur = p.couleur.map((v, i) => v + (cible.couleur[i] - v) * 0.08);
      else p[k] += (cible[k] - p[k]) * 0.12;
    }
    if (T > prochainCligne) { cligne = 1; prochainCligne = T + 2.5 + Math.random() * 3.5; }
    cligne = Math.max(0, cligne - 0.16);
    const fermeCligne = Math.sin(Math.min(cligne, 1) * Math.PI);

    const col = nuit ? [181, 58, 44] : p.couleur;
    const rgb = (a = 1) => `rgba(${col.map(Math.round).join(",")},${a})`;
    c.clearRect(0, 0, W, H);
    c.save();
    const respire = Math.sin(T * 1.3) * 1.6 * u;
    const danse = mode === "musique" ? Math.sin(T * 4.4) * 5 * u : 0;
    c.translate(W / 2, H / 2 + respire + danse);
    c.rotate(Math.sin(T * 0.47) * 0.025 + (mode === "musique" ? Math.sin(T * 2.2) * 0.04 : 0));
    c.lineCap = "round"; c.lineJoin = "round";
    c.shadowColor = rgb(0.9); c.shadowBlur = 16 * u;

    // Les yeux
    const ey = -20 * u - p.bas * 3 * u;
    const ouvert = Math.max(0, p.ouvert * (1 - fermeCligne)) * (1 - p.dort);
    for (const s of [-1, 1]) {
      const ex = s * 62 * u;
      const asym = s * p.asym;
      const h = Math.max(4 * u, 58 * u * ouvert * (1 + 0.12 * asym));
      const w = 30 * u * (1 + 0.1 * Math.max(0, asym));
      if (p.rieur > 0.5) { // yeux rieurs : deux arcs
        c.strokeStyle = rgb(); c.lineWidth = 7 * u;
        c.beginPath(); c.arc(ex, ey + 12 * u, 20 * u, Math.PI * 1.15, Math.PI * 1.85); c.stroke();
      } else if (p.dort > 0.5 || h <= 4.5 * u) { // yeux fermés
        c.strokeStyle = rgb(); c.lineWidth = 6 * u;
        c.beginPath(); c.moveTo(ex - 17 * u, ey + 4 * u); c.quadraticCurveTo(ex, ey + 14 * u, ex + 17 * u, ey + 4 * u); c.stroke();
      } else {
        const g = c.createLinearGradient(0, ey - h / 2, 0, ey + h / 2);
        g.addColorStop(0, rgb(0.75)); g.addColorStop(0.5, rgb(1)); g.addColorStop(1, rgb(0.85));
        c.fillStyle = g;
        c.beginPath(); c.roundRect(ex - w / 2, ey + 29 * u - h, w, h, w / 2); c.fill(); // la paupière descend du haut
        // la pupille et son reflet, qui regardent
        c.shadowBlur = 0;
        const px = ex + regard.x * 7 * u, py = ey + 29 * u - h / 2 + regard.y * 6 * u - p.bas * 5 * u;
        c.fillStyle = "rgba(4,24,18,0.55)";
        c.beginPath(); c.ellipse(px, py, 7.5 * u, Math.min(9 * u, h / 2 - 2 * u), 0, 0, 7); c.fill();
        c.fillStyle = "rgba(255,255,255,0.92)";
        c.beginPath(); c.arc(px + 3 * u, py - 3.5 * u, 2.6 * u, 0, 7); c.fill();
        c.shadowBlur = 16 * u;
      }
      // le sourcil
      // le sourcil : relevé quand elle écoute, le bout intérieur qui monte quand elle est gênée
      const by = ey - 44 * u - Math.max(0, p.sourcil) * 10 * u - asym * 6 * u;
      const inquiet = Math.max(0, -p.sourcil);
      const xIn = ex - s * 20 * u, xOut = ex + s * 20 * u;
      const yIn = by - inquiet * 10 * u, yOut = by + inquiet * 4 * u;
      c.strokeStyle = rgb(0.85); c.lineWidth = 5 * u;
      c.beginPath();
      c.moveTo(xOut, yOut);
      c.quadraticCurveTo(ex, Math.min(yIn, yOut) - 7 * u, xIn, yIn);
      c.stroke();
    }

    // La bouche : deux lèvres. Ouverte par la voix quand elle parle ; sinon sourire, « o », vague.
    const my = 62 * u, mw = (30 + p.sourire * 8) * u;
    const ouv = parle ? (3 + niveau * 34) * u : p.o * 12 * u;
    const coin = -p.sourire * 11 * u;
    c.strokeStyle = rgb(); c.lineWidth = 6 * u;
    if (p.vague > 0.5 && !parle) {
      c.beginPath();
      for (let x = -mw; x <= mw; x += 3 * u) { const y = my + Math.sin(x / (5 * u) + T * 3) * 3.5 * u; x === -mw ? c.moveTo(x, y) : c.lineTo(x, y); }
      c.stroke();
    } else if (p.o > 0.5 && !parle) {
      c.beginPath(); c.ellipse(0, my, 10 * u, 12 * u, 0, 0, 7); c.stroke();
    } else {
      c.beginPath();
      c.moveTo(-mw, my + coin);
      c.quadraticCurveTo(0, my - ouv * 0.35 + p.sourire * 5 * u, mw, my + coin);   // lèvre du haut
      c.quadraticCurveTo(0, my + ouv + p.sourire * 13 * u, -mw, my + coin);          // lèvre du bas
      c.closePath();
      c.fillStyle = ouv > 4 * u ? "rgba(3,18,13,0.85)" : rgb(0.25);
      c.fill(); c.stroke();
    }

    // Les joues, quand elle est contente ou gênée
    if (p.joues > 0.05) {
      c.shadowBlur = 0;
      c.fillStyle = `rgba(255,120,160,${0.32 * p.joues})`;
      for (const s of [-1, 1]) { c.beginPath(); c.ellipse(s * 98 * u, 30 * u, 22 * u, 10 * u, 0, 0, 7); c.fill(); }
    }
    // Endormie : trois z qui montent
    if (p.dort > 0.5) {
      c.shadowBlur = 0; c.fillStyle = rgb(0.85); c.font = `700 ${18 * u}px system-ui`;
      for (let i = 0; i < 3; i++) { const k = (T * 0.35 + i / 3) % 1; c.globalAlpha = Math.sin(k * Math.PI); c.fillText("z", 92 * u + k * 30 * u, -40 * u - k * 50 * u); }
      c.globalAlpha = 1;
    }
    c.restore();
  }
  return { dessiner };
}
