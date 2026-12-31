//! Test del client addon Stremio: parsing, cache, ordinamento, errori.
//!
//! Gli addon sono solo endpoint HTTP, quindi li simuliamo con wiremock
//! e puntiamo `Addon.base` al server finto: il codice di produzione non
//! cambia punto.

use studio_core::stremio::{
    Addon, CONOSCIUTI, canali, cataloghi, cerca_canali, da_indirizzo, episodi, flussi, flussi_da,
};
use wiremock::{
    Mock, MockServer, ResponseTemplate,
    matchers::{method, path},
};

const FLUSSI: &str = r#"{"streams":[
  {"name":"Finto • 1080p","url":"https://hls.example/live.m3u8"},
  {"title":"Torrent 720p","infoHash":"abc123"},
  {"name":"Solo browser","externalUrl":"https://example.com/watch"},
  {"name":"Via proxy","url":"https://proxy.example/x.m3u8","behaviorHints":{"notWebReady":true}}
]}"#;

const CATALOGO: &str = r#"{"metas":[
  {"id":"canale1","name":"Canale Uno","logo":"https://img/1.png"},
  {"id":"canale2","poster":"https://img/2.png"}
]}"#;

fn addon(server: &MockServer, tipi: &[&str]) -> Addon {
    Addon::nuovo("finto", "Finto", &server.uri(), tipi)
}

#[tokio::test]
async fn flussi_parsing_e_ordine_dei_diretti() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/stream/movie/tt0000001.json"))
        .respond_with(ResponseTemplate::new(200).set_body_string(FLUSSI))
        .mount(&server)
        .await;

    let flussi = flussi(&addon(&server, &["movie"]), "movie", "tt0000001")
        .await
        .unwrap();

    // Gli stream diretti (url senza proxy) vengono prima, in ordine stabile.
    assert!(flussi[0].diretto());
    assert_eq!(flussi[0].nome.as_deref(), Some("Finto • 1080p"));
    assert_eq!(
        flussi[0].url.as_deref(),
        Some("https://hls.example/live.m3u8")
    );
    assert_eq!(flussi[0].addon, "finto");

    // Gli altri mantengono l'ordine dell'addon: torrent, esterno, proxy.
    assert!(!flussi[1].diretto());
    assert_eq!(flussi[1].nome.as_deref(), Some("Torrent 720p"));
    assert_eq!(flussi[1].info_hash.as_deref(), Some("abc123"));
    assert_eq!(
        flussi[2].external_url.as_deref(),
        Some("https://example.com/watch")
    );
    assert!(!flussi[3].diretto()); // url ma notWebReady
    assert_eq!(flussi[3].nome.as_deref(), Some("Via proxy"));
    assert_eq!(flussi.len(), 4);
}

