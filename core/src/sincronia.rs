//! Sincronizzazione con Trakt e Simkl.
//!
//! Le modifiche locali passano da una coda su SQLite, svuotata prima di
//! leggere lo stato remoto. Quello remoto si confronta con la copia
//! precedente: si applicano solo le differenze, e solo se tutto lo
//! scaricamento è riuscito. Un errore non equivale mai a un elenco vuoto.

use std::collections::BTreeSet;

use rusqlite::{OptionalExtension, params};
use serde_json::Value;
use tokio::sync::Mutex;

use crate::{
    Catalogo, CodiceAccesso, Errore, Fase, Risultato, Servizio, StatoServizio, Tipo, Video,
    archivio::{Archivio, GIORNO},
    servizi::{ChiaveVisto, Istantanea, Opera, Operazione, Scaricato, Sospeso},
};

/// Trakt e Simkl non vogliono controlli più frequenti di uno al minuto.
const PAUSA_CONTROLLI: i64 = 60;
/// Oltre, "sta guardando" non è più vero e non si invia.
const VALIDITA_INIZIO: i64 = 120;
/// Oltre, una fine si registra con la sua data invece che come appena avvenuta.
const VALIDITA_FINE: i64 = 600;
const TENTATIVI: i64 = 10;
/// Titoli per richiesta nel primo invio.
const GRUPPO: usize = 100;
/// Durata convenzionale quando si conosce solo la percentuale.
const DURATA_IGNOTA: i64 = 100_000;

/// Una sincronizzazione alla volta, anche se il catalogo viene riaperto.
static LAVORO: Mutex<()> = Mutex::const_new(());

impl Catalogo {
    pub fn stato_servizi(&self) -> Risultato<Vec<StatoServizio>> {
        let archivio = self.archivio();
        Servizio::TUTTI
            .into_iter()
            .map(|s| archivio.stato_servizio(s))
            .collect()
    }

    /// Chiede il codice da inserire sul sito del servizio.
    pub async fn collega(&self, s: Servizio, client_id: &str) -> Risultato<CodiceAccesso> {
        let client_id = client_id.trim();
        let codice = self.cliente(s).inizia(client_id).await?;
        self.archivio().imposta_client_id(s, client_id)?;
        Ok(codice)
    }

    /// Attende l'autorizzazione. Falso se nel frattempo è stata annullata.
    pub async fn attendi_accesso(&self, s: Servizio) -> Risultato<bool> {
        let riuscito = self.cliente(s).attendi(|| self.ora()).await?;
        if riuscito {
            let _lavoro = LAVORO.lock().await;
            // Un altro account non deve ereditare la copia del precedente.
            self.archivio().azzera_servizio(s, true)?;
        }
        Ok(riuscito)
    }

    pub async fn annulla_accesso(&self, s: Servizio) {
        self.cliente(s).annulla().await;
    }

    /// Dimentica l'account. Ciò che è già in libreria resta com'è.
    pub async fn scollega(&self, s: Servizio) -> Risultato<()> {
        let _lavoro = LAVORO.lock().await;
        let id = self.archivio().client_id(s)?.unwrap_or_default();
        self.cliente(s).esci(&id).await?;
        self.archivio().azzera_servizio(s, false)
    }

