use thiserror::Error;

pub type Risultato<T> = Result<T, Errore>;

#[derive(Debug, Error)]
pub enum Errore {
    #[error("TMDB non raggiungibile: {0}")]
    Rete(#[from] reqwest::Error),
    #[error("token TMDB mancante o non valido")]
    Token,
    #[error("titolo non trovato su TMDB")]
    NonTrovato,
    #[error("TMDB ha risposto con stato {0}")]
    Stato(u16),
    #[error("risposta TMDB non prevista: {0}")]
    Formato(#[from] serde_json::Error),
    #[error("database: {0}")]
    Database(#[from] rusqlite::Error),
    #[error("file: {0}")]
    File(#[from] std::io::Error),
    #[error("impossibile conservare il token: {0}")]
    Segreto(String),
    #[error("{0} non raggiungibile")]
    ServizioIrraggiungibile(&'static str),
    #[error("{0} chiede di attendere: si riprova più tardi")]
    Attendi(&'static str),
    #[error("{0} ha risposto con stato {1}")]
    StatoServizio(&'static str, u16),
    #[error("risposta di {0} non prevista")]
    RispostaServizio(&'static str),
    #[error("{0} ha rifiutato una modifica (stato {1})")]
    Rifiutata(&'static str, u16),
    #[error("collegamento a {0} scaduto: ricollega l'account")]
    AccessoServizio(&'static str),
    #[error("{0} non accetta il Client ID")]
    ClientId(&'static str),
    #[error("codice scaduto: richiedine uno nuovo")]
    CodiceScaduto,
    #[error("accesso negato")]
    AccessoNegato,
    #[error("{0}")]
    Tv(&'static str),
    #[error("il server ha risposto con stato {0}")]
    StatoTv(u16),
    #[error("il database è stato creato da una versione più recente dell'app")]
    VersioneDatabase,
    #[error("{0}")]
    AddonNonValido(&'static str),
    // Senza il dettaglio: contiene l'indirizzo, che può avere una chiave.
    #[error("l'addon {0} non risponde: controlla l'indirizzo e la connessione")]
    Addon(String, reqwest::Error),
    #[error("l'addon {0} ha risposto con stato {1}")]
    StatoAddon(String, u16),
    #[error("l'addon {0} ha dato una risposta non prevista")]
    AddonFormato(String, reqwest::Error),
}
