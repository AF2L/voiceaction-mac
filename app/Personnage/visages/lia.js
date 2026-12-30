// Visage « Lia » (choix d'Alex du 2026-11-29 : « je veux les deux, le corps entier et le buste, ça dépend des
// écrans affichés »). Il réunit le corps entier (corps.js) et le buste (avatar.js), chacun sur son canvas, dans
// le même cadre. L'écran choisit la forme de chaque mode (FORME_DU_MODE dans ecran.js) et la pose sur #scene
// (data-visage = "corps" ou "avatar") au moment où la mise en page change : la feuille de style donne le bon
// cadre, le glissement d'un écran à l'autre fait passer de l'un à l'autre. La forme cachée est mise en veille
// (ses vidéos s'arrêtent) : une seule forme décode ses vidéos à la fois.
import { creer as creerCorps } from "./corps.js";
import { creer as creerBuste } from "./avatar.js";

export function creer(canvas) {
  const scene = canvas.closest("#scene");
  const second = canvas.cloneNode();
  second.style.cssText = "position:absolute;left:0;top:0;width:100%;height:100%;visibility:hidden";
  canvas.after(second);
  const corps = creerCorps(canvas), buste = creerBuste(second);
  let montree = "";
  function dessiner(etat) {
    const forme = scene?.dataset.visage === "avatar" ? "buste" : "corps";
    if (forme !== montree) {
      montree = forme;
      canvas.style.visibility = forme === "corps" ? "" : "hidden";
      second.style.visibility = forme === "buste" ? "" : "hidden";
      (forme === "corps" ? buste : corps).veille();
    }
    if (forme === "buste") {
      // le second canvas prend la taille du premier (ecran.js ne règle que le premier)
      if (second.width !== canvas.width || second.height !== canvas.height) { second.width = canvas.width; second.height = canvas.height; }
      buste.dessiner(etat);
    } else corps.dessiner(etat);
  }
  function arreter() { corps.arreter(); buste.arreter(); second.remove(); }
  return {
    dessiner, arreter,
    etatCorps: corps.etatCorps, forcer: corps.forcer, etatBouche: buste.etatBouche,
    forme: () => montree,
    echelle: Math.min(devicePixelRatio || 1, 1.5),
  };
}
