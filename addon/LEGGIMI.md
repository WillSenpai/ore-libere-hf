# Studio Catalogo

Addon in formato Stremio che cerca fra tutti i film e le serie di TMDB, per
titolo, attore o regista, e ha una lista per ogni piattaforma (Netflix, Prime
Video, HBO Max...) con i titoli disponibili in Italia. Dà solo le schede: nessun video.

1. Apri `Studio-catalogo.exe`: si apre la sua pagina nel browser.
2. In Studio: Impostazioni, sezione degli addon, incolla
   `http://127.0.0.1:7979/manifest.json` e premi Aggiungi.
3. Nella pagina, "Avvia insieme a Windows" lo tiene sempre pronto.

Usa la chiave TMDB già salvata da Studio (in alternativa la variabile
`TMDB_TOKEN`), e risponde solo a questo computer.

Perché la pagina Cerca gli passi il testo serve una versione di Studio
successiva alla 1.7.1.

    go test ./...
    GOOS=windows GOARCH=amd64 go build -trimpath -ldflags "-s -w -H windowsgui" -o Studio-catalogo.exe .
