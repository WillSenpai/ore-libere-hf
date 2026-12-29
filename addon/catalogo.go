package main

import (
	"context"
	"fmt"
	"net/url"
	"regexp"
	"slices"
	"strconv"
	"strings"
	"sync"
	"time"
)

const (
	lingua = "it-IT"
	// Studio chiede blocchi da 100 titoli: skip=100, skip=200...
	perBlocco = 100
	immagini  = "https://image.tmdb.org/t/p/"
)

// voce è un titolo nel formato degli addon di Stremio.
type voce struct {
	ID       string   `json:"id"`
	Tipo     string   `json:"type"`
	Nome     string   `json:"name"`
	Poster   string   `json:"poster,omitempty"`
	Sfondo   string   `json:"background,omitempty"`
	Trama    string   `json:"description,omitempty"`
	Anno     string   `json:"releaseInfo,omitempty"`
	Generi   []string `json:"genre,omitempty"`
	GeneriDi []string `json:"genres,omitempty"`
	// Il protocollo ha un solo campo per il voto: qui è quello di TMDB.
	Voto string `json:"imdbRating,omitempty"`
}

type richiesta struct {
	tipo   string // "movie" o "series"
	testo  string
	genere string
	salta  int
	// Numeri TMDB dei servizi a cui limitarsi; vuoto per tutti i titoli.
	fornitori string
}

func (r richiesta) tmdb() string {
	if r.tipo == "series" {
		return "tv"
	}
	return "movie"
}

var annoFinale = regexp.MustCompile(`^(.+?)\s+\(?((?:18|19|20)\d\d)\)?$`)

func (t *tmdb) catalogo(ctx context.Context, r richiesta) ([]voce, error) {
	nomi, id, err := t.leggiGeneri(ctx, r)
	if err != nil {
		return nil, err
	}
	var titoli []titolo
	if r.testo != "" {
		titoli, err = t.cerca(ctx, r)
	} else {
		query := url.Values{
			"language":      {lingua},
			"include_adult": {"false"},
			"sort_by":       {"popularity.desc"},
		}
		if r.fornitori != "" {
			query.Set("watch_region", "IT")
			query.Set("with_watch_providers", r.fornitori)
			// Compresi nell'abbonamento o gratis, non a noleggio.
			query.Set("with_watch_monetization_types", "flatrate|free|ads")
		}
		if r.genere != "" {
			if id == 0 {
				return []voce{}, nil
			}
			query.Set("with_genres", strconv.Itoa(id))
		}
		titoli, err = t.elenco(ctx, "/discover/"+r.tmdb(), query, r.salta/perPagina+1, perBlocco/perPagina)
	}
	if err != nil {
		return nil, err
	}
	voci := make([]voce, 0, len(titoli))
	visti := map[int]bool{}
	for _, x := range titoli {
		fuoriGenere := r.genere != "" && !slices.Contains(x.Generi, id)
		if visti[x.ID] || fuoriGenere || x.Title+x.Name == "" {
			continue
		}
		visti[x.ID] = true
		voci = append(voci, x.voce(r.tipo, nomi))
	}
	return voci, nil
}

// leggiGeneri dà i nomi dei generi e l'id di quello richiesto. I menu di Studio
// mescolano nomi italiani e inglesi: si risponde nella lingua della domanda,
// altrimenti i suoi filtri scarterebbero i titoli.
func (t *tmdb) leggiGeneri(ctx context.Context, r richiesta) (map[int]string, int, error) {
	italiani, err := t.generi(ctx, r.tmdb(), lingua)
	if err != nil {
		return nil, 0, err
	}
	scelti, id := italiani, trovaGenere(italiani, r.genere)
	if r.genere != "" && id == 0 {
		inglesi, err := t.generi(ctx, r.tmdb(), "en-US")
		if err != nil {
			return nil, 0, err
		}
		if id = trovaGenere(inglesi, r.genere); id != 0 {
			scelti = inglesi
		}
	}
	nomi := map[int]string{}
	for _, g := range scelti {
		nomi[g.ID] = g.Nome
	}
	return nomi, id, nil
}

// trovaGenere accetta anche una parte: "Action" sta in "Action & Adventure".
func trovaGenere(generi []genere, nome string) int {
	if nome == "" {
		return 0
	}
	for _, g := range generi {
		if strings.EqualFold(g.Nome, nome) {
			return g.ID
		}
	}
	for _, g := range generi {
		if strings.Contains(strings.ToLower(g.Nome), strings.ToLower(nome)) {
			return g.ID
		}
	}
	return 0
}

