use std::{
    collections::HashSet,
    path::{Path, PathBuf},
    sync::{
        Mutex, MutexGuard, PoisonError,
        atomic::{AtomicU64, Ordering},
    },
    time::{Duration, SystemTime, UNIX_EPOCH},
};

use futures::future::join_all;

use crate::{
    Dettaglio, Episodio, Errore, EsitoLibreria, Immagine, RigaHome, Risultato, Sorgente, Tipo,
    Titolo, Tmdb, Video, VoceContinua,
    archivio::{Archivio, ETA_MASSIMA, GIORNO},
    libreria, nomi,
    segreti::Deposito,
    servizi::{Cliente, Indirizzi, Servizio},
    url_immagine,
};

const TTL_DETTAGLI: i64 = 14 * GIORNO;
const TTL_RIGA: i64 = GIORNO;
/// I metadati di libreria e lista si rinnovano ben prima della scadenza.
const TTL_LIBRERIA: i64 = 30 * GIORNO;
/// Dopo quanto si riprova a cercare un file che TMDB non conosceva.
const TTL_RICERCA: i64 = 7 * GIORNO;
const RICERCHE_INSIEME: usize = 8;
const MASSIMO_CONTINUA: usize = 20;
const MASSIMO_RICERCA: u32 = 40;

type Orologio = Box<dyn Fn() -> i64 + Send + Sync>;

