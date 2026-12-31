use std::{
    io::SeekFrom,
    net::Ipv4Addr,
    num::NonZeroU32,
    path::{Path, PathBuf},
    sync::{
        Arc, Mutex, PoisonError,
        atomic::{AtomicBool, AtomicU64, Ordering},
    },
    time::Duration,
};

use librqbit::{
    AddTorrent, AddTorrentOptions, AddTorrentResponse, ConnectionOptions, ManagedTorrent, Session,
    SessionOptions, api::TorrentIdOrHash, limits::LimitsConfig,
};
use tokio::{
    io::{AsyncRead, AsyncReadExt, AsyncSeekExt, AsyncWriteExt},
    net::{TcpListener, TcpStream},
    sync::watch,
    time::{sleep, timeout},
};
use tokio_util::{sync::CancellationToken, task::TaskTracker};

use super::Magnet;
use crate::api::StatoMagnet;

const UPLOAD: NonZeroU32 = NonZeroU32::new(128 * 1024).unwrap();
/// Ogni utente è una connessione nella VPN: la TV ha poca memoria.
const UTENTI: usize = 60;
const MARGINE_DISCO: u64 = 500 << 20;
const ATTESA_INIZIO: Duration = Duration::from_secs(85);
const ATTESA_PEZZO: Duration = Duration::from_secs(90);
/// Quanto deve esserci prima di aprire il player. In molti formati l'indice
/// che serve per partire sta in fondo.
const TESTA: u64 = 2 << 20;
const CODA: u64 = 512 << 10;

const TIPI: [(&str, &str); 11] = [
    ("mkv", "video/x-matroska"),
    ("mp4", "video/mp4"),
    ("m4v", "video/mp4"),
    ("webm", "video/webm"),
    ("avi", "video/x-msvideo"),
    ("mov", "video/quicktime"),
    ("ts", "video/mp2t"),
    ("m2ts", "video/mp2t"),
    ("wmv", "video/x-ms-wmv"),
    ("mpg", "video/mpeg"),
    ("mpeg", "video/mpeg"),
];

fn tipo(nome: &Path) -> Option<&'static str> {
    let e = nome.extension()?.to_str()?.to_ascii_lowercase();
    TIPI.iter().find(|(n, _)| *n == e).map(|(_, t)| *t)
}

#[derive(Clone)]
struct Video {
    torrent: Arc<ManagedTorrent>,
    file: usize,
    totale: u64,
    tipo: &'static str,
}

struct Aperto {
    turno: u64,
    cartella: PathBuf,
    sessione: Arc<Session>,
    video: watch::Sender<Option<Video>>,
    pronto: AtomicBool,
    errore: Mutex<Option<String>>,
    /// Ferma ogni lavoro di questo torrent.
    stop: CancellationToken,
    lavori: TaskTracker,
}

static ATTUALE: Mutex<Option<Arc<Aperto>>> = Mutex::new(None);
/// Aprire e fermare vanno uno dopo l'altro.
static FILA: tokio::sync::Mutex<()> = tokio::sync::Mutex::const_new(());
static TURNO: AtomicU64 = AtomicU64::new(0);

fn attuale() -> std::sync::MutexGuard<'static, Option<Arc<Aperto>>> {
    ATTUALE.lock().unwrap_or_else(PoisonError::into_inner)
}

