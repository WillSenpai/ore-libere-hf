//! Uno sciame finto su questo computer: un seme, un tracker e il proxy della
//! VPN. Il proxy annota chi si cerca di raggiungere e fa passare solo i due.

use std::{
    net::{SocketAddr, UdpSocket},
    time::Instant,
};

use librqbit::{CreateTorrentOptions, ListenerOptions, create_torrent};

use super::*;

#[test]
fn intervalli() {
    let l = |t| leggi_intervallo(t, 100);
    assert_eq!(l(None), Ok(None));
    assert_eq!(l(Some("bytes=0-9")), Ok(Some((0, 9))));
    assert_eq!(l(Some("bytes=90-")), Ok(Some((90, 99))));
    assert_eq!(l(Some("bytes=-10")), Ok(Some((90, 99))));
    assert_eq!(l(Some("bytes=50-900")), Ok(Some((50, 99))));
    assert_eq!(l(Some("bytes=100-")), Err(()));
    assert_eq!(l(Some("bytes=9-3")), Err(()));
    for strano in ["bytes=-", "bytes=a-b", "righe=1-2", "bytes=1-x"] {
        assert_eq!(l(Some(strano)), Ok(None), "{strano}");
    }
}

#[test]
fn sceglie_il_video() {
    let f = |v: &[(&str, u64)]| v.iter().map(|(n, l)| (n.into(), *l)).collect::<Vec<_>>();
    let file = f(&[("a.txt", 900), ("b.MKV", 5), ("c/d.mp4", 50), ("e.avi", 0)]);
    assert_eq!(scegli(&file, None), Some(2));
    assert_eq!(scegli(&file, Some(1)), Some(1));
    // Meglio nessuno che il file sbagliato.
    for i in [0, 3, 9] {
        assert_eq!(scegli(&file, Some(i)), None, "{i}");
    }
    assert_eq!(scegli(&f(&[("a.exe", 9)]), None), None);
}

#[derive(Clone, Default)]
struct Annotati(Arc<Mutex<Vec<String>>>);

impl Annotati {
    fn aggiungi(&self, chi: String) {
        self.0.lock().unwrap().push(chi);
    }
    fn tutti(&self) -> Vec<String> {
        self.0.lock().unwrap().clone()
    }
}

struct Proxy {
    porta: u16,
    chiesti: Annotati,
    spento: CancellationToken,
}

/// Un SOCKS5 che raggiunge solo gli indirizzi in `ammessi`.
async fn proxy(ammessi: Vec<SocketAddr>) -> Proxy {
    let ascolto = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let p = Proxy {
        porta: ascolto.local_addr().unwrap().port(),
        chiesti: Annotati::default(),
        spento: CancellationToken::new(),
    };
    let (chiesti, spento) = (p.chiesti.clone(), p.spento.clone());
    tokio::spawn(p.spento.clone().run_until_cancelled_owned(async move {
        loop {
            let (mut c, _) = ascolto.accept().await.unwrap();
            let (ammessi, chiesti) = (ammessi.clone(), chiesti.clone());
            tokio::spawn(spento.clone().run_until_cancelled_owned(async move {
                let mut b = [0; 256];
                c.read_exact(&mut b[..2]).await.ok()?;
                let n = b[1] as usize;
                c.read_exact(&mut b[..n]).await.ok()?;
                c.write_all(&[5, 0]).await.ok()?;
                c.read_exact(&mut b[..4]).await.ok()?;
                let host = if b[3] == 1 {
                    c.read_exact(&mut b[..4]).await.ok()?;
                    Ipv4Addr::new(b[0], b[1], b[2], b[3]).to_string()
                } else {
                    let n = c.read_u8().await.ok()? as usize;
                    c.read_exact(&mut b[..n]).await.ok()?;
                    String::from_utf8_lossy(&b[..n]).into_owned()
                };
                let dove = format!("{host}:{}", c.read_u16().await.ok()?);
                chiesti.aggiungi(dove.clone());
                let si = ammessi.iter().any(|a| a.to_string() == dove);
                c.write_all(&[5, if si { 0 } else { 5 }, 0, 1, 0, 0, 0, 0, 0, 0])
                    .await
                    .ok()?;
                if si {
                    let mut s = TcpStream::connect(&dove).await.ok()?;
                    tokio::io::copy_bidirectional(&mut c, &mut s).await.ok()?;
                }
                Some(())
            }));
        }
    }));
    p
}