#[tokio::test]
async fn flussi_da_combina_fonti_e_ignora_i_mal_attenti() {
    let buono = MockServer::start().await;
    let cattivo = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/stream/movie/tt1.json"))
        .respond_with(
            ResponseTemplate::new(200)
                .set_body_string(r#"{"streams":[{"name":"solo buona","url":"https://h/x.m3u8"}]}"#),
        )
        .mount(&buono)
        .await;
    Mock::given(method("GET"))
        .respond_with(ResponseTemplate::new(500))
        .mount(&cattivo)
        .await;

    // Il cattivo risponde 500 a qualsiasi cosa: il risultato deve essere
    // comunque quello del buono, senza propagate l'errore.
    let flussi = flussi_da(
        &[addon(&buono, &["movie"]), addon(&cattivo, &["movie"])],
        "movie",
        "tt1",
    )
    .await
    .unwrap();
    assert_eq!(flussi.len(), 1);
    assert_eq!(flussi[0].nome.as_deref(), Some("solo buona"));
}

#[tokio::test]
async fn flussi_da_filtra_per_tipo_e_fallisce_solo_se_tutti_falliscono() {
    let tv = MockServer::start().await;
    Mock::given(method("GET"))
        .respond_with(ResponseTemplate::new(200).set_body_string(r#"{"streams":[]}"#))
        .mount(&tv)
        .await;

    // Nessun addon serve "movie": deve fallire senza interrogare nessuno.
    let err = flussi_da(&[addon(&tv, &["tv"])], "movie", "tt1")
        .await
        .unwrap_err();
    assert!(
        matches!(err, studio_core::Errore::ServizioIrraggiungibile(_)),
        "atteso ServizioIrraggiungibile, trovato {err:?}"
    );
    assert!(
        tv.received_requests().await.unwrap().is_empty(),
        "l'addon di tipo diverso non andrebbe interrogato"
    );
}

#[tokio::test]
async fn flussi_errore_di_stato_e_cache_in_memoria() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/stream/movie/tt2.json"))
        .respond_with(ResponseTemplate::new(404).set_body_string("no"))
        .mount(&server)
        .await;

    let err = flussi(&addon(&server, &["movie"]), "movie", "tt2")
        .await
        .unwrap_err();
    assert!(
        matches!(err, studio_core::Errore::StatoAddon(_, 404)),
        "{err:?}"
    );

    // Con una risposta valida: la seconda chiamata non deve ritoccare il rete.
    Mock::given(method("GET"))
        .and(path("/stream/movie/tt3.json"))
        .respond_with(ResponseTemplate::new(200).set_body_string(r#"{"streams":[]}"#))
        .mount(&server)
        .await;
    flussi(&addon(&server, &["movie"]), "movie", "tt3")
        .await
        .unwrap();
    flussi(&addon(&server, &["movie"]), "movie", "tt3")
        .await
        .unwrap();
    let richieste_tt3 = server
        .received_requests()
        .await
        .unwrap()
        .into_iter()
        .filter(|r| r.url.path().contains("tt3"))
        .count();
    assert_eq!(
        richieste_tt3, 1,
        "la seconda chiamata doveva venire dalla cache"
    );
}

#[tokio::test]
async fn canali_parsing_del_catalogo() {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/catalog/tv/italia.json"))
        .respond_with(ResponseTemplate::new(200).set_body_string(CATALOGO))
        .mount(&server)
        .await;

    let canali = canali(&addon(&server, &["tv"]), "tv", "italia", None)
        .await
        .unwrap();
    assert_eq!(canali.len(), 2);
    assert_eq!(canali[0].nome.as_deref(), Some("Canale Uno"));
    assert_eq!(canali[0].immagine.as_deref(), Some("https://img/1.png"));
    // "poster" è un alias accettato come "logo".
    assert_eq!(canali[1].nome, None);
    assert_eq!(canali[1].immagine.as_deref(), Some("https://img/2.png"));
}

#[tokio::test]
async fn l_anno_da_release_info_non_si_perde() {
    // Cinemeta, nelle ricerche, invia solo "releaseInfo": senza il ripiego
    // l'anno resterebbe vuoto e l'ordinamento "piu recente" lo scarterebbe.
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/catalog/series/top/search=Potter.json"))
        .respond_with(ResponseTemplate::new(200).set_body_string(
            r#"{"metas":[
              {"id":"tt1","name":"Harry Potter","releaseInfo":"2026"},
              {"id":"tt2","name":"Senza anno"},
              {"id":"tt3","name":"In corso","year":"2024–"}
            ]}"#,
        ))
        .mount(&server)
        .await;

    let voci = cerca_canali(&addon(&server, &["series"]), "series", "top", "Potter")
        .await
        .unwrap();
    assert_eq!(voci[0].anno, Some(2026));
    assert_eq!(voci[1].anno, None);
    assert_eq!(voci[2].anno, Some(2024));
}

#[tokio::test]
async fn cerca_canali_codifica_il_testo_della_ricerca() {
    let server = MockServer::start().await;
    // Se la ricerca non fosse percent-encoded, questo path non matcherebbe.
    Mock::given(method("GET"))
        .and(path("/catalog/tv/ricerca/search=Canale%20Uno.json"))
        .respond_with(ResponseTemplate::new(200).set_body_string(CATALOGO))
        .mount(&server)
        .await;

    let trovato = cerca_canali(&addon(&server, &["tv"]), "tv", "ricerca", "Canale Uno")
        .await
        .unwrap();
    assert_eq!(trovato.len(), 2);
}

/// Un server finto che risponde `corpo` a un solo indirizzo.
async fn server(indirizzo: &str, corpo: &str) -> MockServer {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path(indirizzo))
        .respond_with(ResponseTemplate::new(200).set_body_string(corpo))
        .mount(&server)
        .await;
    server
}

#[tokio::test]
async fn nome_e_titolo_insieme_e_voci_malformate() {
    let s = server(
        "/stream/series/tt4%3A1%3A2.json",
        r#"{"streams":[
          {"name":"Finto","title":"1080p","description":"ita","url":"https://h/x"},
          {"name":{"rotto":1}},
          {"description":"solo descrizione","url":"https://h/y"}
        ]}"#,
    )
    .await;
    let f = flussi(&addon(&s, &["series"]), "series", "tt4:1:2")
        .await
        .unwrap();
    assert_eq!(f.len(), 2);
    assert_eq!(f[0].nome.as_deref(), Some("Finto\n1080p"));
    assert_eq!(f[1].nome.as_deref(), Some("solo descrizione"));
}

