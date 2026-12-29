package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"sync"
	"time"
)

var (
	errChiave = errors.New("chiave TMDB assente o rifiutata")
	client    = &http.Client{Timeout: 12 * time.Second}
)

const (
	perPagina     = 20  // titoli in una pagina di TMDB
	ultimaPagina  = 500 // oltre TMDB risponde con un errore
	massimoCopie  = 2000
	durataCopie   = 6 * time.Hour
	tentativi     = 3
	contemporanee = 12
)

type copia struct {
	dati  []byte
	scade time.Time
}

// tmdb legge l'API di TMDB tenendo in memoria le risposte recenti.
type tmdb struct {
	base   string
	chiave func() string
	posti  chan struct{}

	mu    sync.Mutex
	copie map[string]copia
}

func nuovoTmdb(base string, chiave func() string) *tmdb {
	return &tmdb{
		base:   base,
		chiave: chiave,
		posti:  make(chan struct{}, contemporanee),
		copie:  map[string]copia{},
	}
}

func (t *tmdb) leggi(ctx context.Context, percorso string, query url.Values, in any) error {
	indirizzo := percorso + "?" + query.Encode()
	t.mu.Lock()
	c, ok := t.copie[indirizzo]
	t.mu.Unlock()
	if ok && time.Now().Before(c.scade) {
		return json.Unmarshal(c.dati, in)
	}
	dati, err := t.scarica(ctx, indirizzo)
	if err != nil {
		return err
	}
	if err := json.Unmarshal(dati, in); err != nil {
		return fmt.Errorf("risposta di TMDB non leggibile: %w", err)
	}
	t.mu.Lock()
	if len(t.copie) >= massimoCopie {
		clear(t.copie)
	}
	t.copie[indirizzo] = copia{dati, time.Now().Add(durataCopie)}
	t.mu.Unlock()
	return nil
}

func (t *tmdb) scarica(ctx context.Context, indirizzo string) ([]byte, error) {
	chiave := t.chiave()
	if chiave == "" {
		return nil, errChiave
	}
	select {
	case t.posti <- struct{}{}:
		defer func() { <-t.posti }()
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	for n := 1; ; n++ {
		req, err := http.NewRequestWithContext(ctx, http.MethodGet, t.base+indirizzo, nil)
		if err != nil {
			return nil, errors.New("richiesta a TMDB non valida")
		}
		req.Header.Set("Authorization", "Bearer "+chiave)
		req.Header.Set("Accept", "application/json")
		attesa := time.Duration(n) * 400 * time.Millisecond
		res, err := client.Do(req)
		if err == nil {
			dati, errLettura := io.ReadAll(io.LimitReader(res.Body, 8<<20))
			res.Body.Close()
			switch {
			case res.StatusCode == http.StatusOK && errLettura == nil:
				return dati, nil
			case res.StatusCode == http.StatusUnauthorized || res.StatusCode == http.StatusForbidden:
				return nil, errChiave
			case res.StatusCode == http.StatusTooManyRequests:
				if s, e := strconv.Atoi(res.Header.Get("Retry-After")); e == nil && s <= 5 {
					attesa = time.Duration(s) * time.Second
				}
			case res.StatusCode < 500 && errLettura == nil:
				return nil, fmt.Errorf("TMDB ha risposto %d", res.StatusCode)
			}
		}
		if n == tentativi {
			return nil, errors.New("TMDB non raggiungibile")
		}
		select {
		case <-time.After(attesa):
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	}
}

// titolo è un film o una serie come lo descrive TMDB.
type titolo struct {
	ID         int     `json:"id"`
	Title      string  `json:"title"`
	Name       string  `json:"name"`
	Uscita     string  `json:"release_date"`
	PrimaTv    string  `json:"first_air_date"`
	Trama      string  `json:"overview"`
	Locandina  string  `json:"poster_path"`
	Sfondo     string  `json:"backdrop_path"`
	Generi     []int   `json:"genre_ids"`
	Voto       float64 `json:"vote_average"`
	Popolarita float64 `json:"popularity"`
	Mestiere   string  `json:"job"`
}

type pagina struct {
	Titoli []titolo `json:"results"`
	Pagine int      `json:"total_pages"`
	Totale int      `json:"total_results"`
}

// elenco restituisce `quante` pagine a partire da `prima`, in ordine.
func (t *tmdb) elenco(ctx context.Context, percorso string, query url.Values, prima, quante int) ([]titolo, error) {
	leggi := func(n int) (pagina, error) {
		q := url.Values{"page": {strconv.Itoa(n)}}
		for k, v := range query {
			q[k] = v
		}
		var p pagina
		err := t.leggi(ctx, percorso, q, &p)
		return p, err
	}
	if prima > ultimaPagina {
		return nil, nil
	}
	inizio, err := leggi(prima)
	if err != nil {
		return nil, err
	}
	fine := min(prima+quante-1, inizio.Pagine, ultimaPagina)
	resto := make([]pagina, max(fine-prima, 0))
	var gruppo sync.WaitGroup
	for i := range resto {
		gruppo.Add(1)
		go func() {
			defer gruppo.Done()
			// Una pagina persa non deve nascondere le altre.
			resto[i], _ = leggi(prima + 1 + i)
		}()
	}
	gruppo.Wait()
	titoli := inizio.Titoli
	for _, p := range resto {
		titoli = append(titoli, p.Titoli...)
	}
	return titoli, nil
}

type genere struct {
	ID   int    `json:"id"`
	Nome string `json:"name"`
}

func (t *tmdb) generi(ctx context.Context, tipo, lingua string) ([]genere, error) {
	var r struct {
		Generi []genere `json:"genres"`
	}
	err := t.leggi(ctx, "/genre/"+tipo+"/list", url.Values{"language": {lingua}}, &r)
	return r.Generi, err
}
