use std::collections::BTreeSet;

use serde_json::Value;

use super::{Cliente, Istantanea, Scaricato, cambiato, intero, sospeso};
use crate::{Risultato, Tipo};

/// Nome nei percorsi e nome in /sync/activities.
const TIPI: [(&str, &str); 3] = [
    ("shows", "tv_shows"),
    ("movies", "movies"),
    ("anime", "anime"),
];

impl Cliente {
    /// Una richiesta alla volta, come chiede Simkl. La prima volta scarica
    /// tutto, poi solo le differenze; le rimozioni si ricavano dagli id.
    pub(super) async fn scarica_simkl(
        &self,
        chi: (&str, i64),
        prima: Option<&Value>,
        mut copia: Istantanea,
    ) -> Risultato<Option<Scaricato>> {
        let dopo = self.leggi(chi, "/sync/activities", &[]).await?;
        if !dopo.is_object() {
            return Err(self.imprevisto());
        }
        if !cambiato(prima, &dopo, &["/all"]) {
            return Ok(None);
        }
        let mut sospesi = vec![];
        let mut noti = BTreeSet::new();
        // Senza una data da cui partire si rilegge tutto.
        let da = prima.and_then(|p| p["all"].as_str());
        for (nome, chiave) in TIPI {
            let cambiati = |campi: &[&str]| {
                campi
                    .iter()
                    .any(|c| cambiato(prima, &dopo, &[&format!("/{chiave}/{c}")]))
            };
            if cambiati(&["plantowatch", "watching", "completed", "hold", "dropped"]) {
                let mut query = vec![
                    ("extended", "full_anime_seasons"),
                    ("episode_watched_at", "yes"),
                    ("include_all_episodes", "yes"),
                ];
                query.extend(da.map(|d| ("date_from", d)));
                let v = self
                    .leggi(chi, &format!("/sync/all-items/{nome}"), &query)
                    .await?;
                for voce in self.voci(&v, nome)? {
                    self.registra(voce, nome, &mut copia, &mut noti)?;
                }
            }
            if cambiati(&["playback"]) {
                let nome = if nome == "movies" {
                    "movies"
                } else {
                    "episodes"
                };
                let query: Vec<_> = da.map(|d| ("date_from", d)).into_iter().collect();
                let v = self
                    .leggi(chi, &format!("/sync/playback/{nome}"), &query)
                    .await?;
                sospesi.extend(v.as_array().into_iter().flatten().filter_map(sospeso));
            }
        }
        let rimossi = TIPI.map(|(_, chiave)| format!("/{chiave}/removed_from_list"));
        if prima.is_some() && cambiato(prima, &dopo, &rimossi.each_ref().map(String::as_str)) {
            let v = self
                .leggi(chi, "/sync/all-items", &[("extended", "simkl_ids_only")])
                .await?;
            let mut presenti = BTreeSet::new();
            for (nome, _) in TIPI {
                for voce in self.voci(&v, nome)? {
                    presenti.insert(self.elemento(voce)?);
                }
            }
            copia.visti.retain(|k, _| presenti.contains(&k.0));
            copia.lista.retain(|k| presenti.contains(&k.0));
        }
        Ok(Some(Scaricato {
            segnalibri: dopo,
            istantanea: copia,
            sospesi,
            noti,
        }))
    }

    /// Un elenco vuoto arriva come `null`, `[]` o senza la sua chiave.
    fn voci<'a>(&self, v: &'a Value, nome: &str) -> Risultato<&'a [Value]> {
        match v {
            Value::Null => Ok(&[]),
            Value::Array(a) if a.is_empty() => Ok(&[]),
            Value::Object(o) => match o.get(nome) {
                None | Some(Value::Null) => Ok(&[]),
                Some(Value::Array(a)) => Ok(a),
                Some(_) => Err(self.imprevisto()),
            },
            _ => Err(self.imprevisto()),
        }
    }

    /// Un id illeggibile è un errore: sembrerebbe un titolo rimosso.
    fn elemento(&self, voce: &Value) -> Risultato<i64> {
        ["show", "movie", "anime"]
            .iter()
            .map(|k| &voce[*k]["ids"])
            .chain([&voce["ids"]])
            .find_map(|ids| intero(&ids["simkl"]))
            .ok_or_else(|| self.imprevisto())
    }

    fn registra(
        &self,
        voce: &Value,
        nome: &str,
        copia: &mut Istantanea,
        noti: &mut BTreeSet<(Tipo, i64)>,
    ) -> Risultato<()> {
        let elemento = self.elemento(voce)?;
        copia.visti.retain(|k, _| k.0 != elemento);
        copia.lista.retain(|k| k.0 != elemento);
        let opera = ["show", "movie", "anime"]
            .iter()
            .map(|k| &voce[*k])
            .find(|o| !o.is_null())
            .unwrap_or(&Value::Null);
        let Some(id) = intero(&opera["ids"]["tmdb"]) else {
            return Ok(());
        };
        let film = nome == "movies" || voce["anime_type"] == "movie";
        let tipo = if film { Tipo::Film } else { Tipo::Serie };
        noti.insert((tipo, id));
        if voce["status"] == "plantowatch" {
            copia.lista.insert((elemento, tipo, id));
        }
        if film {
            if voce["status"] == "completed" {
                let il = voce["last_watched_at"].as_str().map(str::to_owned);
                copia.visti.insert((elemento, tipo, id, 0, 0), il);
            }
            return Ok(());
        }
        for s in voce["seasons"].as_array().into_iter().flatten() {
            for e in s["episodes"].as_array().into_iter().flatten() {
                let Some(il) = e["watched_at"].as_str() else {
                    continue;
                };
                // Per gli anime Simkl numera ogni stagione da capo: vale la
                // numerazione TVDB, più vicina a quella di TMDB.
                let numero = |tvdb: &str, propria: &Value| {
                    intero(&e["tvdb"][tvdb]).or_else(|| intero(propria))
                };
                if let (Some(ns), Some(ne)) = (
                    numero("season", &s["number"]),
                    numero("episode", &e["number"]),
                ) {
                    copia
                        .visti
                        .insert((elemento, tipo, id, ns, ne), Some(il.to_owned()));
                }
            }
        }
        Ok(())
    }
}
