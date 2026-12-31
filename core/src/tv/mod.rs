//! Canali TV dal vivo, da liste M3U scelte dall'utente, con guida XMLTV.

mod guida;
mod m3u;

use std::{io::Read, sync::LazyLock, time::Duration};

use reqwest::Client;
use rusqlite::{OptionalExtension, params};
use tokio::sync::Mutex;

use crate::{Catalogo, Errore, Risultato, archivio::Archivio, archivio::GIORNO};

const TTL_LISTA: i64 = GIORNO;
const TTL_GUIDA: i64 = GIORNO / 2;
/// Quanta guida si conserva.
const FUTURO: i64 = 2 * GIORNO;
const MASSIMO_LISTA: usize = 32 << 20;
const MASSIMO_GUIDA: usize = 160 << 20;

/// Origine della lista che raccoglie i canali inseriti a mano.
const MANUALE: &str = "manuale:";

/// Un aggiornamento alla volta: avvio, timer e pulsante possono coincidere.
static LAVORO: LazyLock<Mutex<()>> = LazyLock::new(Mutex::default);

#[derive(Debug, Clone, PartialEq)]
pub struct Programma {
    pub titolo: String,
    pub descrizione: String,
    /// Secondi dal 1970.
    pub inizio: i64,
    pub fine: i64,
}

#[derive(Debug, Clone, PartialEq)]
pub struct Canale {
    pub id: i64,
    pub nome: String,
    /// Qualità e limiti dichiarati dalla lista.
    pub nota: String,
    pub gruppi: Vec<String>,
    pub logo: Option<String>,
    pub indirizzo: String,
    /// Intestazioni richieste da alcuni server.
    pub agente: Option<String>,
    pub provenienza: Option<String>,
    pub preferito: bool,
    /// Inserito a mano: si può togliere singolarmente.
    pub manuale: bool,
    pub ora: Option<Programma>,
    pub dopo: Option<Programma>,
}

#[derive(Debug, Clone, PartialEq)]
pub struct ListaTv {
    pub id: i64,
    pub nome: String,
    pub manuale: bool,
    /// Indirizzo della guida scelto dall'utente.
    pub guida: Option<String>,
    pub canali: i64,
    /// Canali di cui si conosce la programmazione.
    pub con_guida: i64,
    pub aggiornata_il: Option<i64>,
    pub errore: Option<String>,
}

impl Catalogo {
    /// Scarica o legge la lista e la conserva solo se contiene canali.
    pub async fn aggiungi_lista_tv(&self, origine: &str, guida: Option<&str>) -> Risultato<i64> {
        let origine = origine.trim();
        let _lavoro = LAVORO.lock().await;
        let lista = leggi_lista(origine).await?;
        let id = {
            let mut a = self.archivio();
            let id = a.nuova_lista_tv(&nome_lista(origine), origine, pulita(guida))?;
            a.salva_canali(id, &lista, self.ora())?;
            id
        };
        self.aggiorna_guida(id).await?;
        Ok(id)
    }

    /// Aggiunge un singolo canale. Lo stesso indirizzo aggiorna quello esistente.
    pub fn aggiungi_canale(&self, nome: &str, indirizzo: &str, gruppo: &str) -> Risultato<()> {
        let voce = m3u::singola(nome, indirizzo, gruppo).ok_or(Errore::Tv(
            "servono un nome e un indirizzo http, https, udp o rtp",
        ))?;
        let archivio = self.archivio();
        let lista = archivio.nuova_lista_tv("I miei canali", MANUALE, None)?;
        archivio.db.execute(
            "INSERT INTO canali (lista_id, chiave, posizione, nome, nota, gruppi, indirizzo)
             VALUES (?1, ?2, (SELECT count(*) FROM canali WHERE lista_id = ?1), ?3, '', ?4, ?2)
             ON CONFLICT DO UPDATE SET nome = excluded.nome, gruppi = excluded.gruppi,
               gruppi_utente = NULL, nascosto = 0",
            params![lista, voce.indirizzo, voce.nome, voce.gruppi.join(";")],
        )?;
        Ok(())
    }

    /// Toglie un canale. Quelli inseriti a mano si eliminano (con l'ultimo
    /// sparisce anche la lista); quelli di una lista si nascondono, altrimenti
    /// tornerebbero alla rilettura.
    pub fn rimuovi_canale(&self, id: i64) -> Risultato<()> {
        let archivio = self.archivio();
        archivio.db.execute(
            "DELETE FROM canali WHERE id = ?1
             AND lista_id IN (SELECT id FROM liste_tv WHERE origine = ?2)",
            params![id, MANUALE],
        )?;
        archivio
            .db
            .execute("UPDATE canali SET nascosto = 1 WHERE id = ?1", [id])?;
        archivio.db.execute(
            "DELETE FROM liste_tv WHERE origine = ?1
             AND NOT EXISTS (SELECT 1 FROM canali WHERE lista_id = liste_tv.id)",
            [MANUALE],
        )?;
        Ok(())
    }