/// Comincia a scaricare e dà subito il link; quando si può aprire lo dice
/// [`stato`]. `proxy` è il SOCKS5 locale della VPN: se cade, non c'è un'altra
/// strada. Senza, il traffico esce con l'indirizzo di casa: l'app della TV lo
/// passa sempre.
pub(crate) async fn apri(
    magnet: &str,
    proxy: Option<&str>,
    cartella: &Path,
) -> Result<String, String> {
    let magnet = Magnet::leggi(magnet)?;
    if let Some(p) = proxy {
        let porta = p.strip_prefix("127.0.0.1:").map(str::parse::<u16>);
        if !matches!(porta, Some(Ok(1..))) {
            return Err("Serve il proxy locale della VPN.".into());
        }
    }
    let _fila = FILA.lock().await;
    chiudi().await;
    // Una cartella sua: la si svuota per intero.
    let cartella = cartella.join("torrent");
    svuota(&cartella).await;
    std::fs::create_dir_all(&cartella).map_err(|_| "Il disco non accetta il file.")?;
    let non_parte = |_| "Il motore dei torrent non si avvia.".to_owned();
    let sessione = Session::new_with_opts(
        cartella.clone(),
        SessionOptions {
            // Nessuna porta aperta e nessuna strada che non passi dal proxy.
            dht: None,
            listen: None,
            persistence: None,
            disable_local_service_discovery: true,
            ipv4_only: true,
            connect: Some(ConnectionOptions {
                proxy_url: proxy.map(|p| format!("socks5h://{p}")),
                enable_tcp: true,
                ..Default::default()
            }),
            ratelimits: LimitsConfig {
                upload_bps: Some(UPLOAD),
                download_bps: None,
            },
            peer_limit: Some(UTENTI),
            ..Default::default()
        },
    )
    .await
    .map_err(|e| non_parte(e.to_string()))?;
    let ascolto = TcpListener::bind((Ipv4Addr::LOCALHOST, 0))
        .await
        .map_err(|e| non_parte(e.to_string()))?;
    let porta = ascolto
        .local_addr()
        .map_err(|e| non_parte(e.to_string()))?
        .port();
    let segreto: String = rand::random::<[u8; 24]>()
        .iter()
        .map(|b| format!("{b:02x}"))
        .collect();
    let a = Arc::new(Aperto {
        turno: TURNO.fetch_add(1, Ordering::Relaxed) + 1,
        cartella,
        sessione,
        video: watch::channel(None).0,
        pronto: AtomicBool::new(false),
        errore: Mutex::new(None),
        stop: CancellationToken::new(),
        lavori: TaskTracker::new(),
    });
    let percorso = format!("/{segreto}/video/{}", a.turno);
    a.lavora({
        let a = a.clone();
        async move {
            if let Err(e) = a.prepara(magnet).await {
                *a.errore.lock().unwrap_or_else(PoisonError::into_inner) = Some(e);
            }
        }
    });
    a.lavora({
        let (a, percorso) = (a.clone(), percorso.clone());
        async move {
            loop {
                match ascolto.accept().await {
                    Ok((presa, _)) => {
                        let (b, percorso) = (a.clone(), percorso.clone());
                        a.lavora(async move {
                            // Un errore qui è il player che ha chiuso.
                            let _ = b.rispondi(presa, &percorso).await;
                        });
                    }
                    Err(_) => sleep(Duration::from_millis(200)).await,
                }
            }
        }
    });
    *attuale() = Some(a);
    Ok(format!("http://127.0.0.1:{porta}{percorso}"))
}

/// Smette di scaricare e inviare, e cancella i file.
pub(crate) async fn ferma() {
    let _fila = FILA.lock().await;
    chiudi().await;
}

async fn chiudi() {
    let Some(a) = attuale().take() else { return };
    a.stop.cancel();
    a.lavori.close();
    let _ = timeout(Duration::from_secs(5), a.lavori.wait()).await;
    // Il file tenuto aperto occuperebbe il disco anche da cancellato.
    a.video.send_replace(None);
    for id in a
        .sessione
        .with_torrents(|t| t.map(|(id, _)| id).collect::<Vec<_>>())
    {
        let _ = a.sessione.delete(TorrentIdOrHash::Id(id), true).await;
    }
    a.sessione.stop().await;
    svuota(&a.cartella).await;
}

async fn svuota(cartella: &Path) {
    for _ in 0..10 {
        if !cartella.exists() || std::fs::remove_dir_all(cartella).is_ok() {
            return;
        }
        sleep(Duration::from_millis(200)).await;
    }
}

pub(crate) fn stato() -> StatoMagnet {
    let Some(a) = attuale().clone() else {
        return StatoMagnet::default();
    };
    let mut s = StatoMagnet {
        attivo: true,
        pronto: a.pronto.load(Ordering::Relaxed),
        errore: a
            .errore
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .clone(),
        ..Default::default()
    };
    if let Some(v) = &*a.video.borrow() {
        let t = v.torrent.stats();
        s.trovato = true;
        if t.error.is_some() {
            s.errore = Some("Il disco non accetta il file.".into());
        }
        if let Some(l) = t.live {
            s.utenti = l.snapshot.peer_stats.live as u32;
            s.velocita = (l.download_speed.mbps * 1024.0 * 1024.0) as u32;
        }
    }
    s
}

