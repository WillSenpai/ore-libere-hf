//! Addon di Stremio usati come sorgenti di stream: film, serie e canali TV.
//!
//! Il protocollo è JSON su HTTP puro: ogni addon espone `/manifest.json`,
//! `/catalog/...` e `/stream/{tipo}/{id}.json`. Nessun proxy locale è
//! necessario: gli stream con URL diretto passano al player così come sono.

use std::{
    collections::HashMap,
    sync::LazyLock,
    time::{Duration, Instant},
};

use reqwest::Client;
use serde::de::DeserializeOwned;
use serde_json::Value;
use tokio::sync::Mutex;

use crate::{Errore, Risultato};

/// Un addon Stremio: da dove prendere gli stream e quali tipi sa servire.
///
/// `tipi` usa i nomi del protocollo: "movie", "series", "tv".
#[derive(Debug, Clone)]
pub struct Addon {
    pub id: String,
    pub nome: String,
    /// Base URL senza barra finale, es. "https://toastflix.stremio-italia.eu".
    pub base: String,
    pub tipi: Vec<String>,
}

impl Addon {
    pub fn nuovo(id: &str, nome: &str, base: &str, tipi: &[&str]) -> Self {
        Self {
            id: id.into(),
            nome: nome.into(),
            base: base.trim_end_matches('/').into(),
            tipi: tipi.iter().map(|t| t.to_string()).collect(),
        }
    }

    /// L'addon serve questo tipo di titolo?
    pub fn serve(&self, tipo: &str) -> bool {
        self.tipi.iter().any(|t| t == tipo)
    }

    /// Dà solo stream: i suoi cataloghi non si mostrano e non si interrogano.
    fn solo_stream(&self) -> bool {
        SOLO_STREAM.contains(&self.id.as_str())
    }
}

pub fn toastflix() -> Addon {
    Addon::nuovo(
        "toastflix",
        "ToastFlix",
        "https://toastflix.stremio-italia.eu",
        &["movie", "series"],
    )
}

pub fn tvvoo() -> Addon {
    Addon::nuovo("tvvoo", "TVVoo", "https://tvvoo.stremio-italia.eu", &["tv"])
}

/// Stream di canali TV in diretta.
pub fn streamvix() -> Addon {
    Addon::nuovo(
        "streamvix",
        "StreamViX",
        "https://streamvix.stremio-italia.eu",
        &["tv"],
    )
}

/// Stream di film e serie.
pub fn mammamia() -> Addon {
    Addon::nuovo(
        "mammamia",
        "MammaMia",
        "https://mammamia.stremio-italia.eu",
        &["movie", "series"],
    )
}

/// Altri stream di film e serie.
pub fn easystreams() -> Addon {
    Addon::nuovo(
        "easystreams",
        "EasyStreams",
        "https://easystreams.realbestia.com",
        &["movie", "series"],
    )
}

/// Gli id degli addon inclusi che danno solo stream. Quelli aggiunti
/// dall'utente hanno per id il loro indirizzo e non si confondono con questi.
const SOLO_STREAM: [&str; 3] = ["streamvix", "mammamia", "easystreams"];

/// Gli addon inclusi: punto di partenza, da ampliare in seguito.
///
/// Aggiungerne uno significa solo chiamare [`Addon::nuovo`] con l'URL base;
/// per quelli che richiedono una chiave (es. Torrentio+Debrid) si può
/// tenere la chiave nel [`Deposito`](crate::segreti) e costruire l'addon
/// all'avvio.
pub static CONOSCIUTI: LazyLock<Vec<Addon>> =
    LazyLock::new(|| vec![toastflix(), tvvoo(), streamvix(), mammamia(), easystreams()]);