    /// Rimette i canali tolti dalle liste e dice quanti.
    pub fn ripristina_canali(&self) -> Risultato<i64> {
        let quanti = self
            .archivio()
            .db
            .execute("UPDATE canali SET nascosto = 0 WHERE nascosto", [])?;
        Ok(quanti as i64)
    }

    /// Categorie scelte dall'utente, separate da punto e virgola. Senza, torna
    /// a valere quella della lista.
    pub fn imposta_gruppi_canale(&self, id: i64, gruppi: &str) -> Risultato<()> {
        let gruppi = m3u::gruppi(gruppi).join(";");
        self.archivio().db.execute(
            "UPDATE canali SET gruppi_utente = nullif(?2, '') WHERE id = ?1",
            params![id, gruppi],
        )?;
        Ok(())
    }

    /// Scrive in un file M3U i canali mostrati e dice quanti.
    pub fn esporta_canali(&self, percorso: &str) -> Risultato<i64> {
        let (guida, canali) = self.archivio().da_esportare()?;
        if canali.is_empty() {
            return Err(Errore::Tv("non ci sono canali da esportare"));
        }
        std::fs::write(percorso, m3u::scrivi(guida.as_deref(), &canali))?;
        Ok(canali.len() as i64)
    }

    pub fn rimuovi_lista_tv(&self, id: i64) -> Risultato<()> {
        let archivio = self.archivio();
        archivio
            .db
            .execute("DELETE FROM liste_tv WHERE id = ?1", [id])?;
        Ok(())
    }

    /// Cambia la guida di una lista e la scarica subito.
    pub async fn imposta_guida_tv(&self, id: i64, guida: Option<&str>) -> Risultato<()> {
        let _lavoro = LAVORO.lock().await;
        self.archivio().db.execute(
            "UPDATE liste_tv SET guida = ?2, guida_il = NULL WHERE id = ?1",
            params![id, pulita(guida)],
        )?;
        self.aggiorna_guida(id).await
    }

    pub fn liste_tv(&self) -> Risultato<Vec<ListaTv>> {
        self.archivio().liste_tv()
    }

    /// Tutti i canali nell'ordine delle liste, con ciò che va in onda.
    pub fn canali(&self) -> Risultato<Vec<Canale>> {
        self.archivio().canali(self.ora())
    }

    pub fn preferisci_canale(&self, id: i64, preferito: bool) -> Risultato<()> {
        self.archivio().db.execute(
            "UPDATE canali SET preferito = ?2 WHERE id = ?1",
            params![id, preferito],
        )?;
        Ok(())
    }

