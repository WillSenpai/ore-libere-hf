//! Motore torrent della TV: scarica un file alla volta e lo offre al player su
//! un link locale. Windows ha il suo, a parte, con le stesse regole.
//!
//! Il lavoro lo fa `librqbit`: è mantenuta, in Rust puro, si compila per
//! Android a 32 e 64 bit e dà la precedenza ai pezzi che il player sta
//! leggendo. Il link è HTTP perché il player lo sa già aprire, con i salti e le
//! attese: passare i byte dal ponte vorrebbe dire copiarli due volte e scrivere
//! una sorgente apposta.

#[cfg(feature = "torrent")]
mod motore;

use reqwest::Url;

#[cfg(feature = "torrent")]
pub(crate) use motore::{apri, ferma, stato};

/// Solo `http`: con la VPN non passa UDP, e un tracker UDP la aggirerebbe. Per
/// quelli `https` la libreria su Android vorrebbe i certificati da codice Java.
const TRACKER: [&str; 5] = [
    "http://tracker.opentrackr.org:1337/announce",
    "http://tracker.openbittorrent.com:80/announce",
    "http://tracker.dler.com:6969/announce",
    "http://open.acgtracker.com:1096/announce",
    "http://tracker.bt4g.com:2095/announce",
];

#[derive(Debug, PartialEq, Eq)]
struct Magnet {
    impronta: String,
    /// Il file indicato con `so=`.
    scelto: Option<usize>,
    tracker: Vec<String>,
}

impl Magnet {
    /// Impronta, file scelto e tracker; il resto si ignora.
    fn leggi(testo: &str) -> Result<Magnet, String> {
        let non_valido = || "Torrent non valido.".to_owned();
        let u = Url::parse(testo.trim()).map_err(|_| non_valido())?;
        if u.scheme() != "magnet" {
            return Err(non_valido());
        }
        let valori = |nome: &'static str| {
            u.query_pairs()
                .filter(move |(n, _)| n == nome)
                .map(|(_, v)| v.into_owned())
        };
        let impronta = valori("xt")
            .find_map(|xt| {
                let i = xt.strip_prefix("urn:btih:")?;
                (i.len() == 40 && i.bytes().all(|b| b.is_ascii_hexdigit()))
                    .then(|| i.to_ascii_lowercase())
            })
            .ok_or_else(non_valido)?;
        let mut tracker: Vec<String> = vec![];
        for t in valori("tr").chain(TRACKER.map(String::from)) {
            if t.starts_with("http://") && !tracker.contains(&t) {
                tracker.push(t);
            }
        }
        Ok(Magnet {
            impronta,
            scelto: valori("so")
                .next()
                .filter(|s| s.len() <= 6)
                .and_then(|s| s.parse().ok()),
            tracker,
        })
    }

    /// Il magnet da dare alla libreria: mai quello ricevuto, che può contenere
    /// tracker UDP.
    #[cfg(feature = "torrent")]
    fn pulito(&self) -> String {
        let mut u = Url::parse(&format!("magnet:?xt=urn:btih:{}", self.impronta))
            .expect("l'impronta è esadecimale");
        for t in &self.tracker {
            u.query_pairs_mut().append_pair("tr", t);
        }
        // I due punti di urn:btih non vanno codificati.
        u.to_string().replacen("urn%3Abtih%3A", "urn:btih:", 1)
    }
}

/// Senza il motore, cioè su Windows.
#[cfg(not(feature = "torrent"))]
mod assente {
    use super::*;
    use crate::api::StatoMagnet;

    pub(crate) async fn apri(
        magnet: &str,
        _proxy: Option<&str>,
        _cartella: &std::path::Path,
    ) -> Result<String, String> {
        let Magnet {
            impronta: _,
            scelto: _,
            tracker: _,
        } = Magnet::leggi(magnet)?;
        Err("Questa versione di Studio non apre i torrent.".into())
    }

    pub(crate) fn stato() -> StatoMagnet {
        StatoMagnet::default()
    }

    pub(crate) async fn ferma() {}
}
#[cfg(not(feature = "torrent"))]
pub(crate) use assente::{apri, ferma, stato};

#[cfg(test)]
mod prove {
    use super::*;

    const IMPRONTA: &str = "08ada5a7a6183aae1e09d831df6748d566095a10";

    #[test]
    fn legge_impronta_file_e_tracker() {
        let m = Magnet::leggi(&format!(
            " magnet:?dn=Film&xt=urn:btih:{}&so=3&tr=http%3A%2F%2Funo%2Fa&tr=http%3A%2F%2Funo%2Fa ",
            IMPRONTA.to_uppercase()
        ))
        .unwrap();
        assert_eq!(m.impronta, IMPRONTA);
        assert_eq!(m.scelto, Some(3));
        assert_eq!(m.tracker[0], "http://uno/a");
        assert_eq!(m.tracker.len(), 1 + TRACKER.len());
    }

    #[test]
    fn scarta_i_tracker_che_aggirerebbero_il_proxy() {
        let m = Magnet::leggi(&format!(
            "magnet:?xt=urn:btih:{IMPRONTA}&tr=udp://a:1/x&tr=https://b/x&tr=wss://c/x&tr=file:///d"
        ))
        .unwrap();
        assert_eq!(m.tracker, TRACKER);
    }

    #[test]
    fn rifiuta_cio_che_non_e_un_torrent() {
        for t in [
            "",
            "ciao",
            "https://h/film.torrent",
            "magnet:?dn=Film",
            "magnet:?xt=urn:btih:abc",
            "magnet:?xt=urn:btih:zzada5a7a6183aae1e09d831df6748d566095a10",
            "magnet:?xt=urn:btmh:122008ada5a7a6183aae1e09d831df6748d566095a10",
        ] {
            assert_eq!(Magnet::leggi(t), Err("Torrent non valido.".into()), "{t}");
        }
    }

    #[test]
    fn un_indice_strano_non_sceglie_nulla() {
        for so in ["", "-1", "2-5", "99999999"] {
            let m = Magnet::leggi(&format!("magnet:?xt=urn:btih:{IMPRONTA}&so={so}")).unwrap();
            assert_eq!(m.scelto, None, "{so}");
        }
    }

    #[cfg(not(feature = "torrent"))]
    #[test]
    fn senza_motore_non_c_e_nulla_di_aperto() {
        assert!(!stato().attivo);
    }
}
