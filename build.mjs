// «Ore libere» v3 — generatore HyperFrames. Una composizione per scena, timeline separata (CLAUDE.md):
// fondo · titolo · calendario · griglia · notifiche · finale · emoji · caption · voce · musica · un clip per effetto.
// Tempi in secondi di VIDEO (voce + 1,5 s), ancorati alle parole di dati/caption.json. Uso: node build.mjs
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {misura} from './audio-livelli.mjs';
const DIR = path.dirname(fileURLToPath(import.meta.url));
const J = (p) => JSON.parse(fs.readFileSync(path.join(DIR, p), 'utf8'));
const CAP = J('dati/caption.json'), SFXL = J('dati/sfx.json');

const W = 1080, H = 1920, DUR = 69.344;
const AVORIO = '#f4efe6', NERO = '#121010', ARANCIO = '#e8743b', ARANCIO_T = '#d2551d', NOTTE = '#14131f';
const BASE = '#e3dccf', SLOT = '#cfc6b6';
const COL = {lavoro: '#8b8680', sonno: '#2c3e74', faccende: '#c8a66b', libere: ARANCIO};
const f3 = (n) => Math.round(n * 1000) / 1000;
const SCURO = [37.75, 44.45];

// ---------------------------------------------------------------- voce montata (senza pause né ripetizioni)
// I tempi scritti in questo file sono quelli della registrazione intera; M() li porta sui tempi reali della voce
// montata con la mappa parola per parola di dati/mappa-tempi.json (prepara_caption.py). Le caption sono già nuove.
const VOFF = 0;                                   // la voce parte al fotogramma 0 (William, 25/11/2026)
const EDLF = J('dati/edl.json'), VOCE_DUR_N = EDLF.report.durataMontata;
const MAPPA = J('dati/mappa-tempi.json');
const M = (t) => {
  const [o0, n0] = MAPPA[0];
  if (t <= 0) return 0;
  if (t <= o0) return t * n0 / o0;               // prima della prima parola: compresso fino all'attacco della voce
  for (let i = 1; i < MAPPA.length; i++) {
    const [a1, b1] = MAPPA[i - 1], [a2, b2] = MAPPA[i];
    if (t <= a2) return b1 + (t - a1) * (b2 - b1) / (a2 - a1);
  }
  const [oz, nz] = MAPPA[MAPPA.length - 1];
  return nz + (t - oz);
};
const DURN = f3(VOFF + VOCE_DUR_N + 3.0);         // durata nuova: voce montata + 3 s di chiusura
const Mend = (t) => (t >= DUR - 0.001 ? DURN : M(t));
const span = (a, b) => f3(Mend(b) - M(a));

// ---------------------------------------------------------------- ancore parlate (tempo video)
const T = {
  liber: 2.63, hai: 3.76, davvero: 5.12, fineTitolo: 6.5,
  una: 6.69, settimana: 7.18, n168: 8.21, ore168: 9.11,
  togli: 9.70, n40: 10.59, n56: 13.73, altri: 13.23, meta: 20.02,
  tragitto: 21.91, spesa: 22.58, cena: 23.01, casa: 23.79, n25: 26.78, resti: 30.47, n47: 31.15,
  sembrano: 31.92, quale: 34.66, sera: 37.95, spenta: 38.93, pezzetti: 40.30, notifica: 41.34, altra: 41.95, cosi: 42.61,
  quelle: 44.65, energia: 47.88, nessuno: 48.44, conti: 50.44, una1: 50.81, molte: 52.94, quindi: 55.16, tocca: 56.37,
  quante: 57.96, fatto: 61.80, scrivilo: 62.31, piccolo: 65.12,
};

// ---------------------------------------------------------------- modello della settimana: 7 giorni x 24 ore
const GIORNI = ['L', 'M', 'M', 'G', 'V', 'S', 'D'];
const cat = (d, h) => {
  if (h <= 6 || h === 23) return 'sonno';                                        // 8 ore a notte x 7 = 56
  if (d <= 4 && h >= 9 && h <= 16) return 'lavoro';                              // 8 ore x 5 = 40
  if (d <= 4 && (h === 8 || h === 17)) return 'tragitto';                        // 10
  if ((d === 5 && (h === 10 || h === 11)) || (d === 2 && h === 18)) return 'spesa'; // 3
  if (h === 19) return 'cena';                                                   // 7
  if ((d === 5 && (h === 9 || h === 12 || h === 13)) || (d === 6 && (h === 9 || h === 10))) return 'casa'; // 5
  return 'libere';                                                                // 47
};
const CELLE = [];
for (let d = 0; d < 7; d++) for (let h = 0; h < 24; h++) CELLE.push({d, h, k: cat(d, h), id: `g${d}-${h}`});
const conta = (f) => CELLE.filter(f).length;
const FACC = ['tragitto', 'spesa', 'cena', 'casa'];
const nL = conta((c) => c.k === 'lavoro'), nS = conta((c) => c.k === 'sonno'), nF = conta((c) => FACC.includes(c.k)), nO = conta((c) => c.k === 'libere');
if (nL !== 40 || nS !== 56 || nF !== 25 || nO !== 47) throw new Error(`conteggi ${nL}/${nS}/${nF}/${nO}`);
// ore libere: stanche la sera, spezzate dalle notifiche, piene (illustrativo)
const stanca = (c) => c.k === 'libere' && ((c.d <= 4 && c.h >= 20) || (c.d >= 5 && c.h >= 21));
const NOTIF = [   // gruppi colpiti dalle notifiche, in ordine
  {t: T.pezzetti, celle: CELLE.filter((c) => c.k === 'libere' && c.d <= 4 && c.h === 7)},
  {t: T.notifica, celle: CELLE.filter((c) => c.k === 'libere' && c.d <= 4 && c.h === 18)},
  {t: T.altra, celle: CELLE.filter((c) => c.k === 'libere' && c.d === 5 && (c.h === 14 || c.h === 16))},
  {t: T.cosi, celle: CELLE.filter((c) => c.k === 'libere' && c.d === 6 && (c.h === 12 || c.h === 15))},
];
const SPEZZ = new Set(NOTIF.flatMap((n) => n.celle.map((c) => c.id)));
const PIENE = CELLE.filter((c) => c.k === 'libere' && !stanca(c) && !SPEZZ.has(c.id));
if (conta(stanca) !== 19 || SPEZZ.size !== 13 || PIENE.length !== 15) throw new Error('ore libere: ' + conta(stanca) + '/' + SPEZZ.size + '/' + PIENE.length);
{ // a serpentina: un giorno dall'alto in basso, il successivo dal basso in alto, così la camera non salta
  const giorni = [...new Set(PIENE.map((c) => c.d))].sort((a, b) => a - b);
  const ord = giorni.flatMap((d, k) => PIENE.filter((c) => c.d === d).sort((a, b) => (k % 2 ? b.h - a.h : a.h - b.h)));
  PIENE.splice(0, PIENE.length, ...ord);
}

// geometria (zona sicura 9:16: x 120-888, y 288-1248)
// La griglia delle 168 ore è il protagonista: centrata sul fotogramma (540, 960), grande, weekend staccato.
const CX0 = W / 2, CY0 = H / 2;
// Caselle più larghe e colonna delle ore (00-23) a sinistra, sempre visibile (William, 26/11/2026).
const CSTEP = 108, CW = 96, RSTEP = 30, CH = 25, WKND = 12;     // WKND: stacco tra venerdì e sabato
const AXW = 40, AXGAP = 18;                                     // colonna delle ore e distanza dalle schede
const GWID = 6 * CSTEP + CW + WKND, GHEI = 23 * RSTEP + CH;
const GX = CX0 - (GWID + AXW + AXGAP) / 2 + AXW + AXGAP, GY = Math.round(CY0 - GHEI / 2);   // centrato l'insieme
const cx = (d) => GX + d * CSTEP + (d >= 5 ? WKND : 0), cy = (h) => GY + h * RSTEP;
const COLPAD = 9, COLTOP = 70, COLBOT = 14;                     // schede dei giorni dietro le colonne
const PERSP = `perspective:1800px;perspective-origin:${CX0}px ${CY0}px`;

// ---------------------------------------------------------------- timeline con stati coerenti
// Ogni tween e' un fromTo il cui «da» e' lo stato reale in quel momento (calcolato qui, in ordine di tempo),
// con immediateRender:false; lo stato iniziale si fissa con gsap.set. Cosi' ogni fotogramma si puo' cercare.
class TL {
  constructor(off = 0, map = true) { this.off = off; this.map = map; this.calls = []; this.init = new Map(); this.raw = []; }
  set0(sel, props) { this.init.set(sel, {...(this.init.get(sel) || {}), ...props}); return this; }
  to(sel, props, at, dur = 0.5, ease = 'power2.out') { this.calls.push({sel, props, at: at - this.off, dur, ease}); return this; }
  tN(sel, props, atNuovo, dur = 0.5, ease = 'power2.out') { this.calls.push({sel, props, atN: atNuovo, dur, ease}); return this; }
  js(line) { this.raw.push(line); return this; }
  emit(id) {
    const st = new Map([...this.init].map(([k, v]) => [k, {...v}]));
    const lines = [...this.init].map(([s, p]) => `    gsap.set(${JSON.stringify(s)}, ${JSON.stringify(p)});`);
    lines.push('    const tl = gsap.timeline({ paused: true });');
    const mm = this.map ? M : (t) => t;
    const calls = this.calls.map((c, i) => ({...c, i, at: c.atN !== undefined ? c.atN - mm(this.off) : mm(c.at + this.off) - mm(this.off)})).sort((a, b) => a.at - b.at || a.i - b.i);
    const fine = new Map();                       // nessuna sovrapposizione sulla stessa proprietà dello stesso elemento
    for (const c of calls) {
      const ks = Object.keys(c.props).map((k) => c.sel + '|' + k);
      c.at = Math.max(c.at, ...ks.map((k) => fine.get(k) ?? -1));
      ks.forEach((k) => fine.set(k, c.at + c.dur));
    }
    calls.sort((a, b) => a.at - b.at || a.i - b.i);
    for (const c of calls) {
      const cur = st.get(c.sel) || {};
      const from = {};
      for (const k of Object.keys(c.props)) {
        if (!(k in cur)) throw new Error(`stato iniziale mancante: ${c.sel}.${k} (${id})`);
        from[k] = cur[k];
      }
      st.set(c.sel, {...cur, ...c.props});
      lines.push(`    tl.fromTo(${JSON.stringify(c.sel)}, ${JSON.stringify(from)}, ${JSON.stringify({...c.props, duration: c.dur, ease: c.ease, immediateRender: false})}, ${f3(Math.max(0, c.at))});`);
    }
    lines.push(...this.raw);
    lines.push(`    window.__timelines[${JSON.stringify(id)}] = tl;`);
    return lines.join('\n');
  }
}
const scene = (id, css, body, tl) => `<template>
  <style>#root{position:absolute;inset:0}${css}</style>
  <div id="root" data-composition-id="${id}" data-width="${W}" data-height="${H}">
${body}
  </div>
  <script>
${tl.emit(id)}
  </script>
</template>`;
const FONT = "font-family:'Archivo Black',sans-serif";

// ================================================================ FONDO: sfondi «mesh» con profondità, uno per scena (William, 26/11/2026)
// Studiati dai preset professionali (gradienti mesh con grana, aurora-drift, grain-overlay, mk-background) e
// riscritti qui: per ogni scena 4 grandi macchie di colore molto sfocate che derivano lente e si fondono (mesh),
// un motivo a tema fuori fuoco in profondità, una luce che attraversa il fotogramma. Sopra a tutto il video
// (composizione «grana») vignettatura e grana da pellicola. Ogni scena è un .clip separato nella timeline.
// Tempi nella registrazione intera, portati sulla voce montata da M(); ogni movimento è un tween ricercabile.
const fondoTL = new TL().set0('#f-bg', {backgroundColor: AVORIO})
  .to('#f-bg', {backgroundColor: NOTTE}, SCURO[0], 0.5, 'power2.inOut')
  .to('#f-bg', {backgroundColor: AVORIO}, SCURO[1], 0.6, 'power2.inOut');