    /// Rilegge liste e guide scadute. Ciò che fallisce conserva i dati di prima
    /// e segna l'errore sulla sua lista.
    pub async fn aggiorna_tv(&self, forza: bool) -> Risultato<()> {
        let _lavoro = LAVORO.lock().await;
        let ora = self.ora();
        let liste: Vec<(i64, String, Option<i64>, Option<i64>)> = {
            let a = self.archivio();
            let mut q =
                a.db.prepare("SELECT id, origine, aggiornata_il, guida_il FROM liste_tv")?;
            let righe = q.query_map([], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?, r.get(3)?)))?;
            righe.collect::<Result<_, _>>()?
        };
        let vecchia = |il: Option<i64>, ttl| forza || il.is_none_or(|il| il + ttl <= ora);
        for (id, origine, lista_il, guida_il) in liste {
            let mut esito = Ok(());
            let rileggi = origine != MANUALE && vecchia(lista_il, TTL_LISTA);
            if rileggi {
                esito = match leggi_lista(&origine).await {
                    Ok(lista) => self.archivio().salva_canali(id, &lista, ora),
                    Err(e) => Err(e),
                };
            }
            match esito {
                Err(e) => self.archivio().errore_tv(id, Some(&e.to_string()))?,
                // Anche dopo una rilettura: possono esserci canali nuovi.
                Ok(()) if rileggi || vecchia(guida_il, TTL_GUIDA) => {
                    self.aggiorna_guida(id).await?;
                }
                Ok(()) => {}
            }
        }
        Ok(())
    }

    /// I canali valgono anche senza guida: il suo errore viene solo annotato.
    async fn aggiorna_guida(&self, id: i64) -> Risultato<()> {
        let origine: Option<Option<String>> = self
            .archivio()
            .db
            .query_row(
                "SELECT coalesce(guida, guida_lista) FROM liste_tv WHERE id = ?1",
                [id],
                |r| r.get(0),
            )
            .optional()?;
        let Some(origine) = origine else {
            return Ok(());
        };
        let ora = self.ora();
        let esito = match origine {
            None => self.archivio().salva_guida(id, Default::default(), ora),
            Some(origine) => self.scarica_guida(id, &origine, ora).await,
        };
        let errore = esito.err().map(|e| format!("Guida TV: {e}"));
        self.archivio().errore_tv(id, errore.as_deref())
    }

    async fn scarica_guida(&self, id: i64, origine: &str, ora: i64) -> Risultato<()> {
        let dati = leggi_origine(origine, MASSIMO_GUIDA).await?;
        let canali = self.archivio().canali_per_guida(id)?;
        let trovati = tokio::task::spawn_blocking(move || {
            let elenco = canali
                .iter()
                .map(|(id, guida, nome)| (*id, guida.as_deref(), nome.as_str()));
            let abbinamento = guida::Abbinamento::nuovo(elenco);
            let testo = testo(espandi(dati, MASSIMO_GUIDA)?);
            guida::leggi(&testo, &abbinamento, (ora, ora + FUTURO))
                .map_err(|_| Errore::Tv("il file non è una guida XMLTV valida"))
        })
        .await
        .map_err(std::io::Error::other)??;
        if trovati.is_empty() {
            return Err(Errore::Tv(
                "nessun canale della lista è presente nella guida",
            ));
        }
        self.archivio().salva_guida(id, trovati, ora)
    }
}

async fn leggi_lista(origine: &str) -> Risultato<m3u::Lista> {
    let dati = leggi_origine(origine, MASSIMO_LISTA).await?;
    let lista = m3u::leggi(&testo(espandi(dati, MASSIMO_LISTA)?));
    if lista.canali.is_empty() {
        return Err(Errore::Tv("non è una lista M3U di canali"));
    }
    Ok(lista)
}

fn dal_web(origine: &str) -> bool {
    origine.starts_with("http://") || origine.starts_with("https://")
}

/// Gli errori non riportano l'indirizzo: può contenere utente e password.
async fn leggi_origine(origine: &str, massimo: usize) -> Risultato<Vec<u8>> {
    const TROPPO: Errore = Errore::Tv("il file è troppo grande");
    if !dal_web(origine) {
        let file = tokio::task::spawn_blocking({
            let origine = origine.to_owned();
            move || {
                let mut dati = vec![];
                std::fs::File::open(origine)?
                    .take(massimo as u64 + 1)
                    .read_to_end(&mut dati)?;
                Ok::<_, std::io::Error>(dati)
            }
        });
        let dati = file.await.map_err(std::io::Error::other)?;
        let dati = dati.map_err(|_| Errore::Tv("il file non si trova o non si può leggere"))?;
        return if dati.len() > massimo {
            Err(TROPPO)
        } else {
            Ok(dati)
        };
    }
    static HTTP: LazyLock<Option<Client>> = LazyLock::new(|| {
        crate::rete::client()
            .user_agent(concat!("studio/", env!("CARGO_PKG_VERSION")))
            .connect_timeout(Duration::from_secs(10))
            .read_timeout(Duration::from_secs(30))
            .timeout(Duration::from_secs(300))
            .build()
            .ok()
    });
    const RETE: Errore = Errore::Tv("indirizzo non raggiungibile");
    let http = HTTP.as_ref().ok_or(RETE)?;
    let mut risposta = http.get(origine).send().await.map_err(|_| RETE)?;
    if !risposta.status().is_success() {
        return Err(Errore::StatoTv(risposta.status().as_u16()));
    }
    let mut dati = vec![];
    while let Some(pezzo) = risposta.chunk().await.map_err(|_| RETE)? {
        if dati.len() + pezzo.len() > massimo {
            return Err(TROPPO);
        }
        dati.extend_from_slice(&pezzo);
    }
    Ok(dati)
}

/// Le guide sono quasi sempre compresse, anche se il nome non lo dice.
fn espandi(dati: Vec<u8>, massimo: usize) -> Risultato<Vec<u8>> {
    if !dati.starts_with(&[0x1f, 0x8b]) {
        return Ok(dati);
    }
    let mut aperti = vec![];
    flate2::read::MultiGzDecoder::new(&dati[..])
        .take(massimo as u64 + 1)
        .read_to_end(&mut aperti)
        .map_err(|_| Errore::Tv("il file compresso è danneggiato"))?;
    if aperti.len() > massimo {
        return Err(Errore::Tv("il file è troppo grande"));
    }
    Ok(aperti)
}

