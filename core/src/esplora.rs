//! Il catalogo integrato: tutti i titoli di TMDB, e quelli compresi nei
//! servizi di streaming in Italia. Dà le voci nella stessa forma degli addon.

use futures::future::try_join_all;
use serde_json::Value;

use crate::{
    Risultato, Tipo, Titolo, Tmdb,
    stremio::{CatalogoAddon, VoceCanale},
};

/// Il catalogo con tutti i titoli; gli altri sono le piattaforme.
const TUTTI: &str = "tutti";
const PER_PAGINA: u32 = 20;
/// Una richiesta dà cento voci, come le pagine degli addon.
const PAGINE: u32 = 5;
/// Oltre TMDB risponde con un errore.
const ULTIMA: u32 = 500;
/// Con meno votanti, un solo 10 porterebbe uno sconosciuto in cima.
const VOTI_MINIMI: u64 = 50;

struct Piattaforma {
    id: &'static str,
    nome: &'static str,
    /// I suoi numeri su TMDB.
    fornitori: &'static str,
    /// L'unico tipo di titoli che ha, se l'altro manca.
    solo: Option<Tipo>,
}

const fn p(id: &'static str, nome: &'static str, fornitori: &'static str) -> Piattaforma {
    Piattaforma {
        id,
        nome,
        fornitori,
        solo: None,
    }
}

/// Mancano gli aggregatori (Timvision, Sky Go), che ripetono i cataloghi degli
/// altri.
const PIATTAFORME: [Piattaforma; 12] = [
    p("netflix", "Netflix", "8|1796"),
    p("prime", "Prime Video", "119|2100"),
    p("disney", "Disney+", "337"),
    p("hbo", "HBO Max", "1899"),
    p("apple", "Apple TV+", "350"),
    p("paramount", "Paramount+", "531"),
    p("now", "Now", "39"),
    Piattaforma {
        solo: Some(Tipo::Serie),
        ..p("discovery", "Discovery+", "524")
    },
    p("raiplay", "RaiPlay", "222"),
    p("infinity", "Mediaset Infinity", "359"),
    p("crunchyroll", "Crunchyroll", "283"),
    Piattaforma {
        solo: Some(Tipo::Film),
        ..p("mubi", "MUBI", "11")
    },
];

fn piattaforme(tipo: Tipo) -> impl Iterator<Item = &'static Piattaforma> {
    PIATTAFORME
        .iter()
        .filter(move |p| p.solo.is_none_or(|solo| solo == tipo))
}

impl Tmdb {
    pub(crate) async fn cataloghi(&self, tipo: Tipo) -> Risultato<Vec<CatalogoAddon>> {
        let generi: Vec<_> = self
            .generi(tipo)
            .await?
            .iter()
            .map(|g| g.1.clone())
            .collect();
        Ok(std::iter::once((TUTTI, "Tutti i titoli"))
            .chain(piattaforme(tipo).map(|p| (p.id, p.nome)))
            .map(|(id, nome)| CatalogoAddon {
                id: id.into(),
                nome: nome.into(),
                generi: generi.clone(),
            })
            .collect())
    }

    /// Cento voci di un catalogo dalla posizione `salta`, dalle più popolari.
    /// Vuoto alla fine, o se il catalogo o il genere non esistono.
    pub(crate) async fn voci(
        &self,
        tipo: Tipo,
        catalogo: &str,
        genere: Option<&str>,
        anno: Option<u32>,
        salta: u32,
    ) -> Risultato<Vec<VoceCanale>> {
        let prima = salta / PER_PAGINA + 1;
        if prima > ULTIMA {
            return Ok(vec![]);
        }
        let mut query = vec![
            ("include_adult", "false".to_owned()),
            ("sort_by", "popularity.desc".to_owned()),
        ];
        if catalogo != TUTTI {
            let Some(p) = piattaforme(tipo).find(|p| p.id == catalogo) else {
                return Ok(vec![]);
            };
            query.push(("watch_region", "IT".into()));
            query.push(("with_watch_providers", p.fornitori.into()));
            // Compresi nell'abbonamento o gratis, non a noleggio.
            query.push(("with_watch_monetization_types", "flatrate|free|ads".into()));
        }
        let generi = self.generi(tipo).await?;
        if let Some(nome) = genere {
            let Some((id, _)) = generi.iter().find(|g| g.1 == nome) else {
                return Ok(vec![]);
            };
            query.push(("with_genres", id.to_string()));
        }
        if let Some(anno) = anno {
            let campo = match tipo {
                Tipo::Film => "primary_release_year",
                Tipo::Serie => "first_air_date_year",
            };
            query.push((campo, anno.to_string()));
        }
        let percorso = format!("/discover/{}", tipo.tmdb());
        let pagina = async |n: u32| {
            let n = n.to_string();
            let mut query: Vec<_> = query.iter().map(|(k, v)| (*k, v.as_str())).collect();
            query.push(("page", &n));
            self.leggi_titoli(&percorso, &query).await
        };
        // La prima dice quante sono: le altre si chiedono solo se esistono.
        let inizio = pagina(prima).await?;
        let totale = inizio["total_pages"].as_u64().unwrap_or(0);
        let fine = (prima + PAGINE - 1).min(ULTIMA).min(totale as u32);
        let resto = try_join_all((prima + 1..=fine).map(&pagina)).await?;
        Ok(std::iter::once(&inizio)
            .chain(&resto)
            .flat_map(|v| v["results"].as_array().into_iter().flatten())
            .filter_map(|v| voce(v, tipo, generi))
            .collect())
    }
}

fn voce(v: &Value, tipo: Tipo, generi: &[(i64, String)]) -> Option<VoceCanale> {
    let t = Titolo::da_json(v, Some(tipo))?;
    let suoi = v["genre_ids"].as_array().into_iter().flatten();
    Some(VoceCanale {
        id: format!("tmdb:{}", t.tmdb_id),
        nome: Some(t.titolo),
        immagine: t
            .poster
            .map(|p| format!("https://image.tmdb.org/t/p/w342{p}")),
        anno: t.anno.and_then(|a| a.try_into().ok()),
        generi: suoi
            .filter_map(|id| generi.iter().find(|g| Some(g.0) == id.as_i64()))
            .map(|g| g.1.clone())
            .collect(),
        nota: (v["vote_count"].as_u64() >= Some(VOTI_MINIMI)).then_some(t.voto),
    })
}
