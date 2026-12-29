// Studio Catalogo: un addon in formato Stremio che porta in Studio la ricerca
// su tutto TMDB. Gira sul computer dell'utente e risponde solo a lui.
package main

import (
	"context"
	"encoding/json"
	"net"
	"net/http"
	"os"
	"slices"
	"strings"
	"time"
)

func main() {
	pagina := "http://127.0.0.1:" + porta + "/"
	silenzioso := slices.Contains(os.Args[1:], opzioneSilenziosa)
	ascolto, err := net.Listen("tcp", "127.0.0.1:"+porta)
	if err != nil && chiudiAltraVersione("http://127.0.0.1:"+porta) {
		for n := 0; err != nil && n < 50; n++ {
			time.Sleep(100 * time.Millisecond)
			ascolto, err = net.Listen("tcp", "127.0.0.1:"+porta)
		}
	}
	if err != nil {
		// Questa versione è già attiva: si mostra la sua pagina.
		if !silenzioso {
			apri(pagina)
		}
		return
	}
	if avvioAttivo() {
		// L'avvio con Windows deve aprire questo file, non quello vecchio.
		_ = impostaAvvio(true)
	}
	base := "https://api.themoviedb.org/3"
	if altra := os.Getenv("STUDIO_TMDB_BASE"); altra != "" {
		base = altra
	}
	server := &http.Server{ReadHeaderTimeout: 5 * time.Second}
	fine := make(chan struct{})
	server.Handler = nuovoServer(nuovoTmdb(base, chiave), func() {
		ctx, annulla := context.WithTimeout(context.Background(), 2*time.Second)
		defer annulla()
		_ = server.Shutdown(ctx)
		close(fine)
	})
	if !silenzioso {
		apri(pagina)
	}
	if server.Serve(ascolto) == http.ErrServerClosed {
		<-fine
	}
}

// chiudiAltraVersione chiude l'addon già attivo, se è di un'altra versione:
// altrimenti chi apre il file nuovo continuerebbe a usare quello vecchio.
func chiudiAltraVersione(indirizzo string) bool {
	locale := &http.Client{Timeout: 15 * time.Second, Transport: &http.Transport{Proxy: nil}}
	res, err := locale.Get(indirizzo + "/manifest.json")
	if err != nil {
		return false
	}
	defer res.Body.Close()
	var m struct{ ID, Version string }
	if json.NewDecoder(res.Body).Decode(&m) != nil || m.ID != identita || m.Version == versione {
		return false
	}
	req, err := http.NewRequest(http.MethodPost, indirizzo+"/chiudi", nil)
	if err != nil {
		return false
	}
	req.Header.Set("Origin", indirizzo)
	fine, err := locale.Do(req)
	if err != nil {
		return false
	}
	fine.Body.Close()
	return fine.StatusCode == http.StatusOK
}

const opzioneSilenziosa = "--silenzioso"

// chiave dà il token TMDB: quello di Studio, letto ogni volta perché può
// cambiare, o la variabile TMDB_TOKEN.
func chiave() string {
	if t := strings.TrimSpace(os.Getenv("TMDB_TOKEN")); t != "" {
		return t
	}
	return strings.TrimSpace(chiaveDiStudio())
}