#[tokio::test]
async fn flussi_da_mette_davanti_i_diretti() {
    let s = server(
        "/stream/movie/tt5.json",
        r#"{"streams":[
          {"name":"torrent","infoHash":"a"},
          {"name":"proxy","url":"https://h/p","behaviorHints":{"notWebReady":true}},
          {"name":"diretto","url":"https://h/d"}
        ]}"#,
    )
    .await;
    let f = flussi_da(&[addon(&s, &["movie"])], "movie", "tt5")
        .await
        .unwrap();
    assert_eq!(f[0].nome.as_deref(), Some("diretto"));
}

#[tokio::test]
async fn un_addon_senza_stream_non_e_un_errore() {
    let s = server("/stream/movie/tt6.json", r#"{"streams":[]}"#).await;
    let f = flussi_da(&[addon(&s, &["movie"])], "movie", "tt6").await;
    assert!(f.unwrap().is_empty());
}

#[tokio::test]
async fn catalogo_di_film_con_locandina_e_logo() {
    let s = server(
        "/catalog/movie/top.json",
        r#"{"metas":[{"id":"tt7","name":"Film","poster":"p","logo":"l"}]}"#,
    )
    .await;
    let voci = canali(&addon(&s, &["movie"]), "movie", "top", None)
        .await
        .unwrap();
    assert_eq!(voci[0].immagine.as_deref(), Some("p"));
}

#[tokio::test]
async fn cataloghi_del_tipo_senza_quelli_di_sola_ricerca() {
    // Percorso proprio: la cache è condivisa fra i test dello stesso binario
    // e due server su porte uguali non devono scambiarsi le risposte.
    let s = server(
        "/uno/manifest.json",
        r#"{"id":"x","catalogs":[
          {"type":"movie","id":"top","name":"Popolari","extra":[{"name":"skip"}]},
          {"type":"movie","id":"cerca","extra":[{"name":"search","isRequired":true}]},
          {"type":"movie","id":"vecchio","extraRequired":["search"]},
          {"type":"series","id":"top"}
        ]}"#,
    )
    .await;
    let a = Addon::nuovo(
        "finto",
        "Finto",
        &format!("{}/uno", s.uri()),
        &["movie", "series"],
    );
    let film = cataloghi(&a, "movie").await.unwrap();
    assert_eq!(film.len(), 1);
    assert_eq!(film[0].nome, "Popolari");
    assert_eq!(cataloghi(&a, "series").await.unwrap()[0].nome, "top");
}

#[tokio::test]
async fn episodi_in_ordine_con_gli_speciali_in_fondo() {
    let s = server(
        "/meta/series/tt8.json",
        r#"{"meta":{"id":"tt8","videos":[
          {"id":"tt8:0:1","season":0,"episode":1},
          {"id":"tt8:2:1","season":2,"number":1,"name":"Due"},
          {"id":"tt8:1:2","season":1,"episode":2,"title":"B","name":"b"},
          {"id":"trailer"}
        ]}}"#,
    )
    .await;
    let e = episodi(&addon(&s, &["series"]), "tt8").await.unwrap();
    let id: Vec<_> = e.iter().map(|e| e.id.as_str()).collect();
    assert_eq!(id, ["tt8:1:2", "tt8:2:1", "tt8:0:1"]);
    assert_eq!(e[0].titolo.as_deref(), Some("B"));
}

