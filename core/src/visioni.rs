//! Attività su film ed episodi: punto di ripresa, visto e sessioni.
//!
//! La chiave è l'opera, non il file: file e stream aggiornano la stessa voce.
//! La tabella `video` conserva una copia per i file, usata da Trakt e Simkl;
//! gli stream non la toccano, quindi non finiscono mai nella loro coda.

use std::collections::{BTreeSet, HashMap, HashSet};

use rusqlite::{Connection, OptionalExtension, Row, params};
use serde_json::Value;

use crate::{
    Catalogo, Errore, RifOpera, Riproduzione, Risultato, StatoTitolo, Tipo, Titolo, Video, Visione,
    VoceContinua,
    archivio::{Archivio, GIORNO},
    catalogo::e_visto,
    servizi::{Opera, Operazione},
};

const MASSIMO_CONTINUA: usize = 20;
/// "0" se l'utente ha messo in pausa la registrazione.
const REGISTRA: &str = "registra_attivita";

const COLONNE: &str = "tipo, tmdb_id, addon_id, episodio_id, stagione, episodio, titolo, immagine,
                       posizione_ms, durata_ms, visto, guardato_il, nascosta_il, origine";

/// Le righe di un titolo: per id TMDB, o per quello degli addon.
const DEL_TITOLO: &str = "tipo = ?1 AND (tmdb_id = ?2 OR addon_id = ?3)";

struct Riga {
    v: Visione,
    nascosta: bool,
    da_file: bool,
}

impl Catalogo {
    /// Salva il punto di visione di un file o di uno stream. Restituisce la
    /// sessione da ripassare al salvataggio successivo.
    pub fn registra(&self, r: &Riproduzione) -> Risultato<Option<i64>> {
        if r.durata_ms <= 0 || !self.registra_attivita()? {
            return Ok(None);
        }
        self.archivio().registra(r, self.ora())
    }

    /// Salva il punto di visione di un file. Oltre il 90% è considerato visto.
    pub fn salva_visione(&self, video: i64, posizione_ms: i64, durata_ms: i64) -> Risultato<()> {
        self.registra(&Riproduzione {
            video: Some(video),
            opera: None,
            posizione_ms,
            durata_ms,
            guardati_ms: 0,
            sessione: None,
        })
        .map(drop)
    }

    pub fn registra_attivita(&self) -> Risultato<bool> {
        Ok(self.archivio().impostazione(REGISTRA)?.as_deref() != Some("0"))
    }

    pub fn imposta_registra_attivita(&self, attiva: bool) -> Risultato<()> {
        self.archivio()
            .imposta(REGISTRA, if attiva { "1" } else { "0" })
    }

    /// Segna a mano un file, e gli episodi che contiene.
    pub fn segna_visto(&self, video: i64, visto: bool) -> Risultato<()> {
        let ora = self.ora();
        let mut archivio = self.archivio();
        archivio.segna_file(video, visto, ora)?;
        archivio.segnala_visto(video, visto, ora)
    }

    /// Segna a mano film o episodi, anche senza file. Trakt e Simkl lo sanno
    /// solo per ciò che è in libreria.
    pub fn segna_opere(&self, opere: &[RifOpera], visto: bool) -> Risultato<()> {
        let ora = self.ora();
        let mut archivio = self.archivio();
        let mut fatti = HashSet::new();
        for o in opere {
            let o = archivio.riconosci(o)?;
            match archivio.file_di(&o)? {
                Some(v) => {
                    if fatti.insert(v.id) {
                        archivio.segna_file(v.id, visto, ora)?;
                        archivio.segnala_visto(v.id, visto, ora)?;
                    }
                }
                None => segna(&archivio.db, &o, visto, ora)?,
            }
        }
        Ok(())
    }

    /// Toglie un titolo da "Continua a guardare" finché non si riprende.
    pub fn nascondi(&self, o: &RifOpera) -> Risultato<()> {
        self.archivio().db.execute(
            &format!("UPDATE visioni SET nascosta_il = ?4 WHERE {DEL_TITOLO}"),
            params![o.tipo.nome(), o.tmdb_id, o.addon_id, self.ora()],
        )?;
        Ok(())
    }

    /// Dimentica un titolo, o tutto, anche nelle copie dei vecchi dati e in ciò
    /// che aspetta di partire. Quello che è già su Trakt e Simkl resta lì.
    pub fn cancella_attivita(&self, titolo: Option<&RifOpera>) -> Risultato<()> {
        let mut archivio = self.archivio();
        archivio.db.pragma_update(None, "secure_delete", true)?;
        let tx = archivio.db.transaction()?;
        dimentica(&tx, titolo)?;
        match titolo {
            Some(o) => tx.execute(
                &format!("DELETE FROM visioni WHERE {DEL_TITOLO}"),
                params![o.tipo.nome(), o.tmdb_id, o.addon_id],
            )?,
            None => tx.execute("DELETE FROM visioni", [])?,
        };
        tx.commit()?;
        svuota_registro(&archivio.db)?;
        // Per ultime: una copia rovinata si segnala, ma non ferma il resto.
        pulisci_copie(&archivio.db, titolo)
    }

