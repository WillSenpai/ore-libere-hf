package main

// piattaforma è un servizio di streaming con i suoi numeri su TMDB.
type piattaforma struct {
	id, nome  string
	fornitori string
	solo      string // "movie" o "series" quando l'altro tipo non c'è
}

// I nomi sono quelli del menu Piattaforma di Studio. Mancano gli aggregatori
// (Timvision, Sky Go) che ripetono i cataloghi degli altri.
var piattaforme = []piattaforma{
	{id: "netflix", nome: "Netflix", fornitori: "8|1796"},
	{id: "prime", nome: "Prime Video", fornitori: "119|2100"},
	{id: "disney", nome: "Disney+", fornitori: "337"},
	{id: "hbo", nome: "HBO Max", fornitori: "1899"},
	{id: "apple", nome: "Apple TV+", fornitori: "350"},
	{id: "paramount", nome: "Paramount+", fornitori: "531"},
	{id: "now", nome: "Now", fornitori: "39"},
	{id: "discovery", nome: "Discovery+", fornitori: "524", solo: "series"},
	{id: "raiplay", nome: "RaiPlay", fornitori: "222"},
	{id: "infinity", nome: "Mediaset Infinity", fornitori: "359"},
	{id: "crunchyroll", nome: "Crunchyroll", fornitori: "283"},
	{id: "mubi", nome: "MUBI", fornitori: "11", solo: "movie"},
}

func trovaPiattaforma(id, tipo string) (piattaforma, bool) {
	for _, p := range piattaforme {
		if p.id == id && (p.solo == "" || p.solo == tipo) {
			return p, true
		}
	}
	return piattaforma{}, false
}
