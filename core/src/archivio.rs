use std::path::Path;

use rusqlite::{Connection, OptionalExtension, Row, Transaction, params};
use serde_json::Value;

use crate::{Errore, RigaHome, Risultato, Sorgente, Tipo, Titolo};

const MIGRAZIONI: &[&str] = &[include_str!("../migrazioni/001.sql")];

/// I termini di TMDB vietano cache oltre sei mesi: si resta sotto i 180 giorni.
const ETA_MASSIMA: i64 = 170 * GIORNO;
pub(crate) const GIORNO: i64 = 86_400;

const COLONNE: &str = "t.tipo, t.tmdb_id, t.titolo, t.titolo_originale, t.anno, t.trama, \
                       t.poster, t.sfondo, t.voto, t.popolarita";

pub(crate) struct Archivio {
    db: Connection,
}

impl Archivio {
    pub fn apri(percorso: &Path) -> Risultato<Self> {
        Self::prepara(Connection::open(percorso)?)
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
            tx.execute("UPDATE righe_home SET aggiornata_il = NULL", [])?;
            tx.execute(
                "INSERT INTO impostazioni VALUES ('lingua', ?1)
                 ON CONFLICT DO UPDATE SET valore = excluded.valore",
                [lingua],
            )?;
        }
        Ok(tx.commit()?)
    }

    pub fn elimina_scaduti(&self, ora: i64) -> Risultato<usize> {
        let limite = ora - ETA_MASSIMA;
        // Una lista può rinfrescare il titolo ma non la scheda: scadono separate.
        self.db.execute(
            "UPDATE titoli SET dettagli = NULL, dettagli_il = NULL WHERE dettagli_il < ?1",
            [limite],
        )?;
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

    pub fn impostata(&self, chiave: &str) -> Risultato<bool> {
        Ok(self.db.query_row(
            "SELECT EXISTS (SELECT 1 FROM impostazioni WHERE chiave = ?1)",
            [chiave],
            |r| r.get(0),
        )?)
    }

    pub fn imposta(&self, chiave: &str, valore: &str) -> Risultato<()> {
        self.db.execute(
            "INSERT INTO impostazioni VALUES (?1, ?2)
             ON CONFLICT DO UPDATE SET valore = excluded.valore",
            [chiave, valore],
        )?;
        Ok(())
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
