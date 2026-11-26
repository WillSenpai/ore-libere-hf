// Controllo audio dopo ogni render: loudness integrata e true peak dell'MP4.
// Uso: node verifica-render.mjs [file.mp4]   (senza argomento: il render più recente in renders/)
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

const m = misura(path.resolve(file), {cache: false});
const errori = [];
if (Math.abs(m.i - OBIETTIVO) > TOLLERANZA) errori.push(`loudness ${m.i.toFixed(1)} LUFS fuori da ${OBIETTIVO} ± ${TOLLERANZA}`);
if (m.tp > TP_MAX) errori.push(`true peak ${m.tp.toFixed(2)} dBTP sopra ${TP_MAX}`);
console.log(`${path.basename(file)}: ${m.i.toFixed(1)} LUFS · true peak ${m.tp.toFixed(2)} dBTP · LRA ${m.lra.toFixed(1)} LU · ${m.canali} canali`);
if (errori.length) { console.error('✗ ' + errori.join('; ')); process.exit(1); }
console.log('✓ audio nei limiti');
