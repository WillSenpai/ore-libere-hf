use std::{
    fs,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicI64, AtomicU32, Ordering},
    },
    time::Duration,
};

use serde_json::{Value, json};
use studio_core::{
    Catalogo, Indirizzi, RifOpera, Riproduzione, Servizio, Tipo, Tmdb, VoceContinua,
};
use wiremock::{Mock, MockServer, ResponseTemplate, matchers::path};

const ORA: i64 = 1_790_000_000;
const FILM: i64 = 603;
const SERIE: i64 = 1396;

static NUMERO: AtomicU32 = AtomicU32::new(0);

fn cartella() -> PathBuf {
    let c = std::env::temp_dir().join(format!(
        "studio-visioni-{}-{}",
        std::process::id(),
        NUMERO.fetch_add(1, Ordering::Relaxed)
    ));
    fs::create_dir_all(&c).unwrap();
    c
}

struct Banco {
    server: MockServer,
    ora: Arc<AtomicI64>,
    c: Catalogo,
    cartella: PathBuf,
}

impl Banco {
    async fn nuovo(file: &[&str]) -> Self {
        let cartella = cartella();
        for f in file {
            fs::write(cartella.join(f), "").unwrap();
        }
        let server = MockServer::start().await;
        let film = json!({"id": FILM, "title": "Matrix", "original_title": "The Matrix",
                          "release_date": "1999-03-31", "external_ids": {"imdb_id": "tt0133093"}});
        // Tre episodi, uno speciale e una seconda stagione uscita a metà.
        let serie = json!({"id": SERIE, "name": "Breaking Bad", "original_name": "Breaking Bad",
            "external_ids": {"imdb_id": "tt0903747"},
            "seasons": [{"season_number": 0, "episode_count": 5},
                        {"season_number": 1, "episode_count": 3},
                        {"season_number": 2, "episode_count": 4}],
            "last_episode_to_air": {"season_number": 2, "episode_number": 2}});
        for (tipo, v) in [("movie", film), ("tv", serie)] {
            risponde(&server, &format!("/search/{tipo}"), json!({"results": [v]})).await;
            risponde(&server, &format!("/{tipo}/{}", v["id"]), v).await;
        }
        risponde(
            &server,
            "/find/tt0133093",
            json!({"movie_results": [{"id": FILM}]}),
        )
        .await;
        risponde(
            &server,
            "/find/tt0903747",
            json!({"tv_results": [{"id": SERIE}]}),
        )
        .await;
        let ora = Arc::new(AtomicI64::new(ORA));
        let orologio = ora.clone();
        let servizi = Indirizzi {
            api: server.uri(),
            accesso: server.uri(),
            pausa: Duration::ZERO,
        };
        let c = Catalogo::in_memoria_con(
            Tmdb::con_base(&server.uri(), "x", "it-IT").unwrap(),
            move || orologio.fetch_add(1, Ordering::Relaxed),
            [servizi.clone(), servizi],
        )
        .unwrap();
        c.aggiungi_cartella(cartella.to_str().unwrap()).unwrap();
        c.aggiorna_libreria().await.unwrap();
        Self {
            server,
            ora,
            c,
            cartella,
        }
    }

    fn stream(&self, o: &RifOpera, percento: i64) -> Option<i64> {
        self.sessione(o, percento, None, 0)
    }

    fn sessione(&self, o: &RifOpera, percento: i64, s: Option<i64>, ms: i64) -> Option<i64> {
        let r = Riproduzione {
            video: None,
            opera: Some(o.clone()),
            posizione_ms: percento * 1000,
            durata_ms: 100_000,
            guardati_ms: ms,
            sessione: s,
        };
        self.c.registra(&r).unwrap()
    }

    fn continua(&self) -> Vec<VoceContinua> {
        self.c.continua().unwrap()
    }

    /// Stagione, episodio e se c'è un file.
    fn voci(&self) -> Vec<(String, i64, i64, bool)> {
        self.continua()
            .into_iter()
            .map(|v| {
                let o = v.visione.opera;
                (v.titolo.titolo, o.stagione, o.episodio, v.video.is_some())
            })
            .collect()
    }
}

impl Drop for Banco {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.cartella);
    }
}

async fn risponde(server: &MockServer, p: &str, v: Value) {
    Mock::given(path(p))
        .respond_with(ResponseTemplate::new(200).set_body_json(v))
        .mount(server)
        .await;
}

