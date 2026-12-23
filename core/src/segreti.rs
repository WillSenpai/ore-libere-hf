//! Token: nel Gestore credenziali su Windows, in file leggibili solo
//! dall'utente altrove.

use std::{
    collections::HashMap,
    path::{Path, PathBuf},
    sync::{Mutex, PoisonError},
};

use crate::{Errore, Risultato};

#[cfg(windows)]
mod sistema {
    use super::*;

    /// Una credenziale contiene al massimo 2560 byte.
    const PEZZO: usize = 2500;

    fn voce(nome: &str) -> Risultato<keyring::Entry> {
        // Le prove non devono toccare i token veri.
        let servizio = if cfg!(test) {
            "Studio (prova)"
        } else {
            "Studio"
        };
        keyring::Entry::new(servizio, nome).map_err(errore)
    }

    fn errore(e: keyring::Error) -> Errore {
        Errore::Segreto(e.to_string())
    }

    fn pezzo(nome: &str, i: usize) -> String {
        format!("{nome}-{i}")
    }

    pub fn leggi(_: &Path, nome: &str) -> Risultato<Option<String>> {
        match voce(nome)?.get_password() {
            Ok(t) => Ok(Some(t)),
            Err(keyring::Error::NoEntry) => Ok(None),
            Err(e) => Err(errore(e)),
        }
    }

    pub fn scrivi(_: &Path, nome: &str, token: &str) -> Risultato<()> {
        voce(nome)?.set_password(token).map_err(errore)
    }

    /// Per valori lunghi: diviso in più credenziali, l'ultima più corta.
    pub fn leggi_lungo(_: &Path, nome: &str) -> Risultato<Option<String>> {
        let mut tutto = vec![];
        for i in 0.. {
            match voce(&pezzo(nome, i))?.get_secret() {
                Ok(p) => {
                    let ultimo = p.len() < PEZZO;
                    tutto.extend(p);
                    if ultimo {
                        break;
                    }
                }
                Err(keyring::Error::NoEntry) => return Ok(None),
                Err(e) => return Err(errore(e)),
            }
        }
        String::from_utf8(tutto)
            .map(Some)
            .map_err(|e| Errore::Segreto(e.to_string()))
    }

    pub fn scrivi_lungo(_: &Path, nome: &str, valore: &str) -> Risultato<()> {
        let dati = valore.as_bytes();
        for i in 0..=dati.len() / PEZZO {
            let fine = dati.len().min((i + 1) * PEZZO);
            voce(&pezzo(nome, i))?
                .set_secret(&dati[i * PEZZO..fine])
                .map_err(errore)?;
        }
        Ok(())
    }

    pub fn elimina(_: &Path, nome: &str) -> Risultato<()> {
        for i in 0.. {
            match voce(&pezzo(nome, i))?.delete_credential() {
                Ok(()) => {}
                Err(keyring::Error::NoEntry) => break,
                Err(e) => return Err(errore(e)),
            }
        }
        Ok(())
    }

    #[cfg(test)]
    pub fn elimina_breve(nome: &str) {
        voce(nome).unwrap().delete_credential().unwrap();
    }
}

#[cfg(not(windows))]
mod sistema {
    use std::{fs, io::Write, os::unix::fs::OpenOptionsExt};

    use super::*;

    fn file(cartella: &Path, nome: &str) -> PathBuf {
        cartella.join(format!("token-{nome}"))
    }

    pub fn leggi(cartella: &Path, nome: &str) -> Risultato<Option<String>> {
        match fs::read_to_string(file(cartella, nome)) {
            Ok(t) => Ok(Some(t)),
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(e) => Err(Errore::Segreto(e.to_string())),
        }
    }

    /// Scrive a parte e poi rinomina: mai un token a metà.
    pub fn scrivi(cartella: &Path, nome: &str, token: &str) -> Risultato<()> {
        let parziale = file(cartella, &format!("{nome}.parziale"));
        let mut f = fs::OpenOptions::new()
            .write(true)
            .create(true)
            .truncate(true)
            .mode(0o600)
            .open(&parziale)?;
        f.write_all(token.as_bytes())?;
        f.sync_all()?;
        Ok(fs::rename(parziale, file(cartella, nome))?)
    }

    pub use self::{leggi as leggi_lungo, scrivi as scrivi_lungo};

    pub fn elimina(cartella: &Path, nome: &str) -> Risultato<()> {
        match fs::remove_file(file(cartella, nome)) {
            Err(e) if e.kind() != std::io::ErrorKind::NotFound => Err(e.into()),
            _ => Ok(()),
        }
    }
}

pub(crate) use sistema::{leggi, scrivi};

/// Dove stanno le credenziali di Trakt e Simkl.
pub(crate) enum Deposito {
    Sistema(PathBuf),
    /// Solo per i cataloghi temporanei.
    Memoria(Mutex<HashMap<String, String>>),
}

impl Deposito {
    pub fn in_memoria() -> Self {
        Self::Memoria(Mutex::default())
    }

    pub fn leggi(&self, nome: &str) -> Risultato<Option<String>> {
        match self {
            Self::Sistema(c) => sistema::leggi_lungo(c, nome),
            Self::Memoria(m) => Ok(blocca(m).get(nome).cloned()),
        }
    }

    pub fn scrivi(&self, nome: &str, valore: &str) -> Risultato<()> {
        match self {
            Self::Sistema(c) => sistema::scrivi_lungo(c, nome, valore),
            Self::Memoria(m) => {
                blocca(m).insert(nome.to_owned(), valore.to_owned());
                Ok(())
            }
        }
    }

    pub fn elimina(&self, nome: &str) -> Risultato<()> {
        match self {
            Self::Sistema(c) => sistema::elimina(c, nome),
            Self::Memoria(m) => {
                blocca(m).remove(nome);
                Ok(())
            }
        }
    }
}

fn blocca<T>(m: &Mutex<T>) -> std::sync::MutexGuard<'_, T> {
    m.lock().unwrap_or_else(PoisonError::into_inner)
}

#[cfg(test)]
mod prove {
    use super::*;

    #[test]
    fn conserva_e_sostituisce() {
        let cartella = std::env::temp_dir().join(format!("studio-token-{}", std::process::id()));
        std::fs::create_dir_all(&cartella).unwrap();
        // I token di TMDB superano i 200 caratteri.
        let token = "e".repeat(300);
        scrivi(&cartella, "tmdb", &token).unwrap();
        assert_eq!(
            leggi(&cartella, "tmdb").unwrap().as_deref(),
            Some(token.as_str())
        );
        scrivi(&cartella, "tmdb", "nuovo").unwrap();
        assert_eq!(leggi(&cartella, "tmdb").unwrap().as_deref(), Some("nuovo"));
        #[cfg(windows)]
        sistema::elimina_breve("tmdb");

        let deposito = Deposito::Sistema(cartella.clone());
        assert_eq!(deposito.leggi("trakt").unwrap(), None);
        // Più lungo di una credenziale di Windows, poi esatto, poi corto.
        for n in [6000, 2500, 40] {
            let valore = "z".repeat(n);
            deposito.scrivi("trakt", &valore).unwrap();
            assert_eq!(deposito.leggi("trakt").unwrap(), Some(valore));
        }
        deposito.elimina("trakt").unwrap();
        assert_eq!(deposito.leggi("trakt").unwrap(), None);
        std::fs::remove_dir_all(&cartella).unwrap();
    }
}
