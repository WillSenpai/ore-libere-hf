//! Core del media center. Per ora contiene il catalogo: metadati da TMDB,
//! conservati in SQLite e leggibili anche senza rete.

mod archivio;
mod catalogo;
mod errore;
mod modelli;
mod tmdb;

pub use catalogo::{Catalogo, EsitoRiga};
pub use errore::{Errore, Risultato};
pub use modelli::{
    Dettaglio, Immagine, Interprete, RigaHome, Sorgente, Stagione, Tipo, Titolo, url_immagine,
};
pub use tmdb::Tmdb;
