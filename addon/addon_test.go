package main

import (
	"encoding/json"
	"fmt"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
)

// finto imita le risposte di TMDB che servono all'addon.
func finto(t *testing.T) (http.Handler, func() []string) {
	var mu sync.Mutex
	var richieste []string
	s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		mu.Lock()
		richieste = append(richieste, r.URL.Path+"?"+r.URL.RawQuery)
		mu.Unlock()
		q := r.URL.Query()
		switch {
		case r.Header.Get("Authorization") != "Bearer buona":
			w.WriteHeader(http.StatusUnauthorized)
		case strings.HasPrefix(r.URL.Path, "/genre/"):
			nome := map[string]string{"it-IT": "Azione", "en-US": "Action"}[q.Get("language")]
			fmt.Fprintf(w, `{"genres":[{"id":28,"name":"%s"},{"id":18,"name":"Dramma"}]}`, nome)
		case r.URL.Path == "/search/person":
			fmt.Fprint(w, `{"results":[{"id":7,"name":"Séan Prova"}]}`)
		case r.URL.Path == "/person/7/movie_credits":
			fmt.Fprint(w, `{"cast":[{"id":900,"title":"Con lui","popularity":1},{"id":901,"title":"Ospite","genre_ids":[10767]}],
				"crew":[{"id":902,"title":"Suo","job":"Director","popularity":5},{"id":903,"title":"Luci","job":"Gaffer"}]}`)
		case q.Get("primary_release_year") == "2021":
			fmt.Fprint(w, `{"total_pages":1,"results":[{"id":50,"title":"Dune","release_date":"2021-09-15"}]}`)
		default: // sette pagine da due titoli
			p := 0
			fmt.Sscan(q.Get("page"), &p)
			if p > 7 {
				fmt.Fprint(w, `{"total_pages":7,"results":[]}`)
				return
			}
			fmt.Fprintf(w, `{"total_pages":7,"results":[{"id":%d,"title":"A%d","name":"S%d","release_date":"1999-01-02","genre_ids":[28],
				"poster_path":"/p.jpg","vote_average":7.25},{"id":%d,"title":"B%d","name":"T%d","genre_ids":[18]}]}`, p*10, p, p, p*10+1, p, p)
		}
	}))
	t.Cleanup(s.Close)
	h := nuovoServer(nuovoTmdb(s.URL, func() string { return "buona" }), func() {})
	return h, func() []string { mu.Lock(); defer mu.Unlock(); return richieste }
}

func chiedi(h http.Handler, percorso string) *httptest.ResponseRecorder {
	r := httptest.NewRequest("GET", "http://127.0.0.1:"+porta+percorso, nil)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, r)
	return w
}

func voci(t *testing.T, h http.Handler, percorso string) []voce {
	t.Helper()
	w := chiedi(h, percorso)
	var c struct{ Metas []voce }
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &c) != nil || c.Metas == nil {
		t.Fatalf("%s: %d %s", percorso, w.Code, w.Body)
	}
	return c.Metas
}

func TestBlocchi(t *testing.T) {
	h, _ := finto(t)
	primo := voci(t, h, "/catalog/movie/tutti.json")
	if len(primo) != 10 || primo[0].ID != "tmdb:10" || primo[9].ID != "tmdb:51" {
		t.Fatalf("primo blocco: %+v", primo)
	}
	v := primo[0]
	if v.Anno != "1999" || v.Voto != "7.2" || v.Generi[0] != "Azione" || !strings.HasSuffix(v.Poster, "/w342/p.jpg") {
		t.Fatalf("voce: %+v", v)
	}
	if primo[1].Anno != "" || primo[1].Poster != "" {
		t.Fatalf("dati mancanti: %+v", primo[1])
	}
	secondo := voci(t, h, "/catalog/movie/tutti/skip=100.json")
	if len(secondo) != 4 || secondo[0].ID != "tmdb:60" {
		t.Fatalf("secondo blocco: %+v", secondo)
	}
	if n := len(voci(t, h, "/catalog/movie/tutti/skip=200.json")); n != 0 {
		t.Fatalf("oltre la fine: %d", n)
	}
	if n := len(voci(t, h, "/catalog/movie/tutti/skip=999900.json")); n != 0 {
		t.Fatalf("oltre il limite di TMDB: %d", n)
	}
	if s := voci(t, h, "/catalog/series/tutti.json"); s[0].Nome != "S1" || s[0].Tipo != "series" {
		t.Fatalf("serie: %+v", s[0])
	}
}

func TestRicerca(t *testing.T) {
	h, richieste := finto(t)
	// Come la codifica Studio: spazi e simboli in percentuale.
	v := voci(t, h, "/catalog/movie/tutti/search=S%C3%A9an%20Prova.json")
	coda := v[len(v)-2:]
	if coda[0].Nome != "Suo" || coda[1].Nome != "Con lui" || len(v) != 12 {
		t.Fatalf("persona: %+v", v)
	}
	if v := voci(t, h, "/catalog/movie/tutti/search=Dune%202021.json"); v[0].ID != "tmdb:50" {
		t.Fatalf("anno: %+v", v[0])
	}
	voci(t, h, "/catalog/movie/tutti/search=Tom%20%26%20Jerry%2FX&skip=100.json")
	if tutte := strings.Join(richieste(), "\n"); !strings.Contains(tutte, "query=Tom+%26+Jerry%2FX") {
		t.Fatal("il testo non arriva intero a TMDB:\n", tutte)
	}
}