#[tokio::test]
async fn addon_da_un_indirizzo_scritto_a_mano() {
    let s = server(
        "/chiave/manifest.json",
        r#"{"name":"Liberi","catalogs":[{"type":"movie","id":"top"},{"type":"tv","id":"x"}]}"#,
    )
    .await;
    let base = format!("{}/chiave", s.uri());
    for scritto in [
        format!(" {base}/manifest.json "),
        format!("{base}/"),
        base.clone(),
    ] {
        let a = da_indirizzo(&scritto).await.unwrap();
        assert_eq!(
            (a.nome.as_str(), a.base.as_str()),
            ("Liberi", base.as_str())
        );
        assert_eq!(a.tipi, ["movie"]);
    }
}

#[tokio::test]
async fn indirizzi_che_non_sono_addon() {
    for scritto in ["", "ciao", "file:///C:/x", "stremio://"] {
        assert!(
            matches!(
                da_indirizzo(scritto).await,
                Err(studio_core::Errore::AddonNonValido(_))
            ),
            "{scritto}"
        );
    }
    // Anche qui un percorso proprio: la cache in memoria è condivisa fra i
    // test e non deve restituir manifests di altri server se le porte si
    // ripetono (succede nelle CI con test in parallelo).
    let s = server("/vuoto/manifest.json", r#"{"name":"Solo TV","catalogs":[]}"#).await;
    assert!(matches!(
        da_indirizzo(&format!("{}/vuoto", s.uri())).await,
        Err(studio_core::Errore::AddonNonValido(_))
    ));
}

#[tokio::test]
async fn gli_errori_non_mostrano_la_chiave() {
    let s = server("/segreta/manifest.json", "non json").await;
    for base in [s.uri(), "http://127.0.0.1:1".into()] {
        let e = da_indirizzo(&format!("{base}/segreta")).await.unwrap_err();
        assert!(!e.to_string().contains("segreta"), "{e}");
    }
}

#[tokio::test]
async fn piu_extra_stanno_nello_stesso_segmento() {
    // Il protocollo unisce gli extra con "&": con "/" gli addon rispondono
    // 404 e dalla seconda pagina di un genere in poi non arriva nulla.
    let s = server(
        "/extra/catalog/movie/top/genre=Azione&skip=100.json",
        r#"{"metas":[{"id":"tt9","name":"Trovato"}]}"#,
    )
    .await;
    let a = Addon::nuovo("finto", "Finto", &format!("{}/extra", s.uri()), &["movie"]);
    let extra = Some(vec!["genre=Azione".into(), "skip=100".into()]);
    let voci = canali(&a, "movie", "top", extra).await.unwrap();
    assert_eq!(voci[0].id, "tt9");
}

#[tokio::test]
async fn cataloghi_con_i_generi_dichiarati() {
    let s = server(
        "/generi/manifest.json",
        r#"{"id":"x","catalogs":[
          {"type":"movie","id":"top","extra":[
            {"name":"genre","options":["Azione","Science Fiction",null]},{"name":"skip"}]},
          {"type":"movie","id":"senza","extra":[{"name":"skip"}]},
          {"type":"movie","id":"nullo","extra":[{"name":"genre","options":null}]}
        ]}"#,
    )
    .await;
    let a = Addon::nuovo("finto", "Finto", &format!("{}/generi", s.uri()), &["movie"]);
    let c = cataloghi(&a, "movie").await.unwrap();
    assert_eq!(c[0].generi, ["Azione", "Science Fiction"]);
    assert_eq!(c.len(), 3);
    assert!(c[1].generi.is_empty() && c[2].generi.is_empty());
}

const SOLO_STREAM: [&str; 3] = ["streamvix", "mammamia", "easystreams"];

#[test]
fn addon_integrati() {
    let trovati: Vec<_> = CONOSCIUTI
        .iter()
        .map(|a| (a.id.as_str(), a.base.as_str(), a.tipi.join(",")))
        .collect();
    let film = || "movie,series".to_string();
    let tv = || "tv".to_string();
    assert_eq!(
        trovati,
        [
            ("toastflix", "https://toastflix.stremio-italia.eu", film()),
            ("tvvoo", "https://tvvoo.stremio-italia.eu", tv()),
            ("streamvix", "https://streamvix.stremio-italia.eu", tv()),
            ("mammamia", "https://mammamia.stremio-italia.eu", film()),
            ("easystreams", "https://easystreams.realbestia.com", film()),
        ]
    );
}