const BLOB_POS = [[160, 260, 1100], [880, 640, 1200], [260, 1340, 1150], [860, 1700, 1050]];   // x, y, diametro
const bokeh = (id, n, seme, colori, {dal = 0, al = H, min = 60, max = 240, blur = [10, 34], alpha = [0.18, 0.4]} = {}) => {
  let html = '', r = seme;
  const rnd = () => { r = (r * 9301 + 49297) % 233280; return r / 233280; };     // pseudo-casuale deterministico
  const dati = [];
  for (let k = 0; k < n; k++) {
    const d = min + rnd() * (max - min), x = rnd() * W, y = dal + rnd() * (al - dal), c = colori[k % colori.length];
    const b = blur[0] + rnd() * (blur[1] - blur[0]), a = alpha[0] + rnd() * (alpha[1] - alpha[0]);
    html += `<i id="${id}${k}" style="left:${f3(x - d / 2)}px;top:${f3(y - d / 2)}px;width:${f3(d)}px;height:${f3(d)}px;border-radius:50%;background:radial-gradient(circle,${c} 0%,${c} 45%,transparent 72%);opacity:${f3(a)};filter:blur(${f3(b)}px)"></i>`;
    dati.push({sel: `#${id}${k}`, dx: (rnd() - 0.5) * 140, dy: -(40 + rnd() * 160)});
  }
  return {html, anim: (tl, a, b) => dati.forEach((q) => tl.set0(q.sel, {x: 0, y: 0}).to(q.sel, {x: f3(q.dx), y: f3(q.dy)}, a, b - a, 'none'))};
};
const quadrante = `<i id="b-ap-q" style="left:${CX0 - 900}px;top:${CY0 - 1080}px;width:1800px;height:1800px;border-radius:50%;filter:blur(5px);opacity:0.5;background:radial-gradient(circle,transparent 0 61%,rgba(210,85,29,0.10) 61.3% 62%,transparent 62.3%),repeating-conic-gradient(rgba(18,16,16,0.10) 0deg 0.7deg,transparent 0.7deg 6deg),repeating-conic-gradient(rgba(18,16,16,0.16) 0deg 1.6deg,transparent 1.6deg 30deg);-webkit-mask:radial-gradient(circle,transparent 0 54%,#000 55% 64%,transparent 65%);mask:radial-gradient(circle,transparent 0 54%,#000 55% 64%,transparent 65%)"></i><i id="b-ap-h" style="left:${CX0 - 9}px;top:${CY0 - 180 - 560}px;width:18px;height:560px;border-radius:9px;background:rgba(18,16,16,0.10);filter:blur(6px);transform-origin:50% 100%"></i>`;
const fogli = [0, 1, 2].map((k) => `<i id="b-cal-f${k}" style="left:${[90, 690, 330][k]}px;top:${[260, 520, 1380][k]}px;width:${[300, 340, 280][k]}px;height:${[300, 340, 280][k]}px;border-radius:26px;background:linear-gradient(180deg,rgba(232,116,59,0.35) 0 22%,rgba(255,253,248,0.75) 22%);box-shadow:0 20px 50px rgba(18,16,16,0.10);filter:blur(${[9, 14, 7][k]}px);opacity:0.75"></i>`).join('');
const luna = `<i id="b-son-l" style="left:690px;top:240px;width:300px;height:300px;border-radius:50%;box-shadow:inset -46px -18px 0 0 rgba(255,253,248,0.95);filter:blur(4px);opacity:0.9"></i>`;
const stelle = (id, n, seme, r0) => bokeh(id, n, seme, ['rgba(244,239,230,1)'], {min: r0, max: r0 * 2.2, blur: [0, 1.2], alpha: [0.35, 0.9]});
const BK = {
  lav: bokeh('b-lav-k', 9, 11, ['#b9c3cf', '#d7dde4', '#a8b4c2'], {min: 90, max: 260}),
  son: bokeh('b-son-k', 10, 23, ['#b8c0e6', '#cbc2ec', '#a9b6e0'], {dal: 500, min: 50, max: 180}),
  fac: bokeh('b-fac-k', 10, 37, ['#f0c48a', '#f6d7a8', '#e9b47a'], {min: 70, max: 220, alpha: [0.25, 0.5]}),
  lib: bokeh('b-lib-k', 8, 41, ['#ffd3a8', '#ffc08a', '#ffe2c4'], {min: 90, max: 260, alpha: [0.3, 0.55]}),
  st1: stelle('b-sera-a', 46, 53, 3), st2: stelle('b-sera-b', 26, 61, 5),
  ene: bokeh('b-ene-k', 8, 71, ['#ffd08a', '#ffe0a8', '#ffc078'], {min: 80, max: 240, alpha: [0.3, 0.55]}),
};
const SFONDI = [ // [id, inizio, fine, colore base, 4 colori delle macchie, livello «screen»?, html del motivo, animazione del motivo]
  ['ap', 0, 6.5, '#f5efe5', ['#f8d6b2', '#f2c6a0', '#efe3cf', '#fbe6cc'], false, quadrante,
    (tl, a, b) => tl.set0('#b-ap-q', {rotation: -8, scale: 1}).set0('#b-ap-h', {rotation: -40}).to('#b-ap-q', {rotation: 10, scale: 1.08}, a, b - a, 'none').to('#b-ap-h', {rotation: 120}, a, b - a, 'none')],
  ['cal', 6.5, T.n168, '#f4f0e6', ['#e3e9d6', '#f1e3c9', '#dbe5d8', '#f6ecdc'], false, fogli,
    (tl, a, b) => [0, 1, 2].reduce((t, k) => t.set0(`#b-cal-f${k}`, {y: 0, rotation: [-8, 6, -4][k]}).to(`#b-cal-f${k}`, {y: [-60, -90, -40][k], rotation: [-2, 12, 3][k]}, a, b - a + 0.6, 'none'), tl)],
  ['n168', T.n168, T.togli, '#f6eee3', ['#f8cba6', '#f5b48a', '#fbdfc4', '#f3cdb0'], false,
    `<i id="b-168" style="left:${CX0 - 700}px;top:${CY0 - 700}px;width:1400px;height:1400px;border-radius:50%;background:radial-gradient(circle,rgba(240,138,75,0.34),rgba(240,138,75,0) 62%)"></i>`,
    (tl, a, b) => tl.set0('#b-168', {scale: 0.8, opacity: 0.6}).to('#b-168', {scale: 1.1, opacity: 1}, a, (b - a) * 0.6, 'sine.inOut').to('#b-168', {scale: 1, opacity: 0.8}, a + (b - a) * 0.6, (b - a) * 0.4, 'sine.inOut')],
  ['lav', T.togli, T.altri, '#ebe8e2', ['#d3d9e0', '#e6e0d4', '#c8d0d9', '#ece6dc'], false, BK.lav.html, BK.lav.anim],
  ['son', T.altri, T.tragitto, '#e8e9f2', ['#d4d9f0', '#e0d7f1', '#c8d2ee', '#ebe7f6'], false, luna + BK.son.html,
    (tl, a, b) => { BK.son.anim(tl, a, b); return tl.set0('#b-son-l', {y: 0, rotation: -10}).to('#b-son-l', {y: -50, rotation: 4}, a, b - a, 'none'); }],
  ['fac', T.tragitto, T.resti, '#f2e9da', ['#eed8b8', '#e9cfae', '#f4e4ca', '#e6caa6'], false, BK.fac.html, BK.fac.anim],
  ['lib', T.resti, SCURO[0], '#f8ece0', ['#fbcfa9', '#f6bb90', '#fde3c9', '#f8caa2'], false, BK.lib.html, BK.lib.anim],
  ['sera', SCURO[0], SCURO[1], NOTTE, ['#2b2d63', '#3d2b66', '#1d3a5c', '#45306f'], true,
    BK.st1.html + BK.st2.html + NOTIF.map((n, i) => `<i id="b-onda${i}" style="left:${CX0 - 500}px;top:${CY0 - 500}px;width:1000px;height:1000px;border-radius:50%;border:3px solid rgba(240,138,75,0.5);box-shadow:0 0 40px rgba(240,138,75,0.25)"></i>`).join(''),
    (tl, a, b) => { BK.st1.anim(tl, a, b); BK.st2.anim(tl, a, b);
      NOTIF.forEach((n, i) => tl.set0(`#b-onda${i}`, {scale: 0.2, opacity: 0}).to(`#b-onda${i}`, {opacity: 1}, n.t, 0.12, 'power1.out').to(`#b-onda${i}`, {scale: 1.3}, n.t, 1.1, 'power2.out').to(`#b-onda${i}`, {opacity: 0}, n.t + 0.5, 0.6, 'power1.in'));
      return tl; }],
  ['ene', SCURO[1], 50.5, '#f8eddd', ['#fcdcae', '#f9c58c', '#fff0d4', '#f7b886'], false,
    `<i id="b-ene-r" style="left:${CX0 - 1400}px;top:${H - 1300}px;width:2800px;height:2800px;border-radius:50%;filter:blur(14px);background:repeating-conic-gradient(rgba(255,190,110,0.22) 0deg 4deg,transparent 4deg 15deg);-webkit-mask:radial-gradient(circle,#000 0 30%,transparent 62%);mask:radial-gradient(circle,#000 0 30%,transparent 62%)"></i>` + BK.ene.html,
    (tl, a, b) => { BK.ene.anim(tl, a, b); return tl.set0('#b-ene-r', {rotation: -6}).to('#b-ene-r', {rotation: 10}, a, b - a + 0.5, 'none'); }],
  ['fin', 50.5, DUR, '#f5eee4', ['#f6e0c9', '#f2d3b8', '#fbecdc', '#f0d8c2'], false,
    `<i id="b-fin-s" style="left:${CX0 - 700}px;top:${CY0 - 760}px;width:1400px;height:1400px;border-radius:50%;background:radial-gradient(circle,rgba(255,253,248,0.95),rgba(255,253,248,0) 62%)"></i>`,
    (tl, a, b) => { tl.set0('#b-fin-s', {scale: 0.9}); const n = 6, d = (b - a) / n; for (let k = 0; k < n; k++) tl.to('#b-fin-s', {scale: k % 2 ? 0.92 : 1.1}, a + k * d, d, 'sine.inOut'); return tl; }],
];
let fondoHTML = '    <div id="f-bg"></div>\n';
const XF = 0.6;
SFONDI.forEach(([id, a, b, base, colori, screen, motivo, anim], k) => {
  const a0 = Math.max(0, a - XF / 2), b0 = k === SFONDI.length - 1 ? DUR : b + XF / 2;
  const macchie = BLOB_POS.map(([x, y, d], j) => `<i id="b-${id}-m${j}" class="bm" style="left:${x - d / 2}px;top:${y - d / 2}px;width:${d}px;height:${d}px;background:radial-gradient(circle,${colori[j]} 0%,${colori[j]}cc 30%,${colori[j]}00 68%)${screen ? ';mix-blend-mode:screen;opacity:0.9' : ''}"></i>`).join('');
  const luce = screen ? '' : `<i id="b-${id}-luce" class="bl"></i>`;
  fondoHTML += `    <div id="b-${id}" class="clip bgl" data-start="${f3(M(a0))}" data-duration="${span(a0, b0)}" style="background:${base}">${macchie}${motivo}${luce}</div>\n`;
  fondoTL.set0(`#b-${id}`, {opacity: 0}).to(`#b-${id}`, {opacity: 1}, a0, a0 === 0 ? 0.2 : XF, 'sine.inOut');
  if (k < SFONDI.length - 1) fondoTL.to(`#b-${id}`, {opacity: 0}, b - XF / 2, XF, 'sine.inOut');
  // macchie del mesh: tre tappe ciascuna su un percorso diverso (sinusoidi sfasate), scala che respira
  BLOB_POS.forEach((_, j) => {
    const sel = `#b-${id}-m${j}`, n = 3, d = (b0 - a0) / n;
    fondoTL.set0(sel, {x: 0, y: 0, scale: 1});
    for (let q = 1; q <= n; q++) {
      const ang = (q / n) * Math.PI * 2 + j * 1.7 + k;
      fondoTL.to(sel, {x: f3(Math.sin(ang) * (120 + 40 * j)), y: f3(Math.cos(ang * 0.8) * (150 + 30 * j)), scale: f3(1 + 0.12 * Math.sin(ang * 1.3))}, a0 + (q - 1) * d, d, 'sine.inOut');
    }
  });
  if (!screen) fondoTL.set0(`#b-${id}-luce`, {x: -1400, rotation: 18}).to(`#b-${id}-luce`, {x: 1400}, a0, b0 - a0, 'none');
  anim(fondoTL, a0, b0);
});
const fondo = scene('fondo', `#f-bg{position:absolute;inset:0}.bgl{position:absolute;inset:0;overflow:hidden}.bgl i{position:absolute;display:block}
    .bm{border-radius:50%;filter:blur(70px)}
    .bl{left:0;top:-400px;width:900px;height:2800px;background:linear-gradient(90deg,rgba(255,255,255,0),rgba(255,255,255,0.22),rgba(255,255,255,0));transform-origin:50% 50%;filter:blur(30px)}`, fondoHTML, fondoTL);