func TestGenereInDueLingue(t *testing.T) {
	h, richieste := finto(t)
	for _, nome := range []string{"Azione", "Action"} {
		v := voci(t, h, "/catalog/movie/tutti/genre="+nome+".json")
		if len(v) != 5 || v[0].Generi[0] != nome {
			t.Fatalf("%s: %+v", nome, v)
		}
	}
	if !strings.Contains(strings.Join(richieste(), "\n"), "with_genres=28") {
		t.Fatal("genere non passato a TMDB")
	}
	if n := len(voci(t, h, "/catalog/movie/tutti/genre=Inventato.json")); n != 0 {
		t.Fatalf("genere sconosciuto: %d", n)
	}
}

func TestPiattaforme(t *testing.T) {
	h, richieste := finto(t)
	if p := chiedi(h, "/").Body.String(); !strings.Contains(p, "non ha ancora letto") || !strings.Contains(p, "HBO Max") {
		t.Fatalf("pagina: %s", p)
	}
	if v := voci(t, h, "/catalog/series/hbo/genre=Azione&skip=100.json"); len(v) != 2 {
		t.Fatalf("voci: %+v", v)
	}
	if p := chiedi(h, "/").Body.String(); !strings.Contains(p, "ha letto le liste alle") {
		t.Fatalf("pagina dopo l'uso: %s", p)
	}
	tutte := strings.Join(richieste(), "\n")
	for _, parte := range []string{"with_watch_providers=1899", "watch_region=IT", "with_genres=28", "page=6"} {
		if !strings.Contains(tutte, parte) {
			t.Errorf("manca %s in\n%s", parte, tutte)
		}
	}
	for _, p := range []string{"/catalog/series/mubi.json", "/catalog/movie/discovery.json", "/catalog/movie/hbo/search=x.json"} {
		if w := chiedi(h, p); w.Code != 404 {
			t.Errorf("%s: %d", p, w.Code)
		}
	}
	var m struct {
		Catalogs []struct{ Type, ID, Name string }
	}
	if err := json.Unmarshal(chiedi(h, "/manifest.json").Body.Bytes(), &m); err != nil {
		t.Fatal(err)
	}
	if n := len(m.Catalogs); n != 24 || m.Catalogs[0].Name != "Netflix" || m.Catalogs[11].ID != catalogo {
		t.Fatalf("cataloghi: %d %+v", n, m.Catalogs)
	}
}

func TestChiudeSoloUnAltraVersione(t *testing.T) {
	for v, atteso := range map[string]bool{"1.0.0": true, versione: false} {
		chiuso := false
		s := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			if r.URL.Path == "/chiudi" {
				chiuso = r.Method == "POST" && r.Header.Get("Origin") == "http://"+r.Host
				return
			}
			fmt.Fprintf(w, `{"id":"studio.catalogo","version":"%s"}`, v)
		}))
		if ok := chiudiAltraVersione(s.URL); ok != atteso || chiuso != atteso {
			t.Errorf("%s: %v %v", v, ok, chiuso)
		}
		s.Close()
	}
}

func TestManifestErroriEProtezioni(t *testing.T) {
	h, _ := finto(t)
	if w := chiedi(h, "/manifest.json"); w.Code != 200 || !strings.Contains(w.Body.String(), "Azione") {
		t.Fatalf("manifest: %d %s", w.Code, w.Body)
	}
	for _, p := range []string{"/catalog/tv/tutti.json", "/catalog/movie/altro.json", "/catalog/movie/tutti/skip=-1.json", "/x"} {
		if w := chiedi(h, p); w.Code != 404 {
			t.Errorf("%s: %d", p, w.Code)
		}
	}
	senza := nuovoServer(nuovoTmdb("http://127.0.0.1:1", func() string { return "" }), func() {})
	if w := chiedi(senza, "/catalog/movie/tutti.json"); w.Code != 401 {
		t.Errorf("senza chiave: %d", w.Code)
	}
	if w := chiedi(senza, "/manifest.json"); w.Code != 200 {
		t.Errorf("manifest senza chiave: %d", w.Code)
	}
	if w := chiedi(senza, "/"); !strings.Contains(w.Body.String(), "Manca la chiave") {
		t.Errorf("pagina senza chiave: %s", w.Body)
	}
	altro := httptest.NewRequest("GET", "http://sito.example/manifest.json", nil)
	w := httptest.NewRecorder()
	h.ServeHTTP(w, altro)
	if w.Code != 403 {
		t.Errorf("altro host: %d", w.Code)
	}
	for _, azione := range []string{"/avvio", "/chiudi"} {
		r := httptest.NewRequest("POST", "http://127.0.0.1:"+porta+azione, nil)
		r.Header.Set("Origin", "http://sito.example")
		w := httptest.NewRecorder()
		h.ServeHTTP(w, r)
		if w.Code != 403 {
			t.Errorf("%s da un altro sito: %d", azione, w.Code)
		}
	}
}
