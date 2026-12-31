# Studio per Android TV e Google TV

Un'app indipendente dal PC: schermate in Flutter, video con Media3, lo stesso
core Rust di Windows. Il codice in comune con `app/` sta in `comune/`.

Per compilarla, dalla cartella `app_tv/`:

1. `strumenti/core.ps1` compila il core per Android, col motore torrent (serve
   `cargo-ndk`);
2. `strumenti/vpn.ps1` compila il client WireGuard che sta in `vpn/` (scarica Go
   da sé, se manca, senza installarlo);
3. `strumenti/firma.ps1`, solo la prima volta, crea la chiave di firma fuori
   dal repository. Va conservata: con un'altra chiave l'app non si aggiorna,
   si può solo reinstallare perdendo cronologia e configurazione;
4. `flutter build apk --release --target-platform android-arm,android-arm64`;
5. `adb install -r build/app/outputs/flutter-apk/app-release.apk`.

## Torrent e VPN

Un torrent si apre solo con la VPN collegata, e solo se lo si sceglie: il
passaggio automatico tra le sorgenti li salta. La configurazione WireGuard si
manda dal telefono (Impostazioni, «Configura dal telefono»); deve contenere il
DNS e non va usata insieme su un altro dispositivo.

- **Client VPN** (`vpn/main.go`): un programma a parte che offre un proxy HTTP e
  uno SOCKS5 su `127.0.0.1`. Quello già pronto della stessa libreria non va: in
  un'app Android `landlock` e l'ascolto delle rotte sono vietati. Se manca, il
  resto dell'app funziona e i torrent chiedono la VPN.
- **Motore** (`core/src/torrent/`): c'è solo se il core si compila con
  `--features torrent`; Windows usa il suo. Tutto passa dal SOCKS5: niente DHT,
  connessioni in arrivo o tracker UDP. La libreria apre comunque un socket UDP
  per i tracker, che resta inutilizzato. Il file si cancella alla chiusura.
- **Limiti**: il video deve stare sul disco della TV lasciando 500 MB liberi.

Per provare: `cargo test --features torrent` in `core/` (uno sciame finto
controlla che nulla aggiri il proxy) e `flutter test` in questa cartella.
