# Core: catalogo, sincronizzazione e TV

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

## Canali TV

`tv/m3u.rs` legge le liste, `tv/guida.rs` le guide XMLTV, `tv/mod.rs` scarica e
conserva. Una rilettura mantiene id e preferiti dei canali già noti; un errore
non toglie mai i dati precedenti. Si accettano solo indirizzi http, https, udp e
rtp: una lista esterna non deve poter aprire file del computer. Per le dirette
non vanno attivate le opzioni `reconnect` di FFmpeg: ci pensa il player.

Con `LISTA_TV=percorso cargo test --test tv` si prova una lista vera.

## Trakt e Simkl

- `servizi/`: accesso con codice, invio e lettura; `sincronia.rs`: le regole.
- Le modifiche locali passano da una coda in SQLite, svuotata prima di leggere
  lo stato remoto. Si applicano solo le differenze rispetto alla copia
  precedente, e solo se tutto lo scaricamento è riuscito.
- Avvio, pausa e fine partono solo su azioni vere, mai a intervalli.
- Il refresh token vale una volta sola: un rinnovo alla volta.
- Togliere da Simkl un titolo intero ne cancella la cronologia: si fa solo se al
  momento risulta da vedere e senza episodi visti.
- Oltre il 90% un video è visto; fermarsi tra 80% e 90% si invia come pausa.
- Gli episodi seguono la numerazione TMDB: gli anime numerati diversamente dai
  servizi possono non corrispondere.

## Da ricordare per l'interfaccia

TMDB è gratuito solo per uso non commerciale e richiede logo e dicitura visibili:
"This product uses the TMDB API but is not endorsed or certified by TMDB."

## Test

```bash
cargo test
cargo clippy --all-targets -- -D warnings
```
