use std::path::Path;

use rusqlite::{Connection, OptionalExtension, Row, Transaction, params};
use serde_json::Value;

use crate::{Errore, RigaHome, Risultato, Sorgente, Tipo, Titolo, Video, nomi::NomeLetto};

const MIGRAZIONI: &[&str] = &[
    include_str!("../migrazioni/001.sql"),
    include_str!("../migrazioni/002.sql"),
    include_str!("../migrazioni/003.sql"),
    include_str!("../migrazioni/004.sql"),
    include_str!("../migrazioni/005.sql"),
    include_str!("../migrazioni/006.sql"),
];

/// I termini di TMDB vietano cache oltre sei mesi: si resta sotto i 180 giorni.
pub(crate) const ETA_MASSIMA: i64 = 170 * GIORNO;
pub(crate) const GIORNO: i64 = 86_400;

const COLONNE: &str = "t.tipo, t.tmdb_id, t.titolo, t.titolo_originale, t.anno, t.trama, \
                       t.poster, t.sfondo, t.voto, t.popolarita";

pub(crate) struct Archivio {
    pub(crate) db: Connection,
}

impl Archivio {
    pub fn apri(percorso: &Path) -> Risultato<Self> {
        let db = Connection::open(percorso)?;
        let versione: u32 = db.pragma_query_value(None, "user_version", |r| r.get(0))?;
        let versione = versione as usize;
        if versione > 0 && versione < MIGRAZIONI.len() {
            crate::visioni::copia_di_sicurezza(&db, percorso, versione)?;
        }
        Self::prepara(db)
    }

    pub fn in_memoria() -> Risultato<Self> {
        Self::prepara(Connection::open_in_memory()?)
    }

    fn prepara(mut db: Connection) -> Risultato<Self> {
        db.pragma_update(None, "journal_mode", "WAL")?;
        db.pragma_update(None, "synchronous", "NORMAL")?;
        db.pragma_update(None, "foreign_keys", true)?;
        let versione: u32 = db.pragma_query_value(None, "user_version", |r| r.get(0))?;
        let versione = versione as usize;
        if versione > MIGRAZIONI.len() {
            return Err(Errore::VersioneDatabase);
        }
        for (i, sql) in MIGRAZIONI.iter().enumerate().skip(versione) {
            let tx = db.transaction()?;
            tx.execute_batch(sql)?;
            tx.pragma_update(None, "user_version", i as i64 + 1)?;
            tx.commit()?;
        }
        Ok(Self { db })
    }

    /// Titoli e trame dipendono dalla lingua: se cambia, si riparte da zero.
    /// Le righe della Home restano.
    pub fn imposta_lingua(&mut self, lingua: &str) -> Risultato<()> {
        let tx = self.db.transaction()?;
        let attuale: Option<String> = tx
            .query_row(
                "SELECT valore FROM impostazioni WHERE chiave = 'lingua'",
                [],
                |r| r.get(0),
            )
            .optional()?;
        if attuale.as_deref() != Some(lingua) {
            tx.execute("DELETE FROM titoli", [])?;
            tx.execute("DELETE FROM stagioni", [])?;
            tx.execute("UPDATE righe_home SET aggiornata_il = NULL", [])?;
            tx.execute(
                "INSERT INTO impostazioni VALUES ('lingua', ?1)
                 ON CONFLICT DO UPDATE SET valore = excluded.valore",
                [lingua],
            )?;
        }
        Ok(tx.commit()?)
    }

    /// Invecchia fino a `il` i titoli non tradotti in un altro alfabeto, e fa
    /// scadere le righe della Home: al prossimo aggiornamento si riscaricano.
    pub fn rinnova_illeggibili(&mut self, il: i64) -> Risultato<()> {
        let tx = self.db.transaction()?;
        let titoli: Vec<(i64, String)> = tx
            .prepare("SELECT id, titolo FROM titoli WHERE titolo = titolo_originale")?
            .query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?
            .collect::<Result<_, _>>()?;
        for (id, _) in titoli.iter().filter(|t| crate::tmdb::altro_alfabeto(&t.1)) {
            tx.execute(
                "UPDATE titoli SET aggiornato_il = min(aggiornato_il, ?2),
                                   dettagli_il = min(dettagli_il, ?2) WHERE id = ?1",
                params![id, il],
            )?;
        }
        tx.execute("UPDATE righe_home SET aggiornata_il = NULL", [])?;
        Ok(tx.commit()?)
    }

