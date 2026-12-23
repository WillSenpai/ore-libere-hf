use reqwest::Method;
use serde_json::Value;

use super::{Cliente, Istantanea, Scaricato, cambiato, intero, sospeso};
use crate::{Risultato, Tipo};

impl Cliente {
    pub(super) async fn scarica_trakt(
        &self,
        chi: (&str, i64),
        prima: Option<&Value>,
        mut copia: Istantanea,
    ) -> Risultato<Option<Scaricato>> {
        let dopo = self.leggi(chi, "/sync/last_activities", &[]).await?;
        if !dopo["all"].is_string() {
            return Err(self.imprevisto());
        }
        if !cambiato(prima, &dopo, &["/all"]) {
            return Ok(None);
        }
        if cambiato(prima, &dopo, &["/movies/watched_at"]) {
            let film = self.pagine(chi, "/sync/watched/movies").await?;
            copia.visti.retain(|k, _| k.1 != Tipo::Film);
            for v in &film {
                let ids = &v["movie"]["ids"];
                if let (Some(trakt), Some(id)) = (intero(&ids["trakt"]), intero(&ids["tmdb"])) {
                    let il = v["last_watched_at"].as_str().map(str::to_owned);
                    copia.visti.insert((trakt, Tipo::Film, id, 0, 0), il);
                }
            }
        }
        if cambiato(prima, &dopo, &["/episodes/watched_at"]) {
            let serie = self.pagine(chi, "/sync/watched/shows").await?;
            copia.visti.retain(|k, _| k.1 != Tipo::Serie);
            for v in &serie {
                // Senza episodi la serie sembrerebbe mai vista.
                let stagioni = v["seasons"].as_array().ok_or_else(|| self.imprevisto())?;
                let ids = &v["show"]["ids"];
                let (Some(trakt), Some(id)) = (intero(&ids["trakt"]), intero(&ids["tmdb"])) else {
                    continue;
                };
                // Chi ricomincia una serie azzera ciò che ha visto prima.
                let azzerata = v["reset_at"].as_str();
                for s in stagioni {
                    for e in s["episodes"].as_array().into_iter().flatten() {
                        let (Some(ns), Some(ne)) = (intero(&s["number"]), intero(&e["number"]))
                        else {
                            continue;
                        };
                        let il = e["last_watched_at"].as_str();
                        if azzerata.is_some_and(|a| il.is_some_and(|il| il <= a)) {
                            continue;
                        }
                        copia
                            .visti
                            .insert((trakt, Tipo::Serie, id, ns, ne), il.map(str::to_owned));
                    }
                }
            }
        }
        if cambiato(prima, &dopo, &["/watchlist/updated_at"]) {
            let mut lista = std::collections::BTreeSet::new();
            for (tipo, nome, chiave) in [
                (Tipo::Film, "movies", "movie"),
                (Tipo::Serie, "shows", "show"),
            ] {
                let voci = self
                    .pagine(chi, &format!("/sync/watchlist/{nome}/added/asc"))
                    .await?;
                for v in &voci {
                    let ids = &v[chiave]["ids"];
                    if let (Some(trakt), Some(id)) = (intero(&ids["trakt"]), intero(&ids["tmdb"])) {
                        lista.insert((trakt, tipo, id));
                    }
                }
            }
            copia.lista = lista;
        }
        let mut sospesi = vec![];
        if cambiato(prima, &dopo, &["/movies/paused_at", "/episodes/paused_at"]) {
            let v = self.leggi(chi, "/sync/playback", &[]).await?;
            let v = v.as_array().ok_or_else(|| self.imprevisto())?;
            sospesi = v.iter().filter_map(sospeso).collect();
        }
        let noti = copia
            .visti
            .keys()
            .map(|k| (k.1, k.2))
            .chain(copia.lista.iter().map(|k| (k.1, k.2)))
            .collect();
        Ok(Some(Scaricato {
            segnalibri: dopo,
            istantanea: copia,
            sospesi,
            noti,
        }))
    }

    /// Tutte le pagine di un elenco. Senza intestazioni di paginazione la
    /// prima risposta è già completa; altrimenti si prosegue fino a una pagina
    /// vuota, perché i totali dichiarati possono essere fittizi.
    async fn pagine(&self, chi: (&str, i64), percorso: &str) -> Risultato<Vec<Value>> {
        let mut tutte = vec![];
        for pagina in 1.. {
            let r = self
                .chiama(
                    chi,
                    Method::GET,
                    percorso,
                    &[("page", &pagina.to_string()), ("limit", "250")],
                    None,
                )
                .await?;
            let paginata = r.headers().contains_key("x-pagination-page");
            let Value::Array(voci) = self.corpo(r).await? else {
                return Err(self.imprevisto());
            };
            let finita = !paginata || voci.is_empty();
            tutte.extend(voci);
            if finita {
                break;
            }
        }
        Ok(tutte)
    }
}