/// Un tracker che indica un solo utente, e annota da chi è chiamato.
async fn tracker(seme: SocketAddr) -> SocketAddr {
    let ascolto = TcpListener::bind("127.0.0.1:0").await.unwrap();
    let qui = ascolto.local_addr().unwrap();
    tokio::spawn(async move {
        loop {
            let (mut c, _) = ascolto.accept().await.unwrap();
            let _ = leggi_testa(&mut c).await;
            let mut corpo = b"d8:intervali60e5:peers6:".to_vec();
            corpo.extend([127, 0, 0, 1]);
            corpo.extend(seme.port().to_be_bytes());
            corpo.push(b'e');
            let testa = format!(
                "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                corpo.len()
            );
            let _ = c.write_all(testa.as_bytes()).await;
            let _ = c.write_all(&corpo).await;
        }
    });
    qui
}

struct Sciame {
    _seme: Arc<Session>,
    indirizzo_seme: SocketAddr,
    tracker: SocketAddr,
    impronta: String,
    film: Vec<u8>,
    cartella: PathBuf,
}

async fn sciame(nome: &str, lento: Option<u32>) -> Sciame {
    let cartella = std::env::temp_dir().join(format!("studio-{nome}-{}", std::process::id()));
    let _ = std::fs::remove_dir_all(&cartella);
    let origine = cartella.join("Prova");
    std::fs::create_dir_all(&origine).unwrap();
    let film: Vec<u8> = (0..6_000_000u32)
        .map(|i| (i.wrapping_mul(2_654_435_761) >> 13) as u8)
        .collect();
    std::fs::write(origine.join("film.mkv"), &film).unwrap();
    std::fs::write(origine.join("altro.txt"), vec![7; 300_000]).unwrap();
    let t = create_torrent(
        &origine,
        CreateTorrentOptions {
            piece_length: Some(65536),
            ..Default::default()
        },
        &librqbit::spawn_utils::BlockingSpawner::new(2),
    )
    .await
    .unwrap();
    let seme = Session::new_with_opts(
        origine.clone(),
        SessionOptions {
            dht: None,
            disable_local_service_discovery: true,
            listen: Some(ListenerOptions {
                listen_addr: "127.0.0.1:0".parse().unwrap(),
                ..Default::default()
            }),
            ratelimits: LimitsConfig {
                upload_bps: lento.and_then(NonZeroU32::new),
                download_bps: None,
            },
            ..Default::default()
        },
    )
    .await
    .unwrap();
    let h = seme
        .add_torrent(
            AddTorrent::from_bytes(t.as_bytes().unwrap()),
            Some(AddTorrentOptions {
                output_folder: Some(origine.to_string_lossy().into_owned()),
                overwrite: true,
                ..Default::default()
            }),
        )
        .await
        .unwrap()
        .into_handle()
        .unwrap();
    h.wait_until_completed().await.unwrap();
    let indirizzo_seme = SocketAddr::from(([127, 0, 0, 1], seme.listen_addr().unwrap().port()));
    Sciame {
        impronta: h.info_hash().as_string(),
        _seme: seme,
        indirizzo_seme,
        tracker: tracker(indirizzo_seme).await,
        film,
        cartella,
    }
}

async fn aspetta(che: impl Fn(&StatoMagnet) -> bool) -> StatoMagnet {
    let fine = Instant::now() + Duration::from_secs(30);
    loop {
        let s = stato();
        if che(&s) {
            return s;
        }
        assert!(Instant::now() < fine, "mai: {s:?}");
        sleep(Duration::from_millis(50)).await;
    }
}

async fn chiedi(link: &str, intervallo: Option<&str>) -> (u16, Vec<u8>) {
    let mut r = reqwest::Client::new().get(link);
    if let Some(i) = intervallo {
        r = r.header("Range", i);
    }
    let r = r.send().await.unwrap();
    (r.status().as_u16(), r.bytes().await.unwrap().to_vec())
}

