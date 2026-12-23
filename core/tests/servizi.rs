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
use studio_core::{Catalogo, Fase, Indirizzi, Servizio, StatoServizio, Tipo, Tmdb};
use wiremock::{
    Mock, MockServer, ResponseTemplate,
    matchers::{body_partial_json, body_string_contains, method, path, query_param},
};

const ORA: i64 = 1_790_000_000;
const FILM: i64 = 603;
const SERIE: i64 = 1396;

struct Banco {
    tmdb: MockServer,
    server: MockServer,
    ora: Arc<AtomicI64>,
    c: Catalogo,
    cartella: PathBuf,
    s: Servizio,
}

fn ok(v: Value) -> ResponseTemplate {
    ResponseTemplate::new(200).set_body_json(v)
}

impl Banco {
    async fn nuovo(s: Servizio, file: &[&str]) -> Self {
        static NUMERO: AtomicU32 = AtomicU32::new(0);
        let cartella = std::env::temp_dir().join(format!(
            "studio-servizi-{}-{}",
            std::process::id(),
            NUMERO.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&cartella).unwrap();
        for f in file {
            fs::write(cartella.join(f), "").unwrap();
        }
        let tmdb = MockServer::start().await;
        for (p, v) in [
            (
                "movie",
                json!({"id": FILM, "title": "Matrix", "original_title": "The Matrix",
                             "release_date": "1999-03-31"}),
            ),
            (
                "tv",
                json!({"id": SERIE, "name": "Breaking Bad", "original_name": "Breaking Bad"}),
            ),
        ] {
            Mock::given(path(format!("/search/{p}")))
                .respond_with(ok(json!({ "results": [v] })))
                .mount(&tmdb)
                .await;
            Mock::given(path(format!("/{p}/{}", v["id"])))
                .respond_with(ok(v))
                .mount(&tmdb)
                .await;
        }
        let server = MockServer::start().await;
        let ora = Arc::new(AtomicI64::new(ORA));
        let orologio = ora.clone();
        let indirizzi = Indirizzi {
            api: server.uri(),
            accesso: server.uri(),
            pausa: Duration::ZERO,
        };
        let c = Catalogo::in_memoria_con(
            Tmdb::con_base(&tmdb.uri(), "x", "it-IT").unwrap(),
            move || orologio.load(Ordering::Relaxed),
            [indirizzi.clone(), indirizzi],
        )
        .unwrap();
        c.aggiungi_cartella(cartella.to_str().unwrap()).unwrap();
        c.aggiorna_libreria().await.unwrap();
        Self {
            tmdb,
            server,
            ora,
            c,
            cartella,
            s,
        }
    }

    async fn risponde(&self, metodo: &str, p: &str, r: ResponseTemplate) {
        Mock::given(method(metodo))
            .and(path(p))
            .respond_with(r)
            .mount(&self.server)
            .await;
    }

    async fn collega(&self) {
        self.accesso(json!({"access_token": "a1", "refresh_token": "r1", "expires_in": 604800}))
            .await;
        let codice = self.c.collega(self.s, " id-app ").await.unwrap();
        assert_eq!(codice.codice, "ABCD");
        assert!(self.c.attendi_accesso(self.s).await.unwrap());
    }

    async fn accesso(&self, token: Value) {
        let (inizio, fine) = match self.s {
            Servizio::Trakt => ("/oauth/device/code", "/oauth/device/token"),
            Servizio::Simkl => ("/oauth2/device", "/oauth2/token"),
        };
        self.risponde(
            "POST",
            inizio,
            ok(
                json!({"device_code": "d", "user_code": "ABCD", "expires_in": 600, "interval": 0,
                       "verification_url": "https://esempio.it/a",
                       "verification_uri": "https://esempio.it/a"}),
            ),
        )
        .await;
        Mock::given(path(fine))
            .respond_with(
                ResponseTemplate::new(400).set_body_json(json!({"error": "authorization_pending"})),
            )
            .up_to_n_times(1)
            .mount(&self.server)
            .await;
        self.risponde("POST", fine, ok(token)).await;
    }

    /// Ricomincia con risposte nuove e almeno un minuto dopo.
    async fn dopo(&self) {
        self.server.reset().await;
        self.ora.fetch_add(100, Ordering::Relaxed);
    }

    async fn inviate(&self, p: &str) -> Vec<Value> {
        let tutte = self.server.received_requests().await.unwrap();
        tutte
            .iter()
            .filter(|r| r.url.path() == p)
            .map(|r| serde_json::from_slice(&r.body).unwrap_or_default())
            .collect()
    }

    fn stato(&self) -> StatoServizio {
        let stati = self.c.stato_servizi().unwrap();
        stati.into_iter().find(|x| x.servizio == self.s).unwrap()
    }

    fn visti(&self) -> Vec<(Option<i64>, bool)> {
        let video = self.c.video_di(Tipo::Serie, SERIE).unwrap();
        video.into_iter().map(|v| (v.episodio, v.visto)).collect()
    }

    fn id(&self, tipo: Tipo, episodio: Option<i64>) -> i64 {
        let id = if tipo == Tipo::Film { FILM } else { SERIE };
        let video = self.c.video_di(tipo, id).unwrap();
        video.iter().find(|v| v.episodio == episodio).unwrap().id
    }

    /// Stato completo di Trakt: episodi visti, film visto, liste.
    async fn trakt(&self, versione: &str, episodi: &[i64], film: bool, lista: &[i64]) {
        let t = |x: &str| format!("2026-09-01T00:00:0{x}.000Z");
        self.risponde(
            "GET",
            "/sync/last_activities",
            ok(json!({
                "all": t(versione),
                "movies": {"watched_at": t(versione), "paused_at": t("0")},
                "episodes": {"watched_at": t(versione), "paused_at": t("0")},
                "watchlist": {"updated_at": t(versione)},
            })),
        )
        .await;
        let e: Vec<_> = episodi
            .iter()
            .map(|n| json!({"number": n, "plays": 1, "last_watched_at": t("1")}))
            .collect();
        let serie = json!([{"plays": 1, "show": {"ids": {"trakt": 1, "tmdb": SERIE}},
                            "seasons": [{"number": 1, "episodes": e}]}]);
        self.risponde("GET", "/sync/watched/shows", ok(serie)).await;
        let f = json!({"last_watched_at": t("1"), "movie": {"ids": {"trakt": 2, "tmdb": FILM}}});
        let f = if film { json!([f]) } else { json!([]) };
        self.risponde("GET", "/sync/watched/movies", ok(f)).await;
        let l: Vec<_> = lista
            .iter()
            .map(|id| json!({"type": "movie", "movie": {"ids": {"trakt": id, "tmdb": id}}}))
            .collect();
        self.risponde("GET", "/sync/watchlist/movies/added/asc", ok(json!(l)))
            .await;
        self.risponde("GET", "/sync/watchlist/shows/added/asc", ok(json!([])))
            .await;
        self.risponde("GET", "/sync/playback", ok(json!([]))).await;
    }
}

impl Drop for Banco {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.cartella);
    }
}

