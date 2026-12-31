# Studio per Android TV e Google TV

Un'app indipendente dal PC: schermate in Flutter, video con Media3, lo stesso
core Rust di Windows. Il codice in comune con `app/` sta in `comune/`.

Per compilarla, dalla cartella `app_tv/`:

1. `strumenti/core.ps1` compila il core per Android (serve `cargo-ndk`);
2. `strumenti/firma.ps1`, solo la prima volta, crea la chiave di firma fuori
   dal repository. Va conservata: con un'altra chiave l'app non si aggiorna,
   si può solo reinstallare perdendo cronologia e configurazione;
3. `flutter build apk --release --target-platform android-arm,android-arm64`;
4. `adb install -r build/app/outputs/flutter-apk/app-release.apk`.
