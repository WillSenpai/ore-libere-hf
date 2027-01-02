//! Il catalogo integrato: tutti i titoli di TMDB e le liste per piattaforma.

use serde_json::{Value, json};
use studio_core::{Catalogo, Tipo, Tmdb};
use wiremock::{
    Mock, MockServer, Request, ResponseTemplate,
    matchers::{method, path},
};

/// Finge TMDB: `titoli` film in tutto, venti per pagina.
async fn banco(titoli: i64) -> (MockServer, Catalogo) {
    let server = MockServer::start().await;
    Mock::given(method("GET"))
        .and(path("/genre/movie/list"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({
            "genres": [{"id": 28, "name": "Azione"}, {"id": 18, "name": "Dramma"}]
        })))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .and(path("/discover/movie"))
        .respond_with(move |r: &Request| {
            let pagina: i64 = chiesto(r, "page").unwrap().parse().unwrap();
            if pagina > 500 {
                return ResponseTemplate::new(400);
            }
            let inizio = (pagina - 1) * 20;
            let film: Vec<Value> = (inizio..titoli.min(inizio + 20))
                .map(|i| {
                    json!({"id": i, "title": format!("Film {i}"), "release_date": "2021-09-15",
                           "genre_ids": [28, 999], "vote_average": 7.8, "vote_count": 50 - i % 2, "poster_path": "/p.jpg",
                           "adult": i == 3})
                })
                .collect();
            ResponseTemplate::new(200)
                .set_body_json(json!({"results": film, "total_pages": (titoli + 19) / 20}))
        })
        .mount(&server)
        .await;
    let tmdb = Tmdb::con_base(&server.uri(), "segreto", "it-IT").unwrap();
    let catalogo = Catalogo::in_memoria(tmdb, || 0).unwrap();
    (server, catalogo)
}

fn chiesto(r: &Request, nome: &str) -> Option<String> {
    r.url
        .query_pairs()
        .find(|(k, _)| k == nome)
        .map(|(_, v)| v.into_owned())
}

async fn scoperte(server: &MockServer) -> Vec<Request> {
    let mut tutte = server.received_requests().await.unwrap();
    tutte.retain(|r| r.url.path().starts_with("/discover"));
    tutte
}

#[tokio::test]
async fn le_voci_arrivano_a_blocchi_di_cento() {
    let (server, c) = banco(130).await;
    let prime = c
        .voci_tmdb(Tipo::Film, "tutti", None, None, 0)
        .await
        .unwrap();
    // Il terzo è per adulti.
    assert_eq!(prime.len(), 99);
    let v = &prime[0];
    assert_eq!(
        (v.id.as_str(), v.nome.as_deref()),
        ("tmdb:0", Some("Film 0"))
    );
    assert_eq!((v.anno, v.nota), (Some(2021), Some(7.8)));
    // Con 49 voti la media non dice niente.
    assert_eq!(prime[1].nota, None);
    assert_eq!(v.generi, ["Azione"]);
    assert_eq!(
        v.immagine.as_deref(),
        Some("https://image.tmdb.org/t/p/w342/p.jpg")
    );
    let altre = c
        .voci_tmdb(Tipo::Film, "tutti", None, None, 100)
        .await
        .unwrap();
    assert_eq!(altre.len(), 30);
    let fine = c
        .voci_tmdb(Tipo::Film, "tutti", None, None, 200)
        .await
        .unwrap();
    assert!(fine.is_empty());
    // Cinque pagine, poi le due che restano, poi una per scoprire la fine.
    assert_eq!(scoperte(&server).await.len(), 8);
}

#[tokio::test]
async fn oltre_il_limite_di_tmdb_non_si_chiede() {
    let (server, c) = banco(50_000).await;
    let ultime = c.voci_tmdb(Tipo::Film, "tutti", None, None, 9_900).await;
    assert_eq!(ultime.unwrap().len(), 100);
    let oltre = c.voci_tmdb(Tipo::Film, "tutti", None, None, 10_000).await;
    assert!(oltre.unwrap().is_empty());
    assert_eq!(scoperte(&server).await.len(), 5);
}

