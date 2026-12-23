//! Core del media center. Per ora contiene il catalogo: metadati da TMDB,
//! conservati in SQLite e leggibili anche senza rete.

pub mod api;
mod archivio;
mod catalogo;
mod errore;
#[rustfmt::skip]
#[allow(clippy::all)]
mod frb_generated;
mod libreria;
pub mod modelli;
mod nomi;
mod segreti;
mod tmdb;

pub use catalogo::{Catalogo, EsitoRiga};
pub use errore::{Errore, Risultato};
pub use modelli::{
    Dettaglio, Episodio, EsitoLibreria, Immagine, Interprete, RigaHome, Sorgente, Stagione, Tipo,
    Titolo, Video, VoceContinua, url_immagine,
};
pub use tmdb::Tmdb;