const EPISODI: [&str; 3] = [
    "Breaking.Bad.S01E01.mkv",
    "Breaking.Bad.S01E02.mkv",
    "Breaking.Bad.S01E03.mkv",
];

#[tokio::test]
async fn trakt_primo_collegamento_unisce_i_due_lati() {
    let b = Banco::nuovo(
        Servizio::Trakt,
        &[EPISODI[0], EPISODI[1], EPISODI[2], "Matrix.1999.mkv"],
    )
    .await;
    b.c.segna_visto(b.id(Tipo::Serie, Some(1)), true).unwrap();
    b.c.salva_visione(b.id(Tipo::Serie, Some(3)), 99, 100)
        .unwrap();
    b.c.imposta_lista(Tipo::Serie, SERIE, true).unwrap();
    b.c.imposta_lista(Tipo::Film, 77, true).unwrap();
    b.collega().await;
    b.trakt("1", &[1, 2], true, &[FILM]).await;
    for p in ["/sync/history", "/sync/watchlist"] {
        b.risponde("POST", p, ResponseTemplate::new(201)).await;
    }
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.stato().errore, None);
    assert_eq!(
        b.visti(),
        [(Some(1), true), (Some(2), true), (Some(3), true)]
    );
    assert!(b.c.video_di(Tipo::Film, FILM).unwrap()[0].visto);
    assert!(b.c.in_lista(Tipo::Film, FILM).unwrap());
    // Si invia solo ciò che manca, e una serie già iniziata non torna in lista.
    assert_eq!(
        b.inviate("/sync/history").await,
        [
            json!({"movies": [], "shows": [{"ids": {"tmdb": SERIE}, "seasons": [
            {"number": 1, "episodes": [{"number": 3, "watched_at": "2026-09-21T14:13:20Z"}]}]}]})
        ]
    );
    assert_eq!(
        b.inviate("/sync/watchlist").await,
        [json!({"movies": [{"ids": {"tmdb": 77}}], "shows": []})]
    );
    let r = b.server.received_requests().await.unwrap();
    let r = r
        .iter()
        .find(|r| r.url.path() == "/sync/last_activities")
        .unwrap();
    assert_eq!(r.headers["authorization"], "Bearer a1");
    assert_eq!(r.headers["trakt-api-key"], "id-app");
    assert_eq!(r.headers["trakt-api-version"], "2");
}

