use std::{
    num::NonZeroU32,
    time::{Duration, SystemTime},
};

use governor::{DefaultDirectRateLimiter, Quota, RateLimiter};
use reqwest::{
    Client, StatusCode,
    header::{AUTHORIZATION, HeaderMap, HeaderValue, RETRY_AFTER},
};
use serde_json::Value;
use tokio::sync::OnceCell;

use crate::{Errore, Risultato, Sorgente, Tipo, Titolo};

const TENTATIVI: u32 = 4;
const INGLESE: &str = "en-US";
const ATTESA_MASSIMA: Duration = Duration::from_secs(30);

/// Client dell'API v3 di TMDB, con limite di richieste e nuovi tentativi.
pub struct Tmdb {
    http: Client,
    /// Senza token: i file immagine stanno su un altro server.
    immagini: Client,
    base: String,
    lingua: String,
    limite: DefaultDirectRateLimiter,
    /// I generi di film e serie, con il loro numero: non cambiano mai.
    generi: [OnceCell<Vec<(i64, String)>>; 2],
}

impl Tmdb {
    /// `lingua` nel formato di TMDB, per esempio `it-IT`.
    pub fn nuovo(token: &str, lingua: &str) -> Risultato<Self> {
        Self::con_base("https://api.themoviedb.org/3", token, lingua)
    }

