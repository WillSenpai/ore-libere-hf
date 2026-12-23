use std::sync::{
    Arc,
    atomic::{AtomicI64, Ordering},
};

use studio_core::{Catalogo, Tmdb};
use wiremock::{Mock, MockServer, ResponseTemplate, matchers::path};

/// 2026-09-20 12:26:40 UTC.
const ORA: i64 = 1_789_907_200;

const LISTA: &str = "#EXTM3U\n\
    #EXTINF:-1 tvg-id=\"uno.it\" group-title=\"News\",Uno (720p)\nhttps://v.it/1\n\
    #EXTINF:-1 group-title=\"Undefined\",Due\nhttps://v.it/2\n";

const GUIDA: &str = r#"<tv>
  <programme start="20260920120000 +0000" stop="20260920130000 +0000" channel="uno.it"><title>Adesso</title></programme>
  <programme start="20260920130000 +0000" stop="20260920140000 +0000" channel="uno.it"><title>Dopo</title></programme>
</tv>"#;

struct Banco {
    server: MockServer,
    ora: Arc<AtomicI64>,
    c: Catalogo,
}

impl Banco {
    async fn nuovo() -> Self {
        let server = MockServer::start().await;
        let ora = Arc::new(AtomicI64::new(ORA));
        let tmdb = Tmdb::con_base(&server.uri(), "t", "it-IT").unwrap();
        let orologio = ora.clone();
        let c = Catalogo::in_memoria(tmdb, move || orologio.load(Ordering::Relaxed)).unwrap();
        Self { server, ora, c }
    }

    async fn risponde(&self, p: &str, stato: u16, corpo: impl Into<Vec<u8>>) {
        Mock::given(path(p))
            .respond_with(ResponseTemplate::new(stato).set_body_bytes(corpo))
            .mount(&self.server)
            .await;
    }

    fn url(&self, p: &str) -> String {
        format!("{}{p}", self.server.uri())
    }

    fn nomi(&self) -> Vec<String> {
        self.c
            .canali()
            .unwrap()
            .into_iter()
            .map(|c| c.nome)
            .collect()
    }
}

fn gz(testo: &str) -> Vec<u8> {
    use std::io::Write;
    let mut e = flate2::write::GzEncoder::new(vec![], Default::default());
    e.write_all(testo.as_bytes()).unwrap();
    e.finish().unwrap()
}

#[tokio::test]
async fn lista_con_guida_compressa() {
    let b = Banco::nuovo().await;
    b.risponde("/l.m3u", 200, LISTA).await;
    b.risponde("/g", 200, gz(GUIDA)).await;
    b.c.aggiungi_lista_tv(&b.url("/l.m3u?password=segreta"), Some(&b.url("/g")))
        .await
        .unwrap();

    let canali = b.c.canali().unwrap();
    assert_eq!(
        (canali[0].nome.as_str(), canali[0].nota.as_str()),
        ("Uno", "720p")
    );
    assert_eq!(canali[0].ora.as_ref().unwrap().titolo, "Adesso");
    assert_eq!(canali[0].dopo.as_ref().unwrap().titolo, "Dopo");
    assert!(canali[1].gruppi.is_empty() && canali[1].ora.is_none());

    let lista = &b.c.liste_tv().unwrap()[0];
    assert!(!lista.nome.contains("segreta"));
    assert_eq!(
        (lista.canali, lista.con_guida, &lista.errore),
        (2, 1, &None)
    );

    // Il tempo passa: il programma dopo diventa quello in onda.
    b.ora.store(ORA + 3600, Ordering::Relaxed);
    let canali = b.c.canali().unwrap();
    assert_eq!(canali[0].ora.as_ref().unwrap().titolo, "Dopo");
    assert_eq!(canali[0].dopo, None);
}

