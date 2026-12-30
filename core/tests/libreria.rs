use std::{
    fs,
    path::PathBuf,
    sync::{
        Arc,
        atomic::{AtomicI64, AtomicU32, Ordering},
    },
};

use serde_json::json;
use studio_core::{Catalogo, Tipo, Tmdb};
use wiremock::{
    Mock, MockServer, ResponseTemplate,
    matchers::{path, query_param},
};

struct Banco {
    server: MockServer,
    ora: Arc<AtomicI64>,
    catalogo: Catalogo,
    cartella: PathBuf,
}

impl Banco {
    async fn nuovo(file: &[&str]) -> Self {
        static NUMERO: AtomicU32 = AtomicU32::new(0);
        let cartella = std::env::temp_dir().join(format!(
            "studio-libreria-{}-{}",
            std::process::id(),
            NUMERO.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&cartella).unwrap();
        for f in file {
            let f = cartella.join(f);
            fs::create_dir_all(f.parent().unwrap()).unwrap();
            fs::write(f, "").unwrap();
        }
        let server = MockServer::start().await;
        let ora = Arc::new(AtomicI64::new(86_400_000));
        let orologio = ora.clone();
        let tmdb = Tmdb::con_base(&server.uri(), "x", "it-IT").unwrap();
        let catalogo =
            Catalogo::in_memoria(tmdb, move || orologio.fetch_add(1, Ordering::Relaxed)).unwrap();
        catalogo
            .aggiungi_cartella(cartella.to_str().unwrap())
            .unwrap();
        Self {
            server,
            ora,
            catalogo,
            cartella,
        }
    }

    async fn film(&self, cercato: &str, id: i64, titolo: &str, anno: &str) {
        let v = json!({"id": id, "title": titolo, "original_title": titolo,
                       "release_date": format!("{anno}-01-01")});
        self.risponde("/search/movie", cercato, json!({"results": [v]}))
            .await;
        Mock::given(path(format!("/movie/{id}")))
            .respond_with(ResponseTemplate::new(200).set_body_json(v))
            .mount(&self.server)
            .await;
    }

    async fn serie(&self, cercato: &str, id: i64, titolo: &str) {
        let v = json!({"id": id, "name": titolo, "original_name": cercato});
        self.risponde("/search/tv", cercato, json!({"results": [v]}))
            .await;
        Mock::given(path(format!("/tv/{id}")))
            .respond_with(ResponseTemplate::new(200).set_body_json(v))
            .mount(&self.server)
            .await;
    }

    async fn risponde(&self, p: &str, cercato: &str, v: serde_json::Value) {
        Mock::given(path(p))
            .and(query_param("query", cercato))
            .respond_with(ResponseTemplate::new(200).set_body_json(v))
            .mount(&self.server)
            .await;
    }

    fn titoli(&self) -> Vec<String> {
        let t = self.catalogo.libreria().unwrap();
        t.into_iter().map(|t| t.titolo).collect()
    }
}

impl Drop for Banco {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.cartella);
    }
}

#[tokio::test]
async fn abbina_solo_quando_e_sicuro() {
    let b = Banco::nuovo(&[
        "Dune (2021).mkv",
        "Vacanze al mare.mp4",
        "Spirited Away 2001.mkv",
        "note.txt",
    ])
    .await;
    b.film("Dune", 1, "Dune", "2021").await;
    b.film("Spirited Away", 2, "La città incantata", "2001")
        .await;
    // Titolo diverso e nessun anno per conferma: resta da abbinare.
    b.film("Vacanze al mare", 3, "Vacanze", "1990").await;
    let esito = b.catalogo.aggiorna_libreria().await.unwrap();
    assert_eq!((esito.video, esito.da_abbinare), (3, 1));
    assert_eq!(esito.errore, None);
    assert_eq!(b.titoli(), ["Dune", "La città incantata"]);

    let ignoto = b.catalogo.non_abbinati().unwrap().remove(0);
    b.catalogo.abbina(ignoto.id, Tipo::Film, 3).await.unwrap();
    assert_eq!(b.titoli().len(), 3);
    // Una nuova scansione non annulla la scelta e non ripete le ricerche.
    let prima = b.server.received_requests().await.unwrap().len();
    b.catalogo.aggiorna_libreria().await.unwrap();
    assert_eq!(b.titoli().len(), 3);
    assert_eq!(b.server.received_requests().await.unwrap().len(), prima);
}

#[tokio::test]
async fn file_e_cartelle_mancanti() {
    let b = Banco::nuovo(&["Dune (2021).mkv", "Alien (1979).mkv"]).await;
    b.film("Dune", 1, "Dune", "2021").await;
    b.film("Alien", 2, "Alien", "1979").await;
    b.catalogo.aggiorna_libreria().await.unwrap();
    let dune = b.catalogo.video_di(Tipo::Film, 1).unwrap().remove(0);
    b.catalogo.salva_visione(dune.id, 50_000, 100_000).unwrap();

    let file = b.cartella.join("Dune (2021).mkv");
    fs::remove_file(&file).unwrap();
    b.catalogo.aggiorna_libreria().await.unwrap();
    assert_eq!(b.titoli(), ["Alien"]);
    assert!(b.catalogo.continua().unwrap().is_empty());

    // Se il file ritorna, ritorna anche il punto di visione.
    fs::write(&file, "").unwrap();
    b.catalogo.aggiorna_libreria().await.unwrap();
    let voce = b.catalogo.continua().unwrap().remove(0);
    assert_eq!(voce.video.unwrap().posizione_ms, 50_000);

    // Disco scollegato: non è una cartella vuota.
    let altrove = b.cartella.with_extension("scollegata");
    fs::rename(&b.cartella, &altrove).unwrap();
    let esito = b.catalogo.aggiorna_libreria().await.unwrap();
    fs::rename(&altrove, &b.cartella).unwrap();
    assert_eq!(esito.cartelle_non_lette.len(), 1);
    assert_eq!(b.titoli().len(), 2);
}

