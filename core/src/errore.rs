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
    #[error("il database è stato creato da una versione più recente dell'app")]
    VersioneDatabase,
}