    /// Segnala avvio, pausa o fine. Finisce in coda: la spedisce
    /// [`Catalogo::invia_modifiche`].
    pub fn segnala(
        &self,
        video: i64,
        fase: Fase,
        posizione_ms: i64,
        durata_ms: i64,
    ) -> Risultato<()> {
        // In pausa non si racconta nulla nemmeno a Trakt e Simkl.
        if durata_ms <= 0 || !self.registra_attivita()? {
            return Ok(());
        }
        let ora = self.ora();
        let mut archivio = self.archivio();
        let Some(mut opera) = archivio.video_per_id(video)?.as_ref().and_then(opera) else {
            return Ok(());
        };
        let visto = crate::catalogo::e_visto(posizione_ms, durata_ms);
        let fase = match fase {
            Fase::Pausa if visto => Fase::Fine,
            Fase::Fine if !visto => Fase::Pausa,
            f => f,
        };
        let progresso = (posizione_ms.max(0) as f64 * 100.0 / durata_ms as f64).min(100.0);
        // Un file con più episodi: il primo segue la riproduzione, gli altri
        // risultano visti alla fine.
        let altri = opera.episodi.split_off(opera.episodi.len().min(1));
        let mut operazioni = vec![Operazione::Riproduzione {
            fase,
            opera: opera.clone(),
            progresso,
        }];
        if fase == Fase::Fine && !altri.is_empty() {
            opera.episodi = altri;
            operazioni.push(Operazione::Visti(vec![(opera, Some(ora))]));
        }
        for s in archivio.collegati()? {
            archivio.accoda(s, &operazioni, ora)?;
        }
        Ok(())
    }

    /// Spedisce le modifiche in coda. Restituisce ciò che è andato storto:
    /// il resto riparte al prossimo tentativo.
    pub async fn invia_modifiche(&self) -> Risultato<()> {
        let _lavoro = LAVORO.lock().await;
        let collegati = self.archivio().collegati()?;
        for s in collegati {
            let esito = self.svuota_coda(s).await;
            self.annota(s, esito)?;
        }
        Ok(())
    }

    /// Invia le modifiche e legge quelle fatte altrove.
    pub async fn sincronizza(&self) -> Risultato<()> {
        {
            let _lavoro = LAVORO.lock().await;
            let collegati = self.archivio().collegati()?;
            for s in collegati {
                let esito = self.sincronizza_servizio(s).await;
                self.annota(s, esito)?;
            }
        }
        // I titoli arrivati con la lista non hanno ancora una locandina.
        self.rinnova_metadati().await
    }

    /// Falso significa che il servizio non è stato contattato: l'eventuale
    /// errore di prima resta valido.
    fn annota(&self, s: Servizio, esito: Risultato<bool>) -> Risultato<()> {
        match esito {
            Ok(false) => Ok(()),
            Err(e @ (Errore::Database(_) | Errore::File(_))) => Err(e),
            altro => self
                .archivio()
                .annota_errore(s, altro.err().map(|e| e.to_string())),
        }
    }

    async fn sincronizza_servizio(&self, s: Servizio) -> Risultato<bool> {
        let inviato = self.svuota_coda(s).await?;
        let ora = self.ora();
        {
            let mut controlli = self.controlli();
            let ultimo = &mut controlli[s as usize];
            if ultimo.is_some_and(|u| ora - u < PAUSA_CONTROLLI) {
                return Ok(inviato);
            }
            *ultimo = Some(ora);
        }
        let (client_id, segnalibri, copia) = {
            let a = self.archivio();
            let id = a.client_id(s)?.unwrap_or_default();
            (id, a.segnalibri(s)?, a.istantanea(s)?)
        };
        let scaricato = self
            .cliente(s)
            .scarica((&client_id, ora), segnalibri.as_ref(), copia.clone())
            .await?;
        let prima_volta = segnalibri.is_none();
        {
            let mut archivio = self.archivio();
            let Some(nuovo) = scaricato else {
                archivio.annota_sincronia(s, ora)?;
                return Ok(true);
            };
            // Scollegato o modificato durante lo scaricamento: si rifà dopo.
            if !archivio.collegati()?.contains(&s) || archivio.modifiche_in_coda(s)? {
                self.controlli()[s as usize] = None;
                return Ok(true);
            }
            archivio.applica(s, &copia, &nuovo, ora)?;
            if prima_volta {
                archivio.accoda_iniziali(s, &nuovo, ora)?;
            }
        }
        if prima_volta {
            self.svuota_coda(s).await?;
        }
        Ok(true)
    }