    /// Come [`Tmdb::nuovo`], ma verso un altro server: serve ai test.
    pub fn con_base(base: &str, token: &str, lingua: &str) -> Risultato<Self> {
        let token = token.trim();
        if token.is_empty() {
            return Err(Errore::Token);
        }
        let mut auth =
            HeaderValue::from_str(&format!("Bearer {token}")).map_err(|_| Errore::Token)?;
        auth.set_sensitive(true);
        let http = crate::rete::client()
            .default_headers(HeaderMap::from_iter([(AUTHORIZATION, auth)]))
            .user_agent(concat!("studio/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(5))
            .timeout(Duration::from_secs(15))
            .build()?;
        // TMDB tollera circa 40 richieste al secondo: si resta sotto.
        let quota = Quota::per_second(NonZeroU32::new(30).expect("30 non è zero"))
            .allow_burst(NonZeroU32::new(10).expect("10 non è zero"));
        let immagini = crate::rete::client()
            .user_agent(concat!("studio/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(5))
            .timeout(Duration::from_secs(30))
            .build()?;
        Ok(Self {
            http,
            immagini,
            base: base.trim_end_matches('/').to_owned(),
            lingua: lingua.to_owned(),
            limite: RateLimiter::direct(quota),
            generi: Default::default(),
        })
    }

    pub(crate) fn lingua(&self) -> &str {
        &self.lingua
    }

    /// Codice del paese ricavato dalla lingua: `it-IT` → `IT`.
    pub(crate) fn paese(&self) -> &str {
        self.lingua.split_once('-').map_or("IT", |(_, p)| p)
    }

    pub(crate) async fn verifica(&self) -> Risultato<()> {
        self.leggi("/configuration", &[]).await.map(drop)
    }

    pub(crate) async fn scarica_immagine(&self, url: &str) -> Risultato<Vec<u8>> {
        let risposta = self.immagini.get(url).send().await?.error_for_status()?;
        Ok(risposta.bytes().await?.to_vec())
    }

    pub(crate) async fn elenco(&self, sorgente: &Sorgente) -> Risultato<Vec<Titolo>> {
        match sorgente {
            Sorgente::Tendenze => {
                let v = self.leggi_titoli("/trending/all/week", &[]).await?;
                Ok(risultati(&v, None))
            }
            Sorgente::Scopri { tipo, filtri } => {
                let mut query = vec![("include_adult", "false")];
                query.extend(filtri.iter().map(|(k, v)| (k.as_str(), v.as_str())));
                let v = self
                    .leggi_titoli(&format!("/discover/{}", tipo.tmdb()), &query)
                    .await?;
                Ok(risultati(&v, Some(*tipo)))
            }
        }
    }

    pub(crate) async fn cerca(&self, testo: &str) -> Risultato<Vec<Titolo>> {
        let query = [("query", testo), ("include_adult", "false")];
        let v = self.leggi_titoli("/search/multi", &query).await?;
        Ok(risultati(&v, None))
    }

    /// Ricerca di un solo tipo, usata per abbinare i file.
    pub(crate) async fn cerca_tipo(
        &self,
        tipo: Tipo,
        nome: &str,
        anno: Option<i64>,
    ) -> Risultato<Vec<Titolo>> {
        let anno = anno.map(|a| a.to_string());
        let mut query = vec![("query", nome), ("include_adult", "false")];
        if let Some(anno) = &anno {
            query.push(match tipo {
                Tipo::Film => ("year", anno),
                Tipo::Serie => ("first_air_date_year", anno),
            });
        }
        let v = self
            .leggi(&format!("/search/{}", tipo.tmdb()), &query)
            .await?;
        Ok(risultati(&v, Some(tipo)))
    }

    pub(crate) async fn stagione(&self, serie: i64, numero: i64) -> Risultato<Value> {
        self.leggi(&format!("/tv/{serie}/season/{numero}"), &[])
            .await
    }

    /// L'id TMDB di un titolo noto per quello IMDb.
    pub(crate) async fn trova_imdb(&self, tipo: Tipo, imdb: &str) -> Risultato<Option<i64>> {
        // Arriva da un addon: nel percorso solo ciò che è davvero un id.
        let cifre = imdb.strip_prefix("tt").unwrap_or_default();
        if cifre.is_empty() || !cifre.bytes().all(|b| b.is_ascii_digit()) {
            return Ok(None);
        }
        let v = self
            .leggi(&format!("/find/{imdb}"), &[("external_source", "imdb_id")])
            .await;
        match v {
            Ok(v) => Ok(v[format!("{}_results", tipo.tmdb())][0]["id"].as_i64()),
            Err(Errore::NonTrovato) => Ok(None),
            Err(e) => Err(e),
        }
    }

    /// Scheda, cast, identificativi e video in una sola richiesta.
    pub(crate) async fn dettaglio(&self, tipo: Tipo, id: i64) -> Risultato<Value> {
        // Molti trailer esistono solo in inglese o senza lingua.
        let codice = self.lingua.split('-').next().unwrap_or("en");
        let video = format!("{codice},en,null");
        let percorso = format!("/{}/{id}", tipo.tmdb());
        let mut scheda = self
            .leggi(
                &percorso,
                &[
                    (
                        "append_to_response",
                        "credits,external_ids,videos,watch/providers",
                    ),
                    ("include_video_language", &video),
                ],
            )
            .await?;
        if self.illeggibile(&scheda)
            && let Ok(inglese) = self.leggi_in(INGLESE, &percorso, &[]).await
        {
            sostituisci_titolo(&mut scheda, &inglese);
        }
        Ok(scheda)
    }

    /// Come [`Tmdb::leggi`], per un elenco di titoli. Se manca la traduzione
    /// TMDB dà il titolo originale: quando è in un altro alfabeto si usa quello
    /// inglese, che almeno si legge.
    pub(crate) async fn leggi_titoli(
        &self,
        percorso: &str,
        query: &[(&str, &str)],
    ) -> Risultato<Value> {
        let mut v = self.leggi(percorso, query).await?;
        let Some(elenco) = v["results"].as_array_mut() else {
            return Ok(v);
        };
        if !elenco.iter().any(|t| self.illeggibile(t)) {
            return Ok(v);
        }
        // Senza i titoli inglesi l'elenco vale comunque.
        if let Ok(inglese) = self.leggi_in(INGLESE, percorso, query).await {
            for t in elenco.iter_mut().filter(|t| self.illeggibile(t)) {
                let suo = inglese["results"].as_array().and_then(|e| {
                    e.iter()
                        .find(|i| i["id"] == t["id"] && i["media_type"] == t["media_type"])
                });
                if let Some(suo) = suo {
                    sostituisci_titolo(t, suo);
                }
            }
        }
        Ok(v)
    }

    /// Il titolo non è tradotto ed è scritto in un altro alfabeto.
    fn illeggibile(&self, v: &Value) -> bool {
        let lingua = self.lingua.split('-').next();
        v["original_language"]
            .as_str()
            .is_some_and(|l| Some(l) != lingua)
            && [("title", "original_title"), ("name", "original_name")]
                .iter()
                .any(|(t, o)| {
                    v[t].as_str()
                        .is_some_and(|t| v[o] == t && altro_alfabeto(t))
                })
    }

    pub(crate) async fn generi(&self, tipo: Tipo) -> Risultato<&[(i64, String)]> {
        let cella = &self.generi[usize::from(tipo == Tipo::Serie)];
        let letti = cella.get_or_try_init(async || {
            let v = self
                .leggi(&format!("/genre/{}/list", tipo.tmdb()), &[])
                .await?;
            Ok::<_, Errore>(
                v["genres"]
                    .as_array()
                    .into_iter()
                    .flatten()
                    .filter_map(|g| Some((g["id"].as_i64()?, g["name"].as_str()?.to_owned())))
                    .collect(),
            )
        });
        Ok(letti.await?)
    }

    pub(crate) async fn leggi(&self, percorso: &str, query: &[(&str, &str)]) -> Risultato<Value> {
        self.leggi_in(&self.lingua, percorso, query).await
    }

    async fn leggi_in(
        &self,
        lingua: &str,
        percorso: &str,
        query: &[(&str, &str)],
    ) -> Risultato<Value> {
        let url = format!("{}{percorso}", self.base);
        let mut tentativo = 0;
        loop {
            tentativo += 1;
            self.limite.until_ready().await;
            let esito = self
                .http
                .get(&url)
                .query(&[("language", lingua)])
                .query(query)
                .send()
                .await;
            let ultimo = tentativo >= TENTATIVI;
            let attesa = match esito {
                Ok(r) if r.status().is_success() => {
                    return Ok(serde_json::from_slice(&r.bytes().await?)?);
                }
                Ok(r) => {
                    let stato = r.status();
                    let riprovabile =
                        stato == StatusCode::TOO_MANY_REQUESTS || stato.is_server_error();
                    if ultimo || !riprovabile {
                        return Err(match stato {
                            StatusCode::UNAUTHORIZED | StatusCode::FORBIDDEN => Errore::Token,
                            StatusCode::NOT_FOUND => Errore::NonTrovato,
                            altro => Errore::Stato(altro.as_u16()),
                        });
                    }
                    r.headers()
                        .get(RETRY_AFTER)
                        .and_then(|v| v.to_str().ok()?.parse().ok())
                        .map(Duration::from_secs)
                }
                Err(e) if ultimo => return Err(e.into()),
                Err(_) => None,
            };
            let attesa = attesa.unwrap_or_else(|| progressiva(tentativo));
            tokio::time::sleep(attesa.min(ATTESA_MASSIMA)).await;
        }
    }
}

/// 250 ms, 500 ms, 1 s... più fino a 250 ms casuali per non sincronizzare i client.
fn progressiva(tentativo: u32) -> Duration {
    let casuale = SystemTime::now()
        .duration_since(SystemTime::UNIX_EPOCH)
        .map_or(0, |d| d.subsec_nanos() % 250);
    Duration::from_millis(250 * 2u64.pow(tentativo - 1) + u64::from(casuale))
}

/// C'è almeno una lettera che non è latina.
pub(crate) fn altro_alfabeto(testo: &str) -> bool {
    testo
        .chars()
        .any(|c| c.is_alphabetic() && !matches!(c, '\0'..='\u{24f}' | '\u{1e00}'..='\u{1eff}'))
}

/// Il titolo originale resta: serve alla ricerca.
fn sostituisci_titolo(v: &mut Value, inglese: &Value) {
    for campo in ["title", "name"] {
        if v[campo].is_string() && inglese[campo].as_str().is_some_and(|t| !t.is_empty()) {
            v[campo] = inglese[campo].clone();
        }
    }
}

fn risultati(v: &Value, tipo: Option<Tipo>) -> Vec<Titolo> {
    v["results"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|x| Titolo::da_json(x, tipo))
        .collect()
}