    pub fn elimina_scaduti(&self, ora: i64) -> Risultato<usize> {
        let limite = ora - ETA_MASSIMA;
        // Una lista può rinfrescare il titolo ma non la scheda: scadono separate.
        self.db.execute(
            "UPDATE titoli SET dettagli = NULL, dettagli_il = NULL WHERE dettagli_il < ?1",
            [limite],
        )?;
        self.db
            .execute("DELETE FROM stagioni WHERE aggiornata_il < ?1", [limite])?;
        Ok(self
            .db
            .execute("DELETE FROM titoli WHERE aggiornato_il < ?1", [limite])?)
    }

    pub fn salva_titoli(&mut self, titoli: &[Titolo], ora: i64) -> Risultato<()> {
        let tx = self.db.transaction()?;
        for t in titoli {
            salva(&tx, t, ora)?;
        }
        Ok(tx.commit()?)
    }

    pub fn cerca(&self, testo: &str, massimo: u32) -> Risultato<Vec<Titolo>> {
        let testo = testo.trim();
        if testo.is_empty() {
            return Ok(vec![]);
        }
        // Il tokenizer trigram non trova nulla sotto i tre caratteri.
        let (filtro, valore) = if testo.chars().count() < 3 {
            let letterale = testo
                .replace('\\', "\\\\")
                .replace('%', "\\%")
                .replace('_', "\\_");
            (
                "t.titolo LIKE ?1 ESCAPE '\\' OR t.titolo_originale LIKE ?1 ESCAPE '\\'",
                format!("{letterale}%"),
            )
        } else {
            (
                "t.id IN (SELECT rowid FROM titoli_fts WHERE titoli_fts MATCH ?1)",
                format!("\"{}\"", testo.replace('"', "\"\"")),
            )
        };
        self.titoli(
            &format!(
                "SELECT {COLONNE} FROM titoli t WHERE {filtro} ORDER BY t.popolarita DESC LIMIT ?2"
            ),
            params![valore, massimo],
        )
    }

    pub fn dettaglio(&self, tipo: Tipo, id: i64) -> Risultato<Option<(Value, i64)>> {
        let riga: Option<(String, i64)> = self
            .db
            .prepare_cached(
                "SELECT json(dettagli), dettagli_il FROM titoli
                 WHERE tipo = ?1 AND tmdb_id = ?2 AND dettagli IS NOT NULL",
            )?
            .query_row(params![tipo.nome(), id], |r| Ok((r.get(0)?, r.get(1)?)))
            .optional()?;
        riga.map(|(json, il)| Ok((serde_json::from_str(&json)?, il)))
            .transpose()
    }

    pub fn salva_dettaglio(&mut self, titolo: &Titolo, json: &Value, ora: i64) -> Risultato<()> {
        let tx = self.db.transaction()?;
        let id = salva(&tx, titolo, ora)?;
        tx.execute(
            "UPDATE titoli SET dettagli = jsonb(?2), dettagli_il = ?3 WHERE id = ?1",
            params![id, json.to_string(), ora],
        )?;
        Ok(tx.commit()?)
    }

