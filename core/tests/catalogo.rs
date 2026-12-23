use std::sync::{
    Arc,
    atomic::{AtomicI64, Ordering},
};

use serde_json::{Value, json};
use studio_core::{Catalogo, Errore, Sorgente, Tipo, Tmdb};
use wiremock::{
    Mock, MockServer, ResponseTemplate,
    matchers::{header, method, path, query_param},
};

const GIORNO: i64 = 86_400;

struct Banco {
    server: MockServer,
    ora: Arc<AtomicI64>,
    catalogo: Catalogo,
}

impl Banco {
    async fn nuovo() -> Self {
        let server = MockServer::start().await;
        let ora = Arc::new(AtomicI64::new(1_000 * GIORNO));
        let tmdb = Tmdb::con_base(&server.uri(), "segreto", "it-IT").unwrap();
        let orologio = ora.clone();
        let catalogo =
            Catalogo::in_memoria(tmdb, move || orologio.load(Ordering::Relaxed)).unwrap();
        for riga in catalogo.home().unwrap() {
            catalogo.rimuovi_riga(riga.id).unwrap();
        }
        Self {
            server,
            ora,
            catalogo,
        }
    }

    fn passano(&self, giorni: i64) {
        self.ora.fetch_add(giorni * GIORNO, Ordering::Relaxed);
    }

    async fn risponde(&self, percorso: &str, risposta: ResponseTemplate, volte: u64) {
        Mock::given(method("GET"))
            .and(path(percorso))
            .respond_with(risposta)
            .up_to_n_times(volte)
            .mount(&self.server)
            .await;
    }

    async fn richieste(&self) -> usize {
        self.server.received_requests().await.unwrap().len()
    }
}

fn ok(v: Value) -> ResponseTemplate {
    ResponseTemplate::new(200).set_body_json(v)
}

fn film(id: i64, titolo: &str) -> Value {
    json!({"media_type": "movie", "id": id, "title": titolo, "original_title": titolo,
           "release_date": "2021-09-15", "overview": "Trama", "popularity": id as f64,
           "vote_average": 7.8, "poster_path": "/p.jpg", "adult": false})
}

fn scheda(titolo: &str) -> Value {
    json!({
        "id": 1, "title": titolo, "original_title": "Dune", "release_date": "", "runtime": 156,
        "tagline": "", "genres": [{"name": "Fantascienza"}],
        "credits": {
            "cast": [{"name": "Zendaya", "character": "Chani"}],
            "crew": [{"name": "Hans Zimmer", "job": "Composer"},
                     {"name": "Denis Villeneuve", "job": "Director"}]},
        "external_ids": {"imdb_id": "tt1160419"},
        "videos": {"results": [
            {"site": "YouTube", "type": "Teaser", "key": "no", "official": true},
            {"site": "YouTube", "type": "Trailer", "key": "amatoriale", "official": false},
            {"site": "YouTube", "type": "Trailer", "key": "vero", "official": true}]}
    })
}

#[tokio::test]
async fn una_riga_fallita_conserva_i_titoli() {
    let b = Banco::nuovo().await;
    b.catalogo
        .aggiungi_riga("Tendenze", &Sorgente::Tendenze)
        .unwrap();
    assert!(b.catalogo.home().unwrap()[0].scaduta);

    let risultati = json!({"results": [
        film(2, "Dune"), {"media_type": "person", "id": 9, "name": "Zendaya"}, film(1, "Alien")]});
    b.risponde("/trending/all/week", ok(risultati), 1).await;
    let esiti = b.catalogo.aggiorna_home(false).await.unwrap();
    assert_eq!(*esiti[0].esito.as_ref().unwrap(), 2);

    // Ancora fresca: nessuna richiesta.
    assert!(b.catalogo.aggiorna_home(false).await.unwrap().is_empty());
    assert_eq!(b.richieste().await, 1);

    b.passano(2);
    b.risponde("/trending/all/week", ResponseTemplate::new(400), 1)
        .await;
    let esiti = b.catalogo.aggiorna_home(false).await.unwrap();
    assert!(matches!(esiti[0].esito, Err(Errore::Stato(400))));
    let riga = &b.catalogo.home().unwrap()[0];
    let nomi: Vec<_> = riga.titoli.iter().map(|t| t.titolo.as_str()).collect();
    assert_eq!(nomi, ["Dune", "Alien"], "ordine di TMDB, senza persone");
    assert!(riga.scaduta);
}

#[tokio::test]
async fn scopri_invia_filtri_lingua_e_token() {
    let b = Banco::nuovo().await;
    let sorgente = Sorgente::Scopri {
        tipo: Tipo::Serie,
        filtri: [("with_genres".into(), "18".into())].into(),
    };
    b.catalogo.aggiungi_riga("Drammi", &sorgente).unwrap();
    Mock::given(path("/discover/tv"))
        .and(query_param("with_genres", "18"))
        .and(query_param("language", "it-IT"))
        .and(header("authorization", "Bearer segreto"))
        .respond_with(ok(json!({"results": [
            {"id": 5, "name": "Il Trono di Spade", "first_air_date": "2011-04-17"}]})))
        .mount(&b.server)
        .await;
    b.catalogo.aggiorna_home(false).await.unwrap();
    let riga = &b.catalogo.home().unwrap()[0];
    assert_eq!(riga.sorgente, sorgente);
    assert_eq!(riga.titoli[0].tipo, Tipo::Serie);
    assert_eq!(riga.titoli[0].anno, Some(2011));
}

