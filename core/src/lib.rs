//! Core del media center: catalogo TMDB, libreria e sincronizzazione,
//! conservati in SQLite e utilizzabili anche senza rete.

pub mod api;
mod archivio;
mod catalogo;
mod errore;
mod esplora;
#[rustfmt::skip]
#[allow(clippy::all)]
mod frb_generated;
mod libreria;
pub mod modelli;
mod nomi;
mod rete;
mod segreti;
pub mod servizi;
mod sincronia;
pub mod stremio;
mod tmdb;
mod torrent;
pub mod tv;
mod visioni;

pub use catalogo::{Catalogo, EsitoRiga};
pub use errore::{Errore, Risultato};
pub use modelli::{
    Dettaglio, Episodio, EsitoLibreria, Immagine, Interprete, RifOpera, RigaHome, Riproduzione,
    Sorgente, Stagione, StatoServizio, StatoTitolo, Tipo, Titolo, Video, Visione, VoceContinua,
    url_immagine,
};
pub use servizi::{CodiceAccesso, Fase, Indirizzi, Servizio};
pub use stremio::{Addon, CatalogoAddon, EpisodioAddon, SorgenteStream, VoceCanale};
pub use tmdb::Tmdb;
pub use tv::{Canale, ListaTv, Programma};
