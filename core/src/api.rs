//! Funzioni esposte a Flutter. Gli errori arrivano già come testo leggibile.

use std::path::{Path, PathBuf};

use flutter_rust_bridge::frb;

use crate::{
    Catalogo, Errore, Tmdb,
    modelli::{
        Dettaglio, Episodio, EsitoLibreria, Immagine, RifOpera, Riproduzione, StatoServizio,
        StatoTitolo, Tipo, Titolo, Video, Visione, VoceContinua,
    },
    segreti,
    servizi::{CodiceAccesso, Fase, Servizio},
    stremio::{Addon, CatalogoAddon, EpisodioAddon, SorgenteStream, VoceCanale},
    tv::{Canale, ListaTv},
};

type Esito<T> = Result<T, String>;

fn testo(e: Errore) -> String {
    e.to_string()
}

#[frb(init)]
pub fn inizializza() {
    flutter_rust_bridge::setup_default_user_utils();
}

pub struct Riga {
    pub id: i64,
    pub nome: String,
    pub titoli: Vec<Titolo>,
}

/// Token salvato in precedenza, se c'è.
pub fn token_salvato(cartella_dati: String) -> Esito<Option<String>> {
    segreti::leggi(Path::new(&cartella_dati), "tmdb").map_err(testo)
}

/// Configurazione WireGuard della VPN: contiene la chiave privata.
pub fn vpn_salvata(cartella_dati: String) -> Esito<Option<String>> {
    segreti::Deposito::Sistema(cartella_dati.into())
        .leggi("vpn")
        .map_err(testo)
}

/// Conserva la configurazione della VPN, o la elimina.
pub fn conserva_vpn(cartella_dati: String, configurazione: Option<String>) -> Esito<()> {
    let deposito = segreti::Deposito::Sistema(cartella_dati.into());
    match configurazione {
        Some(c) => deposito.scrivi("vpn", &c),
        None => deposito.elimina("vpn"),
    }
    .map_err(testo)
}

#[frb(opaque)]
pub struct Studio {
    catalogo: Catalogo,
    cartella: PathBuf,
    token: String,
}

impl Studio {
    pub fn apri(cartella_dati: String, token: String, lingua: String) -> Esito<Studio> {
        let cartella = PathBuf::from(cartella_dati);
        std::fs::create_dir_all(&cartella).map_err(|e| testo(e.into()))?;
        let tmdb = Tmdb::nuovo(&token, &lingua).map_err(testo)?;
        Ok(Studio {
            catalogo: Catalogo::apri(cartella.join("studio.db"), tmdb).map_err(testo)?,
            cartella,
            token,
        })
    }

    /// Verifica il token con TMDB e, se va bene, lo conserva.
    pub async fn conserva_token(&self) -> Esito<()> {
        self.catalogo.verifica_token().await.map_err(testo)?;
        segreti::scrivi(&self.cartella, "tmdb", self.token.trim()).map_err(testo)
    }

    pub fn home(&self) -> Esito<Vec<Riga>> {
        let righe = self.catalogo.home().map_err(testo)?;
        Ok(righe
            .into_iter()
            .map(|r| Riga {
                id: r.id,
                nome: r.nome,
                titoli: r.titoli,
            })
            .collect())
    }

    /// Aggiorna le righe scadute; restituisce il primo errore, se c'è.
    pub async fn aggiorna_home(&self, forza: bool) -> Esito<Option<String>> {
        let esiti = self.catalogo.aggiorna_home(forza).await.map_err(testo)?;
        Ok(esiti.into_iter().find_map(|e| e.esito.err()).map(testo))
    }

    pub async fn cerca(&self, testo_cercato: String) -> Esito<Vec<Titolo>> {
        self.catalogo.cerca(&testo_cercato).await.map_err(testo)
    }

    pub fn cerca_locale(&self, testo_cercato: String) -> Esito<Vec<Titolo>> {
        self.catalogo.cerca_locale(&testo_cercato).map_err(testo)
    }

    /// I cataloghi integrati, senza addon: tutti i titoli di TMDB e le
    /// piattaforme di streaming italiane.
    pub async fn cataloghi_tmdb(&self, tipo: Tipo) -> Esito<Vec<CatalogoAddon>> {
        self.catalogo.cataloghi_tmdb(tipo).await.map_err(testo)
    }

