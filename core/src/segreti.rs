//! Token TMDB: nel Gestore credenziali su Windows, in un file leggibile solo
//! dall'utente altrove.

use std::path::Path;

use crate::{Errore, Risultato};

#[cfg(windows)]
mod sistema {
    use super::*;

    fn voce() -> Risultato<keyring::Entry> {
        // Le prove non devono toccare il token vero.
        let servizio = if cfg!(test) {
            "Studio (prova)"
        } else {
            "Studio"
        };
        keyring::Entry::new(servizio, "tmdb").map_err(errore)
    }

    fn errore(e: keyring::Error) -> Errore {
        Errore::Segreto(e.to_string())
    }

    pub fn leggi(_: &Path) -> Risultato<Option<String>> {
        match voce()?.get_password() {
            Ok(t) => Ok(Some(t)),
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(e) => Err(errore(e)),
        }
    }

    pub fn scrivi(_: &Path, token: &str) -> Risultato<()> {
        voce()?.set_password(token).map_err(errore)
    }

    #[cfg(test)]
    pub fn elimina() {
        voce().unwrap().delete_credential().unwrap();
    }
}

#[cfg(not(windows))]
mod sistema {
    use std::{fs, io::Write, os::unix::fs::OpenOptionsExt};

    use super::*;

    const NOME: &str = "token-tmdb";

    pub fn leggi(cartella: &Path) -> Risultato<Option<String>> {
        match fs::read_to_string(cartella.join(NOME)) {
            Ok(t) => Ok(Some(t)),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(Errore::Segreto(e.to_string())),
        }
    }

    pub fn scrivi(cartella: &Path, token: &str) -> Risultato<()> {
        let mut file = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(cartella.join(NOME))?;
        Ok(file.write_all(token.as_bytes())?)
    }
}

pub(crate) use sistema::{leggi, scrivi};

#[cfg(test)]
mod prove {
    use super::*;

    #[test]
    fn conserva_e_sostituisce() {
        let cartella = std::env::temp_dir().join(format!("studio-token-{}", std::process::id()));
        std::fs::create_dir_all(&cartella).unwrap();
        // I token di TMDB superano i 200 caratteri.
        let token = "e".repeat(300);
        scrivi(&cartella, &token).unwrap();
        assert_eq!(leggi(&cartella).unwrap().as_deref(), Some(token.as_str()));
        scrivi(&cartella, "nuovo").unwrap();
        assert_eq!(leggi(&cartella).unwrap().as_deref(), Some("nuovo"));
        std::fs::remove_dir_all(&cartella).unwrap();
        #[cfg(windows)]
        sistema::elimina();
    }
}