// grana da pellicola e vignettatura sopra tutto il video (tecnica di grain-overlay, resa ricercabile:
// la texture si sposta a scatti con background-position e ease steps invece che con keyframe CSS)
const GRANA_FPS = 12, granaN = Math.round(DURN * GRANA_FPS);
const RUMORE = "url(\"data:image/svg+xml,%3Csvg viewBox='0 0 256 256' xmlns='http://www.w3.org/2000/svg'%3E%3Cfilter id='n'%3E%3CfeTurbulence type='fractalNoise' baseFrequency='0.8' numOctaves='3' stitchTiles='stitch'/%3E%3C/filter%3E%3Crect width='100%25' height='100%25' filter='url(%23n)'/%3E%3C/svg%3E\")";
const granaTL = new TL(0, false).set0('#gr-t', {backgroundPosition: '0px 0px'})
  .js(`    tl.fromTo('#gr-t', {backgroundPosition: '0px 0px'}, {backgroundPosition: '${granaN * 97}px ${granaN * 61}px', duration: ${DURN}, ease: 'steps(${granaN})', immediateRender: false}, 0);`);
const grana = scene('grana', `#gr-t{position:absolute;inset:0;background-image:${RUMORE};background-size:256px 256px;opacity:0.07;mix-blend-mode:multiply}
    #gr-v{position:absolute;inset:0;background:radial-gradient(ellipse 80% 70% at 50% 48%,rgba(18,16,16,0) 55%,rgba(18,16,16,0.16) 100%)}`,
  `    <div id="gr-w" class="clip" data-start="0" data-duration="${DURN}" style="position:absolute;inset:0"><div id="gr-v"></div><div id="gr-t"></div></div>`, granaTL);

// ================================================================ SCENA 1: apertura «il conto che non torna» (0 - 4,4 s)
// William, 26/11/2026. Tempi in secondi della voce montata (TL senza mappa), ancorati alle parole:
// dimmi 0,05 · questo 0,98 · punto 1,39 · perché 1,73 · volta 2,80 · non 3,14 · tornava 3,34 · una 4,20.
// 1) 🧐 fissa un contatore di ore che va avanti (tecnica motion-148, cifre a rullo in una finestra);
// 2) la camera avanza in 3D (rig: si anima il palco genitore), lenta all'inizio e poi veloce, con arrivo morbido;
// 3) in fondo 🤨 si accorge che il conto non torna: 💡 si accende e il volto diventa 😮.
const TIT = {start: 0, dur: 6.95};                     // tempi vecchi: finisce con «una» (circa 4,45 s nuovi)
const AP = {zLontano: -2400, cont: {x: CX0, y: 700}, mono: {x: 318, y: 1090, s: 330}, sosp: {x: CX0, y: 1010, s: 560}};
const CNT = {fino: 120, t0: 0, t1: 2.5};               // il contatore sale da 000 a 120 ore
const DIG = 196, DW = 150;                             // corpo e larghezza di una cifra
const camera = {da: 1.62, dur: 1.38};                  // da «punto» a «volta»: power4.inOut, lento-veloce-morbido
const apTL = new TL(0, false)
  .set0('#a-persp', {opacity: 1})
  .set0('#a-stage', {z: 0, rotationX: 6, rotationY: -8})
  .to('#a-stage', {rotationX: 0, rotationY: 4}, 0, 1.6, 'sine.inOut')
  .to('#a-stage', {z: -AP.zLontano, rotationY: 0}, camera.da, camera.dur, 'power4.inOut')
  // uscita verso il calendario: la camera riparte e la scena svanisce
  .to('#a-stage', {z: -AP.zLontano + 900}, 3.82, 0.36, 'power3.in')
  .to('#a-persp', {opacity: 0}, 3.9, 0.24, 'power2.in')
  // contatore: unità a rullo continuo, decine e centinaia a scatti come un contachilometri
  .set0('#a-u', {yPercent: 0}).set0('#a-d', {yPercent: 0}).set0('#a-c', {yPercent: 0})
  .set0('#a-cnt', {opacity: 1, filter: 'blur(0px)', scale: 1})
  .to('#a-cnt', {scale: 1.04}, 0.9, 0.5, 'power2.out')
  .to('#a-cnt', {filter: 'blur(10px)', opacity: 0}, camera.da + 0.2, 0.35, 'power1.in')
  // 🧐: si sporge verso il contatore e «mette a fuoco» su «questo conto»
  .set0('#a-mono', {opacity: 1, x: 0, y: 0, rotationZ: 0, scale: 1, filter: 'blur(0px)'})
  .to('#a-mono', {x: 26, y: -18, rotationZ: -9, scale: 1.08}, 0.25, 0.8, 'power2.inOut')
  .to('#a-mono', {scale: 1.16}, 0.98, 0.18, 'back.out(3)')
  .to('#a-mono', {scale: 1.08}, 1.16, 0.3, 'power2.out')
  .to('#a-mono', {filter: 'blur(10px)', opacity: 0}, camera.da + 0.2, 0.35, 'power1.in')
  // 🤨 in fondo: compare mentre la camera parte
  // le due facce stanno in un unico contenitore (#a-faccia) che fa tutto il movimento; il cambio 🤨 → 😮 è un taglio
  // di un fotogramma nascosto nel punto più compresso del rimbalzo, così non si vedono mai due facce sovrapposte
  .set0('#a-faccia', {rotationZ: 0, scale: 1})
  .set0('#a-sosp', {opacity: 0})
  .to('#a-sosp', {opacity: 1}, camera.da + 0.1, 0.5, 'power1.out')
  // «non»: si accorge che qualcosa non torna
  .to('#a-faccia', {rotationZ: -11, scale: 1.07}, 3.12, 0.1, 'power2.out')
  .to('#a-faccia', {rotationZ: 4, scale: 1.02}, 3.22, 0.1, 'power2.inOut')
  .to('#a-faccia', {rotationZ: 0, scale: 0.93}, 3.32, 0.08, 'power2.in')
  // «tornava»: illuminazione, 🤨 diventa 😮 e 💡 si accende sopra la testa
  .to('#a-sosp', {opacity: 0}, 3.4, 0.001, 'none')
  .set0('#a-sorp', {opacity: 0})
  .to('#a-sorp', {opacity: 1}, 3.4, 0.001, 'none')
  .to('#a-faccia', {scale: 1.08}, 3.4, 0.16, 'back.out(2.4)')
  .to('#a-faccia', {scale: 1}, 3.56, 0.3, 'power2.out')
  .set0('#a-bulb', {opacity: 0, scale: 0, y: 40})
  .to('#a-bulb', {opacity: 1, scale: 1, y: 0}, 3.38, 0.5, 'back.out(2.4)')
  .set0('#a-glow', {opacity: 0, scale: 0.4})
  .to('#a-glow', {opacity: 1, scale: 1}, 3.42, 0.45, 'expo.out')
  .to('#a-glow', {opacity: 0.75, scale: 0.92}, 3.87, 0.3, 'sine.inOut');
// cifre: colonne di 0-9 ripetute; le unità scorrono in modo continuo, decine e centinaia a scatti
const colonna = (n) => Array.from({length: n}, (_, i) => `<b>${i % 10}</b>`).join('');
const passiU = CNT.fino, passiD = Math.floor(CNT.fino / 10), passiC = Math.floor(CNT.fino / 100);
const durC = CNT.t1 - CNT.t0;
apTL.js(`    tl.fromTo('#a-u', {yPercent: 0}, {yPercent: ${f3(-100 * passiU / (passiU + 1))}, duration: ${durC}, ease: 'none', immediateRender: false}, ${CNT.t0});`)
  .js(`    tl.fromTo('#a-d', {yPercent: 0}, {yPercent: ${f3(-100 * passiD / (passiD + 1))}, duration: ${durC}, ease: 'steps(${passiD})', immediateRender: false}, ${CNT.t0});`)
  .js(`    tl.fromTo('#a-c', {yPercent: 0}, {yPercent: ${f3(-100 * passiC / (passiC + 1))}, duration: 0.08, ease: 'power2.out', immediateRender: false}, ${f3(CNT.t0 + durC * 100 / CNT.fino)});`);
const lot = (id, nome, {x, y, s}, extra = '') => `<div id="${id}" class="a-emo" style="left:${x - s / 2}px;top:${y - s / 2}px;width:${s}px;height:${s}px${extra}"><div id="${id}-l" class="a-lot" data-emo="${nome}"></div></div>`;
const zl = `;transform-origin:50% 50%`;
const apertura = `<template>
  <style>#root{position:absolute;inset:0}
    #a-persp{position:absolute;inset:0;perspective:1400px;perspective-origin:${CX0}px ${CY0}px}
    #a-stage{position:absolute;inset:0;transform-style:preserve-3d;transform-origin:${CX0}px ${CY0}px}
    .a-layer{position:absolute;inset:0;transform-style:preserve-3d}
    #a-cnt{position:absolute;left:${AP.cont.x - 300}px;top:${AP.cont.y - 150}px;width:600px;height:300px;border-radius:44px;background:#fffdf8;box-shadow:0 30px 80px rgba(18,16,16,0.18);display:flex;align-items:center;justify-content:center;gap:10px}
    .a-win{width:${DW}px;height:${DIG}px;overflow:hidden;border-radius:18px;background:${BASE}}
    .a-col{display:flex;flex-direction:column}
    .a-col b{display:block;height:${DIG}px;line-height:${DIG}px;text-align:center;${FONT};font-weight:400;font-size:${Math.round(DIG * 0.82)}px;color:${NERO}}
    #a-ore{position:absolute;left:0;width:600px;top:322px;text-align:center;${FONT};font-size:44px;letter-spacing:0.12em;color:${ARANCIO_T}}
    .a-emo{position:absolute}
    .a-lot{position:absolute;inset:0}
    #a-glow{position:absolute;border-radius:50%;background:radial-gradient(circle,rgba(255,214,120,0.95) 0%,rgba(255,190,90,0.55) 35%,rgba(255,170,80,0) 70%)}
  </style>
  <div id="root" data-composition-id="apertura" data-width="${W}" data-height="${H}">
    <div id="a-persp" class="clip" data-start="0" data-duration="${span(TIT.start, TIT.start + TIT.dur)}">
      <div id="a-stage">
        <div class="a-layer" style="transform:translateZ(${AP.zLontano}px)">
          <div id="a-glow" style="left:${AP.sosp.x - 330}px;top:${AP.sosp.y - AP.sosp.s / 2 - 430}px;width:660px;height:660px"></div>
          ${lot('a-bulb', 'idea', {x: AP.sosp.x, y: AP.sosp.y - AP.sosp.s / 2 - 100, s: 300})}
          <div id="a-faccia" style="position:absolute;inset:0;transform-origin:${AP.sosp.x}px ${AP.sosp.y}px">${lot('a-sosp', 'sospetto', AP.sosp)}${lot('a-sorp', 'sorpresa', AP.sosp)}</div>
        </div>
        <div class="a-layer">
          <div id="a-cnt"><div class="a-win"><div id="a-c" class="a-col">${colonna(passiC + 1)}</div></div><div class="a-win"><div id="a-d" class="a-col">${colonna(passiD + 1)}</div></div><div class="a-win"><div id="a-u" class="a-col">${colonna(passiU + 1)}</div></div><div id="a-ore">ORE</div></div>
          ${lot('a-mono', 'monocolo', AP.mono)}
        </div>
      </div>
    </div>
  </div>
  <script>
    document.querySelectorAll('.a-lot').forEach((el) => {
      const a = lottie.loadAnimation({ container: el, renderer: 'svg', loop: true, autoplay: false, animationData: window.EMO[el.dataset.emo] });
      window.__hfLottie = window.__hfLottie || [];
      window.__hfLottie.push(a);
    });
${apTL.emit('apertura')}
  </script>
</template>`;
const EMO_APERTURA = ['monocolo', 'sospetto', 'sorpresa', 'idea'];

// ================================================================ SCENA 2a: calendario della settimana (6.4 - 8.9)
const CAL = {start: 6.4, dur: 2.5};
const calTL = new TL(CAL.start)
  .set0('#k-card', {x: 820, z: -1300, rotationY: -58, opacity: 0})
  .to('#k-card', {opacity: 1}, T.una - 0.1, 0.25, 'power1.out')
  .to('#k-card', {x: 0, z: 0, rotationY: 0}, T.una - 0.1, 1.0, 'power3.out')          // zoom in da destra verso sinistra
  .to('#k-card', {z: 140}, T.una + 0.93, 0.3, 'power1.inOut')                    // in primo piano
  .to('#k-card', {rotationY: 84, x: -320, z: -260}, T.n168 - 0.25, 0.6, 'power3.in')  // si chiude verso sinistra
  .to('#k-card', {opacity: 0}, T.n168 + 0.02, 0.2, 'power1.in');