    /// Vero se c'era qualcosa da inviare.
    async fn svuota_coda(&self, s: Servizio) -> Risultato<bool> {
        let mut inviato = false;
        let mut rifiuto = None;
        loop {
            let ora = self.ora();
            let (client_id, voce) = {
                let a = self.archivio();
                (a.client_id(s)?.unwrap_or_default(), a.prossima(s)?)
            };
            let Some((id, operazione, creata_il)) = voce else {
                break;
            };
            inviato = true;
            let esito = match attuale(operazione, ora - creata_il, creata_il) {
                Some(o) => self.invia(s, (&client_id, ora), o).await,
                None => Ok(()),
            };
            match esito {
                Ok(()) => {}
                Err(e @ Errore::Rifiutata(..)) => rifiuto = Some(e),
                Err(e) => {
                    // Un guasto che riguarda sempre la stessa modifica non deve
                    // bloccare le altre per sempre.
                    if matches!(e, Errore::StatoServizio(..) | Errore::RispostaServizio(_)) {
                        self.archivio().conta_tentativo(id)?;
                    }
                    return Err(e);
                }
            }
            self.archivio().togli_dalla_coda(id)?;
        }
        rifiuto.map_or(Ok(inviato), Err)
    }

    async fn invia(
        &self,
        s: Servizio,
        chi: (&str, i64),
        mut operazione: Operazione,
    ) -> Risultato<()> {
        if let (
            Servizio::Simkl,
            Operazione::Lista {
                voci,
                dentro: false,
            },
        ) = (s, &mut operazione)
        {
            let ammessi = self.solo_da_vedere(chi).await?;
            voci.retain(|v| ammessi.contains(v));
        }
        let titolo = match &operazione {
            Operazione::Riproduzione { opera, .. } => self
                .archivio()
                .titolo(opera.tipo, opera.id)?
                .map(|t| (t.titolo_originale, t.anno)),
            _ => None,
        };
        self.cliente(s)
            .invia(chi, &operazione, titolo, |ts| self.archivio().iso(ts))
            .await
    }

    /// Titoli che su Simkl sono, in questo momento, solo da vedere. Togliere
    /// gli altri cancellerebbe anche la loro cronologia.
    async fn solo_da_vedere(&self, chi: (&str, i64)) -> Risultato<BTreeSet<(Tipo, i64)>> {
        let s = Servizio::Simkl;
        let (segnalibri, copia) = {
            let a = self.archivio();
            (a.segnalibri(s)?, a.istantanea(s)?)
        };
        let nuovo = self
            .cliente(s)
            .scarica(chi, segnalibri.as_ref(), copia.clone())
            .await?;
        let copia = nuovo.map_or(copia, |n| n.istantanea);
        let visti: BTreeSet<_> = copia.visti.keys().map(|k| (k.1, k.2)).collect();
        Ok(copia
            .lista
            .iter()
            .map(|k| (k.1, k.2))
            .filter(|k| !visti.contains(k))
            .collect())
    }
}

/// Il film o gli episodi contenuti nel file, se riconosciuti.
fn opera(v: &Video) -> Option<Opera> {
    let id = v.tmdb_id?;
    Some(match v.tipo {
        Tipo::Film => Opera {
            tipo: v.tipo,
            id,
            stagione: 0,
            episodi: vec![],
        },
        Tipo::Serie => {
            let primo = v.episodio?;
            Opera {
                tipo: v.tipo,
                id,
                stagione: v.stagione.unwrap_or(1),
                episodi: (primo..=v.episodio_fine.unwrap_or(primo)).collect(),
            }
        }
    })
}

/// Adatta un'operazione rimasta in coda al tempo trascorso.
fn attuale(operazione: Operazione, eta: i64, creata_il: i64) -> Option<Operazione> {
    match operazione {
        Operazione::Riproduzione {
            fase: Fase::Inizio, ..
        } if eta > VALIDITA_INIZIO => None,
        Operazione::Riproduzione {
            fase: Fase::Pausa, ..
        } if eta > GIORNO => None,
        Operazione::Riproduzione {
            fase: Fase::Fine,
            opera,
            ..
        } if eta > VALIDITA_FINE => Some(Operazione::Visti(vec![(opera, Some(creata_il))])),
        altra => Some(altra),
    }
}

type Pulita = (Tipo, i64, i64, i64);