    /// Cento voci di un catalogo di [`Studio::cataloghi_tmdb`], da `salta`.
    pub async fn voci_tmdb(
        &self,
        tipo: Tipo,
        catalogo: String,
        genere: Option<String>,
        anno: Option<u32>,
        salta: u32,
    ) -> Esito<Vec<VoceCanale>> {
        let esito = self
            .catalogo
            .voci_tmdb(tipo, &catalogo, genere.as_deref(), anno, salta);
        esito.await.map_err(testo)
    }

    pub async fn dettaglio(&self, tipo: Tipo, id: i64) -> Esito<Dettaglio> {
        self.catalogo.dettaglio(tipo, id).await.map_err(testo)
    }

    pub async fn episodi(&self, serie: i64, stagione: i64) -> Esito<Vec<Episodio>> {
        self.catalogo.episodi(serie, stagione).await.map_err(testo)
    }

    /// Percorso locale dell'immagine, pronto per essere mostrato.
    pub async fn immagine(&self, percorso: String, formato: Immagine) -> Esito<String> {
        let file = self.catalogo.immagine(&percorso, formato).await;
        file.map(|f| f.to_string_lossy().into_owned())
            .map_err(testo)
    }

    pub fn cartelle(&self) -> Esito<Vec<String>> {
        self.catalogo.cartelle().map_err(testo)
    }

    pub fn aggiungi_cartella(&self, percorso: String) -> Esito<()> {
        self.catalogo.aggiungi_cartella(&percorso).map_err(testo)
    }

    pub fn rimuovi_cartella(&self, percorso: String) -> Esito<()> {
        self.catalogo.rimuovi_cartella(&percorso).map_err(testo)
    }

    pub async fn aggiorna_libreria(&self) -> Esito<EsitoLibreria> {
        self.catalogo.aggiorna_libreria().await.map_err(testo)
    }

    pub fn libreria(&self) -> Esito<Vec<Titolo>> {
        self.catalogo.libreria().map_err(testo)
    }

    pub fn non_abbinati(&self) -> Esito<Vec<Video>> {
        self.catalogo.non_abbinati().map_err(testo)
    }

    pub fn video_di(&self, tipo: Tipo, id: i64) -> Esito<Vec<Video>> {
        self.catalogo.video_di(tipo, id).map_err(testo)
    }

    pub async fn abbina(&self, video: i64, tipo: Tipo, id: i64) -> Esito<()> {
        self.catalogo.abbina(video, tipo, id).await.map_err(testo)
    }

    /// Salva il punto di un file o di uno stream. Restituisce la sessione da
    /// ripassare al salvataggio successivo.
    pub fn registra(&self, riproduzione: Riproduzione) -> Esito<Option<i64>> {
        self.catalogo.registra(&riproduzione).map_err(testo)
    }

    /// Falso se la registrazione dell'attività è in pausa.
    pub fn registra_attivita(&self) -> Esito<bool> {
        self.catalogo.registra_attivita().map_err(testo)
    }

    pub fn imposta_registra_attivita(&self, attiva: bool) -> Esito<()> {
        let esito = self.catalogo.imposta_registra_attivita(attiva);
        esito.map_err(testo)
    }

    /// Segna a mano film o episodi, anche senza un file.
    pub fn segna_opere(&self, opere: Vec<RifOpera>, visto: bool) -> Esito<()> {
        self.catalogo.segna_opere(&opere, visto).map_err(testo)
    }

    /// Toglie il titolo da "Continua a guardare" finché non si riprende.
    pub fn nascondi(&self, opera: RifOpera) -> Esito<()> {
        self.catalogo.nascondi(&opera).map_err(testo)
    }

    /// Dimentica l'attività di un titolo, o tutta.
    pub fn cancella_attivita(&self, titolo: Option<RifOpera>) -> Esito<()> {
        let esito = self.catalogo.cancella_attivita(titolo.as_ref());
        esito.map_err(testo)
    }

    pub fn visioni_di(
        &self,
        tipo: Tipo,
        tmdb_id: Option<i64>,
        addon_id: Option<String>,
    ) -> Esito<Vec<Visione>> {
        let visioni = self.catalogo.visioni_di(tipo, tmdb_id, addon_id.as_deref());
        visioni.map_err(testo)
    }

    pub fn visione(&self, opera: RifOpera) -> Esito<Option<Visione>> {
        self.catalogo.visione(&opera).map_err(testo)
    }