fn film(tmdb: bool) -> RifOpera {
    RifOpera {
        tipo: Tipo::Film,
        tmdb_id: tmdb.then_some(FILM),
        addon_id: Some("tt0133093".into()),
        episodio_id: Some("tt0133093".into()),
        stagione: 0,
        episodio: 0,
        titolo: "Matrix (addon)".into(),
        immagine: None,
    }
}

fn episodio(stagione: i64, episodio: i64, tmdb: bool) -> RifOpera {
    RifOpera {
        tipo: Tipo::Serie,
        tmdb_id: tmdb.then_some(SERIE),
        addon_id: Some("tt0903747".into()),
        episodio_id: Some(format!("tt0903747:{stagione}:{episodio}")),
        stagione,
        episodio,
        titolo: "Breaking Bad".into(),
        immagine: None,
    }
}

#[tokio::test]
async fn rivedere_non_toglie_visto() {
    let b = Banco::nuovo(&["Matrix (1999).mkv"]).await;
    let file = || b.c.video_di(Tipo::Film, FILM).unwrap().remove(0);
    b.c.salva_visione(file().id, 95_000, 100_000).unwrap();
    assert!(file().visto);
    b.c.salva_visione(file().id, 10_000, 100_000).unwrap();
    let v = file();
    assert_eq!((v.visto, v.posizione_ms), (true, 10_000));
    // Si può comunque riprendere, e togliere a mano.
    assert_eq!(b.voci().len(), 1);
    b.c.segna_visto(v.id, false).unwrap();
    assert!(!file().visto);
    assert!(b.voci().is_empty());
}

#[tokio::test]
async fn dallo_stream_al_file_e_ritorno() {
    let b = Banco::nuovo(&["Matrix (1999).mkv"]).await;
    // L'addon conosce solo l'id IMDb: la scheda in locale basta a riconoscerlo.
    b.stream(&film(false), 40);
    let v = b.c.video_di(Tipo::Film, FILM).unwrap().remove(0);
    assert_eq!((v.posizione_ms, v.durata_ms), (40_000, 100_000));
    assert_eq!(b.voci(), [("Matrix".into(), 0, 0, true)]);
    b.c.salva_visione(v.id, 60_000, 100_000).unwrap();
    let visione = b.c.visione(&film(false)).unwrap().unwrap();
    assert_eq!(visione.posizione_ms, 60_000);
    assert_eq!(
        b.c.visioni_di(Tipo::Film, Some(FILM), None).unwrap().len(),
        1
    );
}

#[tokio::test]
async fn sopravvive_a_cartelle_e_metadati() {
    let b = Banco::nuovo(&["Matrix (1999).mkv", "Breaking.Bad.S01E01.mkv"]).await;
    let v = b.c.video_di(Tipo::Film, FILM).unwrap().remove(0);
    b.c.salva_visione(v.id, 95_000, 100_000).unwrap();
    b.stream(&episodio(1, 2, true), 30);
    b.c.rimuovi_cartella(b.cartella.to_str().unwrap()).unwrap();
    b.ora.fetch_add(200 * 86_400, Ordering::Relaxed);
    b.c.home().unwrap();
    assert!(b.c.visione(&film(true)).unwrap().unwrap().visto);
    // Senza scheda resta il nome salvato; poi la scheda si riscarica.
    assert_eq!(b.voci(), [("Breaking Bad".into(), 1, 2, false)]);
    b.c.completa_visioni().await.unwrap();
    assert_eq!(b.continua()[0].titolo.titolo_originale, "Breaking Bad");
    assert!(
        b.c.stati()
            .unwrap()
            .iter()
            .any(|s| s.rimasti.is_none() && s.visto)
    );
}

#[tokio::test]
async fn nascosto_finche_non_si_riprende() {
    let b = Banco::nuovo(&[]).await;
    b.c.dettaglio(Tipo::Film, FILM).await.unwrap();
    b.stream(&film(true), 40);
    b.c.nascondi(&film(true)).unwrap();
    assert!(b.voci().is_empty());
    let punto = b.c.visione(&film(true)).unwrap().unwrap();
    assert_eq!(punto.posizione_ms, 40_000);
    b.stream(&film(true), 41);
    assert_eq!(b.voci().len(), 1);
}