fn pulita(k: &ChiaveVisto) -> Pulita {
    (k.1, k.2, k.3, k.4)
}

/// Condizione che lega un video a stagione ed episodio di una copia remota.
/// Un file con più episodi conta come il suo ultimo.
const STESSO: &str = "video.tipo = r.tipo AND video.tmdb_id = r.tmdb_id
    AND r.stagione = iif(video.tipo = 'film', 0, coalesce(video.stagione, 1))
    AND r.episodio = iif(video.tipo = 'film', 0, coalesce(video.episodio_fine, video.episodio))";

impl Archivio {
    /// Data nel formato richiesto dai servizi.
    fn iso(&self, ora: i64) -> Risultato<String> {
        Ok(self.db.query_row(
            "SELECT strftime('%Y-%m-%dT%H:%M:%SZ', ?1, 'unixepoch')",
            [ora],
            |r| r.get(0),
        )?)
    }

    fn stato_servizio(&self, s: Servizio) -> Risultato<StatoServizio> {
        let riga = self
            .db
            .query_row(
                "SELECT client_id, collegato, sincronizzato_il, errore,
                        (SELECT count(*) FROM coda WHERE servizio = nome)
                 FROM servizi WHERE nome = ?1",
                [s.chiave()],
                |r| {
                    Ok(StatoServizio {
                        servizio: s,
                        client_id: r.get(0)?,
                        collegato: r.get(1)?,
                        sincronizzato_il: r.get(2)?,
                        errore: r.get(3)?,
                        in_coda: r.get(4)?,
                    })
                },
            )
            .optional()?;
        Ok(riga.unwrap_or(StatoServizio {
            servizio: s,
            client_id: String::new(),
            collegato: false,
            sincronizzato_il: None,
            errore: None,
            in_coda: 0,
        }))
    }

    pub(crate) fn collegati(&self) -> Risultato<Vec<Servizio>> {
        let mut presenti = vec![];
        for s in Servizio::TUTTI {
            if self.stato_servizio(s)?.collegato {
                presenti.push(s);
            }
        }
        Ok(presenti)
    }

    fn client_id(&self, s: Servizio) -> Risultato<Option<String>> {
        Ok(self
            .db
            .query_row(
                "SELECT client_id FROM servizi WHERE nome = ?1",
                [s.chiave()],
                |r| r.get(0),
            )
            .optional()?)
    }

    fn imposta_client_id(&self, s: Servizio, id: &str) -> Risultato<()> {
        self.db.execute(
            "INSERT INTO servizi (nome, client_id) VALUES (?1, ?2)
             ON CONFLICT DO UPDATE SET client_id = excluded.client_id",
            [s.chiave(), id],
        )?;
        Ok(())
    }

    fn azzera_servizio(&mut self, s: Servizio, collegato: bool) -> Risultato<()> {
        let tx = self.db.transaction()?;
        for tabella in ["visti_remoti", "lista_remota", "coda"] {
            tx.execute(
                &format!("DELETE FROM {tabella} WHERE servizio = ?1"),
                [s.chiave()],
            )?;
        }
        tx.execute(
            "UPDATE servizi SET collegato = ?2, segnalibri = NULL, sincronizzato_il = NULL,
                                errore = NULL WHERE nome = ?1",
            params![s.chiave(), collegato],
        )?;
        Ok(tx.commit()?)
    }

    fn annota_errore(&self, s: Servizio, errore: Option<String>) -> Risultato<()> {
        self.db.execute(
            "UPDATE servizi SET errore = ?2 WHERE nome = ?1",
            params![s.chiave(), errore],
        )?;
        Ok(())
    }

    fn annota_sincronia(&self, s: Servizio, ora: i64) -> Risultato<()> {
        self.db.execute(
            "UPDATE servizi SET sincronizzato_il = ?2 WHERE nome = ?1",
            params![s.chiave(), ora],
        )?;
        Ok(())
    }