/// Una prova sola: il motore è uno per tutto il processo.
#[tokio::test(flavor = "multi_thread")]
async fn uno_sciame_finto() {
    let s = sciame("sciame", None).await;
    let spia = UdpSocket::bind("127.0.0.1:0").unwrap();
    spia.set_nonblocking(true).unwrap();
    let magnet = format!(
        "magnet:?xt=urn:btih:{}&tr=udp://{}/announce&tr=http://{}/announce",
        s.impronta,
        spia.local_addr().unwrap(),
        s.tracker
    );
    let p = proxy(vec![s.indirizzo_seme, s.tracker]).await;
    let via = format!("127.0.0.1:{}", p.porta);

    // Ciò che non va si dice subito, senza aprire nulla.
    assert!(apri("magnet:?dn=x", Some(&via), &s.cartella).await.is_err());
    for no in ["10.0.0.1:80", "127.0.0.1", "127.0.0.1:0", "127.0.0.1:x"] {
        assert!(apri(&magnet, Some(no), &s.cartella).await.is_err(), "{no}");
    }
    assert_eq!(stato(), StatoMagnet::default());

    // Si vede il film giusto, anche saltando.
    let link = apri(&magnet, Some(&via), &s.cartella).await.unwrap();
    let pronto = aspetta(|s| s.pronto || s.errore.is_some()).await;
    assert!(pronto.trovato && pronto.errore.is_none(), "{pronto:?}");
    let (codice, dati) = chiedi(&link, None).await;
    assert_eq!(codice, 200);
    assert!(dati == s.film);
    let (codice, dati) = chiedi(&link, Some("bytes=5000000-5000999")).await;
    assert_eq!(codice, 206);
    assert!(dati == s.film[5_000_000..5_001_000]);
    assert_eq!(chiedi(&link, Some("bytes=6000000-")).await.0, 416);

    // Senza il segreto non si vede nulla.
    let base = &link[..link.find("/video").unwrap()];
    for no in [
        format!("{}/x/video/1", &base[..base.rfind('/').unwrap()]),
        format!("{base}/video/999"),
        base.to_owned(),
    ] {
        assert_eq!(chiedi(&no, None).await.0, 404, "{no}");
    }

    // Tutto è passato dal proxy, e al tracker UDP non è arrivato niente.
    let chiesti = p.chiesti.tutti();
    assert!(
        chiesti.contains(&s.indirizzo_seme.to_string()),
        "{chiesti:?}"
    );
    assert!(chiesti.contains(&s.tracker.to_string()), "{chiesti:?}");
    assert!(spia.recv_from(&mut [0; 64]).is_err());

    // Un altro torrent chiude il primo e ne toglie i file.
    let secondo = apri(&magnet, Some(&via), &s.cartella).await.unwrap();
    assert_ne!(link, secondo);
    assert!(reqwest::get(&link).await.is_err());
    aspetta(|s| s.pronto).await;
    ferma().await;
    assert_eq!(stato(), StatoMagnet::default());
    assert!(!s.cartella.join("torrent").exists());
    assert!(reqwest::get(&secondo).await.is_err());

    // L'indice del magnet indica un file che non è un video.
    apri(&format!("{magnet}&so=0"), Some(&via), &s.cartella)
        .await
        .unwrap();
    let so0 = aspetta(|s| s.pronto || s.errore.is_some()).await;
    apri(&format!("{magnet}&so=1"), Some(&via), &s.cartella)
        .await
        .unwrap();
    let so1 = aspetta(|s| s.pronto || s.errore.is_some()).await;
    assert_ne!(so0.pronto, so1.pronto);
    let sbagliato = if so0.pronto { so1 } else { so0 };
    assert_eq!(
        sbagliato.errore.as_deref(),
        Some("Il torrent non contiene questo video.")
    );
    ferma().await;

    // Con il proxy spento non si raggiunge nessuno, e si può ancora fermare.
    p.spento.cancel();
    sleep(Duration::from_millis(200)).await;
    let prima = p.chiesti.tutti().len();
    let link = apri(&magnet, Some(&via), &s.cartella).await.unwrap();
    let lettura = tokio::spawn(async move { reqwest::get(&link).await.is_err() });
    sleep(Duration::from_secs(4)).await;
    let muto = stato();
    assert!(muto.attivo && !muto.trovato, "{muto:?}");
    assert_eq!(p.chiesti.tutti().len(), prima);
    let inizio = Instant::now();
    ferma().await;
    assert!(inizio.elapsed() < Duration::from_secs(5));
    assert!(lettura.await.unwrap());

    // Il proxy cade a metà: si ferma tutto.
    let l = sciame("lento", Some(700_000)).await;
    let p = proxy(vec![l.indirizzo_seme, l.tracker]).await;
    let magnet = format!(
        "magnet:?xt=urn:btih:{}&tr=http://{}/a",
        l.impronta, l.tracker
    );
    let via = format!("127.0.0.1:{}", p.porta);
    apri(&magnet, Some(&via), &l.cartella).await.unwrap();
    aspetta(|s| s.trovato && s.utenti > 0).await;
    let scaricati = || {
        let a = attuale().clone().unwrap();
        let v = a.video.borrow().clone().unwrap();
        v.torrent.stats().progress_bytes
    };
    p.spento.cancel();
    sleep(Duration::from_secs(2)).await;
    let prima = scaricati();
    assert!(prima < l.film.len() as u64, "già finito");
    sleep(Duration::from_secs(4)).await;
    assert_eq!(scaricati(), prima);
    ferma().await;
    for c in [&s.cartella, &l.cartella] {
        let _ = std::fs::remove_dir_all(c);
    }
}