#[tokio::test]
async fn trakt_rimozioni_ed_errori() {
    let b = Banco::nuovo(Servizio::Trakt, &EPISODI).await;
    b.collega().await;
    b.trakt("1", &[1, 2], false, &[FILM]).await;
    b.c.sincronizza().await.unwrap();
    assert!(b.visti()[1].1);

    // Un guasto a metà non cancella nulla e non fa avanzare i segnalibri.
    b.dopo().await;
    b.risponde("GET", "/sync/watched/shows", ResponseTemplate::new(502))
        .await;
    b.trakt("2", &[1], false, &[]).await;
    b.c.sincronizza().await.unwrap();
    assert!(b.stato().errore.unwrap().contains("502"));
    assert!(b.visti()[1].1);
    assert!(b.c.in_lista(Tipo::Film, FILM).unwrap());

    // Entro il minuto non si ricontrolla; l'errore resta visibile.
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.inviate("/sync/last_activities").await.len(), 1);
    assert!(b.stato().errore.is_some());

    b.dopo().await;
    b.trakt("2", &[1], false, &[]).await;
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.stato().errore, None);
    assert_eq!(
        b.visti(),
        [(Some(1), true), (Some(2), false), (Some(3), false)]
    );
    assert!(!b.c.in_lista(Tipo::Film, FILM).unwrap());

    // Niente di nuovo: una sola richiesta.
    b.dopo().await;
    b.trakt("2", &[], false, &[]).await;
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.server.received_requests().await.unwrap().len(), 1);
}

#[tokio::test]
async fn trakt_legge_tutte_le_pagine() {
    let b = Banco::nuovo(Servizio::Trakt, &["Matrix.1999.mkv"]).await;
    b.collega().await;
    let voce =
        |id: i64| json!([{"last_watched_at": null, "movie": {"ids": {"trakt": id, "tmdb": id}}}]);
    for (n, v) in [("1", voce(5)), ("2", voce(FILM)), ("3", json!([]))] {
        Mock::given(path("/sync/watched/movies"))
            .and(query_param("page", n))
            .respond_with(ok(v).insert_header("x-pagination-page", n))
            .mount(&b.server)
            .await;
    }
    b.trakt("1", &[], false, &[]).await;
    b.c.sincronizza().await.unwrap();
    assert!(b.c.video_di(Tipo::Film, FILM).unwrap()[0].visto);
}