    fn segnalibri(&self, s: Servizio) -> Risultato<Option<Value>> {
        let testo: Option<String> = self
            .db
            .query_row(
                "SELECT segnalibri FROM servizi WHERE nome = ?1",
                [s.chiave()],
                |r| r.get(0),
            )
            .optional()?
            .flatten();
        Ok(testo.map(|t| serde_json::from_str(&t)).transpose()?)
    }

    fn istantanea(&self, s: Servizio) -> Risultato<Istantanea> {
        let mut copia = Istantanea::default();
        let mut query = self.db.prepare_cached(
            "SELECT elemento, tipo, tmdb_id, stagione, episodio, visto_il
             FROM visti_remoti WHERE servizio = ?1",
        )?;
        let mut righe = query.query([s.chiave()])?;
        while let Some(r) = righe.next()? {
            let tipo = Tipo::da_nome(&r.get::<_, String>(1)?);
            let chiave = (r.get(0)?, tipo, r.get(2)?, r.get(3)?, r.get(4)?);
            copia.visti.insert(chiave, r.get(5)?);
        }
        let mut query = self.db.prepare_cached(
            "SELECT elemento, tipo, tmdb_id FROM lista_remota WHERE servizio = ?1",
        )?;
        let mut righe = query.query([s.chiave()])?;
        while let Some(r) = righe.next()? {
            let tipo = Tipo::da_nome(&r.get::<_, String>(1)?);
            copia.lista.insert((r.get(0)?, tipo, r.get(2)?));
        }
        Ok(copia)
    }

    /// Accoda operazioni di riproduzione e modifiche. Un nuovo stato rende
    /// inutili gli avvii in attesa e le pause dello stesso titolo.
    pub(crate) fn accoda(
        &mut self,
        s: Servizio,
        operazioni: &[Operazione],
        ora: i64,
    ) -> Risultato<()> {
        let superate: Vec<i64> = {
            let nuove: Vec<&Opera> = operazioni
                .iter()
                .filter_map(|o| match o {
                    Operazione::Riproduzione { opera, .. } => Some(opera),
                    _ => None,
                })
                .collect();
            self.in_coda(s)?
                .into_iter()
                .filter(|(_, o, _)| match o {
                    Operazione::Riproduzione {
                        fase: Fase::Inizio, ..
                    } => !nuove.is_empty(),
                    Operazione::Riproduzione {
                        fase: Fase::Pausa,
                        opera,
                        ..
                    } => nuove.contains(&opera),
                    _ => false,
                })
                .map(|(id, ..)| id)
                .collect()
        };
        let tx = self.db.transaction()?;
        for id in superate {
            tx.execute("DELETE FROM coda WHERE id = ?1", [id])?;
        }
        for o in operazioni {
            tx.execute(
                "INSERT INTO coda (servizio, operazione, creata_il) VALUES (?1, ?2, ?3)",
                params![s.chiave(), serde_json::to_string(o)?, ora],
            )?;
        }
        Ok(tx.commit()?)
    }

    fn in_coda(&self, s: Servizio) -> Risultato<Vec<(i64, Operazione, i64)>> {
        let mut query = self.db.prepare_cached(
            "SELECT id, operazione, creata_il FROM coda WHERE servizio = ?1 ORDER BY id",
        )?;
        let righe = query.query_map([s.chiave()], |r| {
            Ok((r.get(0)?, r.get::<_, String>(1)?, r.get(2)?))
        })?;
        righe
            .map(|r| {
                let (id, o, il) = r?;
                Ok((id, serde_json::from_str(&o)?, il))
            })
            .collect()
    }

    fn prossima(&self, s: Servizio) -> Risultato<Option<(i64, Operazione, i64)>> {
        Ok(self.in_coda(s)?.into_iter().next())
    }

    /// Vero se ci sono modifiche che lo stato remoto non contiene ancora.
    fn modifiche_in_coda(&self, s: Servizio) -> Risultato<bool> {
        Ok(self.in_coda(s)?.iter().any(|(_, o, _)| {
            !matches!(
                o,
                Operazione::Riproduzione {
                    fase: Fase::Inizio | Fase::Pausa,
                    ..
                }
            )
        }))
    }

