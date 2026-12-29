package main

import (
	"encoding/json"
	"errors"
	"html/template"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync/atomic"
	"time"
)

const (
	porta    = "7979"
	versione = "1.1.1"
	identita = "studio.catalogo"
	manifest = "http://127.0.0.1:" + porta + "/manifest.json"
	catalogo = "tutti"
)

// Solo questo computer: una pagina web non deve potersi spacciare per l'app.
func soloLocale(h http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.Host != "127.0.0.1:"+porta && r.Host != "localhost:"+porta {
			http.Error(w, "indirizzo non ammesso", http.StatusForbidden)
			return
		}
		h.ServeHTTP(w, r)
	})
}

// comando protegge le azioni della pagina: le altre pagine web non possono
// inviare questa origine.
func comando(azione func() error) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Origin") != "http://"+r.Host {
			http.Error(w, "richiesta non ammessa", http.StatusForbidden)
			return
		}
		if err := azione(); err != nil {
			http.Error(w, err.Error(), http.StatusInternalServerError)
			return
		}
		http.Redirect(w, r, "/", http.StatusSeeOther)
	}
}

func nuovoServer(t *tmdb, chiudi func()) http.Handler {
	mux := http.NewServeMux()
	var ultima atomic.Pointer[time.Time]
	mux.HandleFunc("GET /manifest.json", func(w http.ResponseWriter, r *http.Request) {
		rispondi(w, descrizione(r, t))
	})
	mux.HandleFunc("GET /catalog/", func(w http.ResponseWriter, r *http.Request) {
		richiesta, ok := leggiRichiesta(r.URL.EscapedPath())
		if !ok {
			http.NotFound(w, r)
			return
		}
		voci, err := t.catalogo(r.Context(), richiesta)
		if err != nil {
			stato := http.StatusBadGateway
			if errors.Is(err, errChiave) {
				stato = http.StatusUnauthorized
			}
			http.Error(w, err.Error(), stato)
			return
		}
		adesso := time.Now()
		ultima.Store(&adesso)
		rispondi(w, map[string]any{"metas": voci})
	})
	mux.HandleFunc("GET /{$}", func(w http.ResponseWriter, r *http.Request) {
		var prova pagina
		err := t.leggi(r.Context(), "/discover/movie", url.Values{"language": {lingua}}, &prova)
		w.Header().Set("Content-Type", "text/html; charset=utf-8")
		w.Header().Set("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'self'; frame-ancestors 'none'")
		usato := ""
		if u := ultima.Load(); u != nil {
			usato = u.Format("15:04")
		}
		_ = paginaStato.Execute(w, map[string]any{
			"Piattaforme": piattaforme, "Usato": usato,
			"Indirizzo": manifest, "Errore": err, "SenzaChiave": errors.Is(err, errChiave),
			"Avvio": avvioAttivo(), "AvvioPossibile": avvioPossibile, "Versione": versione,
		})
	})
	mux.HandleFunc("POST /avvio", comando(func() error { return impostaAvvio(!avvioAttivo()) }))
	mux.HandleFunc("POST /chiudi", func(w http.ResponseWriter, r *http.Request) {
		if r.Header.Get("Origin") != "http://"+r.Host {
			http.Error(w, "richiesta non ammessa", http.StatusForbidden)
			return
		}
		_, _ = w.Write([]byte("Studio Catalogo è chiuso."))
		go chiudi()
	})
	return soloLocale(mux)
}

func rispondi(w http.ResponseWriter, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	_ = json.NewEncoder(w).Encode(v)
}

// leggiRichiesta capisce /catalog/{tipo}/{catalogo}[/extra].json, dove
// catalogo è "tutti" o una piattaforma ed extra è per esempio "genre=Azione&skip=100".
func leggiRichiesta(percorso string) (richiesta, bool) {
	resto, ok := strings.CutSuffix(strings.TrimPrefix(percorso, "/catalog/"), ".json")
	pezzi := strings.SplitN(resto, "/", 3)
	if !ok || len(pezzi) < 2 || (pezzi[0] != "movie" && pezzi[0] != "series") {
		return richiesta{}, false
	}
	r := richiesta{tipo: pezzi[0]}
	if pezzi[1] != catalogo {
		p, ok := trovaPiattaforma(pezzi[1], r.tipo)
		if !ok {
			return richiesta{}, false
		}
		r.fornitori = p.fornitori
	}
	if len(pezzi) == 3 {
		extra, err := url.ParseQuery(pezzi[2])
		if err != nil {
			return richiesta{}, false
		}
		r.testo = strings.TrimSpace(extra.Get("search"))
		if r.testo != "" && r.fornitori != "" {
			// TMDB non sa cercare un testo dentro una piattaforma.
			return richiesta{}, false
		}
		r.genere = strings.TrimSpace(extra.Get("genre"))
		if s := extra.Get("skip"); s != "" {
			if r.salta, err = strconv.Atoi(s); err != nil || r.salta < 0 {
				return richiesta{}, false
			}
		}
	}
	return r, true
}

