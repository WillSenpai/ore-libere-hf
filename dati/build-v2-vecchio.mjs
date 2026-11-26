// Genera index.html e compositions/*.html di «Ore libere» v2 (con voce) a partire da una sola tabella di cue.
// Tempi in secondi di VIDEO: i tempi parola di whisper (audio/voce/parole.json) + 1,5 s di attacco della voce nel master.
// Uso: node build.mjs
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
const DIR = path.dirname(fileURLToPath(import.meta.url));
const W = 1080, H = 1920, DUR = 69.344;
const AVORIO = '#f4efe6', NERO = '#121010', ARANCIO = '#e8743b', NOTTE = '#14131f';
const BX = 120, BW = 768, LW = 660;   // etichette sotto y 840: la zona sicura si restringe a 660 px
const ARANCIO_T = '#d2551d';          // arancio per il testo (contrasto 3,6:1 sull'avorio)                       // zona sicura 9:16: x 120-888
const f3 = (n) => Number(n.toFixed(3));

// ---------------- cue (secondi di video) ----------------
// ancore parola (voce+1,5): «168» 7.98 · «40» 10.04 · «56» 13.81 · «metà strada» 18.37 · «tragitto» 21.90 · «25» 26.73
// «47» 31.15 · «sembrano tante» 31.93 · «la sera» 37.80 · «notifica» 41.32 · «energia» 47.72 · «molte meno» 53.19
// «quante ore piene» (seconda volta) 58.70 · «scrivilo» 62.27
const SCURO = [37.6, 44.4];                      // fondo notte
const GRIGLIA = [6.9, 56.4];
const ETICHETTE = [                              // testo in basso (y 1150-1240), colore secondo il fondo
  [7.2, 10.0, 'ORE IN UNA SETTIMANA'], [10.04, 13.8, '−40 ORE DI LAVORO'], [13.81, 18.3, '−56 ORE DI SONNO'],
  [18.37, 21.8, 'A METÀ STRADA?'], [21.9, 26.6, 'TRAGITTO SPESA CENA CASA', [21.9, 22.56, 23.01, 23.79]],
  [26.73, 30.4, '−25 ORE DI FACCENDE'], [31.15, 34.6, 'SEMBRANO TANTE'],
  [34.8, 37.7, 'QUANDO ARRIVANO?'], [37.8, 39.9, 'LA SERA'], [39.95, 41.2, 'TESTA SPENTA'], [41.32, 44.4, 'NOTIFICHE: ORE PERSE'],
  [46.4, 47.7, 'LE ORE PIENE'], [47.72, 48.4, 'ENERGIA'], [48.43, 50.7, 'NESSUNO CHE TI INTERROMPE'],
  [50.77, 53.1, 'UNA PER UNA'], [53.19, 56.2, 'MOLTE MENO'],
];
const GRANDI = [                                 // blocchi di testo centrali: [inizio, fine, righe[{t, size, colore}], y]
  [0.0, 6.9, [{t: 'QUANTE ORE', s: 110}, {t: 'LIBERE HAI', s: 110}, {t: 'DAVVERO?', s: 140, c: 'o'}], 470],
  [56.5, 58.65, [{t: 'TOCCA', s: 150}, {t: 'A TE', s: 150, c: 'o'}], 500],
  [58.7, 60.7, [{t: 'QUANTE ORE', s: 110}, {t: 'PIENE?', s: 150, c: 'o'}], 500],
  [60.7, 62.2, [{t: 'E COSA', s: 110}, {t: 'CI HAI FATTO?', s: 100, c: 'o'}], 500],
  [62.27, DUR, [{t: 'SCRIVILO', s: 130}, {t: 'NEI COMMENTI', s: 100, c: 'o'}], 480],
  [63.5, DUR, [{t: 'ANCHE SE IL NUMERO', s: 50}, {t: 'TI SEMBRA PICCOLO', s: 50}], 800, LW],
];
const EMOJI = [                                  // [nome, inizio, fine, cx, cy, dimensione]
  ['clessidra', 0.2, 6.9, 504, 1080, 250], ['clessidra', 7.2, 10.0, 800, 385, 170], ['valigetta', 10.04, 13.8, 800, 385, 170],
  ['sonno', 13.81, 18.3, 800, 385, 170], ['pensiero', 18.37, 21.8, 800, 385, 170], ['caffe', 21.9, 23.78, 800, 385, 170],
  ['casa', 23.79, 30.4, 800, 385, 170], ['festa', 31.15, 34.6, 800, 385, 170], ['sbadiglio', 37.8, 41.2, 800, 385, 170],
  ['occhi', 41.32, 44.4, 800, 385, 170], ['sollievo', 46.4, 56.2, 800, 385, 170], ['pensiero', 56.5, 61.0, 504, 1080, 250],
];
const CONT = [[7.0, 7.98, 0, 168], [10.04, 10.8, 168, 128], [13.81, 14.6, 128, 72], [26.73, 27.6, 72, 47]];  // contatore

