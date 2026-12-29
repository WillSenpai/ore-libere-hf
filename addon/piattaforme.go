package main

// piattaforma è un servizio di streaming con i suoi numeri su TMDB.
type piattaforma struct {
	id, Nome  string
	fornitori string
	solo      string // "movie" o "series" quando l'altro tipo non c'è
}

// I nomi sono quelli del menu Piattaforma di Studio. Mancano gli aggregatori
// (Timvision, Sky Go) che ripetono i cataloghi degli altri.
var piattaforme = []piattaforma{
	{id: "netflix", Nome: "Netflix", fornitori: "8|1796"},
	{id: "prime", Nome: "Prime Video", fornitori: "119|2100"},
	{id: "disney", Nome: "Disney+", fornitori: "337"},
	{id: "hbo", Nome: "HBO Max", fornitori: "1899"},
	{id: "apple", Nome: "Apple TV+", fornitori: "350"},
	{id: "paramount", Nome: "Paramount+", fornitori: "531"},
	{id: "now", Nome: "Now", fornitori: "39"},
	{id: "discovery", Nome: "Discovery+", fornitori: "524", solo: "series"},
	{id: "raiplay", Nome: "RaiPlay", fornitori: "222"},
	{id: "infinity", Nome: "Mediaset Infinity", fornitori: "359"},
	{id: "crunchyroll", Nome: "Crunchyroll", fornitori: "283"},
	{id: "mubi", Nome: "MUBI", fornitori: "11", solo: "movie"},
}

func trovaPiattaforma(id, tipo string) (piattaforma, bool) {
	for _, p := range piattaforme {
		if p.id == id && (p.solo == "" || p.solo == tipo) {
			return p, true
		}
	}
	return piattaforma{}, false
}