#[tokio::test]
async fn prossimo_episodio_in_streaming() {
    let b = Banco::nuovo(&["Breaking.Bad.S02E02.mkv"]).await;
    let dopo = |s, e| {
        b.stream(&episodio(s, e, true), 95);
        b.continua().pop().map(|v| {
            let o = v.visione.opera;
            (o.episodio_id, v.video.is_some())
        })
    };
    assert_eq!(dopo(1, 1), Some((Some("tt0903747:1:2".into()), false)));
    // A cavallo di stagione, saltando ciò che è già visto.
    b.c.segna_opere(&[episodio(2, 1, true)], true).unwrap();
    assert_eq!(dopo(1, 3), Some((Some("tt0903747:2:2".into()), true)));
    // Il terzo della seconda stagione non è ancora uscito.
    assert_eq!(dopo(2, 2), None);
    // Numerazione che TMDB non conosce: nessuna proposta.
    assert_eq!(dopo(1, 9), None);
    let s = b.c.stati().unwrap().remove(0);
    // Dei cinque usciti manca solo il secondo.
    assert_eq!((s.rimasti, s.visto), (Some(1), false));
    b.c.segna_opere(&[episodio(1, 2, true)], true).unwrap();
    assert!(b.c.stati().unwrap()[0].visto);
}

#[tokio::test]
async fn due_id_diventano_una_voce() {
    let b = Banco::nuovo(&[]).await;
    // Nessuna scheda in locale: si salva col solo id dell'addon.
    let s = b
        .sessione(&episodio(1, 1, false), 95, None, 50_000)
        .unwrap();
    b.stream(&episodio(1, 1, true), 20);
    let v =
        b.c.visioni_di(Tipo::Serie, Some(SERIE), Some("tt0903747"))
            .unwrap();
    assert_eq!(v.len(), 1);
    assert_eq!((v[0].visto, v[0].posizione_ms), (true, 20_000));
    // La sessione aperta prima dell'unione resta valida.
    assert_eq!(
        b.sessione(&episodio(1, 1, true), 30, Some(s), 60_000),
        Some(s)
    );

    b.stream(&film(false), 40);
    assert_eq!(b.continua()[0].titolo.tmdb_id, 0);
    b.c.completa_visioni().await.unwrap();
    assert_eq!(b.continua()[0].titolo.tmdb_id, FILM);
    // Riconosciuto una volta, non si richiede più.
    let prima = b.server.received_requests().await.unwrap().len();
    b.c.completa_visioni().await.unwrap();
    assert_eq!(b.server.received_requests().await.unwrap().len(), prima);
}

#[tokio::test]
async fn importa_la_vecchia_cronologia_una_volta() {
    let b = Banco::nuovo(&[]).await;
    let voce = |chiave: &str, titolo: &str, visto: bool, quando: i64| {
        json!({"chiave": chiave, "titolo": titolo, "visto": visto, "durataMs": 100_000,
               "posizioneMs": if visto { 0 } else { 40_000 }, "quando": quando * 1000})
    };
    let json = json!([
        voce("addon:tt0133093", "Matrix", false, ORA - 100),
        voce("addon:tt0903747:1:2", "Breaking Bad · S1 E2", true, ORA - 200),
        voce("addon:kitsu:44042:5", "Un anime · S1 E5", false, ORA - 300),
        {"chiave": "rotta"},
    ])
    .to_string();
    assert_eq!(b.c.importa_cronologia(&json).unwrap(), 3);
    assert_eq!(b.c.importa_cronologia(&json).unwrap(), 0);
    b.c.completa_visioni().await.unwrap();
    let voci = b.continua();
    let ids: Vec<_> = voci
        .iter()
        .map(|v| v.visione.opera.episodio_id.as_deref().unwrap())
        .collect();
    assert_eq!(ids, ["tt0133093", "tt0903747:1:3", "kitsu:44042:5"]);
    assert_eq!(voci[2].titolo.titolo, "Un anime");
    // Ciò che si è guardato dopo non torna indietro.
    b.stream(&film(false), 80);
    b.c.importa_cronologia(&json).unwrap();
    assert_eq!(b.continua()[0].visione.posizione_ms, 80_000);
}

#[tokio::test]
async fn pausa_e_cancellazione() {
    let b = Banco::nuovo(&["Matrix (1999).mkv"]).await;
    let file = || b.c.video_di(Tipo::Film, FILM).unwrap().remove(0);
    b.c.imposta_registra_attivita(false).unwrap();
    assert_eq!(b.stream(&episodio(1, 1, true), 40), None);
    b.c.salva_visione(file().id, 40_000, 100_000).unwrap();
    assert!(b.voci().is_empty());
    b.c.imposta_registra_attivita(true).unwrap();
    b.stream(&episodio(1, 1, true), 40);
    b.c.salva_visione(file().id, 95_000, 100_000).unwrap();
    b.c.cancella_attivita(Some(&film(true))).unwrap();
    assert!(!file().visto);
    assert_eq!(b.c.stati().unwrap().len(), 1);
    // La scansione non fa tornare ciò che si è cancellato.
    b.c.aggiorna_libreria().await.unwrap();
    assert_eq!(b.c.stati().unwrap().len(), 1);
    b.c.cancella_attivita(None).unwrap();
    assert!(b.c.stati().unwrap().is_empty());
}