const giorniLunghi = ['LUN', 'MAR', 'MER', 'GIO', 'VEN', 'SAB', 'DOM'];
let calCols = '';
giorniLunghi.forEach((g, i) => {
  calCols += `        <div class="k-col" style="left:${24 + i * 84}px"><div class="k-g">${g}</div>${'<i></i>'.repeat(6)}</div>\n`;
});
const calendario = scene('calendario', `
    #k-persp{position:absolute;inset:0;${PERSP}}
    #k-card{position:absolute;left:${CX0 - 320}px;top:${CY0 - 280}px;width:640px;height:560px;border-radius:28px;background:#fffdf8;box-shadow:0 30px 80px rgba(18,16,16,0.25);transform-origin:0% 50%;overflow:visible}
    #k-head{position:absolute;left:0;top:0;width:640px;height:110px;border-radius:28px 28px 0 0;background:${ARANCIO};${FONT};color:#fffdf8;font-size:52px;line-height:110px;text-align:center;letter-spacing:0.04em}
    .k-ring{position:absolute;top:-22px;width:22px;height:54px;border-radius:11px;background:${NERO}}
    .k-col{position:absolute;top:130px;width:76px;height:410px}
    .k-g{${FONT};font-size:28px;color:${NERO};text-align:center;height:46px}
    .k-col i{display:block;height:50px;margin-top:8px;border-radius:10px;background:${BASE}}`,
  `    <div id="k-persp" class="clip" data-start="0" data-duration="${span(CAL.start, CAL.start + CAL.dur)}">
      <div id="k-card">
        <div id="k-head">SETTIMANA</div>
        <div class="k-ring" style="left:150px"></div><div class="k-ring" style="left:468px"></div>
${calCols}      </div>
    </div>`, calTL);

// ================================================================ SCENA 2b + 3 + finale: la griglia (8.0 - 57.0)
const GR = {start: 8.0, dur: 49.0};
const gTL = new TL(GR.start)
  .set0('#g-stage', {rotationX: 42, rotationY: -22, z: -650, y: 140})
  .set0('#g-persp', {opacity: 1});
let gHTML = '';
// conteggio: le colonne si riempiono un giorno dopo l'altro mentre il contatore sale da 0 a 168
const G0 = T.n168 + 0.34, GDAY = 0.13, GHOUR = 0.0055;
const tCella = (d, h) => G0 + d * GDAY + h * GHOUR;
// schede dei giorni (come un'agenda) con la lettera in testa; di sera diventano scure
GIORNI.forEach((g, d) => {
  gHTML += `        <div id="g-col${d}" class="g-col" style="left:${cx(d) - COLPAD}px"></div>\n`;
  gTL.set0(`#g-col${d}`, {opacity: 0, y: 70, backgroundColor: '#fffdf8', boxShadow: '0 22px 60px rgba(18,16,16,0.10)'})
    .to(`#g-col${d}`, {opacity: 1, y: 0}, G0 - 0.12 + d * GDAY, 0.6, 'expo.out')
    .to(`#g-col${d}`, {backgroundColor: '#201f31', boxShadow: '0 22px 60px rgba(0,0,0,0.45)'}, SCURO[0], 0.5, 'power2.inOut')
    .to(`#g-col${d}`, {backgroundColor: '#fffdf8', boxShadow: '0 22px 60px rgba(18,16,16,0.10)'}, SCURO[1], 0.6, 'power2.inOut');
});
GIORNI.forEach((g, d) => {
  gHTML += `        <div id="g-day${d}" class="g-day" style="left:${cx(d)}px">${g}</div>\n`;
  const col = d >= 5 ? ARANCIO_T : NERO;
  gTL.set0(`#g-day${d}`, {opacity: 0, y: -24, color: col})
    .to(`#g-day${d}`, {opacity: 1, y: 0}, G0 + d * GDAY, 0.5, 'expo.out')
    .to(`#g-day${d}`, {color: AVORIO}, SCURO[0], 0.4, 'power1.out')
    .to(`#g-day${d}`, {color: col}, SCURO[1], 0.5, 'power1.out');
});
// asse delle ore (solo durante la presentazione delle 168 ore)
// colonna delle ore: un numero per riga, sempre visibile; di sera diventa avorio come i giorni
gHTML += `        <div id="g-ax">${Array.from({length: 24}, (_, h) => `<i style="top:${h * RSTEP + (CH - 24) / 2}px">${String(h).padStart(2, '0')}</i>`).join('')}</div>\n`;
gTL.set0('#g-ax', {opacity: 0, x: 16, color: 'rgba(18,16,16,0.62)'}).to('#g-ax', {opacity: 1, x: 0}, G0 + 0.35, 0.6, 'power2.out')
  .to('#g-ax', {color: 'rgba(244,239,230,0.75)'}, SCURO[0], 0.4, 'power1.out')
  .to('#g-ax', {color: 'rgba(18,16,16,0.62)'}, SCURO[1], 0.5, 'power1.out');
for (const c of CELLE) {
  const quads = SPEZZ.has(c.id) ? [0, 1, 2, 3].map((q) => `<b id="${c.id}q${q}" class="q" style="left:${(q % 2) * CW / 2}px;top:${Math.floor(q / 2) * CH / 2}px"></b>`).join('') : '';
  gHTML += `        <div id="${c.id}" class="g-c" style="left:${cx(c.d)}px;top:${cy(c.h)}px"><div id="${c.id}f" class="g-f">${PIENE.includes(c) ? `<b id="g-n${PIENE.indexOf(c)}" class="g-n">${PIENE.indexOf(c) + 1}</b>` : ''}</div>${quads}</div>\n`;
  const s = `#${c.id}`, f = `#${c.id}f`;
  gTL.set0(s, {borderColor: 'rgba(207,198,182,0)', backgroundColor: 'rgba(18,16,16,0)', boxShadow: 'inset 0 1px 3px rgba(18,16,16,0)'})
    .set0(f, {opacity: 0, rotationX: -90, z: -140, x: 0, y: 0, rotationZ: 0, scale: 1, backgroundColor: BASE, boxShadow: '0 0 0px rgba(232,116,59,0)', filter: 'blur(0px)'});
  const tIn = tCella(c.d, c.h);
  gTL.to(f, {opacity: 1, rotationX: 0, z: 0}, tIn, 0.45, 'expo.out')
    .to(s, {borderColor: 'rgba(207,198,182,1)', backgroundColor: 'rgba(18,16,16,0.035)', boxShadow: 'inset 0 1px 3px rgba(18,16,16,0.10)'}, tIn + 0.25, 0.4, 'power1.out');
}
gTL.to('#g-stage', {rotationX: 0, rotationY: 0, z: 0, y: 0}, T.n168 + 0.05, 1.6, 'power3.out');

// --- 40 ore di lavoro: si accendono, poi un giorno alla volta vengono lanciate via
const giorniLavoro = [0, 1, 2, 3, 4];
for (const c of CELLE.filter((c) => c.k === 'lavoro')) {
  const f = `#${c.id}f`;
  gTL.to(f, {backgroundColor: COL.lavoro}, T.togli + c.d * 0.05 + (c.h - 9) * 0.02, 0.25, 'power1.out');
  const t0 = T.n40 + c.d * 0.38;
  gTL.to(f, {z: 70}, t0, 0.16, 'power2.out')
    .to(f, {x: -300 - c.d * 40, y: -170 - (16 - c.h) * 6, z: 380, rotationZ: -28, opacity: 0}, t0 + 0.16, 0.6, 'power3.in');
}
// --- 56 ore di sonno: diventano notte e affondano, un giorno dopo l'altro
for (const c of CELLE.filter((c) => c.k === 'sonno')) {
  const f = `#${c.id}f`;
  gTL.to(f, {backgroundColor: COL.sonno}, T.altri + c.d * 0.04 + (c.h === 23 ? 0.2 : c.h * 0.02), 0.3, 'power1.out');
  const t0 = T.n56 + c.d * 0.32 + (c.h === 23 ? 0.05 : 0);
  gTL.to(f, {z: -320, y: 26, opacity: 0}, t0, 0.55, 'power2.in');
}
// --- faccende: quattro voci in sequenza, poi svaniscono «senza che te ne accorga»
const quando = {tragitto: T.tragitto, spesa: T.spesa, cena: T.cena, casa: T.casa};
CELLE.filter((c) => FACC.includes(c.k)).forEach((c, i) => {
  const f = `#${c.id}f`;
  gTL.to(f, {backgroundColor: COL.faccende, z: 40}, quando[c.k] + c.d * 0.03, 0.22, 'back.out(1.6)')
    .to(f, {z: 0}, quando[c.k] + 0.5 + c.d * 0.03, 0.4, 'power2.out')
    .to(f, {opacity: 0, y: -14, filter: 'blur(4px)'}, T.n25 + ((i * 7) % 25) * 0.055, 0.6, 'power1.in');
});
// --- 47 ore libere: si accendono in arancio con un'onda
for (const c of CELLE.filter((c) => c.k === 'libere')) {
  const f = `#${c.id}f`;
  gTL.to(f, {backgroundColor: ARANCIO, boxShadow: '0 0 18px rgba(232,116,59,0.75)'}, T.n47 + (c.h - 7) * 0.03 + c.d * 0.02, 0.35, 'power2.out')
    .to(f, {boxShadow: '0 0 6px rgba(232,116,59,0.35)'}, T.n47 + 1.25, 0.6, 'power1.out');
}
// --- barra delle ore rimaste (senza testo): 168 -> 128 -> 72 -> 47, tacca a meta'
gHTML += `        <div id="g-bar" class="clip" data-start="${f3(M(10.45) - M(GR.start))}" data-duration="${span(10.45, 33.2)}"><div id="g-bar-f"></div><div id="g-half"></div></div>\n`;
gTL.set0('#g-bar-f', {scaleX: 1, backgroundColor: NERO}).set0('#g-half', {opacity: 0, scaleY: 0.2})
  .to('#g-bar-f', {scaleX: 128 / 168}, T.n40 + 1.7, 0.6, 'power3.out')
  .to('#g-bar-f', {scaleX: 72 / 168}, T.n56 + 2.2, 0.6, 'power3.out')
  .to('#g-half', {opacity: 1, scaleY: 1}, T.meta - 0.1, 0.35, 'back.out(2)')
  .to('#g-half', {opacity: 0}, T.tragitto - 0.4, 0.3, 'power1.in')
  .to('#g-bar-f', {scaleX: 47 / 168}, T.n25 + 1.4, 0.7, 'power3.out')
  .to('#g-bar-f', {backgroundColor: ARANCIO}, T.n47, 0.4, 'power1.out');
// --- finale: «sembrano tante» la settimana si inclina e le ore libere si sollevano
gTL.to('#g-stage', {rotationX: 30, rotationY: -16, z: -80}, T.sembrano, 1.6, 'power2.inOut')
  .to('#g-stage', {rotationX: 0, rotationY: 0, z: 0}, T.quale + 0.2, 1.4, 'power2.inOut');
for (const c of CELLE.filter((c) => c.k === 'libere')) {
  gTL.to(`#${c.id}f`, {z: 46}, T.sembrano + 0.2 + c.d * 0.04 + (c.h - 7) * 0.015, 0.6, 'expo.out')
    .to(`#${c.id}f`, {z: 0}, T.quale + 0.2, 0.9, 'power2.inOut');
}
// fascia dell'ora del giorno: dal mattino alla notte
gHTML += `        <div id="g-sole" class="clip" data-start="${f3(M(T.quale) - M(GR.start))}" data-duration="${span(T.quale, T.quale + 2.4)}"></div>\n`;
gTL.set0('#g-sole', {y: 0, opacity: 0})
  .to('#g-sole', {opacity: 1}, T.quale, 0.25, 'power1.out')
  .to('#g-sole', {y: 23 * RSTEP}, T.quale, 2.0, 'power1.inOut')
  .to('#g-sole', {opacity: 0}, T.quale + 1.95, 0.3, 'power1.in');
