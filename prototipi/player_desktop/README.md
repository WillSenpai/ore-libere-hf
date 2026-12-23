# Prototipo: player desktop

Verifica se i controlli Flutter possono stare sopra mpv con `gpu-next`,
confrontando due strade nella stessa app.

| | `--motore=texture` (predefinito) | `--motore=nativo` |
|---|---|---|
| Dove disegna mpv | texture Flutter (`media_kit`, `vo=libmpv`) | finestra propria (`--wid`, `vo=gpu-next`) |
| Finestre | una | due, con Flutter trasparente sopra |
| Requisiti Linux | nessuno in più | X11 o XWayland, compositor attivo |
| Requisiti Windows | nessuno in più | nessuno in più |

## Avvio (Linux)

```bash
sudo apt install clang cmake ninja-build pkg-config libgtk-3-dev libmpv-dev mpv
flutter build linux --release
./build/linux/x64/release/bundle/player_desktop --motore=nativo film.mkv
```

## Avvio (Windows)

Serve Visual Studio con "Sviluppo di applicazioni desktop con C++".

```powershell
flutter build windows --release
.\build\windows\x64\runner\Release\player_desktop.exe --motore=nativo film.mkv
```

In alternativa scarica l'app già compilata dagli artefatti del workflow
"Player desktop (Windows)" su GitHub Actions.

La libmpv di `media_kit` per Windows non contiene `gpu-next`: la compilazione
la sostituisce con mpv 0.42.0 (build shinchiro da SourceForge, hash fissato in
`windows/CMakeLists.txt`).

## Uso

Tasti: spazio (pausa), frecce (±5 s), F (schermo intero), I (metriche).

Altre opzioni:

- `--mpv=chiave=valore`: opzione mpv, ripetibile
- `--rapporto=file.json --dopo=8`: salva le metriche dopo 8 secondi
- senza GPU `gpu-next` non parte, a meno di aggiungere `--mpv=gpu-sw=yes` su
  Linux o `--mpv=gpu-context=d3d11 --mpv=d3d11-warp=yes` su Windows

## Risultati su Windows

Provato con `strumenti/prova_windows.ps1` su Windows Server 2025, mpv 0.42.0,
**senza GPU**, video SDR 720p.

- `gpu-next` (Direct3D 11) si vede sotto a Flutter, con trasparenze corrette e
  uscita a 10 bit (`rgb10a2`).
- Overlay allineato dopo spostamento, schermo intero e ripristino.
- Il focus passa a Flutter; Alt+F4 chiude l'app con codice 0.
- Dopo circa 10 secondi: 0 fotogrammi scartati in nativo, oltre 20 in texture
  (rendering software, valore solo indicativo).

## Risultati su Linux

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
- macOS: il codice nativo non è ancora scritto.
- mpv 0.42 su Linux: provata solo la 0.37 di Ubuntu.