#[tokio::test]
async fn continua_propone_l_episodio_dopo() {
    let b = Banco::nuovo(&[
        "Dark/Stagione 1/S01E01E02.mkv",
        "Dark/Stagione 1/S01E03.mkv",
        "Dark/Stagione 2/S02E01.mkv",
        "Dune (2021).mkv",
    ])
    .await;
    b.serie("Dark", 7, "Dark").await;
    b.film("Dune", 1, "Dune", "2021").await;
    b.catalogo.aggiorna_libreria().await.unwrap();
    let v = b.catalogo.video_di(Tipo::Serie, 7).unwrap();
    assert_eq!(v.len(), 3);
    let dune = b.catalogo.video_di(Tipo::Film, 1).unwrap().remove(0);
    let continua = || -> Vec<_> {
        let c = b.catalogo.continua().unwrap();
        c.into_iter()
            .map(|c| (c.titolo.titolo, c.video.unwrap()))
            .map(|(t, v)| (t, v.stagione, v.episodio))
            .collect()
    };

    b.catalogo.salva_visione(v[0].id, 95, 100).unwrap();
    assert_eq!(continua(), [("Dark".into(), Some(1), Some(3))]);
    b.catalogo.salva_visione(v[1].id, 89, 100).unwrap();
    assert_eq!(continua(), [("Dark".into(), Some(1), Some(3))]);
    b.catalogo.salva_visione(dune.id, 40, 100).unwrap();
    b.catalogo.salva_visione(v[1].id, 90, 100).unwrap();
    assert_eq!(
        continua(),
        [
            ("Dark".into(), Some(2), Some(1)),
            ("Dune".into(), None, None)
        ]
    );
    b.catalogo.salva_visione(dune.id, 100, 100).unwrap();
    b.catalogo.segna_visto(v[2].id, true).unwrap();
    assert!(continua().is_empty());
    // Durata ancora sconosciuta: non si salva nulla.
    b.catalogo.salva_visione(v[2].id, 0, 0).unwrap();
    assert!(continua().is_empty());
}

#[tokio::test]
async fn senza_rete_la_scansione_vale_e_poi_riprende() {
    let b = Banco::nuovo(&["Dune (2021).mkv"]).await;
    Mock::given(path("/search/movie"))
        .respond_with(ResponseTemplate::new(400))
        .up_to_n_times(1)
        .mount(&b.server)
        .await;
    let esito = b.catalogo.aggiorna_libreria().await.unwrap();
    assert_eq!((esito.video, esito.da_abbinare), (1, 1));
    assert!(esito.errore.is_some());
    b.film("Dune", 1, "Dune", "2021").await;
    let esito = b.catalogo.aggiorna_libreria().await.unwrap();
    assert_eq!(esito.da_abbinare, 0);
    // I metadati scaduti si riscaricano, l'abbinamento resta.
    b.ora.fetch_add(200 * 86_400, Ordering::Relaxed);
    b.catalogo.home().unwrap();
    assert!(b.titoli().is_empty());
    b.catalogo.aggiorna_libreria().await.unwrap();
    assert_eq!(b.titoli(), ["Dune"]);
}

#[tokio::test]
async fn lista_ed_episodi() {
    let b = Banco::nuovo(&[]).await;
    b.serie("Dark", 7, "Dark").await;
    b.catalogo.dettaglio(Tipo::Serie, 7).await.unwrap();
    b.catalogo.imposta_lista(Tipo::Serie, 7, true).unwrap();
    assert!(b.catalogo.in_lista(Tipo::Serie, 7).unwrap());
    assert_eq!(b.catalogo.lista().unwrap()[0].titolo, "Dark");
    b.catalogo.imposta_lista(Tipo::Serie, 7, false).unwrap();
    assert!(b.catalogo.lista().unwrap().is_empty());

    Mock::given(path("/tv/7/season/1"))
        .respond_with(ResponseTemplate::new(200).set_body_json(
            json!({"episodes": [{"episode_number": 1, "name": "Segreti", "overview": "",
                                 "air_date": "2017-12-01", "still_path": null}]}),
        ))
        .up_to_n_times(1)
        .mount(&b.server)
        .await;
    assert_eq!(b.catalogo.episodi(7, 1).await.unwrap()[0].nome, "Segreti");
    // La seconda volta risponde la cache: il server non ha altre risposte.
    assert_eq!(b.catalogo.episodi(7, 1).await.unwrap().len(), 1);
    assert!(
        b.catalogo
            .immagine("/../../x", studio_core::Immagine::Poster)
            .await
            .is_err()
    );
}