#[tokio::test]
async fn solo_stream_niente_cataloghi_ne_richieste_inutili() {
    // Il server risponderebbe 500 a tutto: non deve nemmeno essere chiamato.
    let server = MockServer::start().await;
    for id in SOLO_STREAM {
        let a = Addon::nuovo(id, id, &server.uri(), &["movie"]);
        for tipo in ["movie", "series", "tv"] {
            assert!(cataloghi(&a, tipo).await.unwrap().is_empty());
        }
        assert!(episodi(&a, "tt1").await.unwrap().is_empty());
        assert!(flussi(&a, "series", "tt1:1:1").await.unwrap().is_empty());
    }
    assert!(server.received_requests().await.unwrap().is_empty());
}

#[tokio::test]
async fn torrent_per_il_motore() {
    let server = MockServer::start().await;
    let hash = "ABCDEF0123456789abcdef0123456789abcdef01";
    // Un id solo di questa prova: i server finti riusano le porte e la cache in
    // memoria, comune a tutte, risponderebbe con gli stream di un'altra.
    Mock::given(path("/stream/movie/tt7.json"))
        .respond_with(ResponseTemplate::new(200).set_body_string(format!(
            r#"{{"streams":[
              {{"name":"Rotto","infoHash":"abc&tr=http://x"}},
              {{"name":"Primo","infoHash":"{hash}","fileIdx":0,
               "sources":["dht:{hash}","tracker:udp://t:1/announce","tracker:http://t/a?b=1&so=9"]}},
              {{"name":"Pacchetto","infoHash":"{hash}","fileIdx":21}},
              {{"name":"Senza file","infoHash":"{hash}","fileIdx":null}},
              {{"name":"Negativo","infoHash":"{hash}","fileIdx":-1}},
              {{"name":"Diretto","url":"https://h/x.m3u8",
               "behaviorHints":{{"proxyHeaders":{{"request":{{"Referer":"https://h/"}}}}}}}},
              {{"name":"Esterno","externalUrl":"https://h/pagina"}}
            ]}}"#
        )))
        .mount(&server)
        .await;
    let nuovo = Addon::nuovo("easystreams", "E", &server.uri(), &["movie"]);
    let rotto = MockServer::start().await;
    let rotto = Addon::nuovo("mammamia", "M", &rotto.uri(), &["movie"]);
    let f = flussi_da(&[rotto, nuovo.clone()], "movie", "tt7").await.unwrap();
    let url = |nome: &str| {
        let s = f.iter().find(|s| s.nome.as_deref() == Some(nome));
        s.and_then(|s| s.url.clone())
    };
    let base = format!("magnet:?xt=urn:btih:{}", hash.to_lowercase());
    // Solo tracker web, e codificati: non possono cambiare il file scelto.
    assert_eq!(
        url("Primo").unwrap(),
        format!("{base}&so=0&tr=http%3A%2F%2Ft%2Fa%3Fb%3D1%26so%3D9")
    );
    assert_eq!(url("Pacchetto").unwrap(), format!("{base}&so=21"));
    assert_eq!(url("Senza file").unwrap(), base);
    assert_eq!(url("Negativo").unwrap(), base);
    assert_eq!(url("Diretto").unwrap(), "https://h/x.m3u8");
    let primo = f.iter().find(|s| s.nome.as_deref() == Some("Primo")).unwrap();
    assert!(primo.not_web_ready && !primo.diretto());
    // Quelli illeggibili si scartano per gli addon solo stream, non per gli altri.
    assert_eq!(f.len(), 6);
    let altri = flussi(&addon(&server, &["movie"]), "movie", "tt7").await.unwrap();
    assert_eq!(altri.len(), 7);
    assert_eq!(altri[0].url, None);
    let diretto = f.iter().find(|s| s.nome.as_deref() == Some("Diretto")).unwrap();
    assert_eq!(diretto.intestazioni.as_ref().unwrap()["Referer"], "https://h/");
}
