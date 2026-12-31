//! Trakt e Simkl: accesso con codice, invio delle modifiche e lettura dello
//! stato remoto. Le regole di sincronizzazione stanno in `sincronia`.

mod simkl;
mod trakt;

use std::{
    collections::{BTreeMap, BTreeSet},
    time::{Duration, Instant},
};

use reqwest::{Client, Method, RequestBuilder, Response, header::RETRY_AFTER};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use tokio::sync::Mutex;

use crate::{Errore, Risultato, Tipo, segreti::Deposito};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum Servizio {
    Trakt,
    Simkl,
}

impl Servizio {
    pub const TUTTI: [Self; 2] = [Self::Trakt, Self::Simkl];

    pub(crate) fn chiave(self) -> &'static str {
        match self {
            Self::Trakt => "trakt",
            Self::Simkl => "simkl",
        }
    }

    pub(crate) fn nome(self) -> &'static str {
        match self {
            Self::Trakt => "Trakt",
            Self::Simkl => "Simkl",
        }
    }
}

/// Codice da inserire sul sito per autorizzare l'app.
#[derive(Debug, Clone, PartialEq)]
pub struct CodiceAccesso {
    pub codice: String,
    pub indirizzo: String,
    pub scade_tra: i64,
}

/// Un film, oppure uno o più episodi della stessa stagione.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub(crate) struct Opera {
    pub tipo: Tipo,
    pub id: i64,
    pub stagione: i64,
    pub episodi: Vec<i64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
pub enum Fase {
    Inizio,
    Pausa,
    Fine,
}

#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub(crate) enum Operazione {
    /// Con la data di visione, se nota.
    Visti(Vec<(Opera, Option<i64>)>),
    NonVisto(Opera),
    Lista {
        voci: Vec<(Tipo, i64)>,
        dentro: bool,
    },
    Riproduzione {
        fase: Fase,
        opera: Opera,
        progresso: f64,
    },
}

/// Elemento del servizio, tipo, id TMDB, stagione, episodio.
pub(crate) type ChiaveVisto = (i64, Tipo, i64, i64, i64);

#[derive(Debug, Clone, Default, PartialEq)]
pub(crate) struct Istantanea {
    pub visti: BTreeMap<ChiaveVisto, Option<String>>,
    pub lista: BTreeSet<(i64, Tipo, i64)>,
}

#[derive(Debug, Clone, PartialEq)]
pub(crate) struct Sospeso {
    pub tipo: Tipo,
    pub id: i64,
    pub stagione: i64,
    pub episodio: i64,
    pub percento: f64,
    pub il: String,
}

#[derive(Debug)]
pub(crate) struct Scaricato {
    pub segnalibri: Value,
    pub istantanea: Istantanea,
    pub sospesi: Vec<Sospeso>,
    /// Titoli presenti sul servizio in qualunque stato.
    pub noti: BTreeSet<(Tipo, i64)>,
}

#[derive(Serialize, Deserialize)]
struct Credenziali {
    access_token: String,
    refresh_token: String,
    scade_il: i64,
}

struct Attesa {
    client_id: String,
    device_code: String,
    intervallo: Duration,
    scadenza: Instant,
}

/// Indirizzi e pause tra le richieste: cambiano solo nei test.
#[derive(Debug, Clone)]
pub struct Indirizzi {
    pub api: String,
    pub accesso: String,
    pub pausa: Duration,
}

impl Indirizzi {
    pub(crate) fn veri(servizio: Servizio) -> Self {
        let (api, accesso) = match servizio {
            Servizio::Trakt => ("https://api.trakt.tv", "https://auth.trakt.tv"),
            Servizio::Simkl => ("https://api.simkl.com", "https://api.simkl.com"),
        };
        Self {
            api: api.into(),
            accesso: accesso.into(),
            // Entrambi accettano una scrittura al secondo.
            pausa: Duration::from_millis(1100),
        }
    }
}