#[tokio::test]
async fn token_rinnovato_una_volta_e_revoca() {
    let b = Banco::nuovo(Servizio::Trakt, &[]).await;
    b.collega().await;
    b.server.reset().await;
    b.ora.fetch_add(8 * 86_400, Ordering::Relaxed);
    Mock::given(path("/oauth/token"))
        .and(body_partial_json(
            json!({"refresh_token": "r1", "client_id": "id-app"}),
        ))
        .respond_with(ok(
            json!({"access_token": "a2", "refresh_token": "r2", "expires_in": 604800}),
        ))
        .expect(1)
        .mount(&b.server)
        .await;
    b.trakt("1", &[], false, &[]).await;
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.stato().errore, None);

    // Un 401 fa rinnovare; se anche il rinnovo è rifiutato, si chiede l'accesso.
    b.dopo().await;
    b.risponde("GET", "/sync/last_activities", ResponseTemplate::new(401))
        .await;
    Mock::given(path("/oauth/token"))
        .and(body_partial_json(json!({"refresh_token": "r2"})))
        .respond_with(ResponseTemplate::new(400).set_body_json(json!({"error": "invalid_grant"})))
        .expect(1)
        .mount(&b.server)
        .await;
    b.c.sincronizza().await.unwrap();
    assert!(b.stato().errore.unwrap().contains("ricollega"));

    b.dopo().await;
    b.risponde("POST", "/oauth/revoke", ResponseTemplate::new(200))
        .await;
    b.c.scollega(b.s).await.unwrap();
    assert!(!b.stato().collegato);
    assert_eq!(b.inviate("/oauth/revoke").await[0]["token"], "a2");
}

#[tokio::test]
async fn riproduzione_anche_senza_rete() {
    let b = Banco::nuovo(
        Servizio::Trakt,
        &["Breaking.Bad.S01E01E02.mkv", "Matrix.1999.mkv"],
    )
    .await;
    let film = b.id(Tipo::Film, None);
    // Senza account non si accoda nulla.
    b.c.segnala(film, Fase::Inizio, 0, 100).unwrap();
    b.collega().await;
    assert_eq!(b.stato().in_coda, 0);

    b.risponde("POST", "/scrobble/start", ResponseTemplate::new(503))
        .await;
    b.c.segnala(film, Fase::Inizio, 0, 1000).unwrap();
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(b.stato().in_coda, 1);
    assert!(b.stato().errore.is_some());

    // La pausa sostituisce l'avvio mai partito.
    b.dopo().await;
    b.risponde("POST", "/scrobble/pause", ResponseTemplate::new(201))
        .await;
    b.c.segnala(film, Fase::Pausa, 255, 1000).unwrap();
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(b.stato().in_coda, 0);
    assert_eq!(b.stato().errore, None);
    assert_eq!(b.server.received_requests().await.unwrap().len(), 1);
    assert_eq!(
        b.inviate("/scrobble/pause").await,
        [
            json!({"progress": 25.5, "movie": {"ids": {"tmdb": FILM}, "title": "The Matrix",
                                            "year": 1999}})
        ]
    );

    // Fine di un file doppio: il primo episodio come scrobble, l'altro visto.
    b.dopo().await;
    b.risponde("POST", "/scrobble/stop", ResponseTemplate::new(409))
        .await;
    b.risponde("POST", "/sync/history", ResponseTemplate::new(201))
        .await;
    let doppio = b.id(Tipo::Serie, Some(1));
    b.c.segnala(doppio, Fase::Pausa, 95, 100).unwrap();
    b.c.invia_modifiche().await.unwrap();
    let stop = &b.inviate("/scrobble/stop").await[0];
    assert_eq!(stop["episode"], json!({"season": 1, "number": 1}));
    let altri = &b.inviate("/sync/history").await[0]["shows"][0]["seasons"][0]["episodes"];
    assert_eq!(altri.as_array().unwrap().len(), 1);
    assert_eq!(altri[0]["number"], 2);

    // Una fine vecchia si registra con la sua data; un avvio vecchio si scarta.
    b.dopo().await;
    b.risponde("POST", "/sync/history", ResponseTemplate::new(201))
        .await;
    b.c.segnala(film, Fase::Fine, 100, 100).unwrap();
    b.c.segnala(doppio, Fase::Inizio, 0, 100).unwrap();
    let fine = b.ora.fetch_add(3600, Ordering::Relaxed);
    assert_eq!(fine, ORA + 300);
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(b.server.received_requests().await.unwrap().len(), 1);
    assert_eq!(
        b.inviate("/sync/history").await[0]["movies"][0]["watched_at"],
        "2026-09-21T14:18:20Z"
    );
    assert_eq!(b.stato().in_coda, 0);
}