// Stato di riposo stabile: ogni fromTo con più tween sullo stesso elemento riceve immediateRender:false
// e un tl.set a 0 con i valori «da» del primo tween (evita che l'ultimo fromTo scritto decida lo stato iniziale).
const harden = (str) => {
  const base = new Map(), out = [];
  const split = (o) => o.split(/,\s(?=[A-Za-z]+:)/);
  for (const line of str.split('\n')) {
    const m = line.match(/^(\s*)tl\.fromTo\('([^']+)', \{ ([^}]*) \}, \{ ([^}]*) \}, ([\d.]+)\);$/);
    if (!m) { out.push(line); continue; }
    const [, ind, sel, from, to, at] = m;
    const b = base.get(sel) || new Map();
    for (const kv of split(from)) { const key = kv.split(':')[0].trim(); if (!b.has(key)) b.set(key, kv); }
    base.set(sel, b);
    out.push(`${ind}tl.fromTo('${sel}', { ${from} }, { ${to}, immediateRender: false }, ${at});`);
  }
  const sets = [...base].map(([sel, b]) => `    gsap.set('${sel}', { ${[...b.values()].join(', ')} });`);
  return sets.join('\n') + '\n' + out.join('\n');
};
// Audio separato: voce (profilo voce_ore_libere) e musica su due corsie. Il ducking sta sul clip della musica:
// -12 dB (0.25) mentre parli, attacco 0,12 s, rilascio 0,45 s. Tempi relativi all'inizio del clip (0 s).
const VOCE_START = 1.5, VOCE_DUR = 65.344, PARLATO = [1.45, 65.74];
const DUCK = {version: 1, lanes: [{target: 'volume', points: [
  {t: 0, v: 1}, {t: f3(PARLATO[0] - 0.12), v: 1}, {t: PARLATO[0], v: 0.25}, {t: PARLATO[1], v: 0.25}, {t: f3(PARLATO[1] + 0.45), v: 1}]}]};
const F = (s) => `font-family:'Archivo Black',sans-serif;${s}`;
const fit = (t, want, w = 740) => Math.max(28, Math.min(want, Math.floor(w / (t.length * 0.8))));
const esc = (s) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;');

// ---------------- scena: sfondo ----------------
const fondo = `<template>
  <style>#root{position:absolute;inset:0}#fondo-bg{position:absolute;inset:0;background:${AVORIO}}</style>
  <div id="root" data-composition-id="fondo" data-width="${W}" data-height="${H}">
    <div id="fondo-bg"></div>
  </div>
  <script>
    const tl = gsap.timeline({ paused: true });
    tl.set('#fondo-bg', { backgroundColor: '${AVORIO}' }, 0);
    tl.fromTo('#fondo-bg', { backgroundColor: '${AVORIO}' }, { backgroundColor: '${NOTTE}', duration: 0.5, ease: 'power2.inOut', immediateRender: false }, ${SCURO[0]});
    tl.fromTo('#fondo-bg', { backgroundColor: '${NOTTE}' }, { backgroundColor: '${AVORIO}', duration: 0.7, ease: 'power2.inOut', immediateRender: false }, ${SCURO[1]});
    window.__timelines['fondo'] = tl;
  </script>
</template>`;