/// Il file da guardare: quello indicato, se è un video, o il video più grande.
fn scegli(file: &[(PathBuf, u64)], indicato: Option<usize>) -> Option<usize> {
    let mut video = file
        .iter()
        .enumerate()
        .filter(|(_, (nome, lungo))| tipo(nome).is_some() && *lungo > 0);
    match indicato {
        Some(i) => video.find(|(n, _)| *n == i).map(|(n, _)| n),
        None => video.max_by_key(|(_, (_, lungo))| *lungo).map(|(n, _)| n),
    }
}

impl Aperto {
    fn lavora(&self, lavoro: impl Future<Output = ()> + Send + 'static) {
        let stop = self.stop.clone();
        self.lavori.spawn(async move {
            stop.run_until_cancelled(lavoro).await;
        });
    }

    async fn prepara(&self, magnet: Magnet) -> Result<(), String> {
        let nessuno = || "Nessuno sta condividendo questo file.".to_owned();
        // Prima solo l'elenco: non si scarica finché non si sa quale file.
        let elenco = AddTorrentOptions {
            list_only: true,
            ..Default::default()
        };
        let pulito = magnet.pulito();
        let trovato = self
            .sessione
            .add_torrent(AddTorrent::from_url(&pulito), Some(elenco));
        let Ok(Ok(AddTorrentResponse::ListOnly(trovato))) = timeout(ATTESA_INIZIO, trovato).await
        else {
            return Err(nessuno());
        };
        let file: Vec<(PathBuf, u64)> = trovato
            .info
            .iter_file_details()
            .map(|f| (f.filename.to_pathbuf(), f.len))
            .collect();
        let scelto = scegli(&file, magnet.scelto).ok_or("Il torrent non contiene questo video.")?;
        let (nome, totale) = &file[scelto];
        let libero = fs4::available_space(&self.cartella).unwrap_or(u64::MAX);
        if libero < totale.saturating_add(MARGINE_DISCO) {
            return Err("Non c'è abbastanza spazio sulla TV.".into());
        }
        let torrent = self
            .sessione
            .add_torrent(
                AddTorrent::from_bytes(trovato.torrent_bytes),
                Some(AddTorrentOptions {
                    only_files: Some(vec![scelto]),
                    output_folder: Some(self.cartella.to_string_lossy().into_owned()),
                    overwrite: true,
                    initial_peers: Some(trovato.seen_peers),
                    ..Default::default()
                }),
            )
            .await
            .ok()
            .and_then(AddTorrentResponse::into_handle)
            .ok_or("Il torrent non si apre.")?;
        let video = Video {
            torrent,
            file: scelto,
            totale: *totale,
            tipo: tipo(nome).unwrap_or("application/octet-stream"),
        };
        self.video.send_replace(Some(video.clone()));
        let coda = CODA.min(video.totale);
        let (testa, coda) = tokio::join!(
            video.scorri(0, TESTA.min(video.totale)),
            video.scorri(video.totale - coda, coda),
        );
        testa.and(coda)?;
        self.pronto.store(true, Ordering::Relaxed);
        Ok(())
    }

    async fn rispondi(&self, mut presa: TcpStream, percorso: &str) -> std::io::Result<()> {
        let Ok(testa) = timeout(Duration::from_secs(10), leggi_testa(&mut presa)).await else {
            return Ok(());
        };
        let testa = testa?;
        let mut righe = testa.split("\r\n");
        let mut prima = righe.next().unwrap_or_default().split(' ');
        let (metodo, chiesto) = (prima.next(), prima.next());
        if chiesto != Some(percorso) || !matches!(metodo, Some("GET" | "HEAD")) {
            return vuota(&mut presa, "404 Not Found", "").await;
        }
        let intervallo = righe
            .filter_map(|r| r.split_once(':'))
            .find(|(n, _)| n.eq_ignore_ascii_case("range"))
            .map(|(_, v)| v.trim());

        let mut novita = self.video.subscribe();
        let trovato = timeout(ATTESA_INIZIO, novita.wait_for(Option::is_some)).await;
        let Some(video) = trovato.ok().and_then(Result::ok).and_then(|v| v.clone()) else {
            return vuota(&mut presa, "504 Gateway Timeout", "").await;
        };
        let totale = video.totale;
        let Ok(scelta) = leggi_intervallo(intervallo, totale) else {
            let righe = format!("Content-Range: bytes */{totale}\r\n");
            return vuota(&mut presa, "416 Range Not Satisfiable", &righe).await;
        };
        let (inizio, fine) = scelta.unwrap_or((0, totale - 1));
        let (stato, riga) = match scelta {
            Some(_) => (
                "206 Partial Content",
                format!("Content-Range: bytes {inizio}-{fine}/{totale}\r\n"),
            ),
            None => ("200 OK", String::new()),
        };
        let risposta = format!(
            "HTTP/1.1 {stato}\r\nContent-Type: {}\r\nContent-Length: {}\r\n\
             Accept-Ranges: bytes\r\n{riga}Connection: close\r\n\r\n",
            video.tipo,
            fine - inizio + 1
        );
        presa.write_all(risposta.as_bytes()).await?;
        if metodo == Some("HEAD") {
            return presa.shutdown().await;
        }
        let (mut lettura, mut scrittura) = presa.split();
        // Una lettura rimasta indietro ruberebbe la precedenza a quella nuova:
        // appena il player chiude, si smette di aspettare i pezzi.
        tokio::select! {
            _ = video.invia(inizio, fine - inizio + 1, &mut scrittura) => {}
            _ = chiusa(&mut lettura) => {}
        }
        scrittura.shutdown().await
    }
}