    pub fn righe(&self, ora: i64) -> Risultato<Vec<RigaHome>> {
        let mut righe = self
            .db
            .prepare_cached(
                "SELECT id, nome, sorgente,
                        aggiornata_il IS NULL OR aggiornata_il + ttl_secondi <= ?1
                 FROM righe_home ORDER BY posizione, id",
            )?
            .query_map([ora], |r| {
                Ok((r.get(0)?, r.get(1)?, r.get::<_, String>(2)?, r.get(3)?))
            })?
            .map(|r| {
                let (id, nome, sorgente, scaduta) = r?;
                Ok(RigaHome {
                    id,
                    nome,
                    sorgente: serde_json::from_str(&sorgente)?,
                    titoli: vec![],
                    scaduta,
                })
            })
            .collect::<Risultato<Vec<_>>>()?;
        for riga in &mut righe {
            riga.titoli = self.titoli(
                &format!(
                    "SELECT {COLONNE} FROM righe_titoli r JOIN titoli t ON t.id = r.titolo_id
                     WHERE r.riga_id = ?1 ORDER BY r.posizione"
                ),
                [riga.id],
            )?;
        }
        Ok(righe)
    }

    pub fn aggiungi_riga(&self, nome: &str, sorgente: &Sorgente, ttl: i64) -> Risultato<i64> {
        self.db.execute(
            "INSERT INTO righe_home (posizione, nome, sorgente, ttl_secondi)
             VALUES ((SELECT coalesce(max(posizione), 0) + 1 FROM righe_home), ?1, ?2, ?3)",
            params![nome, serde_json::to_string(sorgente)?, ttl],
        )?;
        Ok(self.db.last_insert_rowid())
    }

    pub fn rimuovi_riga(&self, id: i64) -> Risultato<bool> {
        Ok(self
            .db
            .execute("DELETE FROM righe_home WHERE id = ?1", [id])?
            > 0)
    }

    /// Sostituisce i titoli di una riga in un'unica transazione.
    pub fn riempi_riga(&mut self, riga: i64, titoli: &[Titolo], ora: i64) -> Risultato<()> {
        let tx = self.db.transaction()?;
        let esiste = tx.execute(
            "UPDATE righe_home SET aggiornata_il = ?2 WHERE id = ?1",
            params![riga, ora],
        )? > 0;
        // La riga può essere stata rimossa durante lo scaricamento.
        if esiste {
            tx.execute("DELETE FROM righe_titoli WHERE riga_id = ?1", [riga])?;
            for (posizione, t) in (0i64..).zip(titoli) {
                let id = salva(&tx, t, ora)?;
                tx.execute(
                    "INSERT INTO righe_titoli VALUES (?1, ?2, ?3)",
                    params![riga, posizione, id],
                )?;
            }
        }
        Ok(tx.commit()?)
    }

    pub fn impostazione(&self, chiave: &str) -> Risultato<Option<String>> {
        Ok(self
            .db
            .query_row(
                "SELECT valore FROM impostazioni WHERE chiave = ?1",
                [chiave],
                |r| r.get(0),
            )
            .optional()?)
    }

    pub fn imposta(&self, chiave: &str, valore: &str) -> Risultato<()> {
        self.db.execute(
            "INSERT INTO impostazioni VALUES (?1, ?2)
             ON CONFLICT DO UPDATE SET valore = excluded.valore",
            [chiave, valore],
        )?;
        Ok(())
    }