#[tokio::test]
async fn correggere_l_abbinamento_sposta_l_attivita() {
    let b = Banco::nuovo(&["Matrix (1999).mkv"]).await;
    risponde(
        &b.server,
        "/movie/604",
        json!({"id": 604, "title": "Matrix 2"}),
    )
    .await;
    let v = b.c.video_di(Tipo::Film, FILM).unwrap().remove(0);
    b.c.salva_visione(v.id, 95_000, 100_000).unwrap();
    b.c.abbina(v.id, Tipo::Film, 604).await.unwrap();
    assert!(
        b.c.visioni_di(Tipo::Film, Some(FILM), None)
            .unwrap()
            .is_empty()
    );
    assert!(b.c.video_di(Tipo::Film, 604).unwrap()[0].visto);
}

#[tokio::test]
async fn gli_stream_non_arrivano_ai_servizi() {
    let b = Banco::nuovo(&["Matrix (1999).mkv"]).await;
    let s = &b.server;
    risponde(
        s,
        "/oauth/device/code",
        json!({"device_code": "d", "user_code": "A",
        "expires_in": 600, "interval": 0, "verification_url": "https://esempio.it"}),
    )
    .await;
    risponde(
        s,
        "/oauth/device/token",
        json!({"access_token": "a", "refresh_token": "r",
        "expires_in": 604800}),
    )
    .await;
    risponde(
        s,
        "/sync/last_activities",
        json!({"all": "2026-09-01T00:00:00.000Z"}),
    )
    .await;
    for p in [
        "watched/shows",
        "watched/movies",
        "playback",
        "watchlist/movies/added/asc",
        "watchlist/shows/added/asc",
    ] {
        risponde(s, &format!("/sync/{p}"), json!([])).await;
    }
    risponde(s, "/sync/history", json!({})).await;
    // Visto in streaming prima di collegarsi, con il file in libreria.
    b.stream(&film(true), 95);
    b.c.collega(Servizio::Trakt, "id").await.unwrap();
    assert!(b.c.attendi_accesso(Servizio::Trakt).await.unwrap());
    b.c.sincronizza().await.unwrap();
    b.stream(&film(true), 95);
    b.stream(&episodio(1, 1, true), 95);
    b.c.segna_opere(&[episodio(1, 2, true)], true).unwrap();
    let stato = b.c.stato_servizi().unwrap().remove(0);
    assert!(stato.collegato && stato.errore.is_none());
    assert_eq!(stato.in_coda, 0);
    let richieste = b.server.received_requests().await.unwrap();
    assert!(!richieste.iter().any(|r| r.url.path() == "/sync/history"));
    // Segnare a mano ciò che è in libreria invece arriva, come prima.
    b.c.segna_opere(&[film(true)], true).unwrap();
    assert_eq!(b.c.stato_servizi().unwrap()[0].in_coda, 1);
}