    /// Lo stato di un film o di tutti gli episodi conosciuti di una serie.
    pub fn visioni_di(
        &self,
        tipo: Tipo,
        tmdb_id: Option<i64>,
        addon_id: Option<&str>,
    ) -> Risultato<Vec<Visione>> {
        let righe = self.archivio().visioni(
            &format!("{DEL_TITOLO} ORDER BY stagione, episodio"),
            params![tipo.nome(), tmdb_id, addon_id],
        )?;
        Ok(righe.into_iter().map(|r| r.v).collect())
    }

    /// Lo stato di una sola opera: serve a riprendere uno stream.
    pub fn visione(&self, o: &RifOpera) -> Risultato<Option<Visione>> {
        let archivio = self.archivio();
        let o = archivio.riconosci(o)?;
        let Some(id) = trova(&archivio.db, &o)? else {
            return Ok(None);
        };
        Ok(archivio.visioni("id = ?1", [id])?.pop().map(|r| r.v))
    }

    /// Lo stato di ogni titolo con attività, per i segni sulle locandine.
    pub fn stati(&self) -> Risultato<Vec<StatoTitolo>> {
        self.archivio().stati()
    }

    /// Un elemento per titolo, dal più recente: ciò che si è interrotto oppure,
    /// se finito, il prossimo episodio non visto.
    pub fn continua(&self) -> Risultato<Vec<VoceContinua>> {
        self.archivio().continua()
    }

    /// Porta qui i punti salvati dalle versioni che usavano `cronologia.json`.
    pub fn importa_cronologia(&self, json: &str) -> Risultato<i64> {
        let voci: Vec<Value> = serde_json::from_str(json)?;
        let mut archivio = self.archivio();
        let mut importate = 0;
        for v in &voci {
            importate += i64::from(archivio.importa(v)?);
        }
        Ok(importate)
    }

    /// Riconosce su TMDB i titoli aperti solo dagli addon e ne scarica le
    /// schede, che servono per le locandine e per il prossimo episodio.
    pub async fn completa_visioni(&self) -> Risultato<()> {
        self.riconosci_visioni().await?;
        self.rinnova_metadati().await
    }

    pub(crate) async fn riconosci_visioni(&self) -> Risultato<()> {
        // Il blocco sull'archivio non deve durare quanto una richiesta di rete.
        let ignoti = self.archivio().da_riconoscere()?;
        for (tipo, imdb) in ignoti {
            let noto = self.archivio().tmdb_di(tipo, &imdb)?;
            let tmdb = match noto {
                Some(id) => Some(id),
                None => self.tmdb().trova_imdb(tipo, &imdb).await?,
            };
            if let Some(id) = tmdb {
                self.archivio().assegna_tmdb(tipo, &imdb, id)?;
            }
        }
        Ok(())
    }
}

impl Archivio {
    fn registra(&mut self, r: &Riproduzione, ora: i64) -> Risultato<Option<i64>> {
        let visto = e_visto(r.posizione_ms, r.durata_ms);
        let posizione = if visto { 0 } else { r.posizione_ms.max(0) };
        let (opere, origine) = match (r.video, &r.opera) {
            (Some(id), _) => match self.video("id = ?1", [id])?.pop() {
                Some(v) => (self.opere(&v)?, "file"),
                None => return Ok(None),
            },
            (None, Some(o)) => (vec![self.riconosci(o)?], "stream"),
            (None, None) => return Ok(None),
        };
        let tx = self.db.transaction()?;
        if let Some(id) = r.video {
            // Rivedere l'inizio di un titolo finito non lo rende "non visto".
            tx.execute(
                "UPDATE video SET posizione_ms = ?2, durata_ms = ?3, visto = visto OR ?4,
                                  guardato_il = ?5 WHERE id = ?1",
                params![id, posizione, r.durata_ms, visto, ora],
            )?;
        }
        let mut sessione = None;
        for (i, o) in opere.iter().enumerate() {
            let id = trova_o_crea(&tx, o)?;
            tx.execute(
                "UPDATE visioni SET posizione_ms = ?2, durata_ms = ?3, visto = visto OR ?4,
                   visto_il = iif(?4, ?5, visto_il), guardato_il = ?5, nascosta_il = NULL,
                   origine = ?6 WHERE id = ?1",
                params![id, posizione, r.durata_ms, visto, ora, origine],
            )?;
            if i == 0 {
                sessione = Some(salva_sessione(&tx, id, r, visto, origine, ora)?);
            }
        }
        tx.commit()?;
        Ok(sessione)
    }

    /// Segna tutti i file delle stesse opere: una seconda copia rimasta com'era
    /// farebbe tornare lo stato di prima.
    fn segna_file(&mut self, video: i64, visto: bool, ora: i64) -> Risultato<()> {
        let Some(v) = self.video("id = ?1", [video])?.pop() else {
            return Ok(());
        };
        let opere = self.opere(&v)?;
        let mut file = vec![video];
        if let Some(id) = v.tmdb_id {
            let simili = self.video("tipo = ?1 AND tmdb_id = ?2", params![v.tipo.nome(), id])?;
            file.extend(
                simili
                    .iter()
                    .filter(|x| chiavi(x).iter().any(|k| chiavi(&v).contains(k)))
                    .map(|x| x.id),
            );
        }
        let tx = self.db.transaction()?;
        for id in file {
            tx.execute(
                "UPDATE video SET visto = ?2, posizione_ms = 0 WHERE id = ?1",
                params![id, visto],
            )?;
        }
        for o in &opere {
            segna(&tx, o, visto, ora)?;
        }
        Ok(tx.commit()?)
    }