// ---------------- scena: griglia delle 168 ore + contatore ----------------
const COL = 14, PASSO = 54, CELLA = 46, GX = BX, GY = 500;
const cat = (i) => (i < 40 ? 'lavoro' : i < 96 ? 'sonno' : i < 121 ? 'faccende' : 'libere');
let celle = '';
for (let i = 0; i < 168; i++) {
  celle += `      <div id="g-c${i}" class="cella" style="left:${GX + (i % COL) * PASSO}px;top:${GY + Math.floor(i / COL) * PASSO}px"></div>\n`;
}
let tw = '';
const T = (s) => f3(s);
for (let i = 0; i < 168; i++) {
  tw += `    tl.fromTo('#g-c${i}', { scale: 0, opacity: 0 }, { scale: 1, opacity: 1, duration: 0.3, ease: 'back.out(1.7)' }, ${T(GRIGLIA[0] + 0.1 + i * 0.008)});\n`;
  const c = cat(i);
  if (c === 'lavoro') {
    const t0 = 10.04 + i * 0.008;
    tw += `    tl.fromTo('#g-c${i}', { backgroundColor: '#d9d2c5' }, { backgroundColor: '#8b8680', duration: 0.2 }, ${T(t0)});\n`;
    tw += `    tl.fromTo('#g-c${i}', { opacity: 1 }, { opacity: 0.2, duration: 0.4 }, ${T(10.9 + i * 0.008)});\n`;
  } else if (c === 'sonno') {
    const t0 = 13.81 + (i - 40) * 0.008;
    tw += `    tl.fromTo('#g-c${i}', { backgroundColor: '#d9d2c5' }, { backgroundColor: '#2c3e74', duration: 0.2 }, ${T(t0)});\n`;
    tw += `    tl.fromTo('#g-c${i}', { opacity: 1 }, { opacity: 0.2, duration: 0.4 }, ${T(14.9 + (i - 40) * 0.008)});\n`;
  } else if (c === 'faccende') {
    const t0 = 26.73 + (i - 96) * 0.012;
    tw += `    tl.fromTo('#g-c${i}', { backgroundColor: '#d9d2c5' }, { backgroundColor: '#b9a27a', duration: 0.2 }, ${T(t0)});\n`;
    tw += `    tl.fromTo('#g-c${i}', { opacity: 1 }, { opacity: 0.2, duration: 0.4 }, ${T(27.7 + (i - 96) * 0.01)});\n`;
  } else {
    const k = i - 121, t0 = 31.15 + k * 0.012;
    tw += `    tl.fromTo('#g-c${i}', { backgroundColor: '#d9d2c5' }, { backgroundColor: '${ARANCIO}', duration: 0.25 }, ${T(t0)});\n`;
    if (k < 24) { // la sera: stanchezza
      tw += `    tl.fromTo('#g-c${i}', { opacity: 1 }, { opacity: 0.22, duration: 0.3 }, ${T(38.45 + k * 0.05)});\n`;
    } else if (k < 35) { // notifiche: tremano e si sgretolano
      const t1 = 41.32 + (k - 24) * 0.05, dx = k % 2 ? 6 : -6;
      let x = 0, y = 0, t = t1;
      for (let s = 0; s < 6; s++) {
        const nx = (s % 2 ? -1 : 1) * dx, ny = (s % 2 ? 1 : -1) * 4;
        tw += `    tl.fromTo('#g-c${i}', { x: ${x}, y: ${y} }, { x: ${nx}, y: ${ny}, duration: 0.07, ease: 'none' }, ${T(t)});\n`;
        x = nx; y = ny; t += 0.07;
      }
      tw += `    tl.fromTo('#g-c${i}', { opacity: 1 }, { opacity: 0.15, duration: 0.5 }, ${T(t1 + 0.4)});\n`;
    } else { // le ore piene: si illuminano
      tw += `    tl.fromTo('#g-c${i}', { scale: 1, boxShadow: '0 0 0px rgba(232,116,59,0)' }, { scale: 1.18, boxShadow: '0 0 22px rgba(232,116,59,0.9)', duration: 0.5, ease: 'power2.out' }, ${T(46.49 + (k - 35) * 0.06)});\n`;
    }
  }
}
const cont = CONT.map(([a, b, v0, v1]) =>
  `    tl.fromTo(prox, { v: ${v0} }, { v: ${v1}, duration: ${f3(b - a)}, ease: 'power2.out', immediateRender: false, onUpdate: () => { cnt.textContent = String(Math.round(prox.v)); } }, ${a});`).join('\n');