#[tokio::test]
async fn dettaglio_usa_la_cache_e_resiste_senza_rete() {
    let b = Banco::nuovo().await;
    b.risponde("/movie/1", ok(scheda("Dune")), 1).await;
    let d = b.catalogo.dettaglio(Tipo::Film, 1).await.unwrap();
    assert_eq!(d.autori, ["Denis Villeneuve"]);
    assert_eq!(d.trailer.as_deref(), Some("vero"));
    assert_eq!(d.imdb_id.as_deref(), Some("tt1160419"));
    assert_eq!((d.titolo.anno, d.slogan.clone()), (None, None));

    b.passano(13);
    assert_eq!(b.catalogo.dettaglio(Tipo::Film, 1).await.unwrap(), d);
    assert_eq!(b.richieste().await, 1);

    // Scaduta: si riscarica, ma se TMDB non risponde vale la copia vecchia.
    b.passano(2);
    b.risponde("/movie/1", ResponseTemplate::new(400), 1).await;
    assert_eq!(b.catalogo.dettaglio(Tipo::Film, 1).await.unwrap(), d);
    b.risponde("/movie/1", ok(scheda("Dune 2")), 1).await;
    let nuova = b.catalogo.dettaglio(Tipo::Film, 1).await.unwrap();
    assert_eq!(nuova.titolo.titolo, "Dune 2");

    // Oltre il limite dei termini di TMDB la copia non esiste più.
    b.passano(171);
    b.risponde("/movie/1", ResponseTemplate::new(400), 1).await;
    assert!(b.catalogo.dettaglio(Tipo::Film, 1).await.is_err());
    assert!(b.catalogo.cerca_locale("dune").unwrap().is_empty());
}

#[tokio::test]
async fn un_titolo_in_lista_non_prolunga_la_scheda() {
    let b = Banco::nuovo().await;
    b.risponde("/movie/1", ok(scheda("Dune")), 1).await;
    b.catalogo.dettaglio(Tipo::Film, 1).await.unwrap();
    b.passano(100);
    b.risponde(
        "/search/multi",
        ok(json!({"results": [film(1, "Dune")]})),
        1,
    )
    .await;
    b.catalogo.cerca("dune").await.unwrap();
    b.passano(100);
    b.risponde("/movie/1", ResponseTemplate::new(400), 1).await;
    assert!(b.catalogo.dettaglio(Tipo::Film, 1).await.is_err());
    assert_eq!(b.catalogo.cerca_locale("dune").unwrap().len(), 1);
}

#[tokio::test]
async fn ricerca_locale() {
    let b = Banco::nuovo().await;
    let titoli = [
        film(1, "Perché no"),
        film(2, "La città incantata"),
        film(3, "100% lupo"),
        film(4, "Up"),
    ];
    b.risponde("/search/multi", ok(json!({"results": titoli})), 2)
        .await;
    b.catalogo.cerca("x").await.unwrap();
    // Un secondo salvataggio non deve duplicare i risultati.
    b.catalogo.cerca("x").await.unwrap();
    let trova = |testo: &str| -> Vec<i64> {
        let t = b.catalogo.cerca_locale(testo).unwrap();
        t.iter().map(|t| t.tmdb_id).collect()
    };
    assert_eq!(trova("incant"), [2], "parte di parola");
    assert_eq!(trova("CITTA"), [2], "senza accenti né maiuscole");
    assert_eq!(trova("up"), [4], "meno di tre caratteri");
    assert_eq!(trova("%"), [0i64; 0], "i caratteri speciali sono letterali");
    assert_eq!(trova("\"lupo\" OR"), [0i64; 0]);
    assert_eq!(trova("  "), [0i64; 0]);
}

#[tokio::test]
async fn riprova_su_429_e_errori_del_server_ma_non_sul_token() {
    let b = Banco::nuovo().await;
    let limite = ResponseTemplate::new(429).insert_header("retry-after", "0");
    b.risponde("/search/multi", limite, 1).await;
    b.risponde("/search/multi", ResponseTemplate::new(503), 1)
        .await;
    b.risponde(
        "/search/multi",
        ok(json!({"results": [film(1, "Dune")]})),
        1,
    )
    .await;
    assert_eq!(b.catalogo.cerca("dune").await.unwrap().len(), 1);
    assert_eq!(b.richieste().await, 3);

    b.risponde("/movie/1", ResponseTemplate::new(401), 9).await;
    let e = b.catalogo.dettaglio(Tipo::Film, 1).await.unwrap_err();
    assert!(matches!(e, Errore::Token));
    assert_eq!(b.richieste().await, 4);
}

#[test]
fn su_disco_conserva_i_dati_e_la_lingua_li_azzera() {
    let cartella = std::env::temp_dir().join(format!("studio-prova-{}", std::process::id()));
    std::fs::create_dir_all(&cartella).unwrap();
    let file = cartella.join("catalogo.db");
    let apri = |server: &str, lingua: &str| {
        Catalogo::apri(&file, Tmdb::con_base(server, "x", lingua).unwrap()).unwrap()
    };
    let rt = tokio::runtime::Runtime::new().unwrap();
    rt.block_on(async {
        let server = MockServer::start().await;
        Mock::given(path("/search/multi"))
            .respond_with(ok(json!({"results": [film(1, "Dune")]})))
            .mount(&server)
            .await;
        let c = apri(&server.uri(), "it-IT");
        c.cerca("dune").await.unwrap();
        let prima = c.home().unwrap()[0].id;
        c.rimuovi_riga(prima).unwrap();
        drop(c);

        let c = apri(&server.uri(), "it-IT");
        assert_eq!(c.cerca_locale("dune").unwrap().len(), 1);
        assert_eq!(c.home().unwrap().len(), 4, "la riga rimossa non ritorna");
        drop(c);

        let c = apri(&server.uri(), "en-US");
        assert!(c.cerca_locale("dune").unwrap().is_empty());
        assert_eq!(c.home().unwrap().len(), 4);
    });
    std::fs::remove_file(&file).unwrap();
}