#[tokio::test]
async fn i_filtri_li_applica_tmdb() {
    let (server, c) = banco(10).await;
    let azione = Some("Azione");
    c.voci_tmdb(Tipo::Film, "netflix", azione, Some(2021), 0)
        .await
        .unwrap();
    let r = &scoperte(&server).await[0];
    for (nome, valore) in [
        ("with_genres", "28"),
        ("primary_release_year", "2021"),
        ("with_watch_providers", "8|1796"),
        ("watch_region", "IT"),
        ("language", "it-IT"),
    ] {
        assert_eq!(chiesto(r, nome).as_deref(), Some(valore), "{nome}");
    }
    let ignoto = c.voci_tmdb(Tipo::Film, "tutti", Some("Boh"), None, 0).await;
    assert!(ignoto.unwrap().is_empty());
    // Discovery+ in Italia ha solo serie.
    let assente = c.voci_tmdb(Tipo::Film, "discovery", None, None, 0).await;
    assert!(assente.unwrap().is_empty());
    assert_eq!(scoperte(&server).await.len(), 1);
}

#[tokio::test]
async fn l_elenco_dei_cataloghi_ha_piattaforme_e_generi() {
    let (_server, c) = banco(0).await;
    let cataloghi = c.cataloghi_tmdb(Tipo::Film).await.unwrap();
    let nomi: Vec<_> = cataloghi.iter().map(|c| c.nome.as_str()).collect();
    assert_eq!(nomi.len(), 12);
    assert_eq!((nomi[0], nomi[11]), ("Tutti i titoli", "MUBI"));
    assert!(!nomi.contains(&"Discovery+"));
    assert_eq!(cataloghi[0].generi, ["Azione", "Dramma"]);
}

/// Due titoli senza traduzione, e uno in alfabeto latino che resta com'è.
fn pagina_mista(lingua: &str) -> Value {
    let inglese = lingua == "en-US";
    let t = |id: i64, lingua: &str, originale: &str, en: &str| {
        json!({"id": id, "title": if inglese { en } else { originale },
               "original_title": originale, "original_language": lingua})
    };
    let mut elenco = vec![
        t(1, "ja", "ゼルダの伝説", "The Legend of Zelda"),
        t(2, "es", "Élite", "Elite"),
        t(3, "ko", "실종느와르 M", "Missing Noir M"),
    ];
    if inglese {
        elenco.reverse();
    }
    json!({"results": elenco, "total_pages": 1})
}

async fn banco_misto(inglese: bool) -> (MockServer, Catalogo) {
    let server = MockServer::start().await;
    Mock::given(path("/genre/movie/list"))
        .respond_with(ResponseTemplate::new(200).set_body_json(json!({"genres": []})))
        .mount(&server)
        .await;
    Mock::given(method("GET"))
        .respond_with(move |r: &Request| {
            let lingua = chiesto(r, "language").unwrap();
            if lingua == "en-US" && !inglese {
                return ResponseTemplate::new(400);
            }
            let pagina = pagina_mista(&lingua);
            let corpo = match r.url.path() {
                "/movie/1" => pagina["results"]
                    .as_array()
                    .unwrap()
                    .iter()
                    .find(|t| t["id"] == 1)
                    .unwrap()
                    .clone(),
                _ => pagina,
            };
            ResponseTemplate::new(200).set_body_json(corpo)
        })
        .mount(&server)
        .await;
    let tmdb = Tmdb::con_base(&server.uri(), "segreto", "it-IT").unwrap();
    (server, Catalogo::in_memoria(tmdb, || 0).unwrap())
}

async fn nomi(c: &Catalogo) -> Vec<String> {
    let voci = c.voci_tmdb(Tipo::Film, "tutti", None, None, 0).await;
    voci.unwrap().into_iter().filter_map(|v| v.nome).collect()
}

#[tokio::test]
async fn senza_traduzione_un_altro_alfabeto_diventa_inglese() {
    let (_server, c) = banco_misto(true).await;
    assert_eq!(
        nomi(&c).await,
        ["The Legend of Zelda", "Élite", "Missing Noir M"]
    );
    let scheda = c.dettaglio(Tipo::Film, 1).await.unwrap().titolo;
    assert_eq!(scheda.titolo, "The Legend of Zelda");
    assert_eq!(scheda.titolo_originale, "ゼルダの伝説");
}

#[tokio::test]
async fn senza_titoli_inglesi_restano_gli_originali() {
    let (_server, c) = banco_misto(false).await;
    assert_eq!(nomi(&c).await, ["ゼルダの伝説", "Élite", "실종느와르 M"]);
    let scheda = c.dettaglio(Tipo::Film, 1).await.unwrap().titolo;
    assert_eq!(scheda.titolo, "ゼルダの伝説");
}