    /// Lo stato di ogni titolo con attività, per i segni sulle locandine.
    pub fn stati(&self) -> Esito<Vec<StatoTitolo>> {
        self.catalogo.stati().map_err(testo)
    }

    /// Importa il vecchio `cronologia.json`; dice quante voci.
    pub fn importa_cronologia(&self, json: String) -> Esito<i64> {
        self.catalogo.importa_cronologia(&json).map_err(testo)
    }

    /// Riconosce i titoli aperti dagli addon e ne scarica le schede.
    pub async fn completa_visioni(&self) -> Esito<()> {
        self.catalogo.completa_visioni().await.map_err(testo)
    }

    pub fn segna_visto(&self, video: i64, visto: bool) -> Esito<()> {
        self.catalogo.segna_visto(video, visto).map_err(testo)
    }

    pub fn continua_a_guardare(&self) -> Esito<Vec<VoceContinua>> {
        self.catalogo.continua().map_err(testo)
    }

    pub fn lista(&self) -> Esito<Vec<Titolo>> {
        self.catalogo.lista().map_err(testo)
    }

    pub fn in_lista(&self, tipo: Tipo, id: i64) -> Esito<bool> {
        self.catalogo.in_lista(tipo, id).map_err(testo)
    }

    pub fn imposta_lista(&self, tipo: Tipo, id: i64, dentro: bool) -> Esito<()> {
        self.catalogo.imposta_lista(tipo, id, dentro).map_err(testo)
    }

    pub fn stato_servizi(&self) -> Esito<Vec<StatoServizio>> {
        self.catalogo.stato_servizi().map_err(testo)
    }

    pub async fn collega(&self, servizio: Servizio, client_id: String) -> Esito<CodiceAccesso> {
        let codice = self.catalogo.collega(servizio, &client_id).await;
        codice.map_err(testo)
    }

    /// Attende l'autorizzazione sul sito. Falso se annullata.
    pub async fn attendi_accesso(&self, servizio: Servizio) -> Esito<bool> {
        self.catalogo.attendi_accesso(servizio).await.map_err(testo)
    }

    pub async fn annulla_accesso(&self, servizio: Servizio) {
        self.catalogo.annulla_accesso(servizio).await;
    }

    pub async fn scollega(&self, servizio: Servizio) -> Esito<()> {
        self.catalogo.scollega(servizio).await.map_err(testo)
    }

    /// Mette in coda avvio, pausa o fine per Trakt e Simkl.
    pub fn segnala(&self, video: i64, fase: Fase, posizione_ms: i64, durata_ms: i64) -> Esito<()> {
        let esito = self.catalogo.segnala(video, fase, posizione_ms, durata_ms);
        esito.map_err(testo)
    }

    pub async fn invia_modifiche(&self) -> Esito<()> {
        self.catalogo.invia_modifiche().await.map_err(testo)
    }

    pub async fn sincronizza(&self) -> Esito<()> {
        self.catalogo.sincronizza().await.map_err(testo)
    }

    /// Aggiunge una lista M3U da un indirizzo o da un file.
    pub async fn aggiungi_lista_tv(&self, origine: String, guida: Option<String>) -> Esito<i64> {
        let id = self.catalogo.aggiungi_lista_tv(&origine, guida.as_deref());
        id.await.map_err(testo)
    }

    /// Aggiunge a mano un singolo canale.
    pub fn aggiungi_canale(&self, nome: String, indirizzo: String, gruppo: String) -> Esito<()> {
        let esito = self.catalogo.aggiungi_canale(&nome, &indirizzo, &gruppo);
        esito.map_err(testo)
    }

    pub fn rimuovi_canale(&self, id: i64) -> Esito<()> {
        self.catalogo.rimuovi_canale(id).map_err(testo)
    }

    pub fn ripristina_canali(&self) -> Esito<i64> {
        self.catalogo.ripristina_canali().map_err(testo)
    }

    /// Vuoto per tornare alle categorie della lista.
    pub fn imposta_gruppi_canale(&self, id: i64, gruppi: String) -> Esito<()> {
        let esito = self.catalogo.imposta_gruppi_canale(id, &gruppi);
        esito.map_err(testo)
    }

    /// Scrive i canali in un file M3U e dice quanti.
    pub fn esporta_canali(&self, percorso: String) -> Esito<i64> {
        self.catalogo.esporta_canali(&percorso).map_err(testo)
    }