    pub fn cartelle(&self) -> Risultato<Vec<(i64, String)>> {
        let mut query = self
            .db
            .prepare_cached("SELECT id, percorso FROM cartelle ORDER BY percorso")?;
        let righe = query.query_map([], |r| Ok((r.get(0)?, r.get(1)?)))?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    pub fn aggiungi_cartella(&self, percorso: &str) -> Risultato<()> {
        self.db.execute(
            "INSERT INTO cartelle (percorso) VALUES (?1) ON CONFLICT DO NOTHING",
            [percorso],
        )?;
        Ok(())
    }

    pub fn rimuovi_cartella(&self, percorso: &str) -> Risultato<()> {
        self.db
            .execute("DELETE FROM cartelle WHERE percorso = ?1", [percorso])?;
        Ok(())
    }

    /// Registra i file trovati. Quelli già noti conservano abbinamento e punto
    /// di visione; se `completa`, gli altri della cartella risultano assenti.
    pub fn salva_scansione(
        &mut self,
        cartella: i64,
        trovati: &[(String, NomeLetto)],
        completa: bool,
    ) -> Risultato<()> {
        let tx = self.db.transaction()?;
        // La cartella può essere stata tolta durante la scansione.
        let esiste: bool = tx.query_row(
            "SELECT EXISTS (SELECT 1 FROM cartelle WHERE id = ?1)",
            [cartella],
            |r| r.get(0),
        )?;
        if !esiste {
            return Ok(());
        }
        if completa {
            tx.execute(
                "UPDATE video SET presente = 0 WHERE cartella_id = ?1",
                [cartella],
            )?;
        }
        {
            let mut query = tx.prepare_cached(
                "INSERT INTO video (cartella_id, percorso, nome, anno, stagione, episodio,
                                    episodio_fine, tipo)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8)
                 ON CONFLICT (percorso) DO UPDATE SET presente = 1",
            )?;
            for (percorso, n) in trovati {
                query.execute(params![
                    cartella,
                    percorso,
                    n.nome,
                    n.anno,
                    n.stagione,
                    n.episodio,
                    n.episodio_fine,
                    n.tipo.nome()
                ])?;
            }
        }
        Ok(tx.commit()?)
    }

    /// Nomi distinti ancora senza titolo e non cercati dopo `prima_di`.
    pub fn da_cercare(&self, prima_di: i64) -> Risultato<Vec<(Tipo, String, Option<i64>)>> {
        let mut query = self.db.prepare_cached(
            "SELECT DISTINCT tipo, nome, anno FROM video
             WHERE presente AND tmdb_id IS NULL AND nome <> ''
               AND (cercato_il IS NULL OR cercato_il < ?1)",
        )?;
        let righe = query.query_map([prima_di], |r| {
            Ok((Tipo::da_nome(&r.get::<_, String>(0)?), r.get(1)?, r.get(2)?))
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    pub fn segna_cercato(
        &self,
        (tipo, nome, anno): &(Tipo, String, Option<i64>),
        tmdb_id: Option<i64>,
        ora: i64,
    ) -> Risultato<()> {
        self.db.execute(
            "UPDATE video SET tmdb_id = ?4, cercato_il = ?5
             WHERE tipo = ?1 AND nome = ?2 AND anno IS ?3 AND tmdb_id IS NULL",
            params![tipo.nome(), nome, anno, tmdb_id, ora],
        )?;
        Ok(())
    }

    /// Abbinamento scelto dall'utente: vale per tutti i file con lo stesso nome.
    pub fn abbina(&mut self, video: i64, tipo: Tipo, tmdb_id: i64) -> Risultato<()> {
        let prima = self.video(
            "(nome, anno IS NULL, coalesce(anno, 0), tipo) =
             (SELECT nome, anno IS NULL, coalesce(anno, 0), tipo FROM video WHERE id = ?1)",
            [video],
        )?;
        self.db.execute(
            "UPDATE video SET tipo = ?2, tmdb_id = ?3
             WHERE (nome, anno IS NULL, coalesce(anno, 0), tipo) =
                   (SELECT nome, anno IS NULL, coalesce(anno, 0), tipo FROM video WHERE id = ?1)",
            params![video, tipo.nome(), tmdb_id],
        )?;
        self.sposta_visioni(&prima)
    }

    /// Titoli della libreria e della lista senza metadati recenti.
    pub fn senza_metadati(&self, prima_di: i64) -> Risultato<Vec<(Tipo, i64)>> {
        let mut query = self.db.prepare_cached(
            "SELECT tipo, tmdb_id FROM (
               SELECT tipo, tmdb_id FROM video WHERE presente AND tmdb_id IS NOT NULL
               UNION SELECT tipo, tmdb_id FROM lista) v
             WHERE NOT EXISTS (SELECT 1 FROM titoli t WHERE t.tipo = v.tipo
                               AND t.tmdb_id = v.tmdb_id AND t.aggiornato_il >= ?1)",
        )?;
        let righe = query.query_map([prima_di], |r| {
            Ok((Tipo::da_nome(&r.get::<_, String>(0)?), r.get(1)?))
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    pub fn libreria(&self) -> Risultato<Vec<Titolo>> {
        self.titoli(
            &format!(
                "SELECT {COLONNE} FROM titoli t WHERE EXISTS (
                   SELECT 1 FROM video v
                   WHERE v.presente AND v.tipo = t.tipo AND v.tmdb_id = t.tmdb_id)
                 ORDER BY t.titolo COLLATE NOCASE"
            ),
            [],
        )
    }

    pub fn titolo(&self, tipo: Tipo, id: i64) -> Risultato<Option<Titolo>> {
        let trovati = self.titoli(
            &format!("SELECT {COLONNE} FROM titoli t WHERE t.tipo = ?1 AND t.tmdb_id = ?2"),
            params![tipo.nome(), id],
        )?;
        Ok(trovati.into_iter().next())
    }

    pub fn video_di(&self, tipo: Tipo, id: i64) -> Risultato<Vec<Video>> {
        self.video(
            "presente AND tipo = ?1 AND tmdb_id = ?2 ORDER BY stagione, episodio, percorso",
            params![tipo.nome(), id],
        )
    }

    pub fn non_abbinati(&self) -> Risultato<Vec<Video>> {
        self.video(
            "presente AND tmdb_id IS NULL ORDER BY nome, stagione, episodio, percorso",
            [],
        )
    }

    pub fn conta_video(&self) -> Risultato<(i64, i64)> {
        Ok(self.db.query_row(
            "SELECT count(*), count(*) - count(tmdb_id) FROM video WHERE presente",
            [],
            |r| Ok((r.get(0)?, r.get(1)?)),
        )?)
    }

    pub fn stagione(&self, serie: i64, numero: i64) -> Risultato<Option<(Value, i64)>> {
        let riga: Option<(String, i64)> = self
            .db
            .query_row(
                "SELECT json(dettagli), aggiornata_il FROM stagioni
                 WHERE tmdb_id = ?1 AND numero = ?2",
                [serie, numero],
                |r| Ok((r.get(0)?, r.get(1)?)),
            )
            .optional()?;
        riga.map(|(json, il)| Ok((serde_json::from_str(&json)?, il)))
            .transpose()
    }

    pub fn salva_stagione(&self, serie: i64, numero: i64, json: &Value, ora: i64) -> Risultato<()> {
        self.db.execute(
            "INSERT INTO stagioni VALUES (?1, ?2, jsonb(?3), ?4)
             ON CONFLICT DO UPDATE SET dettagli = excluded.dettagli,
                                       aggiornata_il = excluded.aggiornata_il",
            params![serie, numero, json.to_string(), ora],
        )?;
        Ok(())
    }

    pub fn lista(&self) -> Risultato<Vec<Titolo>> {
        self.titoli(
            &format!(
                "SELECT {COLONNE} FROM lista l JOIN titoli t USING (tipo, tmdb_id)
                 ORDER BY l.aggiunto_il DESC, t.titolo"
            ),
            [],
        )
    }

    pub fn in_lista(&self, tipo: Tipo, id: i64) -> Risultato<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS (SELECT 1 FROM lista WHERE tipo = ?1 AND tmdb_id = ?2)",
            params![tipo.nome(), id],
            |r| r.get(0),
        )?)
    }

    pub fn imposta_lista(&self, tipo: Tipo, id: i64, dentro: bool, ora: i64) -> Risultato<()> {
        if dentro {
            self.db.execute(
                "INSERT INTO lista VALUES (?1, ?2, ?3) ON CONFLICT DO NOTHING",
                params![tipo.nome(), id, ora],
            )?;
        } else {
            self.db.execute(
                "DELETE FROM lista WHERE tipo = ?1 AND tmdb_id = ?2",
                params![tipo.nome(), id],
            )?;
        }
        Ok(())
    }

    pub(crate) fn video(
        &self,
        filtro: &str,
        parametri: impl rusqlite::Params,
    ) -> Risultato<Vec<Video>> {
        let mut query = self.db.prepare_cached(&format!(
            "SELECT id, percorso, nome, anno, tipo, tmdb_id, stagione, episodio, episodio_fine,
                    posizione_ms, durata_ms, visto FROM video WHERE {filtro}"
        ))?;
        let righe = query.query_map(parametri, |r| {
            Ok(Video {
                id: r.get(0)?,
                percorso: r.get(1)?,
                nome: r.get(2)?,
                anno: r.get(3)?,
                tipo: Tipo::da_nome(&r.get::<_, String>(4)?),
                tmdb_id: r.get(5)?,
                stagione: r.get(6)?,
                episodio: r.get(7)?,
                episodio_fine: r.get(8)?,
                posizione_ms: r.get(9)?,
                durata_ms: r.get(10)?,
                visto: r.get(11)?,
            })
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    fn titoli(&self, sql: &str, parametri: impl rusqlite::Params) -> Risultato<Vec<Titolo>> {
        let mut query = self.db.prepare_cached(sql)?;
        let righe = query.query_map(parametri, titolo)?;
        Ok(righe.collect::<Result<_, _>>()?)
    }
}

fn salva(tx: &Transaction, t: &Titolo, ora: i64) -> Risultato<i64> {
    Ok(tx
        .prepare_cached(
            "INSERT INTO titoli (tipo, tmdb_id, titolo, titolo_originale, anno, trama,
                                 poster, sfondo, voto, popolarita, aggiornato_il)
             VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
             ON CONFLICT (tipo, tmdb_id) DO UPDATE SET
               titolo = excluded.titolo, titolo_originale = excluded.titolo_originale,
               anno = excluded.anno, trama = excluded.trama, poster = excluded.poster,
               sfondo = excluded.sfondo, voto = excluded.voto,
               popolarita = excluded.popolarita, aggiornato_il = excluded.aggiornato_il
             RETURNING id",
        )?
        .query_row(
            params![
                t.tipo.nome(),
                t.tmdb_id,
                t.titolo,
                t.titolo_originale,
                t.anno,
                t.trama,
                t.poster,
                t.sfondo,
                t.voto,
                t.popolarita,
                ora
            ],
            |r| r.get(0),
        )?)
}

fn titolo(r: &Row) -> rusqlite::Result<Titolo> {
    Ok(Titolo {
        tipo: Tipo::da_nome(&r.get::<_, String>(0)?),
        tmdb_id: r.get(1)?,
        titolo: r.get(2)?,
        titolo_originale: r.get(3)?,
        anno: r.get(4)?,
        trama: r.get(5)?,
        poster: r.get(6)?,
        sfondo: r.get(7)?,
        voto: r.get(8)?,
        popolarita: r.get(9)?,
    })
}

#[cfg(test)]
mod prove {
    use super::*;

    #[test]
    fn si_rinnovano_solo_i_titoli_illeggibili() {
        let mut a = Archivio::in_memoria().unwrap();
        let t = |id, titolo: &str, originale: &str| Titolo {
            tipo: Tipo::Film,
            tmdb_id: id,
            titolo: titolo.into(),
            titolo_originale: originale.into(),
            anno: None,
            trama: String::new(),
            poster: None,
            sfondo: None,
            voto: 0.0,
            popolarita: 0.0,
        };
        let titoli = [
            t(1, "실종느와르 M", "실종느와르 M"),
            t(2, "Élite", "Élite"),
            t(3, "La città incantata", "千と千尋の神隠し"),
        ];
        a.salva_titoli(&titoli, 1000).unwrap();
        a.rinnova_illeggibili(400).unwrap();
        let date: Vec<i64> = a
            .db
            .prepare("SELECT aggiornato_il FROM titoli ORDER BY tmdb_id")
            .unwrap()
            .query_map([], |r| r.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap();
        assert_eq!(date, [400, 1000, 1000]);
    }
}