#[test]
fn migrazione_con_copia_di_sicurezza() {
    let cartella = cartella();
    let file = cartella.join("studio.db");
    {
        let db = rusqlite::Connection::open(&file).unwrap();
        for n in 1..=5 {
            let sql = fs::read_to_string(format!("migrazioni/00{n}.sql")).unwrap();
            db.execute_batch(&sql).unwrap();
        }
        db.execute_batch(
            "PRAGMA user_version = 5;
             INSERT INTO cartelle VALUES (1, 'x');
             INSERT INTO video (cartella_id, percorso, nome, tipo, tmdb_id, stagione, episodio,
                                episodio_fine, visto, posizione_ms, durata_ms, guardato_il)
             VALUES (1, 'x/a', 'A', 'film', 603, NULL, NULL, NULL, 0, 40, 100, 1000),
                    (1, 'x/b', 'B', 'serie', 1396, 1, 1, 2, 1, 0, 100, 2000);",
        )
        .unwrap();
    }
    let apri = || {
        Catalogo::apri(
            &file,
            Tmdb::con_base("http://127.0.0.1:1", "x", "it-IT").unwrap(),
        )
    };
    let c = apri().unwrap();
    let f = c.visioni_di(Tipo::Film, Some(FILM), None).unwrap();
    assert_eq!((f[0].posizione_ms, f[0].guardato_il), (40, Some(1000)));
    let s = c.visioni_di(Tipo::Serie, Some(SERIE), None).unwrap();
    assert_eq!(s.iter().filter(|v| v.visto).count(), 2);
    drop(c);
    let copia = rusqlite::Connection::open(cartella.join("studio.db.v5")).unwrap();
    let versione: i64 = copia
        .pragma_query_value(None, "user_version", |r| r.get(0))
        .unwrap();
    let video: i64 = copia
        .query_row("SELECT count(*) FROM video", [], |r| r.get(0))
        .unwrap();
    assert_eq!((versione, video), (5, 2));
    drop(copia);

    // Cancellando l'attività si puliscono anche le copie e la coda.
    let copia = cartella.join("studio.db.v5");
    let guardati = |f: &PathBuf| -> i64 {
        rusqlite::Connection::open(f)
            .unwrap()
            .query_row(
                "SELECT count(*) FROM video WHERE guardato_il NOT NULL",
                [],
                |r| r.get(0),
            )
            .unwrap()
    };
    let operazioni = |f: &PathBuf| -> Vec<String> {
        let db = rusqlite::Connection::open(f).unwrap();
        let mut q = db
            .prepare("SELECT operazione FROM coda ORDER BY id")
            .unwrap();
        q.query_map([], |r| r.get(0))
            .unwrap()
            .collect::<Result<_, _>>()
            .unwrap()
    };
    let opera = |tipo: &str, id| json!({"tipo": tipo, "id": id, "stagione": 0, "episodi": []});
    for f in [&file, &copia] {
        let db = rusqlite::Connection::open(f).unwrap();
        for o in [
            json!({"Visti": [[opera("film", FILM), 1], [opera("serie", SERIE), 2]]}),
            json!({"NonVisto": opera("film", FILM)}),
            json!({"Riproduzione": {"fase": "Fine", "opera": opera("film", FILM), "progresso": 95.0}}),
            json!({"Lista": {"voci": [["film", FILM]], "dentro": true}}),
        ] {
            db.execute(
                "INSERT INTO coda (servizio, operazione, creata_il) VALUES ('trakt', ?1, 1)",
                [o.to_string()],
            )
            .unwrap();
        }
    }
    for nome in ["cronologia.json", "cronologia.json.importata"] {
        fs::write(cartella.join(nome), "{}").unwrap();
    }
    let c = apri().unwrap();
    c.cancella_attivita(Some(&film(true))).unwrap();
    for f in [&file, &copia] {
        assert_eq!(guardati(f), 1);
        let o = operazioni(f);
        assert_eq!(o.len(), 3, "{o:?}");
        assert!(o[0].contains("serie") && !o[0].contains("film"));
    }
    assert!(!cartella.join("cronologia.json.importata").exists());
    assert!(cartella.join("cronologia.json").exists());
    // Copie di versioni senza coda, o senza libreria: si puliscono lo stesso.
    let vecchia = |n: usize| cartella.join(format!("studio.db.v{n}"));
    for n in 1..=2 {
        let db = rusqlite::Connection::open(vecchia(n)).unwrap();
        for m in 1..=n {
            db.execute_batch(&fs::read_to_string(format!("migrazioni/00{m}.sql")).unwrap())
                .unwrap();
        }
    }
    rusqlite::Connection::open(vecchia(2))
        .unwrap()
        .execute_batch(
            "INSERT INTO cartelle VALUES (1, 'x');
             INSERT INTO video (cartella_id, percorso, nome, tipo, guardato_il)
             VALUES (1, 'x/a', 'A', 'film', 1000);",
        )
        .unwrap();
    // Una rovinata si segnala, ma il resto si cancella comunque.
    fs::write(
        vecchia(4),
        "non è un database, ma è lungo abbastanza".repeat(50),
    )
    .unwrap();
    assert!(c.cancella_attivita(None).is_err());
    assert_eq!(guardati(&vecchia(2)), 0);
    fs::remove_file(vecchia(4)).unwrap();
    c.cancella_attivita(None).unwrap();
    for f in [&file, &copia] {
        assert_eq!(guardati(f), 0);
        // Restano solo la rimozione chiesta a mano e la lista.
        assert_eq!(operazioni(f).len(), 2);
    }
    assert!(!cartella.join("cronologia.json").exists());
    drop(c);
    fs::remove_dir_all(&cartella).unwrap();
}