pub(crate) struct Cliente {
    pub servizio: Servizio,
    http: Client,
    indirizzi: Indirizzi,
    deposito: Deposito,
    ultima_scrittura: Mutex<Option<Instant>>,
    attesa: Mutex<Option<Attesa>>,
}

/// Il refresh token vale una volta sola: un rinnovo alla volta in tutto il
/// processo, anche se il catalogo viene riaperto.
static RINNOVO: Mutex<()> = Mutex::const_new(());

/// Da indicare anche quando si registra l'app su Trakt. L'accesso con codice
/// non lo usa, ma il rinnovo del token lo richiede.
const INDIRIZZO_RITORNO: &str = "http://localhost";

const VERSIONE: &str = env!("CARGO_PKG_VERSION");

impl Cliente {
    pub fn nuovo(servizio: Servizio, indirizzi: Indirizzi, deposito: Deposito) -> Risultato<Self> {
        let http = crate::rete::client()
            .user_agent(concat!("studio/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(5))
            // Una cronologia lunga può richiedere tempo.
            .timeout(Duration::from_secs(60))
            .build()?;
        Ok(Self {
            servizio,
            http,
            indirizzi,
            deposito,
            ultima_scrittura: Mutex::new(None),
            attesa: Mutex::new(None),
        })
    }

    /// Chiede un codice e resta pronto per [`Cliente::attendi`].
    pub async fn inizia(&self, client_id: &str) -> Risultato<CodiceAccesso> {
        let r = match self.servizio {
            Servizio::Trakt => self
                .http
                .post(format!("{}/oauth/device/code", self.indirizzi.accesso))
                .json(&json!({ "client_id": client_id })),
            Servizio::Simkl => self
                .http
                .post(format!("{}/oauth2/device", self.indirizzi.accesso))
                .form(&[
                    ("client_id", client_id),
                    ("scope", "media:read media:write"),
                ]),
        };
        let r = self.spedisci(r).await?;
        if matches!(r.status().as_u16(), 400 | 401 | 403 | 404) {
            return Err(Errore::ClientId(self.servizio.nome()));
        }
        let v = self.corpo(r).await?;
        let testo = |k: &str| v[k].as_str().map(str::to_owned);
        let (Some(device_code), Some(codice), Some(indirizzo)) = (
            testo("device_code"),
            testo("user_code"),
            testo("verification_uri_complete")
                .or_else(|| testo("verification_uri"))
                .or_else(|| testo("verification_url")),
        ) else {
            return Err(self.imprevisto());
        };
        // L'indirizzo si apre nel browser: mai uno schema diverso.
        if !indirizzo.starts_with("https://") {
            return Err(self.imprevisto());
        }
        let scade_tra = v["expires_in"].as_i64().unwrap_or(600).clamp(1, 3600);
        *self.attesa.lock().await = Some(Attesa {
            client_id: client_id.to_owned(),
            device_code,
            intervallo: Duration::from_secs(v["interval"].as_u64().unwrap_or(5)),
            scadenza: Instant::now() + Duration::from_secs(scade_tra as u64),
        });
        Ok(CodiceAccesso {
            codice,
            indirizzo,
            scade_tra,
        })
    }

    pub async fn annulla(&self) {
        *self.attesa.lock().await = None;
    }

    /// Attende che l'utente autorizzi l'app. Falso se annullato.
    pub async fn attendi(&self, ora: impl Fn() -> i64) -> Risultato<bool> {
        loop {
            let intervallo = match &*self.attesa.lock().await {
                Some(a) if Instant::now() >= a.scadenza => {
                    return Err(Errore::CodiceScaduto);
                }
                Some(a) => a.intervallo,
                None => return Ok(false),
            };
            tokio::time::sleep(intervallo).await;
            let mut attesa = self.attesa.lock().await;
            let Some(a) = attesa.as_mut() else {
                return Ok(false);
            };
            let r = match self.servizio {
                Servizio::Trakt => self
                    .http
                    .post(format!("{}/oauth/device/token", self.indirizzi.accesso))
                    .json(&json!({ "code": a.device_code, "client_id": a.client_id })),
                Servizio::Simkl => self
                    .http
                    .post(format!("{}/oauth2/token", self.indirizzi.accesso))
                    .form(&[
                        ("grant_type", "urn:ietf:params:oauth:grant-type:device_code"),
                        ("client_id", &a.client_id),
                        ("device_code", &a.device_code),
                    ]),
            };
            // Un'interruzione di rete non annulla il codice.
            let Ok(r) = self.spedisci(r).await else {
                continue;
            };
            let stato = r.status().as_u16();
            if r.status().is_success() {
                let v = self.corpo(r).await?;
                self.conserva(&v, ora())?;
                *attesa = None;
                return Ok(true);
            }
            let v: Value = r.json().await.unwrap_or_default();
            match (self.servizio, stato, v["error"].as_str()) {
                (Servizio::Trakt, 400, _)
                | (Servizio::Simkl, 400, Some("authorization_pending")) => {}
                (_, 429, _) | (_, _, Some("slow_down")) => {
                    a.intervallo += Duration::from_secs(5);
                }
                (_, 500.., _) => {}
                (_, 401 | 403, _) => return Err(Errore::ClientId(self.servizio.nome())),
                (Servizio::Trakt, 418, _) => return Err(Errore::AccessoNegato),
                _ => return Err(Errore::CodiceScaduto),
            }
        }
    }

    fn conserva(&self, v: &Value, ora: i64) -> Risultato<String> {
        let (Some(access), Some(refresh)) =
            (v["access_token"].as_str(), v["refresh_token"].as_str())
        else {
            return Err(self.imprevisto());
        };
        let credenziali = Credenziali {
            access_token: access.to_owned(),
            refresh_token: refresh.to_owned(),
            scade_il: ora + v["expires_in"].as_i64().unwrap_or(7 * 86_400),
        };
        self.deposito.scrivi(
            self.servizio.chiave(),
            &serde_json::to_string(&credenziali)?,
        )?;
        Ok(credenziali.access_token)
    }

    /// Token valido, rinnovato se scaduto o se è proprio `rifiutato`.
    async fn token(&self, client_id: &str, ora: i64, rifiutato: Option<&str>) -> Risultato<String> {
        let _blocco = RINNOVO.lock().await;
        let nome = self.servizio.nome();
        let c: Credenziali = self
            .deposito
            .leggi(self.servizio.chiave())?
            .and_then(|t| serde_json::from_str(&t).ok())
            .ok_or(Errore::AccessoServizio(nome))?;
        if c.scade_il - 300 > ora && rifiutato != Some(c.access_token.as_str()) {
            return Ok(c.access_token);
        }
        let r = match self.servizio {
            Servizio::Trakt => self
                .http
                .post(format!("{}/oauth/token", self.indirizzi.accesso))
                .json(&json!({
                    "grant_type": "refresh_token",
                    "refresh_token": c.refresh_token,
                    "client_id": client_id,
                    "redirect_uri": INDIRIZZO_RITORNO,
                })),
            Servizio::Simkl => self
                .http
                .post(format!("{}/oauth2/token", self.indirizzi.accesso))
                .form(&[
                    ("grant_type", "refresh_token"),
                    ("refresh_token", c.refresh_token.as_str()),
                    ("client_id", client_id),
                ]),
        };
        let r = self.spedisci(r).await?;
        if matches!(r.status().as_u16(), 400 | 401 | 403) {
            return Err(Errore::AccessoServizio(nome));
        }
        self.conserva(&self.corpo(r).await?, ora)
    }

    /// Dimentica il token; prova anche a revocarlo sul servizio.
    pub async fn esci(&self, client_id: &str) -> Risultato<()> {
        self.annulla().await;
        let salvato = self.deposito.leggi(self.servizio.chiave())?;
        self.deposito.elimina(self.servizio.chiave())?;
        let c = salvato.and_then(|t| serde_json::from_str::<Credenziali>(&t).ok());
        if let (Servizio::Trakt, Some(c)) = (self.servizio, c) {
            let r = self
                .http
                .post(format!("{}/oauth/revoke", self.indirizzi.accesso))
                .timeout(Duration::from_secs(5))
                .json(&json!({ "token": c.access_token, "client_id": client_id }));
            let _ = r.send().await;
        }
        Ok(())
    }

    /// Richiesta autenticata; un 401 fa rinnovare il token una volta.
    async fn chiama(
        &self,
        (client_id, ora): (&str, i64),
        metodo: Method,
        percorso: &str,
        query: &[(&str, &str)],
        corpo: Option<&Value>,
    ) -> Risultato<Response> {
        let mut rifiutato: Option<String> = None;
        loop {
            let token = self.token(client_id, ora, rifiutato.as_deref()).await?;
            let mut r = self
                .http
                .request(metodo.clone(), format!("{}{percorso}", self.indirizzi.api))
                .bearer_auth(&token)
                .query(query);
            r = match self.servizio {
                Servizio::Trakt => r
                    .header("Content-Type", "application/json")
                    .header("trakt-api-version", "2")
                    .header("trakt-api-key", client_id),
                Servizio::Simkl => r.query(&[
                    ("client_id", client_id),
                    ("app-name", "studio"),
                    ("app-version", VERSIONE),
                ]),
            };
            if let Some(corpo) = corpo {
                r = r.json(corpo);
                self.attendi_turno().await;
            }
            let r = self.spedisci(r).await?;
            if r.status().as_u16() != 401 {
                return Ok(r);
            }
            if rifiutato.is_some() {
                return Err(Errore::AccessoServizio(self.servizio.nome()));
            }
            rifiutato = Some(token);
        }
    }

    async fn attendi_turno(&self) {
        let mut ultima = self.ultima_scrittura.lock().await;
        if let Some(prima) = *ultima {
            tokio::time::sleep(self.indirizzi.pausa.saturating_sub(prima.elapsed())).await;
        }
        *ultima = Some(Instant::now());
    }

    async fn leggi(
        &self,
        chi: (&str, i64),
        percorso: &str,
        query: &[(&str, &str)],
    ) -> Risultato<Value> {
        let r = self.chiama(chi, Method::GET, percorso, query, None).await?;
        self.corpo(r).await
    }

    /// Invia una modifica. Gli errori definitivi (titolo sconosciuto, lista
    /// piena) sono [`Errore::Rifiutata`]: non serve riprovare.
    pub async fn invia(
        &self,
        chi: (&str, i64),
        operazione: &Operazione,
        titolo: Option<(String, Option<i64>)>,
        iso: impl Fn(i64) -> Risultato<String>,
    ) -> Risultato<()> {
        let Some((percorso, corpo)) = self.richiesta(operazione, titolo, iso)? else {
            return Ok(());
        };
        // Simkl blocca per 20 secondi gli scrobble troppo ravvicinati.
        for tentativo in 0.. {
            let r = self
                .chiama(chi, Method::POST, percorso, &[], Some(&corpo))
                .await?;
            let stato = r.status().as_u16();
            match stato {
                200..300 | 409 => return Ok(()),
                400 if self.servizio == Servizio::Simkl => {
                    let testo = r.text().await.unwrap_or_default();
                    if !testo.contains("RATE_LIMIT") {
                        return Err(Errore::Rifiutata(self.servizio.nome(), stato));
                    }
                    if tentativo == 4 {
                        return Err(Errore::Attendi(self.servizio.nome()));
                    }
                    tokio::time::sleep(self.indirizzi.pausa * 5).await;
                }
                400 | 404 | 412 | 420 | 422 | 426 => {
                    return Err(Errore::Rifiutata(self.servizio.nome(), stato));
                }
                _ => return Err(self.stato(&r)),
            }
        }
        unreachable!()
    }

    fn richiesta(
        &self,
        operazione: &Operazione,
        titolo: Option<(String, Option<i64>)>,
        iso: impl Fn(i64) -> Risultato<String>,
    ) -> Risultato<Option<(&'static str, Value)>> {
        Ok(match operazione {
            Operazione::Visti(voci) => {
                let voci = voci
                    .iter()
                    .map(|(o, il)| Ok((o, Some(il.map(&iso).transpose()?))))
                    .collect::<Risultato<Vec<_>>>()?;
                self.elenco(&voci).map(|c| ("/sync/history", c))
            }
            Operazione::NonVisto(o) => self
                .elenco(&[(o, None)])
                .map(|c| ("/sync/history/remove", c)),
            Operazione::Lista { voci, dentro } => {
                let da_vedere = self.servizio == Servizio::Simkl && *dentro;
                let di = |t: Tipo| -> Vec<Value> {
                    voci.iter()
                        .filter(|(tipo, _)| *tipo == t)
                        .map(|(_, id)| {
                            let mut v = json!({ "ids": { "tmdb": id } });
                            if da_vedere {
                                // Simkl vuole la destinazione su ogni titolo.
                                v["to"] = json!("plantowatch");
                            }
                            v
                        })
                        .collect()
                };
                let corpo = json!({ "movies": di(Tipo::Film), "shows": di(Tipo::Serie) });
                let percorso = match (self.servizio, dentro) {
                    (Servizio::Trakt, true) => "/sync/watchlist",
                    (Servizio::Trakt, false) => "/sync/watchlist/remove",
                    (Servizio::Simkl, true) => "/sync/add-to-list",
                    // Toglie il titolo dall'account, cronologia compresa: chi
                    // chiama deve aver verificato che sia solo da vedere.
                    (Servizio::Simkl, false) => "/sync/history/remove",
                };
                (!voci.is_empty()).then_some((percorso, corpo))
            }
            Operazione::Riproduzione {
                fase,
                opera,
                progresso,
            } => {
                let mut media = json!({ "ids": { "tmdb": opera.id } });
                if let Some((titolo, anno)) = titolo {
                    media["title"] = json!(titolo);
                    if let Some(anno) = anno {
                        media["year"] = json!(anno);
                    }
                }
                let progresso = (progresso * 100.0).round() / 100.0;
                let corpo = match opera.tipo {
                    Tipo::Film => json!({ "movie": media, "progress": progresso }),
                    Tipo::Serie => json!({
                        "show": media,
                        "episode": { "season": opera.stagione, "number": opera.episodi.first() },
                        "progress": progresso,
                    }),
                };
                let percorso = match fase {
                    Fase::Inizio => "/scrobble/start",
                    Fase::Pausa => "/scrobble/pause",
                    Fase::Fine => "/scrobble/stop",
                };
                Some((percorso, corpo))
            }
        })
    }

    /// Film ed episodi nel formato comune ai due servizi. Una serie compare
    /// solo con i suoi episodi: senza, varrebbe per la serie intera.
    /// La data è `None` per le rimozioni, `Some(None)` se sconosciuta.
    fn elenco(&self, voci: &[(&Opera, Option<Option<String>>)]) -> Option<Value> {
        let con_data = |mut v: Value, il: &Option<Option<String>>| {
            match il {
                Some(Some(il)) => v["watched_at"] = json!(il),
                Some(None) if self.servizio == Servizio::Trakt => {
                    v["watched_at"] = json!("unknown");
                }
                _ => {}
            }
            v
        };
        let mut film = vec![];
        let mut serie: BTreeMap<i64, BTreeMap<i64, Vec<Value>>> = BTreeMap::new();
        for (o, il) in voci {
            match o.tipo {
                Tipo::Film => film.push(con_data(json!({ "ids": { "tmdb": o.id } }), il)),
                Tipo::Serie if !o.episodi.is_empty() => serie
                    .entry(o.id)
                    .or_default()
                    .entry(o.stagione)
                    .or_default()
                    .extend(
                        o.episodi
                            .iter()
                            .map(|e| con_data(json!({ "number": e }), il)),
                    ),
                Tipo::Serie => {}
            }
        }
        if film.is_empty() && serie.is_empty() {
            return None;
        }
        let serie: Vec<_> = serie
            .into_iter()
            .map(|(id, stagioni)| {
                let stagioni: Vec<_> = stagioni
                    .into_iter()
                    .map(|(n, e)| json!({ "number": n, "episodes": e }))
                    .collect();
                json!({ "ids": { "tmdb": id }, "seasons": stagioni })
            })
            .collect();
        Some(json!({ "movies": film, "shows": serie }))
    }

    /// Legge ciò che è cambiato dall'ultima volta. Restituisce la nuova copia
    /// solo se tutte le richieste sono riuscite; `None` se non è cambiato nulla.
    pub async fn scarica(
        &self,
        chi: (&str, i64),
        segnalibri: Option<&Value>,
        copia: Istantanea,
    ) -> Risultato<Option<Scaricato>> {
        match self.servizio {
            Servizio::Trakt => self.scarica_trakt(chi, segnalibri, copia).await,
            Servizio::Simkl => self.scarica_simkl(chi, segnalibri, copia).await,
        }
    }

    async fn spedisci(&self, r: RequestBuilder) -> Risultato<Response> {
        r.send()
            .await
            .map_err(|_| Errore::ServizioIrraggiungibile(self.servizio.nome()))
    }

    async fn corpo(&self, r: Response) -> Risultato<Value> {
        if !r.status().is_success() {
            return Err(self.stato(&r));
        }
        let dati = r
            .bytes()
            .await
            .map_err(|_| Errore::ServizioIrraggiungibile(self.servizio.nome()))?;
        serde_json::from_slice(&dati).map_err(|_| self.imprevisto())
    }

    fn stato(&self, r: &Response) -> Errore {
        let nome = self.servizio.nome();
        match r.status().as_u16() {
            403 => Errore::ClientId(nome),
            420 | 429 => Errore::Attendi(nome),
            _ if r.headers().contains_key(RETRY_AFTER) => Errore::Attendi(nome),
            s => Errore::StatoServizio(nome, s),
        }
    }

    fn imprevisto(&self) -> Errore {
        Errore::RispostaServizio(self.servizio.nome())
    }
}

/// Gli id arrivano come numero o come testo.
fn intero(v: &Value) -> Option<i64> {
    v.as_i64().or_else(|| v.as_str()?.parse().ok())
}

fn cambiato(prima: Option<&Value>, dopo: &Value, percorsi: &[&str]) -> bool {
    prima.is_none_or(|p| percorsi.iter().any(|x| p.pointer(x) != dopo.pointer(x)))
}

/// Punti di visione, nello stesso formato per entrambi i servizi.
fn sospeso(v: &Value) -> Option<Sospeso> {
    let film = v["type"] == "movie";
    let opera = ["movie", "show", "anime"]
        .iter()
        .map(|k| &v[*k])
        .find(|o| !o.is_null())?;
    let numero = |a: &str, b: &str| intero(&v["episode"][a]).or_else(|| intero(&v["episode"][b]));
    Some(Sospeso {
        tipo: if film { Tipo::Film } else { Tipo::Serie },
        id: intero(&opera["ids"]["tmdb"])?,
        stagione: if film {
            0
        } else {
            numero("tvdb_season", "season")?
        },
        episodio: if film {
            0
        } else {
            numero("tvdb_number", "number")?
        },
        percento: v["progress"].as_f64()?,
        il: v["paused_at"].as_str()?.to_owned(),
    })
}