#[tokio::test]
async fn rilettura_conserva_preferiti_e_dati_se_fallisce() {
    let b = Banco::nuovo().await;
    b.risponde("/l", 200, LISTA).await;
    b.c.aggiungi_lista_tv(&b.url("/l"), None).await.unwrap();
    let due = b.c.canali().unwrap()[1].id;
    b.c.preferisci_canale(due, true).unwrap();

    // Ancora recente: nessuna richiesta.
    b.server.reset().await;
    b.c.aggiorna_tv(false).await.unwrap();
    assert_eq!(b.c.liste_tv().unwrap()[0].errore, None);

    b.risponde("/l", 503, "").await;
    b.ora.store(ORA + 2 * 86_400, Ordering::Relaxed);
    b.c.aggiorna_tv(false).await.unwrap();
    assert_eq!(b.nomi(), ["Uno", "Due"]);
    assert!(
        b.c.liste_tv().unwrap()[0]
            .errore
            .as_ref()
            .unwrap()
            .contains("503")
    );

    // Una pagina d'errore con stato 200 non deve svuotare la lista.
    b.server.reset().await;
    b.risponde("/l", 200, "<html>manutenzione</html>").await;
    b.c.aggiorna_tv(false).await.unwrap();
    assert_eq!(b.nomi(), ["Uno", "Due"]);

    b.server.reset().await;
    let nuova = "#EXTM3U\n#EXTINF:-1,Due\nhttps://v.it/nuovo\n#EXTINF:-1,Tre\nhttps://v.it/3\n";
    b.risponde("/l", 200, nuova).await;
    b.c.aggiorna_tv(false).await.unwrap();
    let canali = b.c.canali().unwrap();
    assert_eq!(b.nomi(), ["Due", "Tre"]);
    assert_eq!((canali[0].id, canali[0].preferito), (due, true));
    assert_eq!(canali[0].indirizzo, "https://v.it/nuovo");
    assert_eq!(b.c.liste_tv().unwrap()[0].errore, None);
}

#[tokio::test]
async fn guida_sbagliata_non_toglie_i_canali() {
    let b = Banco::nuovo().await;
    b.risponde("/l", 200, LISTA).await;
    b.risponde("/altra", 200, GUIDA.replace("uno.it", "altro"))
        .await;
    b.risponde("/g", 200, GUIDA).await;
    let id =
        b.c.aggiungi_lista_tv(&b.url("/l"), Some(&b.url("/altra")))
            .await
            .unwrap();
    assert_eq!(b.nomi().len(), 2);
    assert!(b.c.liste_tv().unwrap()[0].errore.is_some());

    b.c.imposta_guida_tv(id, Some(&b.url("/g"))).await.unwrap();
    let lista = &b.c.liste_tv().unwrap()[0];
    assert_eq!((lista.con_guida, &lista.errore), (1, &None));

    b.c.imposta_guida_tv(id, None).await.unwrap();
    assert_eq!(b.c.liste_tv().unwrap()[0].con_guida, 0);
    b.c.rimuovi_lista_tv(id).unwrap();
    assert!(b.nomi().is_empty());
}

#[tokio::test]
async fn rifiuta_cio_che_non_e_una_lista() {
    let b = Banco::nuovo().await;
    b.risponde("/video.m3u8", 200, "#EXTM3U\n#EXTINF:6,\nseg.ts\n")
        .await;
    for origine in [
        b.url("/video.m3u8"),
        b.url("/manca"),
        "/non/esiste.m3u".into(),
    ] {
        b.c.aggiungi_lista_tv(&origine, None).await.unwrap_err();
    }
    assert!(b.c.liste_tv().unwrap().is_empty());
}

#[tokio::test]
async fn canali_inseriti_a_mano() {
    let b = Banco::nuovo().await;
    b.c.aggiungi_canale("Mio", " https://v.it/mio ", "Casa")
        .unwrap();
    b.c.aggiungi_canale("Altro", "https://v.it/altro", "")
        .unwrap();
    b.c.aggiungi_canale("Mio bis", "https://v.it/mio", "Casa")
        .unwrap();
    for (nome, indirizzo) in [
        ("", "https://v.it/x"),
        ("X", "/etc/passwd"),
        ("X", "https://"),
    ] {
        b.c.aggiungi_canale(nome, indirizzo, "").unwrap_err();
    }
    // Non c'è nulla da riscaricare: l'aggiornamento non li tocca.
    b.c.aggiorna_tv(true).await.unwrap();
    let canali = b.c.canali().unwrap();
    assert_eq!(b.nomi(), ["Mio bis", "Altro"]);
    assert_eq!(b.c.liste_tv().unwrap()[0].errore, None);
    for c in canali {
        assert!(c.manuale);
        b.c.rimuovi_canale(c.id).unwrap();
    }
    assert!(b.c.liste_tv().unwrap().is_empty());
}