#[tokio::test]
async fn visto_a_mano_lista_e_file_nuovi() {
    let b = Banco::nuovo(Servizio::Trakt, &[EPISODI[0], EPISODI[1]]).await;
    b.collega().await;
    b.trakt("1", &[1, 3], false, &[]).await;
    b.c.sincronizza().await.unwrap();

    // Arriva il file di un episodio già visto altrove.
    fs::write(b.cartella.join(EPISODI[2]), "").unwrap();
    b.c.aggiorna_libreria().await.unwrap();
    assert!(b.visti()[2].1);

    // Già visto su Trakt: nessun doppione. Una modifica rifiutata non blocca.
    b.dopo().await;
    let primo = b.id(Tipo::Serie, Some(1));
    b.c.segna_visto(primo, true).unwrap();
    assert_eq!(b.stato().in_coda, 0);
    b.c.imposta_lista(Tipo::Film, FILM, true).unwrap();
    b.c.segna_visto(primo, false).unwrap();
    b.risponde("POST", "/sync/watchlist", ResponseTemplate::new(420))
        .await;
    b.risponde("POST", "/sync/history/remove", ResponseTemplate::new(200))
        .await;
    b.c.invia_modifiche().await.unwrap();
    assert!(b.stato().errore.unwrap().contains("420"));
    assert_eq!(b.stato().in_coda, 0);
    assert_eq!(
        b.inviate("/sync/history/remove").await,
        [json!({"movies": [], "shows": [{"ids": {"tmdb": SERIE},
                "seasons": [{"number": 1, "episodes": [{"number": 1}]}]}]})]
    );
    // La copia vecchia non lo riporta a "visto".
    b.c.aggiorna_libreria().await.unwrap();
    assert!(!b.visti()[0].1);
    let _ = &b.tmdb;
}

#[tokio::test]
async fn riprende_da_un_altro_dispositivo() {
    let b = Banco::nuovo(Servizio::Trakt, &["Matrix.1999.mkv", EPISODI[0]]).await;
    b.collega().await;
    let episodio = b.id(Tipo::Serie, Some(1));
    b.c.salva_visione(episodio, 10, 200).unwrap();
    // La pausa dell'episodio è più vecchia di quella locale: vale la locale.
    b.risponde(
        "GET",
        "/sync/playback",
        ok(json!([
            {"progress": 40.5, "paused_at": "2026-10-01T00:00:00.000Z", "id": 1, "type": "movie",
             "movie": {"ids": {"tmdb": FILM}}},
            {"progress": 80.0, "paused_at": "2026-01-01T00:00:00.000Z", "id": 2, "type": "episode",
             "episode": {"season": 1, "number": 1}, "show": {"ids": {"tmdb": SERIE}}},
        ])),
    )
    .await;
    b.trakt("1", &[], false, &[]).await;
    b.c.sincronizza().await.unwrap();
    let film = &b.c.video_di(Tipo::Film, FILM).unwrap()[0];
    assert_eq!((film.posizione_ms, film.durata_ms), (40_500, 100_000));
    let serie = &b.c.video_di(Tipo::Serie, SERIE).unwrap()[0];
    assert_eq!((serie.posizione_ms, serie.durata_ms), (10, 200));
    assert_eq!(b.c.continua().unwrap()[0].titolo.tmdb_id, FILM);
}

fn attivita(all: &str, serie: &str, film: &str, rimossi: &str) -> Value {
    let t = |x: &str| format!("2026-09-0{x}T00:00:00Z");
    json!({"all": t(all),
        "tv_shows": {"watching": t(serie), "removed_from_list": t(rimossi), "playback": t("0")},
        "movies": {"plantowatch": t(film), "completed": t(film), "removed_from_list": t(rimossi)},
        "anime": {"watching": t("0"), "removed_from_list": t("0")}})
}

fn serie_simkl(episodi: &[i64]) -> Value {
    let e: Vec<_> = episodi
        .iter()
        .map(|n| json!({"number": n, "watched_at": "2026-08-01T00:00:00Z"}))
        .collect();
    json!({"shows": [{"status": "watching", "seasons": [{"number": 1, "episodes": e}],
                      "show": {"ids": {"simkl": 10, "tmdb": SERIE.to_string()}}}]})
}