// la sera: testa spenta
for (const c of CELLE.filter(stanca)) {
  gTL.to(`#${c.id}f`, {opacity: 0.28, backgroundColor: '#7a4c36', boxShadow: '0 0 0px rgba(232,116,59,0)'}, T.spenta + c.d * 0.05 + (c.h - 20) * 0.08, 0.6, 'power2.inOut');
}
// notifiche: le celle si spezzano in quattro frammenti
NOTIF.forEach((n, ni) => n.celle.forEach((c, j) => {
  const t = n.t + 0.32 + j * 0.05;
  gTL.to(`#${c.id}f`, {opacity: 0}, t, 0.05, 'none');
  [0, 1, 2, 3].forEach((q) => {
    const s = `#${c.id}q${q}`, dx = (q % 2 ? 1 : -1) * (26 + ((j + q) % 3) * 12), dy = (q < 2 ? -1 : 1) * (18 + ((j * 3 + q) % 4) * 9);
    gTL.set0(s, {opacity: 0, x: 0, y: 0, rotationZ: 0})
      .to(s, {opacity: 1}, t, 0.04, 'none')
      .to(s, {x: dx, y: dy, rotationZ: (q % 2 ? 1 : -1) * 40}, t, 0.7, 'expo.out')
      .to(s, {opacity: 0}, t + 0.6, 0.9, 'power1.in');
  });
}));
// le ore piene: si illuminano con «energia»; tutto il resto si spegne
PIENE.forEach((c, i) => {
  gTL.to(`#${c.id}f`, {boxShadow: '0 0 26px rgba(255,170,90,0.95)', backgroundColor: '#f08a4b'}, T.energia + i * 0.04, 0.5, 'power2.out');
});
for (const c of CELLE.filter((c) => stanca(c))) gTL.to(`#${c.id}f`, {opacity: 0}, T.nessuno, 0.8, 'power1.in');
// «una per una»: le ore piene lasciano la griglia (le prende la scena finale) e la settimana resta un fantasma
// ---- camera che conta le ore piene (William, 26/11/2026): zoom sulla prima, poi la camera va di cella in cella
// seguendo esattamente la disposizione dei quadratini (giù lungo il sabato, accanto, su lungo la domenica), centrando
// ognuno e fermandosi un istante; poi zoom out. Rig: si anima solo #g-cam (il «null» della camera).
const CAM = {zin: 50.25, via: 51.0, fine: 53.7, zout: 54.45, scala: 2.8, mira: {x: CX0, y: 880}, sosta: 0.06, minimo: 0.1};
const centro = (c) => ({x: cx(c.d) + CW / 2, y: cy(c.h) + CH / 2});
const posa = (P, sc) => ({x: CAM.mira.x - CX0 + sc * (CX0 - P.x), y: CAM.mira.y - CY0 + sc * (CY0 - P.y)});
const PTS = PIENE.map(centro);
// durata di ogni tratto proporzionale alla distanza (minimo 0,1 s) più una sosta; il totale riempie via → fine
const DIST = PTS.slice(1).map((q, i) => Math.hypot(q.x - PTS[i].x, q.y - PTS[i].y));
const pesi = DIST.map((d) => Math.max(d / RSTEP, 1));
const scalaT = (CAM.fine - CAM.via - CAM.sosta * DIST.length) / pesi.reduce((a, b) => a + b, 0);
const ARRIVI = [CAM.via];
gTL.set0('#g-cam', {x: 0, y: 0, scale: 1});
const p0 = posa(PTS[0], CAM.scala);
gTL.to('#g-cam', {x: f3(p0.x), y: f3(p0.y), scale: CAM.scala}, CAM.zin, CAM.via - CAM.zin, 'power3.inOut');
DIST.forEach((d, i) => {
  const da = ARRIVI[i] + CAM.sosta, dur = Math.max(CAM.minimo, pesi[i] * scalaT), q = posa(PTS[i + 1], CAM.scala);
  const vicina = d <= RSTEP * 1.01;                       // una riga sotto o sopra: passo più leggero, la discesa scorre
  gTL.to('#g-cam', {x: f3(q.x), y: f3(q.y)}, da, dur, vicina ? 'sine.inOut' : 'power2.inOut');
  ARRIVI.push(da + dur);
});
// ogni cella, quando la camera arriva: si solleva, si illumina e mostra il suo numero dentro il riquadro
PIENE.forEach((c, i) => {
  const ta = ARRIVI[i], f = `#${c.id}f`;
  gTL.to(f, {scale: 1.16, z: 26, boxShadow: '0 0 30px rgba(255,170,90,1)'}, ta - 0.04, 0.22, 'back.out(2.2)')
    .to(f, {scale: 1.06, z: 12}, ta + 0.18, 0.3, 'power2.out');
  gTL.set0(`#g-n${i}`, {opacity: 0, scale: 0.3})
    .to(`#g-n${i}`, {opacity: 1, scale: 1}, ta, 0.28, 'back.out(2.6)');
});
// raccolta: dopo lo zoom out le celle lasciano la griglia (le prende la scena finale)
// ---- raccolta (William, 26/11/2026): la camera prosegue seguendo i quadratini. Dall'ultima ora contata scende sulla
// fila che si sta formando, scorre lungo di essa mentre i 15 quadratini atterrano in ordine (1 → 15), poi si allarga.
// Gli stessi movimenti valgono per la griglia (#g-cam) e per i quadratini del finale (#f-cam).
const SQ = 44, SQG = 8, SX0 = CX0 - (15 * SQ + 14 * SQG) / 2, SY = 918;     // fila centrata a y 940
// tempi della voce montata: in questo tratto la mappa vecchio→nuovo è molto dilatata e allungherebbe solo gli inizi
const RACC = {da: f3(M(ARRIVI[ARRIVI.length - 1]) + 0.18), passo: 0.09, volo: 0.5, scala: 1.8};
const filaP = (i) => ({x: SX0 + i * (SQ + SQG) + SQ / 2, y: SY + SQ / 2});
const CAMR = [];   // [inizio, durata, proprietà, ease]
{ const a = posa(filaP(0), RACC.scala), b = posa(filaP(14), RACC.scala), t0 = RACC.da - 0.05, t1 = RACC.da + 0.4, t2 = t1 + 14 * RACC.passo + 0.1;
  CAMR.push([t0, t1 - t0, {x: f3(a.x), y: f3(a.y), scale: RACC.scala}, 'power2.inOut']);
  CAMR.push([t1, t2 - t1, {x: f3(b.x)}, 'power1.inOut']);
  CAMR.push([t2 + 0.06, 0.55, {x: 0, y: 0, scale: 1}, 'power3.inOut']);
  RACC.fine = t2 + 0.61; }
CAMR.forEach(([t, d, pr, e]) => gTL.tN('#g-cam', pr, t, d, e));
PIENE.forEach((c, i) => gTL.tN(`#g-n${i}`, {opacity: 0}, RACC.da + i * RACC.passo, 0.06, 'none'));   // il numero parte con il suo quadratino
PIENE.forEach((c, i) => gTL.tN(`#${c.id}f`, {opacity: 0}, RACC.da + i * RACC.passo, 0.06, 'none'));
gTL.tN('#g-persp', {opacity: 0.1}, RACC.da + 0.3, 0.9, 'power2.inOut')
  .to('#g-persp', {opacity: 0}, T.tocca - 0.4, 0.5, 'power2.in');
const griglia = scene('griglia', `
    #g-persp{position:absolute;inset:0;${PERSP}}
    #g-cam,#g-stage{position:absolute;inset:0;transform-style:preserve-3d;transform-origin:${CX0}px ${CY0}px}
    .g-n{position:absolute;left:${CW / 2 - 15}px;top:${CH / 2 - 11}px;width:30px;height:22px;border-radius:11px;background:#fffdf8;color:${ARANCIO_T};font-family:'Inter',sans-serif;font-weight:800;font-size:15px;line-height:22px;text-align:center;font-variant-numeric:tabular-nums;box-shadow:0 2px 6px rgba(120,50,15,0.28);z-index:1}
    .g-col{position:absolute;top:${GY - COLTOP}px;width:${CW + 2 * COLPAD}px;height:${GHEI + COLTOP + COLBOT}px;border-radius:20px}
    .g-day{position:absolute;top:${GY - 58}px;width:${CW}px;text-align:center;${FONT};font-size:34px;line-height:40px}
    #g-ax{position:absolute;left:${GX - AXGAP - AXW}px;top:${GY}px;width:${AXW}px;height:${GHEI}px}
    #g-ax i{position:absolute;right:0;font-style:normal;font-family:'Inter',sans-serif;font-weight:700;font-size:23px;line-height:24px;font-variant-numeric:tabular-nums}
    .g-c{position:absolute;width:${CW}px;height:${CH}px;border-radius:7px;border:1.5px solid;transform-style:preserve-3d}
    .g-f{position:absolute;left:-1.5px;top:-1.5px;width:${CW}px;height:${CH}px;border-radius:7px;transform-origin:50% 0%}
    .g-f::after{content:'';position:absolute;inset:0;border-radius:7px;background:linear-gradient(180deg,rgba(255,255,255,0.42),rgba(255,255,255,0.08) 55%,rgba(0,0,0,0.06))}
    .q{position:absolute;width:${CW / 2}px;height:${CH / 2}px;background:${ARANCIO};border-radius:3px}
    #g-bar{position:absolute;left:${GX}px;top:${GY + GHEI + COLBOT + 26}px;width:${GWID}px;height:10px;border-radius:5px;background:rgba(18,16,16,0.1)}
    #g-bar-f{position:absolute;left:0;top:0;width:100%;height:100%;border-radius:5px;transform-origin:0% 50%}
    #g-half{position:absolute;left:${GWID / 2 - 2}px;top:-12px;width:4px;height:34px;border-radius:2px;background:${ARANCIO}}
    #g-sole{position:absolute;left:${GX - 14}px;top:${GY - 4}px;width:${GWID + 28}px;height:${RSTEP + 8}px;border-radius:14px;background:linear-gradient(90deg,rgba(255,206,120,0),rgba(255,190,90,0.55),rgba(255,206,120,0))}`,
  `    <div id="g-persp" class="clip" data-start="0" data-duration="${span(GR.start, GR.start + GR.dur)}" data-layout-allow-overlap>
      <div id="g-cam"><div id="g-stage">
${gHTML}      </div></div>
    </div>`, gTL);

// ================================================================ etichetta della scena 2 (8.2 - 10.4)
const ET = {start: 8.1, dur: 2.8};
const C0 = G0 + 0.05, C1 = tCella(6, 23) + 0.2;                 // il contatore segue il riempimento delle colonne
const etTL = new TL(ET.start)
  .set0('#e-a', {opacity: 0, y: 14}).set0('#e-b', {opacity: 0, scale: 0.8, filter: 'blur(0px)', textShadow: '0 0 0px rgba(232,116,59,0)'})
  .set0('#e-c', {opacity: 0, y: 18, filter: 'blur(6px)'})
  .to('#e-a', {opacity: 1, y: 0}, C0, 0.45, 'expo.out')
  .to('#e-b', {opacity: 1, scale: 1}, C0, 0.5, 'expo.out')
  .to('#e-b', {scale: 1.1, textShadow: '0 0 36px rgba(232,116,59,0.7)'}, C1, 0.22, 'back.out(3)')
  .to('#e-b', {scale: 1}, C1 + 0.22, 0.4, 'power2.out')
  .to('#e-c', {opacity: 1, y: 0, filter: 'blur(0px)'}, T.ore168 - 0.05, 0.6, 'expo.out')
  .to('#e-a', {opacity: 0}, 10.55, 0.2, 'power2.in').to('#e-b', {opacity: 0, filter: 'blur(8px)'}, 10.6, 0.22, 'power2.in')
  .to('#e-c', {opacity: 0, filter: 'blur(8px)'}, 10.65, 0.22, 'power2.in')
  .js(`    tl.fromTo('#e-n', {innerText: 0}, {innerText: 168, snap: {innerText: 1}, duration: ${f3(M(C1) - M(C0))}, ease: 'power1.inOut', immediateRender: false}, ${f3(M(C0) - M(ET.start))});`);
const etichetta = scene('etichetta', `
    .e-l{position:absolute;left:0;width:${W}px;text-align:center;${FONT};white-space:nowrap}
    #e-b{transform-origin:50% 60%}`,
  `    <div id="e-wrap" class="clip" data-start="0" data-duration="${span(ET.start, ET.start + ET.dur)}">
      <div id="e-a" class="e-l" style="top:${GY - COLTOP - 262}px;font-size:30px;line-height:34px;color:rgba(18,16,16,0.6)">7 GIORNI × 24 ORE</div>
      <div id="e-b" class="e-l" style="top:${GY - COLTOP - 226}px;font-size:150px;line-height:160px;color:${ARANCIO_T}"><span id="e-n">0</span></div>
      <div id="e-c" class="e-l" style="top:${GY - COLTOP - 62}px;font-size:40px;line-height:46px;color:${NERO}">ORE IN UNA SETTIMANA</div>
    </div>`, etTL);