/// La lista vera dell'utente, quando è disponibile: `LISTA_TV=... cargo test`.
#[tokio::test]
async fn lista_da_file() {
    let Ok(file) = std::env::var("LISTA_TV") else {
        return;
    };
    let b = Banco::nuovo().await;
    b.c.aggiungi_lista_tv(&file, None).await.unwrap();
    let canali = b.c.canali().unwrap();
    println!("{} canali, primo {:?}", canali.len(), canali[0]);
    assert!(!canali.is_empty());
}

/// La lista distribuita con l'app: nessun canale deve andare perso.
#[tokio::test]
async fn lista_compresa_nell_app() {
    let file = concat!(env!("CARGO_MANIFEST_DIR"), "/../app/canali/italia.m3u");
    let voci = std::fs::read_to_string(file).unwrap();
    let b = Banco::nuovo().await;
    b.c.aggiungi_lista_tv(file, None).await.unwrap();
    let canali = b.c.canali().unwrap();
    assert_eq!(canali.len(), voci.matches("#EXTINF").count());
    assert_eq!(canali[0].nome, "Rai 1");
}

#[tokio::test]
async fn categoria_e_rimozione_resistono_alla_rilettura() {
    let b = Banco::nuovo().await;
    b.risponde("/l", 200, LISTA).await;
    b.c.aggiungi_lista_tv(&b.url("/l"), None).await.unwrap();
    let canali = b.c.canali().unwrap();
    b.c.imposta_gruppi_canale(canali[0].id, "Sport; Film")
        .unwrap();
    b.c.rimuovi_canale(canali[1].id).unwrap();

    b.c.aggiorna_tv(true).await.unwrap();
    assert_eq!(b.nomi(), ["Uno"]);
    assert_eq!(b.c.canali().unwrap()[0].gruppi, ["Sport", "Film"]);
    assert_eq!(b.c.liste_tv().unwrap()[0].canali, 1);

    assert_eq!(b.c.ripristina_canali().unwrap(), 1);
    assert_eq!(b.nomi(), ["Uno", "Due"]);
    // Vuoto: torna la categoria della lista.
    b.c.imposta_gruppi_canale(canali[0].id, "  ").unwrap();
    assert_eq!(b.c.canali().unwrap()[0].gruppi, ["News"]);
}

#[tokio::test]
async fn esportazione_si_reimporta_uguale() {
    let lista = "#EXTM3U x-tvg-url=\"https://g.it/a.xml\"\n\
        #EXTINF:-1 tvg-id=\"uno.it\" tvg-logo=\"https://l.it/1.png\" group-title=\"News\",Uno, due (720p) [Geo-blocked]\n\
        #EXTVLCOPT:http-user-agent=Prova/1\n\
        #EXTVLCOPT:http-referrer=https://v.it/\n\
        https://v.it/1\n\
        #EXTINF:-1,Tre [Not 24/7]\nhttps://v.it/3\n\
        #EXTINF:-1,Via\nhttps://v.it/via\n";
    let b = Banco::nuovo().await;
    b.risponde("/l", 200, lista).await;
    b.c.aggiungi_lista_tv(&b.url("/l"), None).await.unwrap();
    let canali = b.c.canali().unwrap();
    b.c.imposta_gruppi_canale(canali[0].id, "Sport").unwrap();
    b.c.rimuovi_canale(canali[2].id).unwrap();

    let file = std::env::temp_dir().join(format!("studio-esporta-{}.m3u", std::process::id()));
    let file = file.to_str().unwrap();
    assert_eq!(b.c.esporta_canali(file).unwrap(), 2);
    let testo = std::fs::read_to_string(file).unwrap();
    assert!(testo.starts_with("#EXTM3U x-tvg-url=\"https://g.it/a.xml\"\n"));
    assert!(testo.contains("tvg-id=\"uno.it\""));

    let altro = Banco::nuovo().await;
    altro.c.aggiungi_lista_tv(file, None).await.unwrap();
    let copia = altro.c.canali().unwrap();
    std::fs::remove_file(file).unwrap();
    let dati = |c: &studio_core::Canale| {
        (
            c.nome.clone(),
            c.nota.clone(),
            c.gruppi.clone(),
            c.logo.clone(),
            c.indirizzo.clone(),
            c.agente.clone(),
            c.provenienza.clone(),
        )
    };
    let prima: Vec<_> = b.c.canali().unwrap().iter().map(dati).collect();
    assert_eq!(copia.iter().map(dati).collect::<Vec<_>>(), prima);
}