/// Punto d'ingresso del catalogo. Le letture usano sempre SQLite; la rete
/// serve solo ad aggiornarlo, e un suo errore non cancella mai i dati.
pub struct Catalogo {
    archivio: Mutex<Archivio>,
    tmdb: Tmdb,
    ora: Orologio,
    immagini: PathBuf,
    clienti: [Cliente; 2],
    /// Ultimo controllo di ogni servizio.
    controlli: Mutex<[Option<i64>; 2]>,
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
        let percorso = percorso.as_ref();
        let immagini = percorso.with_file_name("immagini");
        elimina_immagini_vecchie(&immagini);
        let cartella = percorso.parent().unwrap_or(Path::new("")).to_owned();
        let cliente = |s| {
            let deposito = Deposito::Sistema(cartella.clone());
            Cliente::nuovo(s, Indirizzi::veri(s), deposito)
        };
        Self::con(
            Archivio::apri(percorso)?,
            tmdb,
            Box::new(adesso),
            immagini,
            [cliente(Servizio::Trakt)?, cliente(Servizio::Simkl)?],
        )
    }

    /// Catalogo temporaneo con un orologio a scelta: serve ai test.
    pub fn in_memoria(
        tmdb: Tmdb,
        ora: impl Fn() -> i64 + Send + Sync + 'static,
    ) -> Risultato<Self> {
        Self::in_memoria_con(tmdb, ora, Servizio::TUTTI.map(Indirizzi::veri))
    }

    /// Come [`Catalogo::in_memoria`], con altri indirizzi per Trakt e Simkl.
    pub fn in_memoria_con(
        tmdb: Tmdb,
        ora: impl Fn() -> i64 + Send + Sync + 'static,
        [trakt, simkl]: [Indirizzi; 2],
    ) -> Risultato<Self> {
        let immagini = std::env::temp_dir().join("studio-immagini");
        let cliente = |s, i| Cliente::nuovo(s, i, Deposito::in_memoria());
        let clienti = [
            cliente(Servizio::Trakt, trakt)?,
            cliente(Servizio::Simkl, simkl)?,
        ];
        Self::con(
            Archivio::in_memoria()?,
            tmdb,
            Box::new(ora),
            immagini,
            clienti,
        )
    }

    fn con(
        mut archivio: Archivio,
        tmdb: Tmdb,
        ora: Orologio,
        immagini: PathBuf,
        clienti: [Cliente; 2],
    ) -> Risultato<Self> {
        archivio.imposta_lingua(tmdb.lingua())?;
        archivio.elimina_scaduti(ora())?;
        // Solo al primo avvio: chi rimuove le righe non deve ritrovarle.
        if archivio.impostazione("righe_iniziali")?.is_none() {
            for (nome, sorgente) in righe_iniziali() {
                archivio.aggiungi_riga(nome, &sorgente, TTL_RIGA)?;
            }
            archivio.imposta("righe_iniziali", "1")?;
        }
        Ok(Self {
            archivio: Mutex::new(archivio),
            tmdb,
            ora,
            immagini,
            clienti,
            controlli: Mutex::default(),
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
                let d = Dettaglio::da_json(&json, tipo, self.tmdb.paese());
                if let Some(d) = d.as_ref().filter(|_| il + TTL_DETTAGLI > ora) {
                    return Ok(d.clone());
                }
                d
            }
            None => None,
        };
        match self.scarica_dettaglio(tipo, id).await {
            Ok(d) => Ok(d),
            // Un titolo tolto da TMDB o un token errato vanno segnalati.
            Err(e @ (Errore::NonTrovato | Errore::Token)) => Err(e),
            Err(e) => copia.ok_or(e),
        }
    }

    async fn scarica_dettaglio(&self, tipo: Tipo, id: i64) -> Risultato<Dettaglio> {
        let json = self.tmdb.dettaglio(tipo, id).await?;
        let dettaglio =
            Dettaglio::da_json(&json, tipo, self.tmdb.paese()).ok_or(Errore::NonTrovato)?;
        self.archivio()
            .salva_dettaglio(&dettaglio.titolo, &json, (self.ora)())?;
        Ok(dettaglio)
    }

    /// Episodi di una stagione, con le stesse regole di [`Catalogo::dettaglio`].
    pub async fn episodi(&self, serie: i64, stagione: i64) -> Risultato<Vec<Episodio>> {
        let ora = (self.ora)();
        let copia = self.archivio().stagione(serie, stagione)?;
        if let Some((json, _)) = copia.as_ref().filter(|(_, il)| il + TTL_DETTAGLI > ora) {
            return Ok(Episodio::da_stagione(json));
        }
        match self.tmdb.stagione(serie, stagione).await {
            Ok(json) => {
                self.archivio()
                    .salva_stagione(serie, stagione, &json, ora)?;
                Ok(Episodio::da_stagione(&json))
            }
            Err(e @ (Errore::NonTrovato | Errore::Token)) => Err(e),
            Err(e) => copia.map(|(json, _)| Episodio::da_stagione(&json)).ok_or(e),
        }
    }

    /// Controlla che TMDB accetti il token.
    pub async fn verifica_token(&self) -> Risultato<()> {
        self.tmdb.verifica().await
    }

    /// File locale di un'immagine TMDB, scaricata solo la prima volta.
    pub async fn immagine(&self, percorso: &str, formato: Immagine) -> Risultato<PathBuf> {
        let nome = percorso.trim_start_matches('/');
        let valido = |c: char| c.is_ascii_alphanumeric() || matches!(c, '.' | '-' | '_');
        if nome.is_empty() || nome.starts_with('.') || !nome.chars().all(valido) {
            return Err(Errore::NonTrovato);
        }
        let file = self.immagini.join(format!("{}-{nome}", formato.taglia()));
        if file.is_file() {
            return Ok(file);
        }
        let dati = self
            .tmdb
            .scarica_immagine(&url_immagine(&format!("/{nome}"), formato))
            .await?;
        std::fs::create_dir_all(&self.immagini)?;
        // Scrittura a parte e poi rinomina: mai file a metà.
        static NUMERO: AtomicU64 = AtomicU64::new(0);
        let parziale = file.with_extension(format!(
            "{}-{}.parziale",
            std::process::id(),
            NUMERO.fetch_add(1, Ordering::Relaxed)
        ));
        std::fs::write(&parziale, dati)?;
        if let Err(e) = std::fs::rename(&parziale, &file) {
            let _ = std::fs::remove_file(&parziale);
            // Un'altra richiesta può averla appena salvata.
            if !file.is_file() {
                return Err(e.into());
            }
        }
        Ok(file)
    }

    pub fn cartelle(&self) -> Risultato<Vec<String>> {
        let cartelle = self.archivio().cartelle()?;
        Ok(cartelle.into_iter().map(|(_, p)| p).collect())
    }

    pub fn aggiungi_cartella(&self, percorso: &str) -> Risultato<()> {
        self.archivio().aggiungi_cartella(percorso)
    }

    /// Toglie la cartella dalla libreria, senza toccare i file.
    pub fn rimuovi_cartella(&self, percorso: &str) -> Risultato<()> {
        self.archivio().rimuovi_cartella(percorso)
    }

    /// Rilegge le cartelle, abbina i file nuovi e rinnova i metadati.
    /// Senza rete la scansione vale comunque.
    pub async fn aggiorna_libreria(&self) -> Risultato<EsitoLibreria> {
        let mut esito = EsitoLibreria::default();
        let cartelle = self.archivio().cartelle()?;
        for (id, percorso) in cartelle {
            let radice = PathBuf::from(&percorso);
            let scansione = tokio::task::spawn_blocking(move || libreria::scansiona(&radice))
                .await
                .map_err(std::io::Error::other)?;
            let trovati: Vec<_> = scansione
                .video
                .iter()
                .filter_map(|v| Some((v.to_str()?.to_owned(), nomi::leggi(v))))
                .collect();
            self.archivio()
                .salva_scansione(id, &trovati, scansione.completa)?;
            if !scansione.completa {
                esito.cartelle_non_lette.push(percorso);
            }
        }
        if let Err(e) = self.abbina_nuovi().await {
            esito.errore = Some(e.to_string());
        }
        (esito.video, esito.da_abbinare) = self.archivio().conta_video()?;
        Ok(esito)
    }

    async fn abbina_nuovi(&self) -> Risultato<()> {
        let ora = (self.ora)();
        let da_cercare = self.archivio().da_cercare(ora - TTL_RICERCA)?;
        for gruppo in da_cercare.chunks(RICERCHE_INSIEME) {
            for (chiave, id) in join_all(gruppo.iter().map(|c| self.trova(c))).await {
                self.archivio().segna_cercato(chiave, id?, ora)?;
            }
        }
        // Un file nuovo può essere già stato visto altrove.
        self.archivio().applica_visti()?;
        self.rinnova_metadati().await
    }

    /// Schede dei titoli in libreria e in lista che mancano o sono vecchie.
    pub(crate) async fn rinnova_metadati(&self) -> Risultato<()> {
        let mancanti = self
            .archivio()
            .senza_metadati((self.ora)() - TTL_LIBRERIA)?;
        for gruppo in mancanti.chunks(RICERCHE_INSIEME) {
            let lavori = gruppo.iter().map(|(t, id)| self.scarica_dettaglio(*t, *id));
            for r in join_all(lavori).await {
                match r {
                    Ok(_) | Err(Errore::NonTrovato) => {}
                    Err(e) => return Err(e),
                }
            }
        }
        Ok(())
    }

    async fn trova<'a>(&self, chiave: &'a Chiave) -> (&'a Chiave, Risultato<Option<i64>>) {
        let (tipo, nome, anno) = chiave;
        let cerca = async || {
            let mut risultati = self.tmdb.cerca_tipo(*tipo, nome, *anno).await?;
            if risultati.is_empty() && anno.is_some() {
                risultati = self.tmdb.cerca_tipo(*tipo, nome, None).await?;
            }
            Ok(libreria::scegli(nome, *anno, &risultati))
        };
        (chiave, cerca().await)
    }

    /// Titoli di cui esiste almeno un file.
    pub fn libreria(&self) -> Risultato<Vec<Titolo>> {
        self.archivio().libreria()
    }

    pub fn non_abbinati(&self) -> Risultato<Vec<Video>> {
        self.archivio().non_abbinati()
    }

    pub fn video_di(&self, tipo: Tipo, id: i64) -> Risultato<Vec<Video>> {
        self.archivio().video_di(tipo, id)
    }

    /// Corregge l'abbinamento di un file e di quelli con lo stesso nome.
    pub async fn abbina(&self, video: i64, tipo: Tipo, id: i64) -> Risultato<()> {
        self.dettaglio(tipo, id).await?;
        self.archivio().abbina(video, tipo, id)
    }

    /// Salva il punto di visione. Oltre il 90% il video è considerato visto.
    pub fn salva_visione(&self, video: i64, posizione_ms: i64, durata_ms: i64) -> Risultato<()> {
        if durata_ms <= 0 {
            return Ok(());
        }
        let visto = e_visto(posizione_ms, durata_ms);
        let posizione = if visto { 0 } else { posizione_ms.max(0) };
        self.archivio()
            .salva_visione(video, posizione, durata_ms, visto, (self.ora)())
    }

    pub fn segna_visto(&self, video: i64, visto: bool) -> Risultato<()> {
        let mut archivio = self.archivio();
        archivio.segna_visto(video, visto)?;
        archivio.segnala_visto(video, visto, (self.ora)())
    }

    /// Un elemento per titolo: il video interrotto oppure, se finito, il
    /// prossimo episodio non visto presente in libreria.
    pub fn continua(&self) -> Risultato<Vec<VoceContinua>> {
        let archivio = self.archivio();
        let mut gia = HashSet::new();
        let mut voci = vec![];
        for v in archivio.guardati()? {
            let Some(id) = v.tmdb_id else { continue };
            let tipo = v.tipo;
            if !gia.insert((v.tipo, id)) {
                continue;
            }
            let video = if !v.visto {
                (v.posizione_ms > 0).then_some(v)
            } else if v.tipo == Tipo::Serie {
                let dopo = (v.stagione, v.episodio_fine.or(v.episodio));
                archivio
                    .video_di(v.tipo, id)?
                    .into_iter()
                    .find(|x| !x.visto && (x.stagione, x.episodio) > dopo)
            } else {
                None
            };
            if let (Some(video), Some(titolo)) = (video, archivio.titolo(tipo, id)?) {
                voci.push(VoceContinua { titolo, video });
            }
            if voci.len() == MASSIMO_CONTINUA {
                break;
            }
        }
        Ok(voci)
    }

    pub fn lista(&self) -> Risultato<Vec<Titolo>> {
        self.archivio().lista()
    }

    pub fn in_lista(&self, tipo: Tipo, id: i64) -> Risultato<bool> {
        self.archivio().in_lista(tipo, id)
    }

    pub fn imposta_lista(&self, tipo: Tipo, id: i64, dentro: bool) -> Risultato<()> {
        let ora = (self.ora)();
        let mut archivio = self.archivio();
        archivio.imposta_lista(tipo, id, dentro, ora)?;
        archivio.segnala_lista(tipo, id, dentro, ora)
    }

    pub fn impostazione(&self, chiave: &str) -> Risultato<Option<String>> {
        self.archivio().impostazione(chiave)
    }

    pub fn imposta(&self, chiave: &str, valore: &str) -> Risultato<()> {
        self.archivio().imposta(chiave, valore)
    }

    pub(crate) fn ora(&self) -> i64 {
        (self.ora)()
    }

    pub(crate) fn cliente(&self, s: Servizio) -> &Cliente {
        &self.clienti[s as usize]
    }

    pub(crate) fn controlli(&self) -> MutexGuard<'_, [Option<i64>; 2]> {
        self.controlli
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
    }

    pub(crate) fn archivio(&self) -> MutexGuard<'_, Archivio> {
        // Le scritture sono transazioni: dopo un panic il database è coerente.
        self.archivio.lock().unwrap_or_else(PoisonError::into_inner)
    }
}

/// Oltre il 90% restano i titoli di coda.
pub(crate) fn e_visto(posizione_ms: i64, durata_ms: i64) -> bool {
    posizione_ms.saturating_mul(10) >= durata_ms.saturating_mul(9)
}

type Chiave = (Tipo, String, Option<i64>);

fn elimina_immagini_vecchie(cartella: &Path) {
    let massimo = Duration::from_secs(ETA_MASSIMA as u64);
    for voce in std::fs::read_dir(cartella).into_iter().flatten().flatten() {
        let vecchia = voce
            .metadata()
            .and_then(|m| m.modified())
            .is_ok_and(|m| m.elapsed().is_ok_and(|eta| eta > massimo));
        if vecchia {
            let _ = std::fs::remove_file(voce.path());
        }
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