    pub fn rimuovi_lista_tv(&self, id: i64) -> Esito<()> {
        self.catalogo.rimuovi_lista_tv(id).map_err(testo)
    }

    pub async fn imposta_guida_tv(&self, id: i64, guida: Option<String>) -> Esito<()> {
        let esito = self.catalogo.imposta_guida_tv(id, guida.as_deref()).await;
        esito.map_err(testo)
    }

    pub fn liste_tv(&self) -> Esito<Vec<ListaTv>> {
        self.catalogo.liste_tv().map_err(testo)
    }

    pub fn canali(&self) -> Esito<Vec<Canale>> {
        self.catalogo.canali().map_err(testo)
    }

    pub fn preferisci_canale(&self, id: i64, preferito: bool) -> Esito<()> {
        let esito = self.catalogo.preferisci_canale(id, preferito);
        esito.map_err(testo)
    }

    /// Rilegge liste e guide scadute, o tutte se `forza`.
    pub async fn aggiorna_tv(&self, forza: bool) -> Esito<()> {
        self.catalogo.aggiorna_tv(forza).await.map_err(testo)
    }
}

/// Gli addon Stremio disponibili ("toastflix", "tvvoo"), per la schermata
/// di configurazione: l'utente sceglie quali attivare.
pub fn addons_stremio() -> Vec<Addon> {
    crate::stremio::CONOSCIUTI.clone()
}

/// Legge l'addon che sta a un indirizzo, per aggiungerlo dalle impostazioni.
pub async fn leggi_addon_stremio(indirizzo: String) -> Esito<Addon> {
    let esito = crate::stremio::da_indirizzo(&indirizzo).await;
    esito.map_err(testo)
}

/// Risolve gli stream di un singolo addon Stremio per un film o una serie.
/// `tipo` è "movie" o "series", `id` l'imdb (per le serie anche l'episodio:
/// "tt0944947:1:2"). Con URL diretto il flusso passa al player così com'è:
/// nessun proxy, nessun download.
pub async fn flussi_stremio(addon: Addon, tipo: String, id: String) -> Esito<Vec<SorgenteStream>> {
    let esito = crate::stremio::flussi(&addon, &tipo, &id).await;
    esito.map_err(testo)
}

/// I cataloghi di film ("movie"), serie ("series") o canali ("tv") che un
/// addon permette di sfogliare.
pub async fn cataloghi_stremio(addon: Addon, tipo: String) -> Esito<Vec<CatalogoAddon>> {
    let esito = crate::stremio::cataloghi(&addon, &tipo).await;
    esito.map_err(testo)
}

/// Le voci di un catalogo di [`cataloghi_stremio`].
pub async fn canali_stremio(
    addon: Addon,
    tipo: String,
    catalogo: String,
    extra: Option<Vec<String>>,
) -> Esito<Vec<VoceCanale>> {
    let esito = crate::stremio::canali(&addon, &tipo, &catalogo, extra).await;
    esito.map_err(testo)
}

/// Gli episodi di una serie; vuoto se l'addon non li elenca.
pub async fn episodi_stremio(addon: Addon, id: String) -> Esito<Vec<EpisodioAddon>> {
    let esito = crate::stremio::episodi(&addon, &id).await;
    esito.map_err(testo)
}

/// Che cosa sta facendo il motore torrent.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct StatoMagnet {
    pub attivo: bool,
    /// Si sa che cosa contiene.
    pub trovato: bool,
    /// L'inizio è arrivato: il player può partire.
    pub pronto: bool,
    pub utenti: u32,
    /// Byte al secondo.
    pub velocita: u32,
    pub errore: Option<String>,
}

/// Comincia a scaricare il video di un magnet e dà il link locale da aprire
/// quando [`stato_torrent`] lo dice pronto. `proxy` è il SOCKS5 locale della
/// VPN ("127.0.0.1:porta"); senza, il traffico esce con l'indirizzo di casa. I
/// file stanno in una sottocartella di `cartella`, che si svuota ogni volta.
pub async fn apri_magnet(magnet: String, proxy: Option<String>, cartella: String) -> Esito<String> {
    crate::torrent::apri(&magnet, proxy.as_deref(), Path::new(&cartella)).await
}

pub async fn stato_torrent() -> StatoMagnet {
    crate::torrent::stato()
}

/// Smette di scaricare e inviare, e cancella i file.
pub async fn ferma_torrent() {
    crate::torrent::ferma().await
}