    fn togli_dalla_coda(&self, id: i64) -> Risultato<()> {
        self.db.execute("DELETE FROM coda WHERE id = ?1", [id])?;
        Ok(())
    }

    fn conta_tentativo(&self, id: i64) -> Risultato<()> {
        self.db.execute(
            "UPDATE coda SET tentativi = tentativi + 1 WHERE id = ?1",
            [id],
        )?;
        self.db.execute(
            "DELETE FROM coda WHERE id = ?1 AND tentativi >= ?2",
            [id, TENTATIVI],
        )?;
        Ok(())
    }

    fn video_per_id(&self, id: i64) -> Risultato<Option<Video>> {
        Ok(self.video("id = ?1", [id])?.into_iter().next())
    }

    /// Accoda per ogni servizio un "visto" o "non visto" deciso a mano.
    pub(crate) fn segnala_visto(&mut self, video: i64, visto: bool, ora: i64) -> Risultato<()> {
        let Some(o) = self.video_per_id(video)?.as_ref().and_then(opera) else {
            return Ok(());
        };
        for s in self.collegati()? {
            let mut o = o.clone();
            if visto {
                // Trakt non riconosce i doppioni: si invia solo ciò che manca.
                let manca = |e: &i64| Risultato::Ok(!self.e_visto_su(s, &o, *e)?);
                if o.tipo == Tipo::Film {
                    if !manca(&0)? {
                        continue;
                    }
                } else {
                    let episodi = o
                        .episodi
                        .iter()
                        .map(|e| Ok((*e, manca(e)?)))
                        .collect::<Risultato<Vec<_>>>()?;
                    o.episodi = episodi.into_iter().filter(|e| e.1).map(|e| e.0).collect();
                    if o.episodi.is_empty() {
                        continue;
                    }
                }
                self.accoda(s, &[Operazione::Visti(vec![(o, Some(ora))])], ora)?;
            } else {
                self.accoda(s, &[Operazione::NonVisto(o)], ora)?;
            }
        }
        if !visto {
            // Altrimenti la copia lo segnerebbe di nuovo come visto.
            self.db.execute(
                "DELETE FROM visti_remoti AS r WHERE tipo = ?1 AND tmdb_id = ?2 AND stagione = ?3
                 AND (tipo = 'film' OR episodio BETWEEN ?4 AND ?5)",
                params![
                    o.tipo.nome(),
                    o.id,
                    o.stagione,
                    o.episodi.first(),
                    o.episodi.last()
                ],
            )?;
        }
        Ok(())
    }