// ================================================================ notifiche (39.9 - 43.9)
const NT = {start: 39.9, dur: 4.0};
const ntTL = new TL(NT.start);
let ntHTML = '';
NOTIF.forEach((n, i) => {
  const xs = n.celle.map((c) => cx(c.d) + CW / 2), ys = n.celle.map((c) => cy(c.h));
  const x = Math.max(124, Math.min(888 - 330, (Math.min(...xs) + Math.max(...xs)) / 2 - 165)), y = Math.min(...ys) - 96;
  ntHTML += `    <div id="n${i}" class="n-pill" style="left:${f3(x)}px;top:${f3(y)}px"><div class="n-ico"><i></i><i></i><i></i></div><div class="n-l"><b style="width:190px"></b><b style="width:130px"></b></div></div>\n`;
  ntTL.set0(`#n${i}`, {opacity: 0, x: 0, y: -70, scale: 0.9, filter: 'blur(6px)'})
    .to(`#n${i}`, {opacity: 1, y: 0, scale: 1, filter: 'blur(0px)'}, n.t, 0.3, 'expo.out')
    .to(`#n${i}`, {y: 14}, n.t + 0.3, 0.08, 'power2.in')
    .to(`#n${i}`, {y: 0}, n.t + 0.38, 0.2, 'power2.out')
    .to(`#n${i}`, {opacity: 0, x: 260, filter: 'blur(6px)'}, n.t + 0.85, 0.3, 'power3.in');
});
const notifiche = scene('notifiche', `
    .n-pill{position:absolute;width:330px;height:84px;border-radius:22px;background:rgba(255,253,248,0.97);box-shadow:0 14px 40px rgba(0,0,0,0.35)}
    .n-ico{position:absolute;left:14px;top:14px;width:56px;height:56px;border-radius:14px;background:${ARANCIO};display:flex;align-items:center;justify-content:center;gap:5px}
    .n-ico i{display:block;width:7px;height:7px;border-radius:4px;background:#fffdf8}
    .n-l{position:absolute;left:86px;top:22px}
    .n-l b{display:block;height:13px;border-radius:7px;background:#cfc6b6;margin-bottom:12px}`,
  `    <div id="n-wrap" class="clip" data-start="0" data-duration="${span(NT.start, NT.start + NT.dur)}" data-layout-allow-overlap>\n${ntHTML}    </div>`, ntTL);

// ================================================================ finale (50.5 - fine)
const FI = {start: 50.5, dur: f3(DUR - 50.5)};
const fiTL = new TL(FI.start);
let fiHTML = '';
// ore piene contate una per una: volano dalla griglia a una fila di quadrati
{ const pz = posa(PTS[PTS.length - 1], CAM.scala);       // la camera parte dove la griglia l'ha lasciata
  fiTL.set0('#f-cam', {x: f3(pz.x), y: f3(pz.y), scale: CAM.scala});
  CAMR.forEach(([t, d, pr, e]) => fiTL.tN('#f-cam', pr, t, d, e)); }
const UNIONE = Math.max(M(T.quindi) + 0.6, RACC.fine + 0.05);   // tempo nuovo
let sqHTML = '';
PIENE.forEach((c, i) => {
  const x0 = cx(c.d), y0 = cy(c.h), x1 = SX0 + i * (SQ + SQG), y1 = SY;
  sqHTML += `      <div id="p${i}" class="p-sq" style="left:${x0}px;top:${y0}px"><b id="p${i}n" class="p-n">${i + 1}</b></div>\n`;
  const t = RACC.da + i * RACC.passo;
  fiTL.set0(`#p${i}n`, {opacity: 0}).tN(`#p${i}n`, {opacity: 1}, t + 0.22, 0.15, 'power1.out').tN(`#p${i}n`, {opacity: 0}, UNIONE, 0.2, 'power1.in');
  fiTL.set0(`#p${i}`, {opacity: 0, x: 0, y: 0, scaleX: CW / SQ, scaleY: CH / SQ, boxShadow: '0 0 26px rgba(255,170,90,0.95)'})
    .tN(`#p${i}`, {opacity: 1}, t, 0.05, 'none')
    .tN(`#p${i}`, {x: x1 - x0, y: y1 - y0, scaleX: 1, scaleY: 1}, t, RACC.volo, 'expo.out')
    .tN(`#p${i}`, {boxShadow: '0 6px 18px rgba(232,116,59,0.45)'}, t + 0.5, 0.5, 'power1.out')
    // «tocca a te»: i quadrati si raccolgono in uno solo
    .tN(`#p${i}`, {x: CX0 - SQ / 2 - x0, y: SY - y0}, UNIONE + i * 0.03, 0.7, 'power3.inOut')
    .to(`#p${i}`, {opacity: 0}, T.tocca + 0.1, 0.25, 'power1.in');
});
fiHTML += `    <div id="f-cam">\n${sqHTML}    </div>\n`;
// la tua settimana: sette caselle vuote che aspettano la risposta
const SL = 100, SLG = 14, SLX0 = CX0 - (7 * SL + 6 * SLG) / 2, SLY = 840;  // giorni al centro, in primo piano
GIORNI.forEach((g, d) => {
  const x = SLX0 + d * (SL + SLG);
  fiHTML += `    <div id="s${d}" class="s-slot" style="left:${x}px;top:${SLY}px"><span id="s${d}q" class="s-q">?</span></div>\n    <div id="s${d}g" class="s-g" style="left:${x}px;top:${SLY + SL + 10}px">${g}</div>\n`;
  const t = T.tocca + 0.15 + d * 0.07;
  fiTL.set0(`#s${d}`, {opacity: 0, scale: 0.4, rotationX: -60}).set0(`#s${d}g`, {opacity: 0}).set0(`#s${d}q`, {opacity: 0, y: 20})
    .to(`#s${d}`, {opacity: 1, scale: 1, rotationX: 0}, t, 0.6, 'expo.out')
    .to(`#s${d}g`, {opacity: 1}, t + 0.2, 0.4, 'power1.out')
    .to(`#s${d}q`, {opacity: 1, y: 0}, T.quante + 0.3 + d * 0.12, 0.45, 'expo.out');
});
// commento: campo che sale e si scrive da solo
const TESTO = '6 ore: ho corso e cucinato';
fiHTML += `    <div id="cm" class="cm"><div class="cm-av"></div><div id="cm-ph" class="cm-ph">Aggiungi un commento…</div><div class="cm-tx">${[...TESTO].map((ch, i) => `<span id="cm${i}">${ch === ' ' ? '&nbsp;' : ch}</span>`).join('')}<span id="cm-car" class="cm-car"></span></div><div id="cm-send" class="cm-send"></div></div>\n`;
fiTL.set0('#cm', {opacity: 0, y: 120}).set0('#cm-ph', {opacity: 1}).set0('#cm-car', {opacity: 0}).set0('#cm-send', {backgroundColor: '#cfc6b6', scale: 1})
  .to('#cm', {opacity: 1, y: 0}, 60.85, 0.6, 'expo.out')
  .to('#cm-ph', {opacity: 0}, T.scrivilo + 0.5, 0.15, 'none')
  .to('#cm-car', {opacity: 1}, T.scrivilo + 0.5, 0.05, 'none');
[...TESTO].forEach((ch, i) => { fiTL.set0(`#cm${i}`, {opacity: 0}).to(`#cm${i}`, {opacity: 1}, T.scrivilo + 0.55 + i * 0.075, 0.03, 'none'); });
const tFine = T.scrivilo + 0.55 + TESTO.length * 0.075 + 0.3;
fiTL.to('#cm-send', {backgroundColor: ARANCIO, scale: 1.15}, tFine, 0.25, 'back.out(3)')
  .to('#cm-send', {scale: 1}, tFine + 0.25, 0.2, 'power2.out')
  .js(`    tl.fromTo('#cm-car', {opacity: 1}, {opacity: 0, duration: 0.4, ease: 'steps(1)', repeat: 9, yoyo: true, immediateRender: false}, ${f3(M(tFine + 0.4) - M(FI.start))});`);
const finale = scene('finale', `
    #f-wrap{position:absolute;inset:0;perspective:1400px;perspective-origin:${CX0}px ${CY0}px}
    .p-sq{position:absolute;width:${SQ}px;height:${SQ}px;border-radius:10px;background:#f08a4b;transform-origin:0 0}
    #f-cam{position:absolute;inset:0;transform-origin:${CX0}px ${CY0}px}
    .p-n{position:absolute;left:${SQ / 2 - 14}px;top:${SQ / 2 - 11}px;width:28px;height:22px;border-radius:11px;background:#fffdf8;color:${ARANCIO_T};font-family:'Inter',sans-serif;font-weight:800;font-size:14px;line-height:22px;text-align:center;font-variant-numeric:tabular-nums}
    .s-slot{position:absolute;width:${SL}px;height:${SL}px;border-radius:18px;border:3px dashed ${ARANCIO};display:flex;align-items:center;justify-content:center}
    .s-q{${FONT};font-size:54px;color:${ARANCIO_T};display:inline-block}
    .s-g{position:absolute;width:${SL}px;text-align:center;${FONT};font-size:34px;color:${NERO}}
    .cm{position:absolute;left:${CX0 - 360}px;top:1060px;width:720px;height:100px;border-radius:50px;background:#fffdf8;box-shadow:0 12px 36px rgba(18,16,16,0.18)}
    .cm-av{position:absolute;left:18px;top:18px;width:64px;height:64px;border-radius:32px;background:${ARANCIO}}
    .cm-ph,.cm-tx{position:absolute;left:104px;top:0;height:100px;line-height:100px;font-family:'Inter',sans-serif;font-weight:700;font-size:34px;white-space:nowrap}
    .cm-ph{color:#9a9184}
    .cm-tx{color:${NERO}}
    .cm-car{display:inline-block;width:3px;height:40px;background:${NERO};vertical-align:middle;margin-left:2px}
    .cm-send{position:absolute;right:20px;top:20px;width:60px;height:60px;border-radius:30px}`,
  `    <div id="f-wrap" class="clip" data-start="0" data-duration="${span(FI.start, FI.start + FI.dur)}" data-layout-allow-overlap>\n${fiHTML}    </div>`, fiTL);

// ================================================================ emoji (Lottie Telegram locali)
const EMO = [ // [nome, inizio, fine, cx, cy, dimensione]
  ['valigetta', T.togli, 12.5, cx(2) + CW / 2, cy(12.5), 170],
  ['zzz', T.altri, 16.4, cx(3) + CW / 2, cy(3), 160],
  ['pensiero', 18.3, 20.7, CX0, 1450, 150],                      // sotto le ore
  ['auto', T.tragitto, 23.0, cx(2) + CW / 2, cy(8) - 6, 120],
  ['carrello', T.spesa, 23.7, cx(5) + CW / 2, cy(10.5), 120],
  ['padella', T.cena, 24.2, cx(3) + CW / 2, cy(19) + 6, 120],
  ['casa', T.casa, 25.0, cx(5.5) + CW / 2, cy(11), 120],
  ['scintille', T.n47 + 0.1, 33.0, CX0, 1450, 150],
  ['sbadiglio', T.spenta - 0.3, 40.0, cx(2) + CW / 2, cy(21), 140],
  ['idea', T.energia - 0.1, 49.6, CX0, 1450, 150],
  ['pensiero', T.quante, 61.0, CX0, 700, 190],                    // sopra i giorni, al centro
  ['scrivere', 60.75, 62.3, 965, 1040, 120],
  ['fumetto', T.scrivilo, DUR, 965, 1040, 120],
];
const emTL = new TL(0);
let emHTML = '';
EMO.forEach(([n, a, b, x, y, s], k) => {
  emHTML += `    <div id="m${k}" class="clip emo" data-start="${f3(M(a))}" data-duration="${span(a, b)}" style="left:${f3(x - s / 2)}px;top:${f3(y - s / 2)}px;width:${s}px;height:${s}px"><div id="m${k}i" class="emi"></div></div>\n`;
  emTL.set0(`#m${k}i`, {scale: 0, rotationZ: -12}).to(`#m${k}i`, {scale: 1, rotationZ: 0}, a, 0.45, 'back.out(1.7)');
  if (b < DUR - 0.01) emTL.to(`#m${k}i`, {scale: 0}, b - 0.22, 0.2, 'power2.in');
});
const emoNomi = [...new Set([...EMO_APERTURA, ...EMO.map((e) => e[0])])];
const emoji = `<template>
  <style>#root{position:absolute;inset:0}.emo{position:absolute}.emi{position:absolute;inset:0}</style>
  <div id="root" data-composition-id="emoji" data-width="${W}" data-height="${H}">
${emHTML}  </div>
  <script>
    function mk(id, nome) {
      const a = lottie.loadAnimation({ container: document.getElementById(id), renderer: 'svg', loop: true, autoplay: false, animationData: window.EMO[nome] });
      window.__hfLottie = window.__hfLottie || [];
      window.__hfLottie.push(a);
    }
${EMO.map(([n], k) => `    mk('m${k}i', '${n}');`).join('\n')}
${emTL.emit('emoji')}
  </script>
</template>`;

