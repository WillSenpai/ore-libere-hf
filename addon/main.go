// Studio Catalogo: un addon in formato Stremio che porta in Studio la ricerca
// su tutto TMDB. Gira sul computer dell'utente e risponde solo a lui.
package main

import (
	"context"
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
	if err != nil {
		// Già attivo: si mostra la sua pagina.
		if !silenzioso {
			apri(pagina)
		}
		return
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

const opzioneSilenziosa = "--silenzioso"

// chiave dà il token TMDB: quello di Studio, letto ogni volta perché può
// cambiare, o la variabile TMDB_TOKEN.
func chiave() string {
	if t := strings.TrimSpace(os.Getenv("TMDB_TOKEN")); t != "" {
		return t
	}
	return strings.TrimSpace(chiaveDiStudio())
}