// cerca unisce i titoli che contengono il testo e quelli della persona con
// quel nome. "Dune 2021" mette davanti i titoli di quell'anno.
func (t *tmdb) cerca(ctx context.Context, r richiesta) ([]titolo, error) {
	base := url.Values{"language": {lingua}, "include_adult": {"false"}, "query": {r.testo}}
	var delTesto, dellAnno, dellaPersona []titolo
	var errTesto error
	var gruppo sync.WaitGroup
	insieme := func(f func()) {
		gruppo.Add(1)
		go func() { defer gruppo.Done(); f() }()
	}
	insieme(func() {
		delTesto, errTesto = t.elenco(ctx, "/search/"+r.tmdb(), base, r.salta/perPagina+1, perBlocco/perPagina)
	})
	// Anno e persona completano solo il primo blocco: se mancano, pazienza.
	if r.salta == 0 {
		if m := annoFinale.FindStringSubmatch(r.testo); m != nil {
			insieme(func() {
				q := url.Values{"language": {lingua}, "include_adult": {"false"}, "query": {m[1]}}
				campo := "primary_release_year"
				if r.tipo == "series" {
					campo = "first_air_date_year"
				}
				q.Set(campo, m[2])
				dellAnno, _ = t.elenco(ctx, "/search/"+r.tmdb(), q, 1, 1)
			})
		}
		insieme(func() { dellaPersona = t.dellaPersona(ctx, r) })
	}
	gruppo.Wait()
	if errTesto != nil {
		return nil, errTesto
	}
	return slices.Concat(dellAnno, delTesto, dellaPersona), nil
}

// Programmi in cui le persone compaiono come ospiti.
var ospiti = []int{10763, 10767}

// dellaPersona dà i titoli di chi si chiama proprio come il testo cercato.
func (t *tmdb) dellaPersona(ctx context.Context, r richiesta) []titolo {
	if !strings.Contains(r.testo, " ") {
		return nil
	}
	var persone struct {
		Lista []struct {
			ID   int    `json:"id"`
			Nome string `json:"name"`
		} `json:"results"`
	}
	query := url.Values{"language": {lingua}, "include_adult": {"false"}, "query": {r.testo}}
	if t.leggi(ctx, "/search/person", query, &persone) != nil {
		return nil
	}
	for _, p := range persone.Lista {
		if semplice(p.Nome) != semplice(r.testo) {
			continue
		}
		var crediti struct {
			Attore []titolo `json:"cast"`
			Troupe []titolo `json:"crew"`
		}
		percorso := fmt.Sprintf("/person/%d/%s_credits", p.ID, r.tmdb())
		if t.leggi(ctx, percorso, url.Values{"language": {lingua}}, &crediti) != nil {
			return nil
		}
		var titoli []titolo
		for _, x := range crediti.Attore {
			if !slices.ContainsFunc(x.Generi, func(g int) bool { return slices.Contains(ospiti, g) }) {
				titoli = append(titoli, x)
			}
		}
		for _, x := range crediti.Troupe {
			if x.Mestiere == "Director" || x.Mestiere == "Writer" || x.Mestiere == "Creator" {
				titoli = append(titoli, x)
			}
		}
		slices.SortStableFunc(titoli, func(a, b titolo) int {
			if a.Popolarita > b.Popolarita {
				return -1
			}
			if a.Popolarita < b.Popolarita {
				return 1
			}
			return 0
		})
		return titoli
	}
	return nil
}

var accenti = strings.NewReplacer(
	"à", "a", "á", "a", "â", "a", "ä", "a", "ã", "a", "å", "a",
	"è", "e", "é", "e", "ê", "e", "ë", "e", "ì", "i", "í", "i", "î", "i", "ï", "i",
	"ò", "o", "ó", "o", "ô", "o", "ö", "o", "õ", "o", "ø", "o",
	"ù", "u", "ú", "u", "û", "u", "ü", "u", "ñ", "n", "ç", "c",
	"'", "", "’", "", ".", "", "-", " ",
)

func semplice(testo string) string {
	return strings.Join(strings.Fields(accenti.Replace(strings.ToLower(testo))), " ")
}

func (x titolo) voce(tipo string, nomi map[int]string) voce {
	v := voce{ID: fmt.Sprintf("tmdb:%d", x.ID), Tipo: tipo, Nome: x.Title, Trama: x.Trama}
	data := x.Uscita
	if tipo == "series" {
		v.Nome, data = x.Name, x.PrimaTv
	}
	if quando, err := time.Parse(time.DateOnly, data); err == nil {
		v.Anno = strconv.Itoa(quando.Year())
	}
	if x.Locandina != "" {
		v.Poster = immagini + "w342" + x.Locandina
	}
	if x.Sfondo != "" {
		v.Sfondo = immagini + "w1280" + x.Sfondo
	}
	if x.Voto > 0 {
		v.Voto = strconv.FormatFloat(x.Voto, 'f', 1, 64)
	}
	for _, g := range x.Generi {
		if nome := nomi[g]; nome != "" {
			v.Generi = append(v.Generi, nome)
		}
	}
	v.GeneriDi = v.Generi
	return v
}