// ================================================================ caption (tutto il video), livello After Effects
// Posizione: quella in cui William ha spostato la caption nello Studio (25/11/2026), per tutte.
// Stile (William, 26/11/2026), studiato da caption-highlight, caption-pill-karaoke e dagli animatori di testo per
// parola di After Effects:
// - la frase intera compare subito in «fantasma» (leggibile prima che la voce arrivi);
// - ogni parola «atterra» quando la dici (sale, si raddrizza in 3D, scala con rimbalzo), agganciata ai tempi di voce;
// - un evidenziatore arrotondato si apre dietro la parola che stai dicendo e passa alla successiva;
// - parole chiave in arancio con un pop più marcato e una micro-scossa;
// - uscita a cascata verso l'alto. Il colore segue lo sfondo (avorio di sera).
const CAPPOS = {left: 137.4, top: 1576, width: 760, height: 120};
const capTL = new TL(0, false);
let capHTML = '';
const PILL = ARANCIO_T, SU_PILL = '#fffdf8', GHOST = 0.38;
const d0 = M(SCURO[0]) + 0.25, d1 = M(SCURO[1]) + 0.3;
const scuro = (t) => t >= d0 && t < d1;
const base = (w, t) => (w.k ? (scuro(t) ? '#f3a26f' : ARANCIO_T) : (scuro(t) ? AVORIO : NERO));
// ---- accenti tipografici (v4.8, 26/11/2026): dati/accenti-caption.json. Al massimo uno per caption, sopra lo stile
// base; tecniche della libreria motion-knowledge (playlist Smertimba: rullo, divisione, tracking, flicker, ordine
// casuale, typewriter). Regola: la parola resta leggibile mentre la dici e nessuna parola detta sparisce.
const ACC = J('dati/accenti-caption.json').accenti;
for (const a of ACC) if (!CAP.groups.some((g) => g.id === a.gruppo && (!a.parole || a.parole.every((p) => g.words.some((w) => w.t === p)))))
  throw new Error(`accenti-caption: ${a.gruppo} ${a.parole || ''} non corrisponde alle caption`);
const accentoDi = (g, w) => ACC.find((a) => a.gruppo === g.id && a.parole && a.parole.includes(w.t));
const rampaUscita = (g) => ACC.some((a) => a.gruppo === g.id && a.tecnica === 'spegni-rampa');
const lettere = (s) => Array.from(s);
const semeRnd = (seme) => { let a = seme >>> 0 || 1; return () => { a ^= a << 13; a >>>= 0; a ^= a >>> 17; a ^= a << 5; a >>>= 0; return a / 4294967296; }; };
const ordineCasuale = (n, seme) => { // rango di ogni lettera, deterministico (Randomize Order con seme fisso)
  const r = semeRnd(seme), idx = [...Array(n).keys()];
  for (let i = n - 1; i > 0; i--) { const k = Math.floor(r() * (i + 1)); [idx[i], idx[k]] = [idx[k], idx[i]]; }
  const rango = Array(n); idx.forEach((f, k) => (rango[f] = k)); return rango;
};
const RULLO = 6, RULLO_FINE = -((RULLO - 1) / RULLO) * 100; // cifre per colonna del rullo; yPercent dell'ultima cifra
function txInterno(g, w, j) {
  const a = accentoDi(g, w), id = `${g.id}t${j}`;
  if (!a && !rampaUscita(g)) return w.t;
  if (a?.tecnica === 'dividi') return `<span id="${id}a" class="mA">${w.t}</span><span id="${id}b" class="mB" aria-hidden="true">${w.t}</span>`;
  if (a?.tecnica === 'rimpicciolisce') return w.t;
  return lettere(w.t).map((c, i) => {
    if (a?.tecnica === 'rullo') { // colonna di cifre: le lettere pari arrivano dall'alto, le dispari dal basso
      const d = Number(c), altre = [...Array(RULLO - 1)].map((_, k) => (d + 3 * (k + 1) + i) % 10);
      const col = i % 2 === 0 ? [d, ...altre] : [...altre, d];
      return `<span class="ch rl"><span id="${id}c${i}" class="col">${col.map((x) => `<span>${x}</span>`).join('')}</span></span>`;
    }
    return `<span id="${id}c${i}" class="ch">${c}${a?.tecnica === 'macchina' ? `<span id="${id}k${i}" class="cur"></span>` : ''}</span>`;
  }).join('');
}
function accentua(g, w, j, ws, we, v) {
  const a = accentoDi(g, w); if (!a) return;
  const id = `${g.id}t${j}`, n = lettere(w.t).length, C = (i) => `#${id}c${i}`, c = (n - 1) / 2;
  switch (a.tecnica) {
    case 'rullo': // lettere-a-rullo-alternate: il fantasma mostra il numero giusto, poi le cifre rotolano e si fermano
      for (let i = 0; i < n; i++) {
        const alto = i % 2 === 0, parte = alto ? RULLO_FINE : 0, arriva = alto ? 0 : RULLO_FINE;
        capTL.set0(C(i), {yPercent: arriva}).to(C(i), {yPercent: parte}, ws - 0.14, 0.01, 'none')
          .to(C(i), {yPercent: arriva}, ws - 0.12 + i * 0.03, 0.3, 'expo.out');
      }
      break;
    case 'dividi': // testo-diviso-meta-maschera: le due metà della parola si sfalsano e restano divise
      capTL.set0(`#${id}a`, {x: 0, y: 0}).set0(`#${id}b`, {x: 0, y: 0})
        .to(`#${id}a`, {x: a.dx, y: -a.dy}, ws + 0.06, 0.2, 'power4.out').to(`#${id}b`, {x: -a.dx, y: a.dy}, ws + 0.06, 0.2, 'power4.out');
      break;
    case 'tracking': // text-tracking-expansion / tracking-collapse-reveal: le lettere si allargano o si stringono dal centro
      for (let i = 0; i < n; i++) capTL.set0(C(i), {x: 0}).to(C(i), {x: (i - c) * a.passo}, ws, a.durata, a.ease);
      break;
    case 'flicker': { // random-flicker-reveal al contrario: scatti casuali, poi resta attenuata (mai sotto a.minimo)
      const r = ordineCasuale(n, 25);
      for (let i = 0; i < n; i++) {
        const t0 = ws + 0.12 + r[i] * 0.05;
        capTL.set0(C(i), {opacity: 1});
        [[a.minimo, 0], [1, 0.06], [a.minimo, 0.13], [1, 0.2], [a.finale, 0.3]].forEach(([o, dt]) => capTL.to(C(i), {opacity: o}, t0 + dt, 0.01, 'none'));
      }
      break;
    }
    case 'pezzetti': { // random-order-char-reveal: nel fantasma le lettere sono sparse, poi tornano al posto a caso
      const r = ordineCasuale(n, 7), rnd = semeRnd(11);
      for (let i = 0; i < n; i++) {
        capTL.set0(C(i), {x: Math.round((rnd() - 0.5) * 22), y: Math.round((rnd() - 0.5) * 26), rotation: Math.round((rnd() - 0.5) * 40)})
          .to(C(i), {x: 0, y: 0, rotation: 0}, ws - 0.04 + r[i] * 0.02, 0.18, 'back.out(1.8)');
      }
      break;
    }
    case 'lettere': // character-stagger: le lettere atterrano una alla volta, come si contano
      for (let i = 0; i < n; i++) capTL.set0(C(i), {y: 12, opacity: 0.55}).to(C(i), {y: 0, opacity: 1}, ws + i * 0.05, 0.18, 'back.out(2)');
      break;
    case 'macchina': { // typewriter-blinking-cursor: la parola si «inchiostra» lettera per lettera con il cursore
      const passo = Math.max(0.04, (v.end - v.start) / n);
      for (let i = 0; i < n; i++) {
        const K = `#${id}k${i}`, ti = ws + i * passo;
        capTL.set0(C(i), {opacity: 0.3}).to(C(i), {opacity: 1}, ti, 0.01, 'none');
        capTL.set0(K, {opacity: 0}).to(K, {opacity: 1}, ti, 0.01, 'none');
        if (i + 1 < n) capTL.to(K, {opacity: 0}, ti + passo, 0.01, 'none');
        else for (let t = ti + 0.25, on = false; t < we - 0.05; t += 0.25, on = !on) capTL.to(K, {opacity: on ? 1 : 0}, t, 0.01, 'none');
      }
      break;
    }
    case 'rimpicciolisce': // la parola si rimpicciolisce mentre la dici
      capTL.set0(`#${id}`, {scale: 1}).to(`#${id}`, {scale: a.scala}, ws + 0.18, 0.5, 'power3.out');
      break;
    default: throw new Error(`accenti-caption: tecnica sconosciuta ${a.tecnica}`);
  }
}
let wi = 0;                                                   // le parole dei gruppi seguono CAP.words in ordine
CAP.groups.forEach((g, gi) => {
  const tempi = g.words.map((w) => {
    const v = CAP.words[wi++];
    if (!v || v.text.toUpperCase() !== w.t) throw new Error(`caption: «${w.t}» non corrisponde a «${v && v.text}»`);
    return v;
  });
  const testo = g.words.map((w) => w.t).join(' ');
  const fs_ = testo.length <= 20 ? 56 : testo.length <= 34 ? 50 : 46;
  capHTML += `    <div id="${g.id}" class="clip cap" data-start="${g.start}" data-duration="${f3(g.end - g.start)}" data-layout-allow-safe-zone style="font-size:${fs_}px"><div class="ci">` +
    g.words.map((w, j) => `<span id="${g.id}w${j}" class="cw"><span id="${g.id}h${j}" class="hl"></span><span id="${g.id}t${j}" class="tx">${txInterno(g, w, j)}</span></span>`).join('') + '</div></div>\n';
  const prima = g.start <= 0.05;
  g.words.forEach((w, j) => {
    const W_ = `#${g.id}w${j}`, Hl = `#${g.id}h${j}`, Tx = `#${g.id}t${j}`;
    const ws = Math.max(g.start, tempi[j].start - 0.04);
    const ultima = j + 1 === tempi.length, we = ultima ? g.end - 0.18 : Math.max(ws + 0.12, tempi[j + 1].start - 0.04);   // l'ultima tiene l'evidenziatore fino all'uscita
    // fantasma: la frase c'è già, bassa, inclinata e attenuata
    capTL.set0(W_, {opacity: prima ? GHOST : 0, y: 16, scale: 0.92, rotationX: -28, transformPerspective: 520, x: 0, filter: 'blur(0px)'})
      .set0(Hl, {scaleX: 0, opacity: 1})
      .set0(Tx, {color: base(w, g.start)});
    if (!prima) capTL.to(W_, {opacity: GHOST}, g.start + j * 0.015, 0.14, 'power2.out');
    // atterraggio sulla parola detta
    capTL.to(W_, {opacity: 1, y: 0, scale: w.k ? 1.16 : 1, rotationX: 0}, ws, 0.28, w.k ? 'back.out(3)' : 'back.out(1.6)');
    if (w.k) capTL.to(W_, {scale: 1}, ws + 0.28, 0.22, 'power2.out')
      .to(W_, {x: -4}, ws + 0.04, 0.033, 'none').to(W_, {x: 4}, ws + 0.073, 0.033, 'none').to(W_, {x: 0}, ws + 0.106, 0.04, 'power1.out');
    // evidenziatore: si apre da sinistra sulla parola detta, poi lascia il posto alla successiva
    capTL.to(Hl, {scaleX: 1}, ws, 0.16, 'power3.out')
      .to(Tx, {color: SU_PILL}, ws, 0.1, 'none')
      .to(Hl, {opacity: 0, scaleX: 1.04}, we, 0.12, 'power2.in')
      .to(Tx, {color: base(w, we)}, we + 0.06, 0.1, 'none');
    // di sera o di giorno a metà frase: il colore della parola segue lo sfondo
    for (const tc of [d0, d1]) if (we < tc && g.end > tc) capTL.to(Tx, {color: base(w, tc + 0.1)}, tc - 0.2, 0.4, 'power1.inOut');
    accentua(g, w, j, ws, we, tempi[j]);
    // uscita a cascata verso l'alto (o, per le frasi con «spegni-rampa», lettere che si spengono da sinistra a destra)
    if (g.end < DURN - 0.05 && !rampaUscita(g)) capTL.to(W_, {opacity: 0, y: -22, filter: 'blur(4px)'}, g.end - 0.18 + j * 0.02, 0.16, 'power2.in');
  });
  if (rampaUscita(g) && g.end < DURN - 0.05) { // char-fade-ramp-in-out, fase di uscita: parte dopo l'ultima parola detta
    const el = g.words.flatMap((w, j) => lettere(w.t).map((_, i) => `#${g.id}t${j}c${i}`));
    const t0 = Math.max(tempi.at(-1).end, g.end - 0.3), passo = Math.min(0.018, Math.max(0.005, (g.end - t0 - 0.1) / Math.max(1, el.length - 1)));
    el.forEach((s, k) => capTL.set0(s, {opacity: 1}).to(s, {opacity: 0}, t0 + k * passo, 0.1, 'power1.in'));
  }
});
if (wi !== CAP.words.length) throw new Error('caption: parole non usate');
const caption = scene('caption', `
    .cap{position:absolute;left:${CAPPOS.left}px;top:${CAPPOS.top}px;width:${CAPPOS.width}px;height:${CAPPOS.height}px;${FONT};line-height:1.12;overflow:visible}
    .ci{position:absolute;inset:0;display:flex;align-items:center;justify-content:center;flex-wrap:wrap;align-content:center;text-align:center;row-gap:4px}
    .cw{position:relative;display:inline-block;margin:0 0.13em;transform-origin:50% 80%;isolation:isolate}
    .hl{position:absolute;left:-0.14em;right:-0.14em;top:0.02em;bottom:-0.02em;border-radius:0.2em;background:${PILL};transform-origin:0% 50%;z-index:-1;box-shadow:0 6px 18px rgba(210,85,29,0.35)}
    .tx{position:relative;display:inline-block;transform-origin:50% 80%;text-shadow:0 2px 0 rgba(18,16,16,0.06),0 10px 26px rgba(18,16,16,0.14)}
    .ch{position:relative;display:inline-block}
    .rl{height:1.12em;overflow:hidden;vertical-align:top}
    .col{display:block}
    .col>span{display:block;height:1.12em}
    .mA{display:inline-block;clip-path:inset(-20% -10% 50% -10%)}
    .mB{position:absolute;left:0;top:0;display:inline-block;clip-path:inset(50% -10% -20% -10%)}
    .cur{position:absolute;right:-0.07em;top:0.14em;bottom:0.12em;width:0.07em;border-radius:0.03em;background:currentColor}`, capHTML, capTL);

