// Controllo audio dopo ogni render: loudness integrata e true peak dell'MP4.
// Uso: node verifica-render.mjs [file.mp4]   (senza argomento: il render più recente in renders/)
// Prima tiene in renders/ solo le ultime due versioni delle prove.
// Esce con codice 1 se il video è fuori obiettivo, così un render sbagliato non arriva a William.
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';
import {misura} from './audio-livelli.mjs';

const OBIETTIVO = -14, TOLLERANZA = 1, TP_MAX = -1;
const DIR = path.dirname(fileURLToPath(import.meta.url));

let file = process.argv[2];
if (!file) {
  const R = path.join(DIR, 'renders');
  const mp4 = fs.readdirSync(R).filter((f) => f.endsWith('.mp4')).map((f) => path.join(R, f));
  if (!mp4.length) { console.error('nessun MP4 in renders/'); process.exit(1); }
  file = mp4.sort((a, b) => fs.statSync(b).mtimeMs - fs.statSync(a).mtimeMs)[0];
}

// Prove MP4 (William, 26/11/2026): restano solo le ultime due versioni (prova-vX.Y.mp4 e -web.mp4); la terzultima si elimina.
function pulisciProve() {
  const R = path.join(DIR, 'renders');
  if (!fs.existsSync(R)) return;
  const re = /^prova-v(\d+)\.(\d+)(?:-web)?\.mp4$/;
  const file = fs.readdirSync(R).filter((f) => re.test(f));
  const ver = [...new Set(file.map((f) => { const [, a, b] = re.exec(f); return `${a}.${b}`; }))]
    .sort((x, y) => { const [a1, b1] = x.split('.').map(Number), [a2, b2] = y.split('.').map(Number); return a2 - a1 || b2 - b1; });
  const tenute = new Set(ver.slice(0, 2));
  for (const f of file) {
    const [, a, b] = re.exec(f);
    if (!tenute.has(`${a}.${b}`)) { fs.unlinkSync(path.join(R, f)); console.log(`eliminata la prova vecchia ${f}`); }
  }
}
pulisciProve();

const m = misura(path.resolve(file), {cache: false});
const errori = [];
if (Math.abs(m.i - OBIETTIVO) > TOLLERANZA) errori.push(`loudness ${m.i.toFixed(1)} LUFS fuori da ${OBIETTIVO} ± ${TOLLERANZA}`);
if (m.tp > TP_MAX) errori.push(`true peak ${m.tp.toFixed(2)} dBTP sopra ${TP_MAX}`);
console.log(`${path.basename(file)}: ${m.i.toFixed(1)} LUFS · true peak ${m.tp.toFixed(2)} dBTP · LRA ${m.lra.toFixed(1)} LU · ${m.canali} canali`);
if (errori.length) { console.error('✗ ' + errori.join('; ')); process.exit(1); }
console.log('✓ audio nei limiti');