    /// Riporta nelle visioni ciò che è cambiato sui file: abbinamenti nuovi e
    /// modifiche arrivate da Trakt o Simkl. Ripeterla non cambia nulla.
    pub(crate) fn allinea_visioni(&mut self) -> Risultato<()> {
        let date: HashMap<i64, i64> = {
            let mut query = self.db.prepare_cached(
                "SELECT id, guardato_il FROM video WHERE guardato_il IS NOT NULL",
            )?;
            let righe = query.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
            righe.collect::<Result<_, _>>()?
        };
        let mut lavori = vec![];
        for v in self.video(
            "tmdb_id IS NOT NULL AND (visto OR guardato_il IS NOT NULL)",
            [],
        )? {
            lavori.push((self.opere(&v)?, date.get(&v.id).copied(), v));
        }
        let tx = self.db.transaction()?;
        for (opere, il, v) in lavori {
            for o in opere {
                let id = trova_o_crea(&tx, &o)?;
                tx.execute(
                    "UPDATE visioni SET visto = 1, visto_il = ?2 WHERE id = ?1 AND NOT visto AND ?3",
                    params![id, il, v.visto],
                )?;
                tx.execute(
                    "UPDATE visioni SET posizione_ms = ?2, durata_ms = ?3, guardato_il = ?4,
                       nascosta_il = NULL, origine = 'file'
                     WHERE id = ?1 AND ?4 > coalesce(guardato_il, 0)",
                    params![id, v.posizione_ms, v.durata_ms, il],
                )?;
            }
        }
        Ok(tx.commit()?)
    }

    /// Dopo un nuovo abbinamento sposta l'attività dal titolo sbagliato.
    pub(crate) fn sposta_visioni(&mut self, prima: &[Video]) -> Risultato<()> {
        for vecchio in prima.iter().filter(|v| v.tmdb_id.is_some()) {
            let Some(nuovo) = self.video("id = ?1", [vecchio.id])?.pop() else {
                continue;
            };
            let (da, a) = (chiavi(vecchio), chiavi(&nuovo));
            let nuove = self.opere(&nuovo)?;
            for ((da, a), opera) in da.into_iter().zip(a).zip(nuove) {
                if (vecchio.tipo, vecchio.tmdb_id, da) == (nuovo.tipo, nuovo.tmdb_id, a) {
                    continue;
                }
                let tx = self.db.transaction()?;
                let id: Option<i64> = tx
                    .query_row(
                        "SELECT id FROM visioni WHERE tipo = ?1 AND tmdb_id = ?2 AND stagione = ?3
                         AND episodio = ?4 AND origine = 'file'",
                        params![vecchio.tipo.nome(), vecchio.tmdb_id, da.0, da.1],
                        |r| r.get(0),
                    )
                    .optional()?;
                if let Some(id) = id {
                    let verso = trova_o_crea(&tx, &opera)?;
                    // L'id degli addon era quello dell'altro titolo.
                    tx.execute(
                        "UPDATE visioni SET addon_id = NULL, episodio_id = NULL WHERE id = ?1",
                        [id],
                    )?;
                    unisci(&tx, id, verso)?;
                }
                tx.commit()?;
            }
        }
        self.allinea_visioni()
    }

    /// Le opere contenute in un file; nessuna se non è abbinato.
    fn opere(&self, v: &Video) -> Risultato<Vec<RifOpera>> {
        let Some(id) = v.tmdb_id else {
            return Ok(vec![]);
        };
        let titolo = self.titolo(v.tipo, id)?.map(|t| t.titolo);
        let titolo = titolo.unwrap_or_else(|| v.nome.clone());
        Ok(chiavi(v)
            .into_iter()
            .map(|(stagione, episodio)| RifOpera {
                tipo: v.tipo,
                tmdb_id: Some(id),
                addon_id: None,
                episodio_id: None,
                stagione,
                episodio,
                titolo: titolo.clone(),
                immagine: None,
            })
            .collect())
    }

    /// Completa l'opera con l'id TMDB, se la scheda del titolo è già in locale.
    fn riconosci(&self, o: &RifOpera) -> Risultato<RifOpera> {
        let mut o = o.clone();
        if let (None, Some(addon)) = (o.tmdb_id, &o.addon_id) {
            o.tmdb_id = self.tmdb_di(o.tipo, addon)?;
        }
        Ok(o)
    }

    fn tmdb_di(&self, tipo: Tipo, imdb: &str) -> Risultato<Option<i64>> {
        Ok(self
            .db
            .query_row(
                "SELECT tmdb_id FROM titoli WHERE imdb_id = ?2 AND tipo = ?1",
                params![tipo.nome(), imdb],
                |r| r.get(0),
            )
            .optional()?)
    }

    fn imdb_di(&self, tipo: Tipo, tmdb: i64) -> Risultato<Option<String>> {
        Ok(self
            .db
            .query_row(
                "SELECT imdb_id FROM titoli WHERE tipo = ?1 AND tmdb_id = ?2",
                params![tipo.nome(), tmdb],
                |r| r.get(0),
            )
            .optional()?
            .flatten())
    }