// ================================================================ audio: voce, musica, un clip per effetto
const VOCE_START = VOFF, VOCE_DUR = VOCE_DUR_N, PARLATO = [Math.max(0, VOFF - 0.05), f3(VOFF + VOCE_DUR_N + 0.05)];
const DUCK = {version: 1, lanes: [{target: 'volume', points: [
  ...(PARLATO[0] > 0.2 ? [{t: 0, v: 1}, {t: f3(PARLATO[0] - 0.12), v: 1}] : []), {t: Math.max(0, PARLATO[0]), v: 0.25}, {t: PARLATO[1], v: 0.25}, {t: f3(PARLATO[1] + 0.45), v: 1}]}]};
const LIV = {accento: -13, normale: -18, tenue: -24};
// ---- livelli audio, calcolati dalle misure dei file (audio-livelli.mjs) e non scritti a mano.
// MASTER: guadagno unico su voce, musica ed effetti perché il video esca a OBIETTIVO_LUFS. La voce è mono e nel
// video suona su entrambi i canali: in stereo misura circa +3 dB (era la causa dei -11,2 LUFS delle prove v4.5-v4.7).
// Musica (William, 26/11/2026): «Quirky Dog» di Kevin MacLeod (incompetech.com), CC BY 4.0, tempo originale,
// MUSICA_LU_SOTTO_VOCE sotto la voce, un po' più alta dell'anteprima (18). Niente ducking: la voce copre tutto il video.
// Credito obbligatorio nella descrizione del post: vedi ../ore-libere-v0/audio/musica/candidati/LICENZE.md
const OBIETTIVO_LUFS = -14, MUSICA_LU_SOTTO_VOCE = 15;
const VOCE_FILE = 'assets/voce-montata.wav', MUSICA_FILE = 'assets/musica-quirky-dog.wav';
const VOCE_L = misura(path.join(DIR, VOCE_FILE)), MUSICA_L = misura(path.join(DIR, MUSICA_FILE));
const MASTER_DB = OBIETTIVO_LUFS - VOCE_L.stereo, MASTER = 10 ** (MASTER_DB / 20);
const VOCE_VOL = f3(MASTER);
const MUSICA_VOL = f3(10 ** ((OBIETTIVO_LUFS - MUSICA_LU_SOTTO_VOCE - MUSICA_L.stereo) / 20));
console.log(`audio: voce ${VOCE_L.i.toFixed(1)} LUFS (${VOCE_L.canali === 1 ? 'mono' : 'stereo'}, in stereo ${VOCE_L.stereo.toFixed(1)}) · master ${MASTER_DB.toFixed(2)} dB · voce ${VOCE_VOL} · musica ${MUSICA_VOL} (${(OBIETTIVO_LUFS - MUSICA_LU_SOTTO_VOCE)} LUFS)`);
const SFX = [ // [suono, istante, livello, durata massima, nota]
  ['whoosh03', 6.3, 'normale', null, 'uscita verso il calendario'],
  ['fastswish', T.n168 - 0.3, 'tenue', null, 'il calendario si chiude'], ['hud01', T.n168, 'tenue', null, 'la griglia si alza'],
  ['select02', T.ore168 - 0.05, 'tenue', null, 'IN UNA SETTIMANA'],
  ['max003', T.togli, 'tenue', null, 'si accende il lavoro'],
  ...[0, 1, 2, 3, 4].map((d) => ['min003', T.n40 + d * 0.38 + 0.12, 'normale', null, `via il lavoro, giorno ${d + 1}`]),
  ['max006', T.altri, 'tenue', null, 'si accende il sonno'],
  ...[0, 1, 2, 3, 4, 5, 6].map((d) => ['min001', T.n56 + d * 0.32, 'tenue', null, `il sonno affonda, giorno ${d + 1}`]),
  ['sel003', T.tragitto, 'tenue', null, 'tragitto'], ['sel003', T.spesa, 'tenue', null, 'spesa'], ['sel003', T.cena, 'tenue', null, 'cena'], ['sel003', T.casa, 'tenue', null, 'casa'],
  ['revriser', T.n25 - 0.2, 'tenue', 2.6, 'le faccende svaniscono'],
  ['subdrop02', T.n47, 'normale', null, 'restano 47 ore'],
  ['rumble', T.sembrano, 'tenue', null, 'la settimana si inclina'], ['windy', T.quale, 'tenue', null, 'dal mattino alla sera'],
  ['sdlow09', SCURO[0], 'tenue', 3.5, 'scende la sera'],
  ...NOTIF.flatMap((n, i) => [['notif', n.t, 'tenue', null, `notifica ${i + 1}`], ['glass002', n.t + 0.32, 'tenue', null, `ora spezzata ${i + 1}`]]),
  ['bells', T.energia, 'tenue', null, 'energia'],
  ...PIENE.map((c, i) => ['click02', ARRIVI[i], 'tenue', null, `ora piena ${i + 1}: la camera arriva`]),
  ['whoosh03', CAM.zin, 'tenue', null, 'zoom sulla prima ora piena'], 
  ['hud03', T.tocca, 'tenue', null, 'tocca a te'],
  ['typing', T.scrivilo + 0.5, 'tenue', f3(TESTO.length * 0.075 + 0.1), 'scrittura del commento'],
  ['confirm003', tFine, 'normale', null, 'commento inviato'],
];
const corsie = [];   // assegna la corsia più bassa libera (7, 8, ...) a ogni effetto
let audioHTML = '';
// apertura: tempi già nella voce montata (non passano da M)
const SFX_AP = [
  ['ticchettio', 0.0, 'tenue', 2.0, 'il contatore va avanti'],
  ['popup', 0.3, 'tenue', null, '🧐 si sporge verso il contatore'],
  ['riser', camera.da + camera.dur - 1.88 + 0.05, 'normale', null, 'la camera accelera in avanti'],
  ['whip', camera.da + camera.dur * 0.55, 'tenue', null, 'passaggio veloce della camera'],
  ['switch16', 3.12, 'normale', null, '🤨 si accorge che non torna'],
  ['ping', 3.38, 'normale', null, '💡 si accende'],
  ['sparkle', 3.42, 'tenue', null, 'luce della lampadina'],
  ['sorpresapop', 3.4, 'tenue', 0.6, '😮 illuminazione'],
  ['whip', RACC.da, 'tenue', null, 'la camera scende sulla fila'], ['whoosh03', RACC.fine - 0.55, 'tenue', null, 'zoom out sulla fila completa'],
];
[...SFX.map(([k, t0, ...r]) => [k, M(t0), ...r]), ...SFX_AP].sort((a, b) => a[1] - b[1]).forEach(([k, t, liv, dmax, nota], i) => {
  const s = SFXL[k];
  const dur = f3(Math.min(s.dur, dmax ?? s.dur, DURN - t));
  let lane = corsie.findIndex((fine) => fine <= t);
  if (lane < 0) { corsie.push(0); lane = corsie.length - 1; }
  corsie[lane] = t + dur;
  const vol = Math.min(3.98, MASTER * 10 ** ((LIV[liv] - (s.peak ?? -6)) / 20));   // stesso master della voce
  audioHTML += `      <audio id="sfx${String(i).padStart(2, '0')}-${k}" class="clip" src="${s.file}" data-start="${f3(t)}" data-duration="${dur}" data-track-index="${12 + lane}" data-volume="${vol.toFixed(3)}"${dmax ? ' data-fade-out="0.4"' : ''} data-label="${nota}"></audio>\n`;
});

// ================================================================ radice
const host = (id, start, dur, track, kind = 'graphics') => `    <div id="${id}" data-composition-id="${id}" data-composition-src="compositions/${id}.html" data-start="${f3(M(start))}" data-duration="${span(start, start + dur)}" data-track-index="${track}" data-track-kind="${kind}" data-width="${W}" data-height="${H}"></div>`;
const index = `<!doctype html>
<html lang="it">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=${W}, height=${H}" />
    <script src="lib/gsap.min.js"></script>
    <script src="lib/lottie.min.js"></script>
${emoNomi.map((n) => `    <script src="assets/emoji/${n}.js"></script>`).join('\n')}
    <style>
      * { margin: 0; padding: 0; box-sizing: border-box; }
      html, body { margin: 0; width: ${W}px; height: ${H}px; overflow: hidden; background: ${AVORIO}; }
    </style>
  </head>
  <body>
    <div id="root" data-composition-id="main" data-start="0" data-duration="${DURN}" data-width="${W}" data-height="${H}">
${host('fondo', 0, DUR, 0)}
${host('apertura', TIT.start, TIT.dur, 1)}
${host('calendario', CAL.start, CAL.dur, 2)}
${host('griglia', GR.start, GR.dur, 3)}
${host('etichetta', ET.start, ET.dur, 4)}
${host('notifiche', NT.start, NT.dur, 4)}
${host('finale', FI.start, FI.dur, 5)}
${host('emoji', 0, DUR, 6)}
${host('caption', 0, DUR, 7, 'captions')}
${host('grana', 0, DUR, 8)}
      <audio id="voce" class="clip" src="${VOCE_FILE}" data-start="${VOCE_START}" data-duration="${VOCE_DUR}" data-track-index="10" data-volume="${VOCE_VOL}"></audio>
      <audio id="musica" class="clip" src="${MUSICA_FILE}" data-start="0" data-duration="${DURN}" data-track-index="11" data-volume="${MUSICA_VOL}" data-fade-in="0.3" data-fade-out="3"></audio>
${audioHTML}    </div>
    <script>
      const tl = gsap.timeline({ paused: true });
      window.__timelines['main'] = tl;
    </script>
  </body>
</html>`;

fs.mkdirSync(path.join(DIR, 'compositions'), {recursive: true});
for (const f of fs.readdirSync(path.join(DIR, 'compositions'))) fs.unlinkSync(path.join(DIR, 'compositions', f));
const comps = {fondo, grana, apertura, calendario, griglia, etichetta, notifiche, finale, emoji, caption};
for (const [n, c] of Object.entries(comps)) fs.writeFileSync(path.join(DIR, 'compositions', n + '.html'), c);
fs.writeFileSync(path.join(DIR, 'index.html'), index);
fs.writeFileSync(path.join(DIR, 'dati/cue.json'), JSON.stringify({DURN, T, SCURO, SFX, EMO, gruppi: CAP.groups.length,
  scene: {TIT, CAL, GR, ET, NT, FI}, conteggi: {lavoro: nL, sonno: nS, faccende: nF, libere: nO, stanche: 19, spezzate: 13, piene: PIENE.length}}, null, 1));
console.log('ok', Object.keys(comps).length, 'scene', SFX.length, 'effetti su', corsie.length, 'corsie', CAP.groups.length, 'caption');