/// Uno stream restituito da un addon: o un URL diretto, o un torrent.
#[derive(Debug, Clone, PartialEq)]
pub struct SorgenteStream {
    /// Nome dell'addon che lo ha fornito (es. "ToastFlix").
    pub addon: String,
    /// Nome e descrizione dati dall'addon, su più righe: qualità, lingua.
    pub nome: Option<String>,
    /// URL HTTP/HTTPS/HLS: il player lo riproduce direttamente. Per un torrent
    /// è il `magnet:` da dare al motore, che ne ricava un link locale.
    pub url: Option<String>,
    /// Presente se è un torrent.
    pub info_hash: Option<String>,
    /// Link esterno da aprire nel browser.
    pub external_url: Option<String>,
    /// Per l'addon un browser non lo riproduce; mpv di solito sì.
    pub not_web_ready: bool,
    /// Intestazioni HTTP che l'addon richiede per questo stream:
    /// senza di esse il proxy risponde 403 e il video non si apre.
    pub intestazioni: Option<std::collections::HashMap<String, String>>,
}

impl SorgenteStream {
    /// Riproducibile ovunque: va proposto per primo.
    pub fn diretto(&self) -> bool {
        self.url.is_some() && !self.not_web_ready
    }
}

/// Una voce del catalogo di un addon: un film, una serie o un canale TV.
#[derive(Debug, Clone, PartialEq)]
pub struct VoceCanale {
    pub id: String,
    pub nome: Option<String>,
    /// La locandina, o il logo se manca.
    pub immagine: Option<String>,
    /// L'anno dell'opera, se l'addon lo dichiara.
    pub anno: Option<u32>,
    /// I generi, per i filtri della ricerca.
    pub generi: Vec<String>,
    /// Il voto su scala 0..10, se l'addon lo dichiara.
    pub nota: Option<f64>,
}

/// Un catalogo che l'addon dichiara nel suo manifest.
#[derive(Debug, Clone, PartialEq)]
pub struct CatalogoAddon {
    pub id: String,
    pub nome: String,
    /// I generi che il catalogo accetta in `genre=`, scritti come li vuole
    /// l'addon. Vuoto se non sa filtrare per genere.
    pub generi: Vec<String>,
}

/// Un episodio di una serie: `id` è quello da passare a [`flussi`].
#[derive(Debug, Clone, PartialEq)]
pub struct EpisodioAddon {
    pub id: String,
    pub titolo: Option<String>,
    pub stagione: u32,
    pub numero: u32,
}

// ---- Wire format (chiavi camelCase del protocollo Stremio) ----

