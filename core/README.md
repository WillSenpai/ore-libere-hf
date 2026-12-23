# Core: catalogo

Metadati di film e serie da TMDB, conservati in SQLite. La Home e le schede
già aperte si leggono anche senza rete.

## Prova da terminale

Serve il token di lettura di TMDB (Impostazioni → API → API Read Access Token).

```bash
export TMDB_TOKEN=...
cargo run --release --bin catalogo -- home
cargo run --release --bin catalogo -- cerca città incantata
cargo run --release --bin catalogo -- film 438631
cargo run --release --bin catalogo -- locale dune   # senza rete
```

In PowerShell: `$env:TMDB_TOKEN = "..."`. Il token non va mai salvato nel repo.

## Come si comporta

| | Durata | Senza rete |
|---|---|---|
| Righe della Home | 24 ore | restano i titoli precedenti |
| Schede complete | 14 giorni | si usa la copia salvata |
| Tutti i dati TMDB | eliminati dopo 170 giorni | i termini TMDB vietano di superare i 6 mesi |

- Al massimo 30 richieste al secondo, con nuovi tentativi su errori 429 e 5xx.
- Le righe della Home sono dati (`Sorgente` in JSON), non codice: si possono
  aggiungere e rimuovere con qualsiasi filtro di `/discover`.
- Cambiare lingua svuota i titoli salvati, non le righe.

## Da ricordare per l'interfaccia

TMDB è gratuito solo per uso non commerciale e richiede logo e dicitura visibili:
"This product uses the TMDB API but is not endorsed or certified by TMDB."

## Test

```bash
cargo test
cargo clippy --all-targets -- -D warnings
```