/// UTF-8, altrimenti Latin-1: l'unica altra codifica ancora diffusa.
fn testo(dati: Vec<u8>) -> String {
    String::from_utf8(dati).unwrap_or_else(|e| e.into_bytes().into_iter().map(char::from).collect())
}

fn pulita(guida: Option<&str>) -> Option<&str> {
    guida.map(str::trim).filter(|g| !g.is_empty())
}

/// Solo il server o il nome del file, senza eventuali credenziali.
fn nome_lista(origine: &str) -> String {
    if dal_web(origine) {
        let resto = origine.split_once("://").map_or(origine, |(_, r)| r);
        let server = resto.split(['/', '?', '#']).next().unwrap_or(resto);
        return server.rsplit('@').next().unwrap_or(server).to_owned();
    }
    let nome = origine.rsplit(['/', '\\']).next().unwrap_or(origine);
    nome.rsplit_once('.').map_or(nome, |(n, _)| n).to_owned()
}

impl Archivio {
    fn nuova_lista_tv(&self, nome: &str, origine: &str, guida: Option<&str>) -> Risultato<i64> {
        Ok(self.db.query_row(
            "INSERT INTO liste_tv (nome, origine, guida) VALUES (?1, ?2, ?3)
             ON CONFLICT DO UPDATE SET guida = coalesce(excluded.guida, guida)
             RETURNING id",
            params![nome, origine, guida],
            |r| r.get(0),
        )?)
    }