#[tokio::test]
async fn simkl_due_fasi_e_rimozioni() {
    let b = Banco::nuovo(Servizio::Simkl, &EPISODI).await;
    b.collega().await;
    b.risponde("GET", "/sync/activities", ok(attivita("1", "1", "1", "1")))
        .await;
    b.risponde("GET", "/sync/all-items/shows", ok(serie_simkl(&[1])))
        .await;
    b.risponde(
        "GET",
        "/sync/all-items/movies",
        ok(json!({"movies": [{"status": "plantowatch",
                              "movie": {"ids": {"simkl": 20, "tmdb": "603"}}}]})),
    )
    .await;
    // Seconda stagione di un anime: numerazione propria più quella TVDB.
    b.risponde(
        "GET",
        "/sync/all-items/anime",
        ok(json!({"anime": [{"status": "completed", "anime_type": "tv",
            "show": {"ids": {"simkl": 30, "tmdb": SERIE}},
            "seasons": [{"number": 1, "episodes": [{"number": 1,
                "watched_at": "2026-08-01T00:00:00Z", "tvdb": {"season": 1, "episode": 3}}]}]}]})),
    )
    .await;
    for p in ["episodes", "movies"] {
        b.risponde("GET", &format!("/sync/playback/{p}"), ok(Value::Null))
            .await;
    }
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.stato().errore, None);
    assert_eq!(
        b.visti(),
        [(Some(1), true), (Some(2), false), (Some(3), true)]
    );
    assert!(b.c.in_lista(Tipo::Film, FILM).unwrap());

    // Seconda fase: solo le serie, a partire dalla data salvata.
    b.dopo().await;
    b.risponde("GET", "/sync/activities", ok(attivita("2", "2", "1", "1")))
        .await;
    Mock::given(path("/sync/all-items/shows"))
        .and(query_param("date_from", "2026-09-01T00:00:00Z"))
        .and(query_param("client_id", "id-app"))
        .and(query_param("app-name", "studio"))
        .respond_with(ok(serie_simkl(&[2])))
        .expect(1)
        .mount(&b.server)
        .await;
    b.c.sincronizza().await.unwrap();
    assert_eq!(b.stato().errore, None);
    assert_eq!(b.server.received_requests().await.unwrap().len(), 2);
    assert_eq!(
        b.visti(),
        [(Some(1), false), (Some(2), true), (Some(3), true)]
    );

    // Un elenco di id illeggibile non svuota nulla.
    b.dopo().await;
    b.risponde("GET", "/sync/activities", ok(attivita("3", "2", "1", "3")))
        .await;
    b.risponde(
        "GET",
        "/sync/all-items",
        ok(json!({"shows": [{"show": {}}]})),
    )
    .await;
    b.c.sincronizza().await.unwrap();
    assert!(b.stato().errore.is_some());
    assert!(b.visti()[1].1);

    b.dopo().await;
    b.risponde("GET", "/sync/activities", ok(attivita("3", "2", "1", "3")))
        .await;
    b.risponde(
        "GET",
        "/sync/all-items",
        ok(json!({"shows": [{"show": {"ids": {"simkl": 10}}}]})),
    )
    .await;
    b.c.sincronizza().await.unwrap();
    assert_eq!(
        b.visti(),
        [(Some(1), false), (Some(2), true), (Some(3), false)]
    );
    assert!(!b.c.in_lista(Tipo::Film, FILM).unwrap());
}

