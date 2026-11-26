// Misura di loudness (EBU R128, ffmpeg loudnorm) usata da build.mjs e da verifica-render.mjs.
// Risultati in cache su dati/loudness-cache.json, invalidata da dimensione e data di modifica del file.
import fs from 'node:fs';
import path from 'node:path';
import {spawnSync} from 'node:child_process';
import {fileURLToPath} from 'node:url';

const DIR = path.dirname(fileURLToPath(import.meta.url));
const CACHE = path.join(DIR, 'dati/loudness-cache.json');

function leggiCache() {
  try { return JSON.parse(fs.readFileSync(CACHE, 'utf8')); } catch { return {}; }
}

function ffmpegMisura(file) {
  const r = spawnSync('ffmpeg', ['-hide_banner', '-nostats', '-i', file, '-vn', '-af', 'loudnorm=print_format=json', '-f', 'null', '-'], {encoding: 'utf8', maxBuffer: 64 << 20});
  const m = /\{[^{}]*"input_i"[^{}]*\}/s.exec(r.stderr || '');
  if (!m) throw new Error(`loudness non misurabile: ${file}\n${(r.stderr || '').slice(-400)}`);
  const j = JSON.parse(m[0]);
  const p = spawnSync('ffprobe', ['-v', 'error', '-select_streams', 'a:0', '-show_entries', 'stream=channels', '-of', 'csv=p=0', file], {encoding: 'utf8'});
  return {i: Number(j.input_i), tp: Number(j.input_tp), lra: Number(j.input_lra), canali: Number(String(p.stdout).trim()) || 2};
}

// {i: LUFS integrato, tp: true peak dBTP, lra, canali, stereo: LUFS come suona in stereo}
// Un file mono suonato su entrambi i canali misura circa +3 dB rispetto al mono (BS.1770 somma i canali).
export function misura(file, {cache = true} = {}) {
  const st = fs.statSync(file);
  const chiave = path.relative(DIR, file).replace(/\\/g, '/');
  const c = cache ? leggiCache() : {};
  let m = c[chiave];
  if (!m || m.size !== st.size || m.mtimeMs !== st.mtimeMs) {
    m = {...ffmpegMisura(file), size: st.size, mtimeMs: st.mtimeMs};
    if (cache) { c[chiave] = m; fs.writeFileSync(CACHE, JSON.stringify(c, null, 1) + '\n'); }
  }
  return {...m, stereo: m.canali === 1 ? m.i + 3.01 : m.i};
}
