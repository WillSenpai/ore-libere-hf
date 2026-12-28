# Studio

Media center locale: catalogo TMDB, libreria dei tuoi file video e player mpv.
L'interfaccia è in Flutter, la logica nel core Rust (`../core`).

## Installazione su Windows

1. Su GitHub: **Releases** → ultima versione → `Studio-installa.exe`. Non
   scade e si pubblica da sola quando le prove su `master` passano.
   Per una versione di prova: **Actions → Studio (Windows) → Artifacts**.
2. Eseguilo. Non serve l'amministratore.
   L'app non è firmata: se SmartScreen avvisa, **Ulteriori informazioni →
   Esegui comunque**.
3. Incolla l'"API Read Access Token" di TMDB.
4. **Impostazioni → Aggiungi cartella** e scegli dove tieni film e serie.

Per aggiornare basta rieseguire un installer più recente: dati e punti di
visione, in `%LOCALAPPDATA%\Studio\dati`, restano.

## Nomi dei file

| File | Riconosciuto come |
|---|---|
| `Dune (2021).mkv`, `Dune.2021.2160p.mkv` | film |
| `Dark S01E02.mkv`, `Dark 1x02.mkv` | episodio |
| `Dark/Stagione 1/S01E02.mkv` | episodio, serie dal nome della cartella |

I casi dubbi finiscono in **Libreria → Da abbinare**. I sottotitoli `.srt` e
`.ass` con lo stesso nome del video si caricano da soli.

## Canali TV

Dalla pagina **TV**: **Importa lista** legge un file o un indirizzo M3U,
**Aggiungi canale** ne inserisce uno a mano. Al primo avvio c'è già la lista
**Canali italiani** (`canali/italia.m3u`): se la togli non torna.
Si scarica da `master`: per aggiornarla basta un push.
Il pulsante **Categorie** le crea, rinomina ed elimina.
Con **Seleziona** o dal menu ⋮ si cambia la categoria o si rimuove (ripristinabile
dalle impostazioni); **Esporta** salva i canali in un file M3U.

- Le liste si rileggono ogni giorno, le guide TV ogni 12 ore. Se una lettura
  fallisce restano i canali di prima; l'errore è nelle Impostazioni.
- La guida è un file XMLTV, anche `.gz`: vale quella indicata dalla lista o
  quella scelta in **Impostazioni → Canali TV**. I canali si abbinano per
  `tvg-id`, altrimenti per nome.
- Una volta al giorno Studio prova i canali e raccoglie quelli muti in **Non
  rispondono**; non li toglie da solo. Si ripete da **Impostazioni → Canali TV**.
- **VPN per i canali TV** (Impostazioni): importa un file `.conf` di WireGuard.
  Passano dalla VPN solo i canali che in diretta non rispondono, salvo scelta
  diversa; il resto del PC non cambia. La chiave sta nel Gestore credenziali. Il
  client è [wireproxy](https://github.com/pufferffish/wireproxy) (ISC): per le
  build locali si scarica con
  `strumenti/vpn.ps1 -Cartella build/windows/x64/runner/Release`.
- I canali protetti da DRM vengono scartati: si aprono solo nella loro app.
- L'indirizzo di una lista può contenere le credenziali dell'abbonamento: è
  salvato in chiaro nel database locale, e non compare in schermate o errori.

## Trasmettere alla TV

Dal player, con **Trasmetti alla TV** (Google Cast). I comandi si aprono in basso
a destra e si riducono con la linguetta. **Formato** e **Risoluzione** adattano
film e stream allo schermo, anche togliendo le bande nere: il PC li converte
mentre la TV li riproduce, con la scheda video se può. L'audio diventa stereo.
Le dirette non si possono adattare.

Serve [FFmpeg](https://ffmpeg.org) (GPL): l'installer lo contiene; per le build
locali basta averlo nel `PATH`, oppure si scarica con
`strumenti/ffmpeg.ps1 -Cartella build/windows/x64/runner/Release`.

## Trakt e Simkl

Facoltativi, da **Impostazioni → Trakt e Simkl**: tengono allineati visti, punti
di visione e lista "Da vedere". Basta collegarne uno. Serve un Client ID, gratuito:

| | Dove si crea | Cosa scegliere |
|---|---|---|
| Trakt | <https://app.trakt.tv/settings/apps> (richiede un account GitHub collegato) | redirect URI `http://localhost` |
| Simkl | <https://simkl.com/settings/developer/> | tipo **TV, devices & command line** |

Il Client ID non è segreto e non serve alcun Client Secret. Poi si conferma un
codice sul sito, anche dal telefono. Senza rete le modifiche restano in coda.

## Tasti

| Tasto | Azione |
|---|---|
| Frecce, Invio, Esc | naviga, apri, indietro |
| Ctrl+F / F5 | cerca / aggiorna tutto |
| Spazio | pausa |
| ← → / ↑ ↓ | 10 secondi / volume |
| ← → oppure Pag↑ Pag↓, P | nei canali TV: cambia canale, preferito |
| F, S, A, N, I | schermo intero, sottotitoli, audio, episodio dopo, metriche |

## Sviluppo

Servono Flutter 3.50 e Rust. `flutter build windows` compila anche il core.
Dopo aver cambiato `core/src/api.rs` o i modelli:

```bash
cargo install flutter_rust_bridge_codegen --version 2.13.0 --locked
flutter_rust_bridge_codegen generate
```

`STUDIO_DATI` sposta la cartella dei dati; `TMDB_TOKEN` sostituisce il token
salvato. Un percorso come argomento apre direttamente quel video.

TMDB è gratuito solo per uso non commerciale. La dicitura richiesta è nelle
Impostazioni; se l'app verrà distribuita va aggiunto anche il logo TMDB.

## Aggiornamenti

L'app installata controlla l'ultima release di GitHub e mostra **Aggiorna**.
Per pubblicare: aumentare `version` in `pubspec.yaml` e fare push su `master`.
