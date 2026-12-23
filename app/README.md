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
