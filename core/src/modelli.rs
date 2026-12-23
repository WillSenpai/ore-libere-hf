use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Tipo {
    Film,
    Serie,
}

impl Tipo {
    pub(crate) fn nome(self) -> &'static str {
        match self {
            Tipo::Film => "film",
            Tipo::Serie => "serie",
        }
    }

    pub(crate) fn da_nome(nome: &str) -> Self {
        if nome == "serie" {
            Tipo::Serie
        } else {
            Tipo::Film
        }
    }

    /// Nome usato nei percorsi e in `media_type` di TMDB.
    pub(crate) fn tmdb(self) -> &'static str {
        match self {
            Tipo::Film => "movie",
            Tipo::Serie => "tv",
        }
    }
}

/// Quanto basta per disegnare una locandina.
#[derive(Debug, Clone, PartialEq)]
pub struct Titolo {
    pub tipo: Tipo,
    pub tmdb_id: i64,
    pub titolo: String,
    pub titolo_originale: String,
    pub anno: Option<i64>,
    pub trama: String,
    pub poster: Option<String>,
    pub sfondo: Option<String>,
    pub voto: f64,
    pub popolarita: f64,
}

impl Titolo {
    /// Legge un elemento di lista o una scheda di TMDB. `tipo` serve quando la
    /// risposta non contiene `media_type`. Persone e contenuti per adulti
    /// restituiscono `None`.
    pub(crate) fn da_json(v: &Value, tipo: Option<Tipo>) -> Option<Self> {
        let tipo = match v["media_type"].as_str() {
            Some("movie") => Tipo::Film,
            Some("tv") => Tipo::Serie,
            Some(_) => return None,
            None => tipo?,
        };
        if v["adult"].as_bool() == Some(true) {
            return None;
        }
        let (titolo, originale, data) = match tipo {
            Tipo::Film => ("title", "original_title", "release_date"),
            Tipo::Serie => ("name", "original_name", "first_air_date"),
        };
        let titolo = testo(&v[titolo])?;
        Some(Self {
            tipo,
            tmdb_id: v["id"].as_i64()?,
            titolo_originale: testo(&v[originale]).unwrap_or_else(|| titolo.clone()),
            titolo,
            anno: v[data].as_str().and_then(|d| d.get(..4)?.parse().ok()),
            trama: testo(&v["overview"]).unwrap_or_default(),
            poster: testo(&v["poster_path"]),
            sfondo: testo(&v["backdrop_path"]),
            voto: v["vote_average"].as_f64().unwrap_or(0.0),
            popolarita: v["popularity"].as_f64().unwrap_or(0.0),
        })
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct Interprete {
    pub nome: String,
    pub personaggio: String,
    pub foto: Option<String>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Stagione {
    pub numero: i64,
    pub nome: String,
    pub episodi: i64,
    pub poster: Option<String>,
}

/// Scheda completa di un titolo.
#[derive(Debug, Clone, PartialEq)]
pub struct Dettaglio {
    pub titolo: Titolo,
    pub slogan: Option<String>,
    pub generi: Vec<String>,
    pub durata_minuti: Option<i64>,
    /// Registi per i film, creatori per le serie.
    pub autori: Vec<String>,
    pub cast: Vec<Interprete>,
    pub stagioni: Vec<Stagione>,
    pub imdb_id: Option<String>,
    pub tvdb_id: Option<i64>,
    /// Identificativo YouTube.
    pub trailer: Option<String>,
}

impl Dettaglio {
    const MAX_CAST: usize = 20;

    pub(crate) fn da_json(v: &Value, tipo: Tipo) -> Option<Self> {
        let autori: Vec<String> = match tipo {
            Tipo::Film => elenco(&v["credits"]["crew"])
                .filter(|p| p["job"] == "Director")
                .filter_map(|p| testo(&p["name"]))
                .collect(),
            Tipo::Serie => nomi(&v["created_by"]),
        };
        let trailer = |ufficiale: bool| {
            elenco(&v["videos"]["results"])
                .find(|x| {
                    x["site"] == "YouTube"
                        && x["type"] == "Trailer"
                        && (!ufficiale || x["official"] == true)
                })
                .and_then(|x| testo(&x["key"]))
        };
        Some(Self {
            titolo: Titolo::da_json(v, Some(tipo))?,
            slogan: testo(&v["tagline"]),
            generi: nomi(&v["genres"]),
            durata_minuti: v["runtime"]
                .as_i64()
                .or_else(|| v["episode_run_time"][0].as_i64())
                .filter(|m| *m > 0),
            autori,
            cast: elenco(&v["credits"]["cast"])
                .take(Self::MAX_CAST)
                .filter_map(|p| {
                    Some(Interprete {
                        nome: testo(&p["name"])?,
                        personaggio: testo(&p["character"]).unwrap_or_default(),
                        foto: testo(&p["profile_path"]),
                    })
                })
                .collect(),
            stagioni: elenco(&v["seasons"])
                .filter_map(|s| {
                    Some(Stagione {
                        numero: s["season_number"].as_i64()?,
                        nome: testo(&s["name"]).unwrap_or_default(),
                        episodi: s["episode_count"].as_i64().unwrap_or(0),
                        poster: testo(&s["poster_path"]),
                    })
                })
                .collect(),
            imdb_id: testo(&v["external_ids"]["imdb_id"]),
            tvdb_id: v["external_ids"]["tvdb_id"].as_i64(),
            trailer: trailer(true).or_else(|| trailer(false)),
        })
    }
}

/// Da dove arrivano i titoli di una riga della Home. Salvata come JSON.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
#[serde(tag = "da", rename_all = "lowercase")]
pub enum Sorgente {
    /// Film e serie più seguiti della settimana.
    Tendenze,
    /// `/discover` di TMDB, con gli stessi nomi dei filtri
    /// (`with_genres`, `vote_count.gte`, `sort_by`...).
    Scopri {
        tipo: Tipo,
        #[serde(default)]
        filtri: BTreeMap<String, String>,
    },
}

#[derive(Debug, Clone, PartialEq)]
pub struct RigaHome {
    pub id: i64,
    pub nome: String,
    pub sorgente: Sorgente,
    pub titoli: Vec<Titolo>,
    /// Vero se va riscaricata: i titoli restano comunque utilizzabili.
    pub scaduta: bool,
}

/// Dimensioni pensate per la UI: caricare `original` esaurisce la RAM sulle TV.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Immagine {
    Poster,
    PosterGrande,
    Sfondo,
    Volto,
}

pub fn url_immagine(percorso: &str, formato: Immagine) -> String {
    let taglia = match formato {
        Immagine::Poster => "w342",
        Immagine::PosterGrande => "w500",
        Immagine::Sfondo => "w1280",
        Immagine::Volto => "w185",
    };
    format!("https://image.tmdb.org/t/p/{taglia}{percorso}")
}

fn testo(v: &Value) -> Option<String> {
    v.as_str()
        .map(str::trim)
        .filter(|s| !s.is_empty())
        .map(str::to_owned)
}

fn elenco(v: &Value) -> impl Iterator<Item = &Value> {
    v.as_array().into_iter().flatten()
}

fn nomi(v: &Value) -> Vec<String> {
    elenco(v).filter_map(|x| testo(&x["name"])).collect()
}
