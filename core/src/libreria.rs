//! Ricerca dei file video nelle cartelle scelte e abbinamento ai titoli TMDB.

use std::path::{Path, PathBuf};

use walkdir::WalkDir;

use crate::{Titolo, nomi};

pub(crate) struct Scansione {
    pub video: Vec<PathBuf>,
    /// Falso se qualcosa non si è potuto leggere (disco scollegato, permessi):
    /// i file mancanti allora non vanno considerati eliminati.
    pub completa: bool,
}

pub(crate) fn scansiona(cartella: &Path) -> Scansione {
    let mut esito = Scansione {
        video: vec![],
        completa: true,
    };
    for voce in WalkDir::new(cartella) {
        match voce {
            Ok(v) if v.file_type().is_file() && nomi::e_un_video(v.path()) => {
                esito.video.push(v.into_path());
            }
            Ok(_) => {}
            Err(_) => esito.completa = false,
        }
    }
    esito
}

/// Sceglie il risultato giusto, o nessuno: meglio un file da abbinare a mano
/// che uno abbinato male.
pub(crate) fn scegli(nome: &str, anno: Option<i64>, risultati: &[Titolo]) -> Option<i64> {
    let cercato = nomi::confrontabile(nome);
    let anno_ok = |t: &Titolo| match (anno, t.anno) {
        (Some(a), Some(b)) => (a - b).abs() <= 1,
        _ => anno.is_none(),
    };
    let uguale = |t: &&Titolo| {
        nomi::confrontabile(&t.titolo) == cercato
            || nomi::confrontabile(&t.titolo_originale) == cercato
    };
    risultati
        .iter()
        .find(|t| uguale(t) && anno_ok(t))
        // Titolo in una terza lingua: ci si fida di TMDB solo se l'anno torna.
        .or_else(|| risultati.first().filter(|t| anno.is_some() && anno_ok(t)))
        .map(|t| t.tmdb_id)
}