impl Video {
    /// Aspetta che ci siano `quanti` byte da `inizio`.
    async fn scorri(&self, inizio: u64, quanti: u64) -> Result<(), String> {
        self.invia(inizio, quanti, &mut tokio::io::sink()).await
    }

    /// Se si interrompe, il player riceve meno byte di quelli promessi e lo
    /// capisce.
    async fn invia(
        &self,
        inizio: u64,
        quanti: u64,
        dove: &mut (impl tokio::io::AsyncWrite + Unpin),
    ) -> Result<(), String> {
        let fermo = || "Il download si è fermato.".to_owned();
        let mut s = self
            .torrent
            .clone()
            .stream(self.file)
            .await
            .map_err(|_| fermo())?;
        s.seek(SeekFrom::Start(inizio)).await.map_err(|_| fermo())?;
        let mut s = s.take(quanti);
        let mut dati = vec![0; 64 << 10];
        let mut mandati = 0;
        while mandati < quanti {
            let n = match timeout(ATTESA_PEZZO, s.read(&mut dati)).await {
                Ok(Ok(n)) if n > 0 => n,
                _ => return Err(fermo()),
            };
            // In pausa il player smette di leggere, anche a lungo.
            dove.write_all(&dati[..n]).await.map_err(|_| fermo())?;
            mandati += n as u64;
        }
        Ok(())
    }
}

async fn chiusa(lettura: &mut (impl AsyncRead + Unpin)) {
    let mut resto = [0; 256];
    while matches!(lettura.read(&mut resto).await, Ok(1..)) {}
}

async fn leggi_testa(presa: &mut TcpStream) -> std::io::Result<String> {
    let mut testa = vec![];
    let mut pezzo = [0; 1024];
    while !testa.windows(4).any(|f| f == b"\r\n\r\n") {
        let n = presa.read(&mut pezzo).await?;
        if n == 0 || testa.len() > 16 << 10 {
            return Err(std::io::ErrorKind::InvalidData.into());
        }
        testa.extend_from_slice(&pezzo[..n]);
    }
    Ok(String::from_utf8_lossy(&testa).into_owned())
}

async fn vuota(presa: &mut TcpStream, stato: &str, righe: &str) -> std::io::Result<()> {
    let testo =
        format!("HTTP/1.1 {stato}\r\n{righe}Content-Length: 0\r\nConnection: close\r\n\r\n");
    presa.write_all(testo.as_bytes()).await?;
    presa.shutdown().await
}

/// Primo e ultimo byte chiesti; None se si vuole tutto, errore se è fuori.
fn leggi_intervallo(testo: Option<&str>, totale: u64) -> Result<Option<(u64, u64)>, ()> {
    let Some((da, a)) = testo
        .and_then(|t| t.strip_prefix("bytes="))
        .and_then(|t| t.split_once('-'))
    else {
        return Ok(None);
    };
    let (inizio, fine) = match (da.parse::<u64>(), a.parse::<u64>()) {
        (Ok(i), Ok(f)) => (i, f.min(totale - 1)),
        (Ok(i), Err(_)) if a.is_empty() => (i, totale - 1),
        (Err(_), Ok(ultimi)) if da.is_empty() => (totale.saturating_sub(ultimi), totale - 1),
        _ => return Ok(None),
    };
    if inizio >= totale || fine < inizio {
        return Err(());
    }
    Ok(Some((inizio, fine)))
}

#[cfg(test)]
mod prove;