    /// Sostituisce i canali conservando id e preferiti di quelli già noti.
    fn salva_canali(&mut self, lista: i64, nuova: &m3u::Lista, ora: i64) -> Risultato<()> {
        let tx = self.db.transaction()?;
        let esiste = tx.execute(
            "UPDATE liste_tv SET guida_lista = ?2, aggiornata_il = ?3, errore = NULL
             WHERE id = ?1",
            params![lista, nuova.guida, ora],
        )?;
        // Tolta mentre si scaricava.
        if esiste == 0 {
            return Ok(());
        }
        tx.execute(
            "UPDATE canali SET posizione = -1 WHERE lista_id = ?1",
            [lista],
        )?;
        for (i, c) in nuova.canali.iter().enumerate() {
            tx.prepare_cached(
                "INSERT INTO canali (lista_id, chiave, posizione, nome, nota, gruppi, logo,
                                     guida_id, indirizzo, agente, provenienza)
                 VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7, ?8, ?9, ?10, ?11)
                 ON CONFLICT DO UPDATE SET
                   posizione = excluded.posizione, nome = excluded.nome, nota = excluded.nota,
                   gruppi = excluded.gruppi, logo = excluded.logo,
                   guida_id = excluded.guida_id, indirizzo = excluded.indirizzo,
                   agente = excluded.agente, provenienza = excluded.provenienza",
            )?
            .execute(params![
                lista,
                c.chiave,
                i as i64,
                c.nome,
                c.nota,
                c.gruppi.join(";"),
                c.logo,
                c.guida_id,
                c.indirizzo,
                c.agente,
                c.provenienza,
            ])?;
        }
        tx.execute(
            "DELETE FROM canali WHERE lista_id = ?1 AND posizione = -1",
            [lista],
        )?;
        Ok(tx.commit()?)
    }

    fn canali_per_guida(&self, lista: i64) -> Risultato<Vec<(i64, Option<String>, String)>> {
        let mut q = self
            .db
            .prepare("SELECT id, guida_id, nome FROM canali WHERE lista_id = ?1")?;
        let righe = q.query_map([lista], |r| Ok((r.get(0)?, r.get(1)?, r.get(2)?)))?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    fn salva_guida(
        &mut self,
        lista: i64,
        trovati: std::collections::HashMap<i64, Vec<guida::Trasmissione>>,
        ora: i64,
    ) -> Risultato<()> {
        let tx = self.db.transaction()?;
        tx.execute(
            "UPDATE liste_tv SET guida_il = ?2 WHERE id = ?1",
            [lista, ora],
        )?;
        tx.execute(
            "DELETE FROM programmi WHERE canale_id IN (SELECT id FROM canali WHERE lista_id = ?1)",
            [lista],
        )?;
        for (canale, elenco) in trovati {
            for t in elenco {
                // Il canale può essere stato tolto durante lo scaricamento.
                tx.prepare_cached(
                    "INSERT INTO programmi SELECT id, ?2, ?3, ?4, ?5 FROM canali WHERE id = ?1",
                )?
                .execute(params![
                    canale,
                    t.inizio,
                    t.fine,
                    t.titolo,
                    t.descrizione
                ])?;
            }
        }
        Ok(tx.commit()?)
    }

    fn errore_tv(&self, lista: i64, errore: Option<&str>) -> Risultato<()> {
        self.db.execute(
            "UPDATE liste_tv SET errore = ?2 WHERE id = ?1",
            params![lista, errore],
        )?;
        Ok(())
    }

    fn liste_tv(&self) -> Risultato<Vec<ListaTv>> {
        let mut q = self.db.prepare(
            "SELECT l.id, l.nome, l.guida, l.aggiornata_il, l.errore, l.origine = ?1,
                    (SELECT count(*) FROM canali WHERE lista_id = l.id AND NOT nascosto),
                    (SELECT count(*) FROM canali c WHERE lista_id = l.id AND NOT nascosto
                       AND EXISTS (SELECT 1 FROM programmi WHERE canale_id = c.id))
             FROM liste_tv l ORDER BY l.id",
        )?;
        let righe = q.query_map([MANUALE], |r| {
            Ok(ListaTv {
                id: r.get(0)?,
                nome: r.get(1)?,
                guida: r.get(2)?,
                aggiornata_il: r.get(3)?,
                errore: r.get(4)?,
                manuale: r.get(5)?,
                canali: r.get(6)?,
                con_guida: r.get(7)?,
            })
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }

    fn da_esportare(&self) -> Risultato<(Option<String>, Vec<m3u::Voce>)> {
        let guida = self
            .db
            .query_row(
                "SELECT coalesce(guida, guida_lista) FROM liste_tv
                 WHERE coalesce(guida, guida_lista) IS NOT NULL ORDER BY id LIMIT 1",
                [],
                |r| r.get(0),
            )
            .optional()?;
        let mut q = self.db.prepare(
            "SELECT nome, nota, coalesce(gruppi_utente, gruppi), logo, guida_id, indirizzo,
                    agente, provenienza
             FROM canali WHERE NOT nascosto ORDER BY lista_id, posizione",
        )?;
        let righe = q.query_map([], |r| {
            Ok(m3u::Voce {
                nome: r.get(0)?,
                nota: r.get(1)?,
                gruppi: m3u::gruppi(&r.get::<_, String>(2)?),
                logo: r.get(3)?,
                guida_id: r.get(4)?,
                indirizzo: r.get(5)?,
                agente: r.get(6)?,
                provenienza: r.get(7)?,
                ..m3u::Voce::default()
            })
        })?;
        Ok((guida, righe.collect::<Result<_, _>>()?))
    }

    fn canali(&self, ora: i64) -> Risultato<Vec<Canale>> {
        let mut q = self.db.prepare_cached(
            "SELECT c.id, c.nome, nota, coalesce(gruppi_utente, gruppi), logo, indirizzo, agente, provenienza, preferito,
                    l.origine = ?1
             FROM canali c JOIN liste_tv l ON l.id = lista_id
             WHERE NOT nascosto ORDER BY lista_id, posizione",
        )?;
        let mut prossimi = self.db.prepare_cached(
            "SELECT titolo, descrizione, inizio, fine FROM programmi
             WHERE canale_id = ?1 AND fine > ?2 ORDER BY inizio LIMIT 2",
        )?;
        let righe = q.query_map([MANUALE], |r| {
            let id = r.get(0)?;
            let mut programmi = prossimi
                .query_map([id, ora], |p| {
                    Ok(Programma {
                        titolo: p.get(0)?,
                        descrizione: p.get(1)?,
                        inizio: p.get(2)?,
                        fine: p.get(3)?,
                    })
                })?
                .collect::<Result<Vec<_>, _>>()?
                .into_iter()
                .peekable();
            let gruppi: String = r.get(3)?;
            Ok(Canale {
                id,
                nome: r.get(1)?,
                nota: r.get(2)?,
                gruppi: gruppi
                    .split(';')
                    .filter(|g| !g.is_empty())
                    .map(str::to_owned)
                    .collect(),
                logo: r.get(4)?,
                indirizzo: r.get(5)?,
                agente: r.get(6)?,
                provenienza: r.get(7)?,
                preferito: r.get(8)?,
                manuale: r.get(9)?,
                ora: programmi.next_if(|p| p.inizio <= ora),
                dopo: programmi.next(),
            })
        })?;
        Ok(righe.collect::<Result<_, _>>()?)
    }
}