// `name`, `title` e `description` possono esserci tutti: niente alias, che
// per serde sarebbero lo stesso campo ripetuto.
#[derive(Debug, Clone, serde::Deserialize)]
struct FlussoRaw {
    name: Option<String>,
    title: Option<String>,
    description: Option<String>,
    url: Option<String>,
    #[serde(rename = "infoHash")]
    info_hash: Option<String>,
    /// Il file da aprire dentro il torrent.
    #[serde(rename = "fileIdx")]
    file: Option<Value>,
    /// Dove cercare chi condivide il torrent: `tracker:` o `dht:`.
    sources: Option<Value>,
    #[serde(rename = "externalUrl")]
    external_url: Option<String>,
    headers: Option<std::collections::HashMap<String, String>>,
    #[serde(rename = "behaviorHints")]
    suggerimenti: Option<Suggerimenti>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct Suggerimenti {
    #[serde(rename = "notWebReady")]
    not_web_ready: Option<bool>,
    /// Intestazioni di riserva dichiarate dentro behaviorHints.proxyHeaders.
    #[serde(rename = "proxyHeaders")]
    proxy_headers: Option<ProxyHeaders>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct ProxyHeaders {
    request: Option<std::collections::HashMap<String, String>>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct FlussiWire {
    streams: Option<Vec<Value>>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct MetaRaw {
    id: String,
    name: Option<String>,
    poster: Option<String>,
    logo: Option<String>,
    /// Alcuni addon lo mandano come numero, altri come testo.
    year: Option<Value>,
    /// Cinemeta nelle ricerche usa "releaseInfo" invece di "year":
    /// vale come ripiego cosi l'anno non si perde.
    #[serde(rename = "releaseInfo")]
    release_info: Option<Value>,
    /// Un array di generi, o una stringa separata da virgole.
    genre: Option<Value>,
    /// Il voto può arrivare come numero o come testo ("8.1").
    #[serde(rename = "imdbRating")]
    imdb_rating: Option<Value>,
}

/// L'anno può arrivare come numero o come testo come "2024".
fn anno(raw: Option<Value>) -> Option<u32> {
    let v = raw?;
    if let Some(n) = v.as_u64() {
        return u32::try_from(n).ok();
    }
    let s = v.as_str()?.trim().to_string();
    let cifre: String = s.chars().take_while(char::is_ascii_digit).collect();
    cifre.parse().ok()
}

/// I generi possono arrivare come array o come testo separato da virgole.
fn generi(raw: Option<Value>) -> Vec<String> {
    match raw {
        Some(Value::Array(v)) => v
            .iter()
            .filter_map(|g| g.as_str())
            .map(|s| s.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect(),
        Some(Value::String(s)) => s
            .split(',')
            .map(|p| p.trim().to_string())
            .filter(|s| !s.is_empty())
            .collect(),
        _ => Vec::new(),
    }
}

/// Il voto può arrivare come numero o come testo ("8.1").
fn nota(raw: Option<Value>) -> Option<f64> {
    let v = raw?;
    v.as_f64().or_else(|| v.as_str()?.trim().parse().ok())
}

#[derive(serde::Deserialize)]
struct PaginaRaw {
    metas: Option<Vec<Value>>,
}

/// Una pagina di catalogo, ridotta subito a ciò che si mostra: gli addon
/// mandano anche trame, cast e trailer, e in cache le pagine sono centinaia.
#[derive(Debug, Clone, serde::Deserialize)]
#[serde(from = "PaginaRaw")]
struct CatalogoWire(Vec<VoceCanale>);

impl From<PaginaRaw> for CatalogoWire {
    fn from(grezzo: PaginaRaw) -> Self {
        Self(voci(grezzo.metas))
    }
}

#[derive(Debug, Clone, serde::Deserialize)]
struct ManifestWire {
    name: Option<String>,
    catalogs: Option<Vec<Value>>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct CatalogoRaw {
    #[serde(rename = "type")]
    tipo: String,
    id: String,
    name: Option<String>,
    #[serde(default)]
    extra: Vec<ExtraRaw>,
    /// Forma vecchia di `extra`, ancora usata.
    #[serde(default, rename = "extraRequired")]
    obbligatori: Vec<String>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct ExtraRaw {
    name: Option<String>,
    options: Option<Vec<Value>>,
    #[serde(default, rename = "isRequired")]
    obbligatorio: bool,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct MetaWire {
    meta: Option<SerieRaw>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct SerieRaw {
    videos: Option<Vec<Value>>,
}

#[derive(Debug, Clone, serde::Deserialize)]
struct EpisodioRaw {
    id: String,
    title: Option<String>,
    name: Option<String>,
    season: u32,
    episode: Option<u32>,
    number: Option<u32>,
}

/// Le voci leggibili: una malformata non fa perdere le altre.
fn leggibili<T: DeserializeOwned>(voci: Option<Vec<Value>>) -> Vec<T> {
    voci.unwrap_or_default()
        .into_iter()
        .filter_map(|v| serde_json::from_value(v).ok())
        .collect()
}

fn pieno(testo: Option<String>) -> Option<String> {
    testo.filter(|t| !t.trim().is_empty())
}

fn voci(metas: Option<Vec<Value>>) -> Vec<VoceCanale> {
    leggibili::<MetaRaw>(metas)
        .into_iter()
        .map(|m| VoceCanale {
            id: m.id,
            nome: pieno(m.name),
            immagine: pieno(m.poster).or(pieno(m.logo)),
            anno: anno(m.year).or_else(|| anno(m.release_info)),
            generi: generi(m.genre),
            nota: nota(m.imdb_rating),
        })
        .collect()
}

static CLIENT: LazyLock<Client> = LazyLock::new(|| {
    crate::rete::client()
        .timeout(Duration::from_secs(20))
        .build()
        .expect("client reqwest non costruibile")
});

static CACHE_FLUSSI: LazyLock<Mutex<HashMap<String, (Instant, FlussiWire)>>> =
    LazyLock::new(Default::default);
static CACHE_CATALOGHI: LazyLock<Mutex<HashMap<String, (Instant, CatalogoWire)>>> =
    LazyLock::new(Default::default);
static CACHE_MANIFEST: LazyLock<Mutex<HashMap<String, (Instant, ManifestWire)>>> =
    LazyLock::new(Default::default);
static CACHE_META: LazyLock<Mutex<HashMap<String, (Instant, MetaWire)>>> =
    LazyLock::new(Default::default);

/// TTL degli stream: i link possono scadere in fretta.
const TTL_FLUSSO: Duration = Duration::from_secs(60);
/// TTL dei cataloghi: cambiano raramente.
const TTL_CATALOGO: Duration = Duration::from_secs(12 * 3600);

/// Fa la GET e deserializza, con cache in memoria per URL.
async fn get_cached<T: DeserializeOwned + Clone>(
    url: &str,
    cache: &Mutex<HashMap<String, (Instant, T)>>,
    ttl: Duration,
    nome: &str,
) -> Risultato<T> {
    let ora = Instant::now();
    if let Some((quando, voci)) = cache.lock().await.get(url) {
        if ora.duration_since(*quando) < ttl {
            return Ok(voci.clone());
        }
    }
    let testo = CLIENT
        .get(url)
        .send()
        .await
        .map_err(|e| Errore::Addon(nome.to_string(), e))?;
    let stato = testo.status();
    if !stato.is_success() {
        return Err(Errore::StatoAddon(nome.to_string(), stato.as_u16()));
    }
    let corpo: T = testo
        .json()
        .await
        .map_err(|e| Errore::AddonFormato(nome.to_string(), e))?;
    let mut cache = cache.lock().await;
    cache.retain(|_, (quando, _)| quando.elapsed() < ttl);
    cache.insert(url.to_string(), (Instant::now(), corpo.clone()));
    Ok(corpo)
}

/// Il torrent come lo vuole il motore: file scelto e soli tracker web, perché
/// la VPN da cui passa non trasporta UDP. Nessuno se l'infoHash non è valido.
fn magnet(s: &FlussoRaw) -> Option<String> {
    let hash = s.info_hash.as_deref()?;
    if hash.len() != 40 || !hash.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    let mut m = format!("magnet:?xt=urn:btih:{}", hash.to_ascii_lowercase());
    if let Some(i) = s.file.as_ref().and_then(Value::as_u64) {
        m.push_str(&format!("&so={i}"));
    }
    let fonti = s.sources.as_ref().and_then(Value::as_array);
    for t in fonti.into_iter().flatten().filter_map(Value::as_str) {
        let t = t.strip_prefix("tracker:").unwrap_or(t);
        if t.starts_with("http://") || t.starts_with("https://") {
            m.push_str(&format!("&tr={}", encode(t)));
        }
    }
    Some(m)
}

/// Gli stream per un titolo da un addon: `tipo` è "movie", "series" o
/// "tv", `id` l'identificativo Stremio (es. "tt1234567" o
/// "tt1234567:1:5" per un episodio).
///
/// Un addon solo stream non viene chiamato per i tipi che non serve, e le sue
/// voci senza un indirizzo da aprire si scartano.
pub async fn flussi(addon: &Addon, tipo: &str, id: &str) -> Risultato<Vec<SorgenteStream>> {
    let solo_stream = addon.solo_stream();
    if solo_stream && !addon.serve(tipo) {
        return Ok(vec![]);
    }
    let url = format!("{}/stream/{tipo}/{}.json", addon.base, encode(id));
    let wire = get_cached(&url, &CACHE_FLUSSI, TTL_FLUSSO, &addon.nome).await?;
    Ok(leggibili::<FlussoRaw>(wire.streams)
        .into_iter()
        .map(|mut s| {
            let torrent = s.url.is_none().then(|| magnet(&s)).flatten();
            let e_torrent = torrent.is_some();
            s.url = s.url.or(torrent);
            (s, e_torrent)
        })
        .filter(|(s, _)| !solo_stream || s.url.is_some() || s.external_url.is_some())
        .map(|(s, e_torrent)| {
            // Le intestazioni dichiarate dall'addon (o di riserva dentro
            // behaviorHints.proxyHeaders) devono viaggiare col flusso: senza
            // di esse il proxy risponde 403 e il video non si apre.
            let intestazioni = s
                .headers
                .or_else(|| {
                    s.suggerimenti
                        .as_ref()
                        .and_then(|h| h.proxy_headers.as_ref())
                        .and_then(|p| p.request.as_ref())
                        .cloned()
                })
                .filter(|m| !m.is_empty());
            SorgenteStream {
                addon: addon.id.clone(),
                nome: match (pieno(s.name), pieno(s.title).or(pieno(s.description))) {
                    (Some(nome), Some(altro)) => Some(format!("{nome}\n{altro}")),
                    (nome, altro) => nome.or(altro),
                },
                url: s.url,
                info_hash: s.info_hash,
                external_url: s.external_url,
                not_web_ready: s
                    .suggerimenti
                    .and_then(|h| h.not_web_ready)
                    .unwrap_or_default()
                    || e_torrent,
                intestazioni,
            }
        })
        .collect())
}

/// Gli stream per un titolo da tutti gli addon di [`CONOSCIUTI`] che
/// servono quel tipo, in parallelo.
///
/// Se almeno un addon risponde il risultato è quello combinato (ordinato
/// con gli stream diretti davanti); gli errori degli altri vengono
/// ignorati. Errore solo se tutti falliscono.
pub async fn flussi_da(addons: &[Addon], tipo: &str, id: &str) -> Risultato<Vec<SorgenteStream>> {
    let pertinenti: Vec<&Addon> = addons.iter().filter(|a| a.serve(tipo)).collect();
    let risposte = futures::future::join_all(pertinenti.iter().map(|a| flussi(a, tipo, id))).await;
    let mut tutti = Vec::new();
    let mut primo_errore = None;
    let mut risposto = false;
    for r in risposte {
        match r {
            Ok(mut s) => {
                risposto = true;
                tutti.append(&mut s);
            }
            Err(e) => {
                primo_errore.get_or_insert(e);
            }
        }
    }
    if !risposto {
        return Err(primo_errore
            .unwrap_or_else(|| Errore::ServizioIrraggiungibile("nessun addon disponibile")));
    }
    tutti.sort_by_key(|s| !s.diretto());
    Ok(tutti)
}
/// Come [`flussi_da`] ma sugli addon di [`CONOSCIUTI`]: la scorciatoia.
pub async fn flussi_per(tipo: &str, id: &str) -> Risultato<Vec<SorgenteStream>> {
    flussi_da(&CONOSCIUTI, tipo, id).await
}

/// L'addon che sta a un indirizzo scritto dall'utente: quello del manifest,
/// anche con `stremio://`, o la sua base.
pub async fn da_indirizzo(indirizzo: &str) -> Risultato<Addon> {
    const NON_VALIDO: Errore = Errore::AddonNonValido("L'indirizzo dell'addon non è valido.");
    let indirizzo = indirizzo.trim();
    let indirizzo = match indirizzo.strip_prefix("stremio://") {
        Some(resto) => format!("https://{resto}"),
        None => indirizzo.to_string(),
    };
    let mut url = reqwest::Url::parse(&indirizzo).map_err(|_| NON_VALIDO)?;
    let Some(sito) = url.host_str().map(str::to_string) else {
        return Err(NON_VALIDO);
    };
    if !matches!(url.scheme(), "http" | "https") {
        return Err(NON_VALIDO);
    }
    url.set_query(None);
    url.set_fragment(None);
    let base = url.as_str().trim_end_matches('/');
    let base = base.strip_suffix("/manifest.json").unwrap_or(base);
    // La base distingue due configurazioni dello stesso addon.
    let mut addon = Addon::nuovo(base, &sito, base, &[]);

    let manifest = format!("{}/manifest.json", addon.base);
    let wire = get_cached(&manifest, &CACHE_MANIFEST, TTL_CATALOGO, &sito).await?;
    for tipo in ["movie", "series"] {
        if !cataloghi(&addon, tipo).await?.is_empty() {
            addon.tipi.push(tipo.into());
        }
    }
    if addon.tipi.is_empty() {
        return Err(Errore::AddonNonValido(
            "Questo addon non ha cataloghi di film o serie da sfogliare.",
        ));
    }
    addon.nome = pieno(wire.name).unwrap_or(sito);
    Ok(addon)
}

/// I cataloghi di un tipo che si possono sfogliare, dal manifest. Quelli che
/// pretendono un parametro (per esempio il testo da cercare) sono esclusi.
pub async fn cataloghi(addon: &Addon, tipo: &str) -> Risultato<Vec<CatalogoAddon>> {
    if addon.solo_stream() {
        return Ok(vec![]);
    }
    let url = format!("{}/manifest.json", addon.base);
    let wire = get_cached(&url, &CACHE_MANIFEST, TTL_CATALOGO, &addon.nome).await?;
    Ok(leggibili::<CatalogoRaw>(wire.catalogs)
        .into_iter()
        .filter(|c| {
            c.tipo == tipo && c.obbligatori.is_empty() && !c.extra.iter().any(|e| e.obbligatorio)
        })
        .map(|c| CatalogoAddon {
            nome: pieno(c.name).unwrap_or_else(|| c.id.clone()),
            id: c.id,
            generi: c
                .extra
                .into_iter()
                .filter(|e| e.name.as_deref() == Some("genre"))
                .flat_map(|e| leggibili::<String>(e.options))
                .collect(),
        })
        .collect())
}

/// Le voci di un catalogo: `tipo` e `catalogo` come nel manifest dell'addon.
/// `extra` è una lista di "chiave=valore" da aggiungere all'URL (es. "genre=action", "skip=100").
pub async fn canali(
    addon: &Addon,
    tipo: &str,
    catalogo: &str,
    extra: Option<Vec<String>>,
) -> Risultato<Vec<VoceCanale>> {
    let mut url = format!("{}/catalog/{tipo}/{}", addon.base, encode(catalogo));
    if let Some(extras) = extra {
        if !extras.is_empty() {
            // Un solo segmento: con "/" fra un extra e l'altro gli addon
            // non riconoscono l'indirizzo.
            url.push('/');
            url.push_str(&extras.join("&"));
        }
    }
    url.push_str(".json");
    let pagina = get_cached(&url, &CACHE_CATALOGHI, TTL_CATALOGO, &addon.nome).await?;
    Ok(pagina.0)
}

/// Gli episodi di una serie, in ordine; gli speciali (stagione 0) in fondo.
pub async fn episodi(addon: &Addon, id: &str) -> Risultato<Vec<EpisodioAddon>> {
    if addon.solo_stream() {
        return Ok(vec![]);
    }
    let url = format!("{}/meta/series/{}.json", addon.base, encode(id));
    let wire = get_cached(&url, &CACHE_META, TTL_CATALOGO, &addon.nome).await?;
    let mut episodi: Vec<_> = leggibili::<EpisodioRaw>(wire.meta.and_then(|m| m.videos))
        .into_iter()
        .filter_map(|e| {
            Some(EpisodioAddon {
                numero: e.episode.or(e.number)?,
                titolo: pieno(e.title).or(pieno(e.name)),
                stagione: e.season,
                id: e.id,
            })
        })
        .collect();
    episodi.sort_by_key(|e| (e.stagione == 0, e.stagione, e.numero));
    Ok(episodi)
}

/// Cerca nel catalogo di ricerca di un addon (extra `search`).
/// Non va in cache: il testo cambia a ogni battuta.
pub async fn cerca_canali(
    addon: &Addon,
    tipo: &str,
    catalogo: &str,
    testo: &str,
) -> Risultato<Vec<VoceCanale>> {
    let url = format!(
        "{}/catalog/{tipo}/{}/search={}.json",
        addon.base,
        encode(catalogo),
        encode(testo)
    );
    let risposta = CLIENT
        .get(&url)
        .send()
        .await
        .map_err(|e| Errore::Addon(addon.nome.clone(), e))?;
    let stato = risposta.status();
    if !stato.is_success() {
        return Err(Errore::StatoAddon(addon.nome.clone(), stato.as_u16()));
    }
    let corpo: CatalogoWire = risposta
        .json()
        .await
        .map_err(|e| Errore::AddonFormato(addon.nome.clone(), e))?;
    Ok(corpo.0)
}

/// Percent-encoding minimo: lascia passare solo i caratteri non riservati.
fn encode(testo: &str) -> String {
    let mut out = String::new();
    for byte in testo.as_bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(*byte as char)
            }
            _ => out.push_str(&format!("%{:02X}", byte)),
        }
    }
    out
}