    fn da_riconoscere(&self) -> Risultato<Vec<(Tipo, String)>> {
        let mut query = self.db.prepare_cached(
            "SELECT DISTINCT tipo, addon_id FROM visioni
             WHERE tmdb_id IS NULL AND addon_id GLOB 'tt[0-9]*'",
        )?;
        let righe = query.query_map([], |r| {
            Ok((Tipo::da_nome(&r.get::<_, String>(0)?), r.get(1)?))
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    fn assegna_tmdb(&mut self, tipo: Tipo, addon: &str, tmdb: i64) -> Risultato<()> {
        let righe = self.visioni(
            "tipo = ?1 AND addon_id = ?2 AND tmdb_id IS NULL",
            params![tipo.nome(), addon],
        )?;
        let tx = self.db.transaction()?;
        for r in righe {
            let mut o = r.v.opera;
            o.tmdb_id = Some(tmdb);
            trova_o_crea(&tx, &o)?;
        }
        Ok(tx.commit()?)
    }

    /// Titoli guardati la cui scheda manca, o serie seguite di recente di cui
    /// possono essere usciti nuovi episodi.
    pub(crate) fn schede_da_visioni(&self, ora: i64) -> Risultato<Vec<(Tipo, i64)>> {
        let mut query = self.db.prepare_cached(
            "SELECT v.tipo, v.tmdb_id FROM visioni v
             LEFT JOIN titoli t ON t.tipo = v.tipo AND t.tmdb_id = v.tmdb_id
             WHERE v.tmdb_id IS NOT NULL
             GROUP BY v.tipo, v.tmdb_id
             HAVING max(t.dettagli_il) IS NULL
                 OR (v.tipo = 'serie' AND max(v.guardato_il) > ?1 AND max(t.dettagli_il) < ?2)",
        )?;
        let righe = query.query_map([ora - 90 * GIORNO, ora - 2 * GIORNO], |r| {
            Ok((Tipo::da_nome(&r.get::<_, String>(0)?), r.get(1)?))
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    fn visioni(&self, filtro: &str, parametri: impl rusqlite::Params) -> Risultato<Vec<Riga>> {
        let mut query = self
            .db
            .prepare_cached(&format!("SELECT {COLONNE} FROM visioni WHERE {filtro}"))?;
        let righe = query.query_map(parametri, riga)?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    /// Il file presente che contiene l'opera.
    fn file_di(&self, o: &RifOpera) -> Risultato<Option<Video>> {
        let Some(id) = o.tmdb_id else {
            return Ok(None);
        };
        Ok(self
            .video_di(o.tipo, id)?
            .into_iter()
            .find(|v| chiavi(v).contains(&(o.stagione, o.episodio))))
    }

    /// I file di un titolo con lo stato dell'opera: un film iniziato in
    /// streaming si riprende dallo stesso punto anche dal file.
    pub(crate) fn video_con_stato(&self, tipo: Tipo, id: i64) -> Risultato<Vec<Video>> {
        let stati: HashMap<_, _> = self
            .visioni("tipo = ?1 AND tmdb_id = ?2", params![tipo.nome(), id])?
            .into_iter()
            .map(|r| ((r.v.opera.stagione, r.v.opera.episodio), r.v))
            .collect();
        let mut video = self.video_di(tipo, id)?;
        for v in &mut video {
            let chiavi = chiavi(v);
            if chiavi.is_empty() {
                continue;
            }
            v.visto = chiavi.iter().all(|k| stati.get(k).is_some_and(|s| s.visto));
            // La posizione in un file con più episodi vale solo per quel file.
            if let ([k], true) = (&chiavi[..], stati.contains_key(&chiavi[0])) {
                v.posizione_ms = stati[k].posizione_ms;
                v.durata_ms = stati[k].durata_ms;
            }
        }
        Ok(video)
    }

    fn continua(&self) -> Risultato<Vec<VoceContinua>> {
        let mut gia = HashSet::new();
        let mut voci = vec![];
        // A parità di data vale l'ultimo episodio: un file può averne più d'uno.
        for r in self.visioni(
            "guardato_il IS NOT NULL
             ORDER BY guardato_il DESC, stagione DESC, episodio DESC, id DESC",
            [],
        )? {
            let o = &r.v.opera;
            let chiave = (
                o.tipo,
                o.tmdb_id,
                o.addon_id.clone().filter(|_| o.tmdb_id.is_none()),
            );
            if gia.contains(&chiave) {
                continue;
            }
            let file = match o.tmdb_id {
                Some(id) => self.video_con_stato(o.tipo, id)?,
                None => vec![],
            };
            let suo = file
                .iter()
                .find(|v| chiavi(v).contains(&(o.stagione, o.episodio)));
            // Guardato da un file che ora non c'è: non è detto che esista altrove.
            if r.da_file && suo.is_none() {
                continue;
            }
            gia.insert(chiave);
            if r.nascosta {
                continue;
            }
            let (video, visione) = if r.v.posizione_ms > 0 {
                (suo.cloned(), r.v)
            } else if r.v.visto && o.tipo == Tipo::Serie {
                match self.prossimo(&r, &file)? {
                    Some(p) => p,
                    None => continue,
                }
            } else {
                continue;
            };
            let titolo = match visione.opera.tmdb_id {
                Some(id) => self.titolo(visione.opera.tipo, id)?,
                None => None,
            };
            voci.push(VoceContinua {
                titolo: titolo.unwrap_or_else(|| di_riserva(&visione.opera)),
                video,
                visione,
            });
            if voci.len() == MASSIMO_CONTINUA {
                break;
            }
        }
        Ok(voci)
    }

    /// Il primo episodio non visto dopo quello finito: tra i file se si
    /// guardano quelli, altrimenti tra gli episodi già usciti.
    fn prossimo(&self, r: &Riga, file: &[Video]) -> Risultato<Option<(Option<Video>, Visione)>> {
        let o = &r.v.opera;
        let dopo = (o.stagione, o.episodio);
        let nuova = |(stagione, episodio), episodio_id| Visione {
            opera: RifOpera {
                stagione,
                episodio,
                episodio_id,
                ..o.clone()
            },
            posizione_ms: 0,
            durata_ms: 0,
            visto: false,
            guardato_il: r.v.guardato_il,
        };
        if r.da_file {
            return Ok(file
                .iter()
                .filter(|v| !v.visto)
                .find_map(|v| Some((v, *chiavi(v).first().filter(|k| **k > dopo)?)))
                .map(|(v, k)| (Some(v.clone()), nuova(k, None))));
        }
        let Some(id) = o.tmdb_id else {
            return Ok(None);
        };
        let usciti = self.usciti(id)?;
        // La numerazione dell'addon può non essere quella di TMDB: meglio non
        // proporre nulla che l'episodio sbagliato.
        if !usciti.contains(&dopo) {
            return Ok(None);
        }
        let visti = self.episodi_visti(id)?;
        let Some(k) = usciti.into_iter().find(|k| *k > dopo && !visti.contains(k)) else {
            return Ok(None);
        };
        let video = file.iter().find(|v| chiavi(v).contains(&k)).cloned();
        let addon = o.addon_id.clone().filter(|a| a.starts_with("tt"));
        let imdb = match addon {
            Some(a) => Some(a),
            None => self.imdb_di(o.tipo, id)?,
        };
        if video.is_none() && imdb.is_none() {
            return Ok(None);
        }
        let mut visione = nuova(k, imdb.as_ref().map(|i| format!("{i}:{}:{}", k.0, k.1)));
        visione.opera.addon_id = imdb;
        Ok(Some((video, visione)))
    }

    fn episodi_visti(&self, tmdb: i64) -> Risultato<BTreeSet<(i64, i64)>> {
        let righe = self.visioni("tipo = 'serie' AND tmdb_id = ?1 AND visto", [tmdb])?;
        Ok(righe
            .into_iter()
            .map(|r| (r.v.opera.stagione, r.v.opera.episodio))
            .collect())
    }

    /// Episodi già trasmessi, senza speciali, secondo la scheda in locale.
    /// Vuoto se non si sa.
    fn usciti(&self, tmdb: i64) -> Risultato<Vec<(i64, i64)>> {
        let Some((json, _)) = self.dettaglio(Tipo::Serie, tmdb)? else {
            return Ok(vec![]);
        };
        let ultimo = &json["last_episode_to_air"];
        let (Some(us), Some(ue)) = (
            ultimo["season_number"].as_i64(),
            ultimo["episode_number"].as_i64(),
        ) else {
            return Ok(vec![]);
        };
        let mut stagioni: Vec<(i64, i64)> = json["seasons"]
            .as_array()
            .into_iter()
            .flatten()
            .filter_map(|s| Some((s["season_number"].as_i64()?, s["episode_count"].as_i64()?)))
            .filter(|(s, _)| *s > 0)
            .collect();
        stagioni.sort_unstable();
        Ok(stagioni
            .into_iter()
            .flat_map(|(s, n)| (1..=n).map(move |e| (s, e)))
            .filter(|k| *k <= (us, ue))
            .collect())
    }

    fn stati(&self) -> Risultato<Vec<StatoTitolo>> {
        let mut titoli: Vec<StatoTitolo> = vec![];
        let mut posto = HashMap::new();
        let mut visti: Vec<BTreeSet<(i64, i64)>> = vec![];
        for r in self.visioni("1 ORDER BY guardato_il DESC, id DESC", [])? {
            let o = r.v.opera;
            let chiave = (
                o.tipo,
                o.tmdb_id,
                o.addon_id.clone().filter(|_| o.tmdb_id.is_none()),
            );
            let i = *posto.entry(chiave).or_insert_with(|| {
                titoli.push(StatoTitolo {
                    tipo: o.tipo,
                    tmdb_id: o.tmdb_id,
                    addon_id: vec![],
                    visto: false,
                    // Il più recente: è quello che si sta guardando.
                    avanzamento: (r.v.posizione_ms > 0 && r.v.durata_ms > 0)
                        .then(|| (r.v.posizione_ms as f64 / r.v.durata_ms as f64).min(1.0)),
                    rimasti: None,
                });
                visti.push(BTreeSet::new());
                titoli.len() - 1
            });
            if let Some(a) = o.addon_id
                && !titoli[i].addon_id.contains(&a)
            {
                titoli[i].addon_id.push(a);
            }
            if r.v.visto {
                visti[i].insert((o.stagione, o.episodio));
            }
        }
        for (t, visti) in titoli.iter_mut().zip(visti) {
            if let Some(id) = t.tmdb_id
                && let Some(imdb) = self.imdb_di(t.tipo, id)?
                && !t.addon_id.contains(&imdb)
            {
                t.addon_id.push(imdb);
            }
            if t.tipo == Tipo::Film {
                t.visto = !visti.is_empty();
                continue;
            }
            let Some(id) = t.tmdb_id else { continue };
            let usciti = self.usciti(id)?;
            if usciti.is_empty() || visti.is_empty() {
                continue;
            }
            let rimasti = usciti.iter().filter(|k| !visti.contains(k)).count() as i64;
            t.visto = rimasti == 0;
            t.rimasti = Some(rimasti);
        }
        Ok(titoli)
    }

    /// Una voce di `cronologia.json`. Falso se non si capisce o è già superata.
    fn importa(&mut self, v: &Value) -> Risultato<bool> {
        let (Some(chiave), Some(quando), Some(durata)) = (
            v["chiave"].as_str(),
            v["quando"].as_i64(),
            v["durataMs"].as_i64(),
        ) else {
            return Ok(false);
        };
        let id = chiave.strip_prefix("addon:").unwrap_or(chiave);
        if id.is_empty() || durata <= 0 {
            return Ok(false);
        }
        // I millisecondi del vecchio file diventano secondi.
        let ora = quando / 1000;
        let (addon, stagione, episodio) = scomponi(id);
        let titolo = v["titolo"].as_str().unwrap_or("Senza titolo");
        let titolo = match titolo.rsplit_once(" · S") {
            Some((nome, _)) if episodio > 0 => nome,
            _ => titolo,
        };
        let o = self.riconosci(&RifOpera {
            tipo: if episodio > 0 {
                Tipo::Serie
            } else {
                Tipo::Film
            },
            tmdb_id: None,
            addon_id: Some(addon.to_owned()),
            episodio_id: Some(id.to_owned()),
            stagione,
            episodio,
            titolo: titolo.to_owned(),
            immagine: None,
        })?;
        let visto = v["visto"].as_bool().unwrap_or(false);
        let tx = self.db.transaction()?;
        let riga = trova_o_crea(&tx, &o)?;
        let fatte = tx.execute(
            "UPDATE visioni SET posizione_ms = ?2, durata_ms = ?3, visto = visto OR ?4,
               visto_il = iif(?4, ?5, visto_il), guardato_il = ?5, origine = 'stream'
             WHERE id = ?1 AND ?5 > coalesce(guardato_il, 0)",
            params![
                riga,
                if visto {
                    0
                } else {
                    v["posizioneMs"].as_i64().unwrap_or(0).max(0)
                },
                durata,
                visto,
                ora
            ],
        )?;
        tx.commit()?;
        Ok(fatte > 0)
    }
}

/// "tt123:2:5" → titolo, stagione, episodio. Altri cataloghi usano un prefisso
/// ("kitsu:44042:5") e contano gli episodi senza stagioni.
fn scomponi(id: &str) -> (&str, i64, i64) {
    let numero = |s: &str| s.parse::<i64>().ok().filter(|n| *n >= 0);
    let Some((prima, e)) = id.rsplit_once(':') else {
        return (id, 0, 0);
    };
    let Some(e) = numero(e).filter(|e| *e > 0) else {
        return (id, 0, 0);
    };
    match prima.rsplit_once(':') {
        Some((titolo, s)) if titolo.starts_with("tt") || titolo.contains(':') => match numero(s) {
            Some(s) => (titolo, s, e),
            None => (id, 0, 0),
        },
        Some(_) => (prima, 1, e),
        // "kitsu:123" è un titolo intero.
        None => (id, 0, 0),
    }
}

/// Stagione ed episodi di un file abbinato: zero per i film.
fn chiavi(v: &Video) -> Vec<(i64, i64)> {
    match (v.tipo, v.episodio) {
        (Tipo::Film, _) => vec![(0, 0)],
        (Tipo::Serie, Some(primo)) => (primo..=v.episodio_fine.unwrap_or(primo))
            .map(|e| (v.stagione.unwrap_or(1), e))
            .collect(),
        (Tipo::Serie, None) => vec![],
    }
}

fn riga(r: &Row) -> rusqlite::Result<Riga> {
    Ok(Riga {
        v: Visione {
            opera: RifOpera {
                tipo: Tipo::da_nome(&r.get::<_, String>(0)?),
                tmdb_id: r.get(1)?,
                addon_id: r.get(2)?,
                episodio_id: r.get(3)?,
                stagione: r.get(4)?,
                episodio: r.get(5)?,
                titolo: r.get(6)?,
                immagine: r.get(7)?,
            },
            posizione_ms: r.get(8)?,
            durata_ms: r.get(9)?,
            visto: r.get(10)?,
            guardato_il: r.get(11)?,
        },
        nascosta: r.get::<_, Option<i64>>(12)?.is_some(),
        da_file: r.get::<_, Option<String>>(13)?.as_deref() != Some("stream"),
    })
}

fn di_riserva(o: &RifOpera) -> Titolo {
    Titolo {
        tipo: o.tipo,
        tmdb_id: o.tmdb_id.unwrap_or(0),
        titolo: o.titolo.clone(),
        titolo_originale: o.titolo.clone(),
        anno: None,
        trama: String::new(),
        poster: None,
        sfondo: None,
        voto: 0.0,
        popolarita: 0.0,
    }
}

fn per_tmdb(db: &Connection, o: &RifOpera) -> Risultato<Option<i64>> {
    Ok(db
        .query_row(
            "SELECT id FROM visioni
             WHERE tipo = ?1 AND tmdb_id = ?2 AND stagione = ?3 AND episodio = ?4",
            params![o.tipo.nome(), o.tmdb_id, o.stagione, o.episodio],
            |r| r.get(0),
        )
        .optional()?)
}

/// Con un id TMDB noto valgono solo le righe ancora da riconoscere: le altre
/// appartengono a un titolo diverso.
fn per_addon(db: &Connection, o: &RifOpera) -> Risultato<Option<i64>> {
    Ok(db
        .query_row(
            "SELECT id FROM visioni
             WHERE tipo = ?1 AND addon_id = ?2 AND stagione = ?3 AND episodio = ?4
               AND (?5 IS NULL OR tmdb_id IS NULL)
             ORDER BY tmdb_id IS NULL, id LIMIT 1",
            params![o.tipo.nome(), o.addon_id, o.stagione, o.episodio, o.tmdb_id],
            |r| r.get(0),
        )
        .optional()?)
}

fn trova(db: &Connection, o: &RifOpera) -> Risultato<Option<i64>> {
    match per_tmdb(db, o)? {
        Some(id) => Ok(Some(id)),
        None => per_addon(db, o),
    }
}

/// La riga dell'opera, creata se manca. Se la stessa opera era salvata sotto
/// due id diversi, qui le due righe diventano una.
fn trova_o_crea(db: &Connection, o: &RifOpera) -> Risultato<i64> {
    let id = match (per_tmdb(db, o)?, per_addon(db, o)?) {
        (Some(a), Some(b)) if a != b => {
            unisci(db, b, a)?;
            a
        }
        (Some(id), _) | (None, Some(id)) => id,
        (None, None) => {
            db.execute(
                "INSERT INTO visioni (tipo, tmdb_id, addon_id, episodio_id, stagione, episodio,
                                      titolo, immagine)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)",
                params![
                    o.tipo.nome(),
                    o.tmdb_id,
                    o.addon_id,
                    o.episodio_id,
                    o.stagione,
                    o.episodio,
                    o.titolo,
                    o.immagine
                ],
            )?;
            return Ok(db.last_insert_rowid());
        }
    };
    db.execute(
        "UPDATE visioni SET tmdb_id = coalesce(?2, tmdb_id), addon_id = coalesce(?3, addon_id),
           episodio_id = coalesce(?4, episodio_id), immagine = coalesce(?5, immagine)
         WHERE id = ?1",
        params![id, o.tmdb_id, o.addon_id, o.episodio_id, o.immagine],
    )?;
    Ok(id)
}

/// Versa `da` in `a`: vale il punto più recente, e resta visto se lo era una
/// delle due.
fn unisci(db: &Connection, da: i64, a: i64) -> Risultato<()> {
    db.execute(
        "UPDATE sessioni SET visione_id = ?2 WHERE visione_id = ?1",
        [da, a],
    )?;
    db.execute(
        "UPDATE visioni SET posizione_ms = d.posizione_ms, durata_ms = d.durata_ms,
           guardato_il = d.guardato_il, nascosta_il = d.nascosta_il, origine = d.origine
         FROM (SELECT * FROM visioni WHERE id = ?1) d
         WHERE visioni.id = ?2
           AND coalesce(d.guardato_il, 0) > coalesce(visioni.guardato_il, 0)",
        [da, a],
    )?;
    db.execute(
        "UPDATE visioni SET visto = visioni.visto OR d.visto,
           visto_il = coalesce(max(visioni.visto_il, d.visto_il), visioni.visto_il, d.visto_il),
           addon_id = coalesce(visioni.addon_id, d.addon_id),
           episodio_id = coalesce(visioni.episodio_id, d.episodio_id),
           immagine = coalesce(visioni.immagine, d.immagine)
         FROM (SELECT * FROM visioni WHERE id = ?1) d WHERE visioni.id = ?2",
        [da, a],
    )?;
    db.execute("DELETE FROM visioni WHERE id = ?1", [da])?;
    Ok(())
}

/// Segnare a mano non porta il titolo in "Continua a guardare".
fn segna(db: &Connection, o: &RifOpera, visto: bool, ora: i64) -> Risultato<()> {
    let id = trova_o_crea(db, o)?;
    db.execute(
        "UPDATE visioni SET visto = ?2, posizione_ms = 0, visto_il = iif(?2, ?3, NULL)
         WHERE id = ?1",
        params![id, visto, ora],
    )?;
    Ok(())
}

fn salva_sessione(
    db: &Connection,
    visione: i64,
    r: &Riproduzione,
    visto: bool,
    origine: &str,
    ora: i64,
) -> Risultato<i64> {
    if let Some(id) = r.sessione {
        let trovata = db.execute(
            "UPDATE sessioni SET finita_il = ?3, guardati_ms = max(guardati_ms, ?4),
               completata = completata OR ?5 WHERE id = ?1 AND visione_id = ?2",
            params![id, visione, ora, r.guardati_ms, visto],
        )?;
        if trovata > 0 {
            return Ok(id);
        }
    }
    // Il primo salvataggio arriva dopo un po': l'inizio è il tempo già guardato fa.
    db.execute(
        "INSERT INTO sessioni (visione_id, origine, iniziata_il, finita_il, guardati_ms, completata)
         VALUES (?1, ?2, ?3, ?4, ?5, ?6)",
        params![
            visione,
            origine,
            ora - r.guardati_ms / 1000,
            ora,
            r.guardati_ms,
            visto
        ],
    )?;
    Ok(db.last_insert_rowid())
}

/// Copia di sicurezza prima di una migrazione: le versioni precedenti non
/// aprono il database nuovo.
pub(crate) fn copia_di_sicurezza(
    db: &Connection,
    percorso: &std::path::Path,
    versione: usize,
) -> Risultato<()> {
    let con = |coda: String| {
        let mut p = percorso.as_os_str().to_owned();
        p.push(coda);
        std::path::PathBuf::from(p)
    };
    let (copia, parziale) = (
        con(format!(".v{versione}")),
        con(format!(".v{versione}.parziale")),
    );
    if parziale.exists() {
        std::fs::remove_file(&parziale)?;
    }
    let testo = parziale
        .to_str()
        .ok_or_else(|| Errore::File(std::io::Error::other("percorso dei dati non leggibile")))?;
    db.execute("VACUUM INTO ?1", [testo])?;
    Ok(std::fs::rename(&parziale, &copia)?)
}

/// Azzera i file e toglie dalla coda le visioni da spedire. Le rimozioni
/// chieste a mano restano: servono proprio a togliere.
fn dimentica(db: &Connection, titolo: Option<&RifOpera>) -> Risultato<()> {
    const AZZERA: &str = "UPDATE video SET visto = 0, posizione_ms = 0, guardato_il = NULL";
    // Le copie più vecchie non hanno ancora tutte le tabelle.
    if !db.table_exists(None, "video")? {
        return Ok(());
    }
    match titolo {
        Some(o) => db.execute(
            &format!("{AZZERA} WHERE tipo = ?1 AND tmdb_id = ?2"),
            params![o.tipo.nome(), o.tmdb_id],
        )?,
        None => db.execute(AZZERA, [])?,
    };
    if !db.table_exists(None, "coda")? {
        return Ok(());
    }
    let sua = |o: &Opera| titolo.is_none_or(|t| t.tipo == o.tipo && t.tmdb_id == Some(o.id));
    let coda: Vec<(i64, String)> = db
        .prepare("SELECT id, operazione FROM coda")?
        .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
        .collect::<Result<_, _>>()?;
    for (id, json) in coda {
        let resta = match serde_json::from_str(&json) {
            // Illeggibile: non si potrebbe nemmeno spedire.
            Err(_) => None,
            Ok(Operazione::Riproduzione { opera, .. }) if sua(&opera) => None,
            Ok(Operazione::Visti(mut v)) if v.iter().any(|(o, _)| sua(o)) => {
                v.retain(|(o, _)| !sua(o));
                (!v.is_empty()).then_some(Operazione::Visti(v))
            }
            _ => continue,
        };
        match resta {
            Some(o) => db.execute(
                "UPDATE coda SET operazione = ?2 WHERE id = ?1",
                params![id, serde_json::to_string(&o)?],
            )?,
            None => db.execute("DELETE FROM coda WHERE id = ?1", [id])?,
        };
    }
    Ok(())
}

/// Ripulisce `studio.db.v5` e simili, ed elimina la vecchia cronologia degli
/// stream già importata.
fn pulisci_copie(db: &Connection, titolo: Option<&RifOpera>) -> Risultato<()> {
    // In memoria, nei test, non ci sono copie.
    let Some(percorso) = db
        .path()
        .filter(|p| !p.is_empty())
        .map(std::path::Path::new)
    else {
        return Ok(());
    };
    let (Some(cartella), Some(nome)) = (percorso.parent(), percorso.file_name()) else {
        return Ok(());
    };
    let prefisso = format!("{}.v", nome.to_string_lossy());
    let mut esito = Ok(());
    for voce in std::fs::read_dir(cartella)? {
        let voce = voce?;
        let nome = voce.file_name().to_string_lossy().into_owned();
        let versione = nome.strip_prefix(&prefisso);
        if versione.is_some_and(|v| v.parse::<u32>().is_ok()) {
            esito = esito.and(pulisci_copia(&voce.path(), titolo));
        } else if versione.is_some_and(|v| v.ends_with(".parziale"))
            || nome == "cronologia.json.importata"
            // Non ancora importata: tornerebbe al prossimo avvio.
            || (titolo.is_none() && nome == "cronologia.json")
        {
            esito = esito.and(std::fs::remove_file(voce.path()).map_err(Into::into));
        }
    }
    esito
}

fn pulisci_copia(percorso: &std::path::Path, titolo: Option<&RifOpera>) -> Risultato<()> {
    let mut copia = Connection::open(percorso)?;
    copia.pragma_update(None, "secure_delete", true)?;
    let tx = copia.transaction()?;
    dimentica(&tx, titolo)?;
    tx.commit()?;
    svuota_registro(&copia)
}

/// Porta nel database ciò che è ancora nel registro delle scritture, e lo
/// svuota: altrimenti i dati cancellati resterebbero leggibili lì.
fn svuota_registro(db: &Connection) -> Risultato<()> {
    Ok(db.query_row("PRAGMA wal_checkpoint(TRUNCATE)", [], |_| Ok(()))?)
}