const griglia = `<template>
  <style>
    #root{position:absolute;inset:0}
    #g-cells{position:absolute;inset:0}
    .cella{position:absolute;width:${CELLA}px;height:${CELLA}px;border-radius:10px;background:#d9d2c5;opacity:0}
    #g-count{position:absolute;left:${BX}px;top:330px;width:560px;height:160px;${F(`font-size:140px;line-height:160px;color:${NERO}`)}}
  </style>
  <div id="root" data-composition-id="griglia" data-width="${W}" data-height="${H}">
    <div id="g-wrap" class="clip" data-start="${GRIGLIA[0]}" data-duration="${f3(GRIGLIA[1] - GRIGLIA[0])}" style="position:absolute;inset:0">
      <div id="g-count">0</div>
      <div id="g-cells">
${celle}      </div>
    </div>
  </div>
  <script>
    const tl = gsap.timeline({ paused: true });
    const prox = { v: 0 };
    const cnt = document.getElementById('g-count');
${harden(tw)}${cont}
    tl.set('#g-count', { color: '${NERO}' }, 0);
    tl.fromTo('#g-count', { color: '${NERO}' }, { color: '${AVORIO}', duration: 0.4, immediateRender: false }, ${SCURO[0]});
    tl.fromTo('#g-count', { color: '${AVORIO}' }, { color: '${NERO}', duration: 0.5, immediateRender: false }, ${SCURO[1]});
    tl.fromTo('#g-wrap', { opacity: 1 }, { opacity: 0, duration: 0.35, ease: 'power2.in', immediateRender: false }, ${f3(GRIGLIA[1] - 0.4)});
    window.__timelines['griglia'] = tl;
  </script>
</template>`;

// ---------------- scena: testi ----------------
let blocchi = '', tt = '', n = 0;
for (const [a, b, righe, y, bw] of GRANDI) {
  n++;
  let h = '';
  righe.forEach((r, k) => {
    const s = fit(r.t, r.s, (bw || BW) - 28);
    h += `      <div id="t${n}-r${k}" class="riga" style="font-size:${s}px;line-height:${Math.round(s * 1.08)}px;color:${r.c === 'o' ? ARANCIO_T : NERO}">${esc(r.t)}</div>\n`;
    if (a > 0) tt += `    tl.fromTo('#t${n}-r${k}', { opacity: 0, y: 50 }, { opacity: 1, y: 0, duration: 0.35, ease: 'power3.out' }, ${f3(a + k * 0.12)});\n`;
    if (b < DUR - 0.01) tt += `    tl.fromTo('#t${n}-r${k}', { opacity: 1 }, { opacity: 0, duration: 0.2 }, ${f3(b - 0.22)});\n`;
  });
  blocchi += `    <div id="t${n}" class="clip blocco" data-start="${a}" data-duration="${f3(b - a)}" style="top:${y}px${bw ? `;width:${bw}px` : ''}">\n${h}    </div>\n`;
}
let etich = '';
ETICHETTE.forEach(([a, b, t, parole], k) => {
  const s = fit(t, 64, LW - 20), buio = a >= SCURO[0] - 0.01 && b <= SCURO[1] + 0.05;
  const col = buio ? AVORIO : NERO;
  let inner = esc(t);
  if (parole) inner = t.split(' ').map((w, j) => `<span id="e${k}-w${j}" class="pw">${esc(w)}</span>`).join(' ');
  etich += `    <div id="e${k}" class="clip etichetta" data-start="${a}" data-duration="${f3(b - a)}"><span id="e${k}-t" style="font-size:${s}px;color:${col}">${inner}</span></div>
`;
  tt += `    tl.fromTo('#e${k}-t', { opacity: 0, y: 30 }, { opacity: 1, y: 0, duration: 0.25, ease: 'power3.out' }, ${f3(a)});
`;
  if (parole) parole.forEach((tw0, j) => { tt += `    tl.fromTo('#e${k}-w${j}', { opacity: 0.3 }, { opacity: 1, duration: 0.12 }, ${f3(tw0)});
`; });
  tt += `    tl.fromTo('#e${k}-t', { opacity: 1 }, { opacity: 0, duration: 0.15 }, ${f3(Math.max(a + 0.3, b - 0.17))});
`;
});
const testi = `<template>
  <style>
    #root{position:absolute;inset:0}
    .blocco{position:absolute;left:${BX}px;width:${BW}px;text-align:center}
    .riga{${F('text-transform:uppercase;white-space:nowrap')}}
    .etichetta{position:absolute;left:${BX}px;top:1150px;width:${LW}px;height:90px;text-align:left}
    .pw{display:inline-block}
    .etichetta span{display:inline-block;${F('line-height:90px;white-space:nowrap')}}
  </style>
  <div id="root" data-composition-id="testi" data-width="${W}" data-height="${H}">
${blocchi}${etich}  </div>
  <script>
    const tl = gsap.timeline({ paused: true });
${harden(tt)}    window.__timelines['testi'] = tl;
  </script>
</template>`;

