# Prototipo: player desktop

Verifica se i controlli Flutter possono stare sopra mpv con `gpu-next`,
confrontando due strade nella stessa app.

| | `--motore=texture` (predefinito) | `--motore=nativo` |
|---|---|---|
| Dove disegna mpv | texture Flutter (`media_kit`, `vo=libmpv`) | finestra propria (`--wid`, `vo=gpu-next`) |
| Finestre | una | due, con Flutter trasparente sopra |
| Requisiti Linux | nessuno in più | X11 o XWayland, compositor attivo |

## Avvio (Linux)

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev mpv
flutter build linux --release
./build/linux/x64/release/bundle/player_desktop --motore=nativo film.mkv
```

Tasti: spazio (pausa), frecce (±5 s), F (schermo intero), I (metriche).

Altre opzioni:

- `--mpv=chiave=valore`: opzione mpv, ripetibile
- `--rapporto=file.json --dopo=8`: salva le metriche dopo 8 secondi
- senza GPU serve `--mpv=gpu-sw=yes`, altrimenti `gpu-next` non parte

## Risultati

Provato su Ubuntu 24.04, Xvfb, openbox e picom, mpv 0.37, **senza GPU**.

- `gpu-next` funziona sotto a Flutter, con trasparenze corrette.
- L'overlay resta allineato dopo spostamento, ridimensionamento, schermo intero
  e ripristino. Si riallinea in 14-26 ms (misura che include il polling).
- Clic e tastiera arrivano a Flutter; chiudere una finestra chiude l'app.
- Senza compositor il motore nativo si ferma con un messaggio.

## Da verificare su hardware reale

- Uscita HDR, decodifica hardware, 4K e fotogrammi persi: qui non misurabili.
- Trascinamento con il mouse: possibile scia dell'overlay a occhio nudo.
- Più monitor, scaling frazionario, GNOME e KDE su Wayland (via XWayland).
- Windows e macOS: il codice nativo non è ancora scritto.
- mpv 0.42: la versione prevista dal documento, qui non provata.
