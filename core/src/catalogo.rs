use std::{
    path::Path,
    sync::{Mutex, MutexGuard, PoisonError},
    time::{SystemTime, UNIX_EPOCH},
};

use futures::future::join_all;

use crate::{
    Dettaglio, Errore, RigaHome, Risultato, Sorgente, Tipo, Titolo, Tmdb,
    archivio::{Archivio, GIORNO},
};

const TTL_DETTAGLI: i64 = 14 * GIORNO;
const TTL_RIGA: i64 = GIORNO;
const MASSIMO_RICERCA: u32 = 40;

type Orologio = Box<dyn Fn() -> i64 + Send + Sync>;

/// Punto d'ingresso del catalogo. Le letture usano sempre SQLite; la rete
/// serve solo ad aggiornarlo, e un suo errore non cancella mai i dati.
pub struct Catalogo {
    archivio: Mutex<Archivio>,
    tmdb: Tmdb,
    ora: Orologio,
}

/// Esito dell'aggiornamento di una riga della Home.
#[derive(Debug)]
pub struct EsitoRiga {
    pub id: i64,
    pub nome: String,
    pub esito: Risultato<usize>,
}

impl Catalogo {
    pub fn apri(percorso: impl AsRef<Path>, tmdb: Tmdb) -> Risultato<Self> {
        Self::con(Archivio::apri(percorso.as_ref())?, tmdb, Box::new(adesso))
    }

    /// Catalogo temporaneo con un orologio a scelta: serve ai test.
    pub fn in_memoria(
        tmdb: Tmdb,
        ora: impl Fn() -> i64 + Send + Sync + 'static,
    ) -> Risultato<Self> {
        Self::con(Archivio::in_memoria()?, tmdb, Box::new(ora))
    }

    fn con(mut archivio: Archivio, tmdb: Tmdb, ora: Orologio) -> Risultato<Self> {
        archivio.imposta_lingua(tmdb.lingua())?;
        archivio.elimina_scaduti(ora())?;
        // Solo al primo avvio: chi rimuove le righe non deve ritrovarle.
        if !archivio.impostata("righe_iniziali")? {
            for (nome, sorgente) in righe_iniziali() {
                archivio.aggiungi_riga(nome, &sorgente, TTL_RIGA)?;
            }
            archivio.imposta("righe_iniziali", "1")?;
        }
        Ok(Self {
            archivio: Mutex::new(archivio),
            tmdb,
            ora,
        })
    }

    /// Le righe della Home come sono ora in locale, senza usare la rete.
    pub fn home(&self) -> Risultato<Vec<RigaHome>> {
        let ora = (self.ora)();
        let archivio = self.archivio();
        archivio.elimina_scaduti(ora)?;
        archivio.righe(ora)
    }

    /// Riscarica le righe scadute, o tutte se `forza`. Una riga che fallisce
    /// conserva i titoli che aveva e non ferma le altre.
    pub async fn aggiorna_home(&self, forza: bool) -> Risultato<Vec<EsitoRiga>> {
        let righe = self.archivio().righe((self.ora)())?;
        let lavori = righe
            .into_iter()
            .filter(|r| forza || r.scaduta)
            .map(async |r| EsitoRiga {
                esito: self.aggiorna_riga(r.id, &r.sorgente).await,
                id: r.id,
                nome: r.nome,
            });
        Ok(join_all(lavori).await)
    }

    async fn aggiorna_riga(&self, id: i64, sorgente: &Sorgente) -> Risultato<usize> {
        let titoli = self.tmdb.elenco(sorgente).await?;
        self.archivio().riempi_riga(id, &titoli, (self.ora)())?;
        Ok(titoli.len())
    }

    pub fn aggiungi_riga(&self, nome: &str, sorgente: &Sorgente) -> Risultato<i64> {
        self.archivio().aggiungi_riga(nome, sorgente, TTL_RIGA)
    }

    pub fn rimuovi_riga(&self, id: i64) -> Risultato<bool> {
        self.archivio().rimuovi_riga(id)
    }

    /// Ricerca immediata tra i titoli già in locale.
    pub fn cerca_locale(&self, testo: &str) -> Risultato<Vec<Titolo>> {
        self.archivio().cerca(testo, MASSIMO_RICERCA)
    }

    /// Ricerca su TMDB. I risultati restano poi disponibili in locale.
    pub async fn cerca(&self, testo: &str) -> Risultato<Vec<Titolo>> {
        let testo = testo.trim();
        if testo.is_empty() {
            return Ok(vec![]);
        }
        let titoli = self.tmdb.cerca(testo).await?;
        self.archivio().salva_titoli(&titoli, (self.ora)())?;
        Ok(titoli)
    }

    /// Scheda completa: dalla cache se recente, altrimenti da TMDB. Senza rete
    /// si accontenta della copia vecchia.
    pub async fn dettaglio(&self, tipo: Tipo, id: i64) -> Risultato<Dettaglio> {
        let ora = (self.ora)();
        let locale = {
            let archivio = self.archivio();
            archivio.elimina_scaduti(ora)?;
            archivio.dettaglio(tipo, id)?
        };
        let copia = match locale {
            Some((json, il)) => {
                let d = Dettaglio::da_json(&json, tipo);
                if let Some(d) = d.as_ref().filter(|_| il + TTL_DETTAGLI > ora) {
                    return Ok(d.clone());
                }
                d
            }
            None => None,
        };
        let json = match self.tmdb.dettaglio(tipo, id).await {
            Ok(json) => json,
            // Un titolo tolto da TMDB o un token errato vanno segnalati.
            Err(e @ (Errore::NonTrovato | Errore::Token)) => return Err(e),
            Err(e) => return copia.ok_or(e),
        };
        let dettaglio = Dettaglio::da_json(&json, tipo).ok_or(Errore::NonTrovato)?;
        self.archivio()
            .salva_dettaglio(&dettaglio.titolo, &json, ora)?;
        Ok(dettaglio)
    }

    fn archivio(&self) -> MutexGuard<'_, Archivio> {
        // Le scritture sono transazioni: dopo un panic il database è coerente.
        self.archivio.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

fn adesso() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_or(0, |d| d.as_secs() as i64)
}

fn righe_iniziali() -> [(&'static str, Sorgente); 5] {
    let scopri = |tipo, filtri: &[(&str, &str)]| Sorgente::Scopri {
        tipo,
        filtri: filtri
            .iter()
            .map(|(k, v)| ((*k).to_owned(), (*v).to_owned()))
            .collect(),
    };
    [
        ("Tendenze della settimana", Sorgente::Tendenze),
        ("Film popolari", scopri(Tipo::Film, &[])),
        (
            "Serie popolari",
            scopri(
                Tipo::Serie,
                // Senza notiziari, reality, soap e talk show, che dominano la classifica.
                &[
                    ("without_genres", "10763,10764,10766,10767"),
                    ("vote_count.gte", "200"),
                ],
            ),
        ),
        (
            "Film più votati",
            scopri(
                Tipo::Film,
                &[("sort_by", "vote_average.desc"), ("vote_count.gte", "5000")],
            ),
        ),
        (
            "Cinema italiano",
            scopri(
                Tipo::Film,
                &[("with_original_language", "it"), ("vote_count.gte", "200")],
            ),
        ),
    ]
}