// ---------------- scena: emoji (Lottie Telegram, locali) ----------------
let em = '', et = '', ei = '';
EMOJI.forEach(([nome, a, b, cx, cy, s], k) => {
  em += `    <div id="m${k}" class="clip emo" data-start="${a}" data-duration="${f3(b - a)}" style="left:${cx - s / 2}px;top:${cy - s / 2}px;width:${s}px;height:${s}px"><div id="m${k}-i" class="emi"></div></div>\n`;
  et += `    tl.fromTo('#m${k}-i', { scale: 0 }, { scale: 1, duration: 0.4, ease: 'back.out(1.7)' }, ${a});\n`;
  et += `    tl.fromTo('#m${k}-i', { scale: 1 }, { scale: 0, duration: 0.2, ease: 'power2.in' }, ${f3(b - 0.22)});\n`;
  ei += `    mk('m${k}-i', '${nome}');\n`;
});
const emoji = `<template>
  <style>
    #root{position:absolute;inset:0}
    .emo{position:absolute}
    .emi{position:absolute;inset:0}
  </style>
  <div id="root" data-composition-id="emoji" data-width="${W}" data-height="${H}">
${em}  </div>
  <script>
    function mk(id, nome) {
      const a = lottie.loadAnimation({ container: document.getElementById(id), renderer: 'svg', loop: true, autoplay: false, animationData: window.EMO[nome] });
      window.__hfLottie = window.__hfLottie || [];
      window.__hfLottie.push(a);
    }
${ei}    const tl = gsap.timeline({ paused: true });
${harden(et)}    window.__timelines['emoji'] = tl;
  </script>
</template>`;

// ---------------- radice ----------------
const nomi = [...new Set(EMOJI.map((e) => e[0]))];
const host = (id, track) => `    <div id="${id}" data-composition-id="${id}" data-composition-src="compositions/${id}.html" data-start="0" data-duration="${DUR}" data-track-index="${track}" data-track-kind="graphics" data-width="${W}" data-height="${H}"></div>`;
const index = `<!doctype html>
<html lang="it">
  <head>
    <meta charset="UTF-8" />
    <meta name="viewport" content="width=${W}, height=${H}" />
    <script src="lib/gsap.min.js"></script>
    <script src="lib/lottie.min.js"></script>
${nomi.map((n) => `    <script src="assets/emoji/${n}.js"></script>`).join('\n')}
    <style>
      * { margin: 0; padding: 0; box-sizing: border-box; }
      html, body { margin: 0; width: ${W}px; height: ${H}px; overflow: hidden; background: ${AVORIO}; }
    </style>
  </head>
  <body>
    <div id="root" data-composition-id="main" data-start="0" data-duration="${DUR}" data-width="${W}" data-height="${H}">
${host('fondo', 0)}
${host('griglia', 1)}
${host('testi', 2)}
${host('emoji', 3)}
      <audio id="voce" class="clip" src="assets/voce.wav" data-start="${VOCE_START}" data-duration="${VOCE_DUR}" data-track-index="5" data-volume="1"></audio>
      <audio id="musica" class="clip" src="assets/musica.wav" data-start="0" data-duration="${DUR}" data-track-index="6" data-volume="0.5" data-fade-in="0.3" data-fade-out="3" data-automation="${JSON.stringify(DUCK).replace(/"/g, '&quot;')}"></audio>
    </div>
    <script>
      const tl = gsap.timeline({ paused: true });
      window.__timelines['main'] = tl;
    </script>
  </body>
</html>`;

fs.mkdirSync(path.join(DIR, 'compositions'), {recursive: true});
for (const [n, c] of Object.entries({fondo, griglia, testi, emoji})) fs.writeFileSync(path.join(DIR, 'compositions', n + '.html'), c);
fs.writeFileSync(path.join(DIR, 'index.html'), index);
// dati Lottie come script (nessun fetch): window.EMO[nome]
const SRC = path.resolve(DIR, '../ore-libere-v0/remotion/emoji');
for (const n of nomi) fs.writeFileSync(path.join(DIR, 'assets/emoji', n + '.js'), `window.EMO=window.EMO||{};window.EMO['${n}']=${fs.readFileSync(path.join(SRC, n + '.json'), 'utf8')};`);
console.log('ok', ETICHETTE.length, 'etichette', GRANDI.length, 'blocchi', EMOJI.length, 'emoji', nomi.join(','));
fs.writeFileSync(path.join(DIR, 'cue.json'), JSON.stringify({ETICHETTE, GRANDI, EMOJI, CONT, SCURO, GRIGLIA, DUR}));