func descrizione(r *http.Request, t *tmdb) map[string]any {
	cataloghi := []map[string]any{}
	for _, tipo := range []string{"movie", "series"} {
		// Senza rete o chiave il manifest vale comunque, senza elenco dei generi.
		nomi := []string{}
		generi, _ := t.generi(r.Context(), richiesta{tipo: tipo}.tmdb(), lingua)
		for _, g := range generi {
			nomi = append(nomi, g.Nome)
		}
		filtri := []map[string]any{
			{"name": "genre", "isRequired": false, "options": nomi},
			{"name": "skip", "isRequired": false},
		}
		// Prima le piattaforme: Studio etichetta un titolo con il primo
		// catalogo in cui lo trova.
		for _, p := range piattaforme {
			if _, ok := trovaPiattaforma(p.id, tipo); ok {
				cataloghi = append(cataloghi, map[string]any{
					"type": tipo, "id": p.id, "name": p.Nome, "extra": filtri,
				})
			}
		}
		cataloghi = append(cataloghi, map[string]any{
			"type": tipo, "id": catalogo, "name": "Tutti i titoli",
			"extra": append([]map[string]any{{"name": "search", "isRequired": false}}, filtri...),
		})
	}
	return map[string]any{
		"id": identita, "version": versione, "name": "Studio Catalogo",
		"description": "Tutti i film e le serie di TMDB, per titolo, attore, regista o piattaforma. Solo schede: nessun video.",
		"resources":   []string{"catalog"}, "types": []string{"movie", "series"},
		"idPrefixes": []string{"tmdb:"}, "catalogs": cataloghi,
	}
}

var paginaStato = template.Must(template.New("").Parse(`<!doctype html><html lang="it"><meta charset="utf-8">
<meta name="viewport" content="width=device-width"><title>Studio Catalogo</title><style>
body{font:17px/1.5 system-ui,sans-serif;background:#12110f;color:#efe6df;max-width:38rem;margin:8vh auto;padding:0 1.5rem}
h1{font-size:1.7rem}code{display:block;background:#2b2622;padding:.8rem 1rem;border-radius:8px;user-select:all;overflow-wrap:anywhere}
button{font:inherit;border:0;border-radius:99px;padding:.55rem 1.3rem;margin:.8rem .5rem 0 0;background:#3a322c;color:inherit;cursor:pointer}
button.p{background:#f9b76b;color:#2a1a06}form{display:inline}.ok{color:#9ed69a}.no{color:#ffb4a5}small{color:#a99d94}</style>
<h1>Studio Catalogo</h1>
{{if .SenzaChiave}}<p class="no">Manca la chiave TMDB. Apri Studio, inseriscila e ricarica questa pagina.</p>
{{else if .Errore}}<p class="no">TMDB non risponde. Controlla la connessione e ricarica.</p>
{{else}}<p class="ok">Attivo e collegato a TMDB.</p>{{end}}
{{if .Usato}}<p class="ok">Studio ha letto le liste alle {{.Usato}}.</p>
{{else}}<p>Studio non ha ancora letto le liste. Se l'addon è già collegato, chiudi e riapri Studio.</p>{{end}}
<p>Piattaforme: {{range $i, $p := .Piattaforme}}{{if $i}}, {{end}}{{$p.Nome}}{{end}}.</p>
<p>In Studio apri <b>Impostazioni</b>, sezione degli addon, e incolla:</p><code id="i">{{.Indirizzo}}</code>
<button class="p" onclick="navigator.clipboard.writeText(document.getElementById('i').textContent).then(()=>this.textContent='Copiato')">Copia</button>
{{if .AvvioPossibile}}<form method="post" action="/avvio"><button>{{if .Avvio}}Non avviare più con Windows{{else}}Avvia insieme a Windows{{end}}</button></form>{{end}}
<form method="post" action="/chiudi"><button>Chiudi l'addon</button></form>
<p><small>Versione {{.Versione}}. Deve restare attivo mentre usi Studio. Dati di TMDB, piattaforme di JustWatch: this product uses the TMDB API but is not endorsed or certified by TMDB.</small></p></html>`))