/// Togliere un titolo da Simkl ne cancella la cronologia: si fa solo se è
/// ancora da vedere in questo momento.
#[tokio::test]
async fn simkl_non_perde_la_cronologia() {
    let b = Banco::nuovo(Servizio::Simkl, &[EPISODI[0]]).await;
    b.collega().await;
    let da_vedere = json!({"shows": [{"status": "plantowatch",
        "show": {"ids": {"simkl": 10, "tmdb": SERIE}}}]});
    b.risponde("GET", "/sync/activities", ok(attivita("1", "1", "0", "0")))
        .await;
    b.risponde("GET", "/sync/all-items/shows", ok(da_vedere))
        .await;
    for p in ["all-items/movies", "all-items/anime"] {
        b.risponde("GET", &format!("/sync/{p}"), ok(json!([])))
            .await;
    }
    for p in ["episodes", "movies"] {
        b.risponde("GET", &format!("/sync/playback/{p}"), ok(json!([])))
            .await;
    }
    b.c.sincronizza().await.unwrap();
    assert!(b.c.in_lista(Tipo::Serie, SERIE).unwrap());

    // Nel frattempo la serie è stata iniziata sul telefono.
    b.dopo().await;
    b.risponde("GET", "/sync/activities", ok(attivita("2", "2", "0", "0")))
        .await;
    b.risponde("GET", "/sync/all-items/shows", ok(serie_simkl(&[1])))
        .await;
    b.c.imposta_lista(Tipo::Serie, SERIE, false).unwrap();
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(b.stato().in_coda, 0);
    assert!(b.inviate("/sync/history/remove").await.is_empty());

    // Un'aggiunta indica la destinazione su ogni titolo.
    b.dopo().await;
    b.risponde("POST", "/sync/add-to-list", ok(json!({}))).await;
    b.c.imposta_lista(Tipo::Serie, SERIE, true).unwrap();
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(
        b.inviate("/sync/add-to-list").await,
        [json!({"movies": [], "shows": [{"ids": {"tmdb": SERIE}, "to": "plantowatch"}]})]
    );

    // Rimasta da vedere: si può togliere.
    b.dopo().await;
    b.risponde("GET", "/sync/activities", ok(attivita("1", "1", "0", "0")))
        .await;
    b.risponde("POST", "/sync/history/remove", ok(json!({})))
        .await;
    b.c.imposta_lista(Tipo::Serie, SERIE, false).unwrap();
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(
        b.inviate("/sync/history/remove").await,
        [json!({"movies": [], "shows": [{"ids": {"tmdb": SERIE}}]})]
    );
}

#[tokio::test]
async fn simkl_rispetta_il_blocco_e_rinnova() {
    let b = Banco::nuovo(Servizio::Simkl, &["Matrix.1999.mkv"]).await;
    b.collega().await;
    b.server.reset().await;
    b.ora.fetch_add(8 * 86_400, Ordering::Relaxed);
    Mock::given(path("/oauth2/token"))
        .and(body_string_contains("grant_type=refresh_token"))
        .and(body_string_contains("refresh_token=r1"))
        .respond_with(ok(
            json!({"access_token": "a2", "refresh_token": "r2", "expires_in": 604800}),
        ))
        .expect(1)
        .mount(&b.server)
        .await;
    Mock::given(path("/scrobble/start"))
        .respond_with(ResponseTemplate::new(400).set_body_json(json!({"error": "RATE_LIMIT"})))
        .up_to_n_times(2)
        .mount(&b.server)
        .await;
    b.risponde("POST", "/scrobble/start", ResponseTemplate::new(201))
        .await;
    b.c.segnala(b.id(Tipo::Film, None), Fase::Inizio, 0, 100)
        .unwrap();
    b.c.invia_modifiche().await.unwrap();
    assert_eq!(b.inviate("/scrobble/start").await.len(), 3);
    assert_eq!((b.stato().in_coda, b.stato().errore), (0, None));
}

#[tokio::test]
async fn accesso_annullato_o_client_id_errato() {
    let b = Banco::nuovo(Servizio::Simkl, &[]).await;
    b.risponde(
        "POST",
        "/oauth2/device",
        ResponseTemplate::new(401).set_body_json(json!({"error": "invalid_client"})),
    )
    .await;
    let e = b.c.collega(b.s, "errato").await.unwrap_err();
    assert!(e.to_string().contains("Client ID"));
    b.server.reset().await;
    b.accesso(json!({})).await;
    b.c.collega(b.s, "id").await.unwrap();
    b.c.annulla_accesso(b.s).await;
    assert!(!b.c.attendi_accesso(b.s).await.unwrap());
    assert!(!b.stato().collegato);
}