    fn e_visto_su(&self, s: Servizio, o: &Opera, episodio: i64) -> Risultato<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS (SELECT 1 FROM visti_remoti WHERE servizio = ?1 AND tipo = ?2
             AND tmdb_id = ?3 AND stagione = ?4 AND episodio = ?5)",
            params![s.chiave(), o.tipo.nome(), o.id, o.stagione, episodio],
            |r| r.get(0),
        )?)
    }

    pub(crate) fn segnala_lista(
        &mut self,
        tipo: Tipo,
        id: i64,
        dentro: bool,
        ora: i64,
    ) -> Risultato<()> {
        for s in self.collegati()? {
            let voci = vec![(tipo, id)];
            self.accoda(s, &[Operazione::Lista { voci, dentro }], ora)?;
        }
        Ok(())
    }

    /// Porta in locale le differenze tra la copia di prima e quella nuova.
    fn applica(
        &mut self,
        s: Servizio,
        prima: &Istantanea,
        dopo: &Scaricato,
        ora: i64,
    ) -> Risultato<()> {
        let nuova = &dopo.istantanea;
        let tx = self.db.transaction()?;
        for k in prima.visti.keys().filter(|k| !nuova.visti.contains_key(k)) {
            tx.prepare_cached(
                "DELETE FROM visti_remoti WHERE servizio = ?1 AND elemento = ?2 AND tipo = ?3
                 AND tmdb_id = ?4 AND stagione = ?5 AND episodio = ?6",
            )?
            .execute(params![s.chiave(), k.0, k.1.nome(), k.2, k.3, k.4])?;
        }
        for (k, il) in &nuova.visti {
            if prima.visti.get(k) != Some(il) {
                tx.prepare_cached(
                    "INSERT INTO visti_remoti VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)
                     ON CONFLICT DO UPDATE SET visto_il = excluded.visto_il",
                )?
                .execute(params![
                    s.chiave(),
                    k.0,
                    k.1.nome(),
                    k.2,
                    k.3,
                    k.4,
                    il
                ])?;
            }
        }
        for k in prima.lista.difference(&nuova.lista) {
            tx.execute(
                "DELETE FROM lista_remota WHERE servizio = ?1 AND elemento = ?2 AND tipo = ?3
                 AND tmdb_id = ?4",
                params![s.chiave(), k.0, k.1.nome(), k.2],
            )?;
        }
        for k in nuova.lista.difference(&prima.lista) {
            tx.execute(
                "INSERT INTO lista_remota VALUES (?1, ?2, ?3, ?4)",
                params![s.chiave(), k.0, k.1.nome(), k.2],
            )?;
        }

        // Tolti altrove, e non presenti sull'altro servizio.
        let prima_visti: BTreeSet<Pulita> = prima.visti.keys().map(pulita).collect();
        let dopo_visti: BTreeSet<Pulita> = nuova.visti.keys().map(pulita).collect();
        for (tipo, id, stagione, episodio) in prima_visti.difference(&dopo_visti) {
            tx.prepare_cached(&format!(
                "UPDATE video SET visto = 0, posizione_ms = 0
                 FROM (SELECT ?1 AS tipo, ?2 AS tmdb_id, ?3 AS stagione, ?4 AS episodio) r
                 WHERE visto AND {STESSO} AND NOT EXISTS (
                   SELECT 1 FROM visti_remoti x WHERE x.tipo = ?1 AND x.tmdb_id = ?2
                   AND x.stagione = ?3 AND x.episodio = ?4)"
            ))?
            .execute(params![tipo.nome(), id, stagione, episodio])?;
            tx.prepare_cached(
                "UPDATE visioni SET visto = 0, visto_il = NULL, posizione_ms = 0
                 WHERE visto AND tipo = ?1 AND tmdb_id = ?2 AND stagione = ?3 AND episodio = ?4
                   AND NOT EXISTS (
                     SELECT 1 FROM visti_remoti x WHERE x.tipo = ?1 AND x.tmdb_id = ?2
                     AND x.stagione = ?3 AND x.episodio = ?4)",
            )?
            .execute(params![tipo.nome(), id, stagione, episodio])?;
        }
        let prima_lista: BTreeSet<_> = prima.lista.iter().map(|k| (k.1, k.2)).collect();
        let dopo_lista: BTreeSet<_> = nuova.lista.iter().map(|k| (k.1, k.2)).collect();
        for (tipo, id) in prima_lista.difference(&dopo_lista) {
            tx.execute(
                "DELETE FROM lista WHERE tipo = ?1 AND tmdb_id = ?2 AND NOT EXISTS (
                   SELECT 1 FROM lista_remota WHERE tipo = ?1 AND tmdb_id = ?2)",
                params![tipo.nome(), id],
            )?;
        }
        for (tipo, id) in dopo_lista.difference(&prima_lista) {
            tx.execute(
                "INSERT INTO lista VALUES (?1, ?2, ?3) ON CONFLICT DO NOTHING",
                params![tipo.nome(), id, ora],
            )?;
        }
        for x in &dopo.sospesi {
            applica_sospeso(&tx, x)?;
        }
        tx.execute(
            "UPDATE servizi SET segnalibri = ?2, sincronizzato_il = ?3 WHERE nome = ?1",
            params![s.chiave(), dopo.segnalibri.to_string(), ora],
        )?;
        tx.commit()?;
        self.applica_visti()
    }

    /// Segna visti i file che risultano visti altrove, compresi quelli
    /// aggiunti dopo. Una visione locale più recente ha la precedenza.
    pub(crate) fn applica_visti(&mut self) -> Risultato<()> {
        self.db.execute(
            &format!(
                "UPDATE video SET visto = 1, posizione_ms = 0, guardato_il = r.il
                 FROM (SELECT tipo, tmdb_id, stagione, episodio,
                              max(coalesce(unixepoch(visto_il), 1)) AS il
                       FROM visti_remoti GROUP BY 1, 2, 3, 4) r
                 WHERE NOT visto AND {STESSO} AND r.il > coalesce(video.guardato_il, 0)"
            ),
            [],
        )?;
        self.allinea_visioni()
    }

    /// Al primo collegamento: ciò che c'è qui e non sul servizio.
    fn accoda_iniziali(&mut self, s: Servizio, remoto: &Scaricato, ora: i64) -> Risultato<()> {
        let gia: BTreeSet<Pulita> = remoto.istantanea.visti.keys().map(pulita).collect();
        let mut visti: std::collections::BTreeMap<Pulita, Option<i64>> = Default::default();
        for v in self.video("visto AND tmdb_id IS NOT NULL", [])? {
            let Some(o) = opera(&v) else { continue };
            let il: Option<i64> =
                self.db
                    .query_row("SELECT guardato_il FROM video WHERE id = ?1", [v.id], |r| {
                        r.get(0)
                    })?;
            let episodi = if o.tipo == Tipo::Film {
                vec![0]
            } else {
                o.episodi
            };
            for e in episodi {
                let k = (o.tipo, o.id, o.stagione, e);
                if !gia.contains(&k) {
                    let voce = visti.entry(k).or_default();
                    *voce = (*voce).max(il);
                }
            }
        }
        let visti: Vec<_> = visti
            .into_iter()
            .map(|((tipo, id, stagione, e), il)| {
                let episodi = if tipo == Tipo::Film { vec![] } else { vec![e] };
                let o = Opera {
                    tipo,
                    id,
                    stagione,
                    episodi,
                };
                (o, il)
            })
            .collect();
        let lista: Vec<(Tipo, i64)> = {
            let mut query = self.db.prepare_cached("SELECT tipo, tmdb_id FROM lista")?;
            let righe = query.query_map([], |r| {
                Ok((Tipo::da_nome(&r.get::<_, String>(0)?), r.get(1)?))
            })?;
            // Un titolo già iniziato altrove non deve tornare "da vedere".
            righe
                .filter(|r| r.as_ref().map_or(true, |k| !remoto.noti.contains(k)))
                .collect::<Result<_, _>>()?
        };
        let operazioni: Vec<_> = visti
            .chunks(GRUPPO)
            .map(|c| Operazione::Visti(c.to_vec()))
            .chain(lista.chunks(GRUPPO).map(|c| Operazione::Lista {
                voci: c.to_vec(),
                dentro: true,
            }))
            .collect();
        self.accoda(s, &operazioni, ora)
    }
}

/// Riprende da un punto salvato altrove, se è più recente di quello locale.
/// Il minuto di margine evita di rileggere le proprie pause.
fn applica_sospeso(tx: &rusqlite::Transaction, x: &Sospeso) -> Risultato<()> {
    tx.execute(
        &format!(
            "UPDATE video SET
               posizione_ms = CAST(iif(durata_ms > 0, durata_ms, {DURATA_IGNOTA}) * ?5 / 100 AS INTEGER),
               durata_ms = iif(durata_ms > 0, durata_ms, {DURATA_IGNOTA}),
               guardato_il = unixepoch(?6)
             FROM (SELECT ?1 AS tipo, ?2 AS tmdb_id, ?3 AS stagione, ?4 AS episodio) r
             WHERE NOT visto AND {STESSO}
               AND unixepoch(?6) > coalesce(video.guardato_il, 0) + 60"
        ),
        params![
            x.tipo.nome(),
            x.id,
            x.stagione,
            x.episodio,
            x.percento.clamp(0.0, 100.0),
            x.il
        ],
    )?;
    Ok(())
}
