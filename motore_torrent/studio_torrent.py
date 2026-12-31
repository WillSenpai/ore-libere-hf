"""Motore torrent di Studio: scarica un file e lo offre al player su un link locale.

Ricavato da MagnetTurbo. Tutto il traffico passa dal proxy indicato, che è
quello della VPN: senza proxy il motore non parte, e se il proxy cade non ha
un'altra strada.

Avvio: studio-torrent --proxy 127.0.0.1:PORTA --cartella CARTELLA
Sulla prima riga dell'uscita scrive {"base": "http://127.0.0.1:PORTA/SEGRETO"}.
Si chiude quando si chiude il suo ingresso, cioè insieme a Studio.
"""

from __future__ import annotations

import argparse
import json
import re
import secrets
import select
import shutil
import sys
import threading
import time
from collections import OrderedDict
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import parse_qs, quote, urlparse

import libtorrent as lt

TIPI = {
    ".mkv": "video/x-matroska",
    ".mp4": "video/mp4",
    ".m4v": "video/mp4",
    ".webm": "video/webm",
    ".avi": "video/x-msvideo",
    ".mov": "video/quicktime",
    ".ts": "video/mp2t",
    ".m2ts": "video/mp2t",
    ".wmv": "video/x-ms-wmv",
    ".mpg": "video/mpeg",
    ".mpeg": "video/mpeg",
}

# Solo web: la VPN di Studio non trasporta UDP.
TRACKER = [
    "http://tracker.opentrackr.org:1337/announce",
    "http://tracker.openbittorrent.com:80/announce",
    "http://tracker.dler.com:6969/announce",
    "https://tracker.aburaya.live:443/announce",
    "http://open.acgtracker.com:1096/announce",
    "http://tracker.bt4g.com:2095/announce",
    "https://tracker.gbitt.info:443/announce",
    "https://tracker.tamersunion.org:443/announce",
]

UPLOAD = 128 * 1024
# Con una finestra più larga i pezzi urgenti aspettano dietro agli altri: il
# primo MB passa da 6 a 25 secondi. Il resto arriva in ordine.
ANTICIPO = 8 * 1024 * 1024
MARGINE_DISCO = 1024**3
ATTESA_INIZIO = 85.0
ATTESA_PEZZO = 90.0


class Errore(Exception):
    """Un motivo da mostrare a chi guarda."""


def leggi_magnet(testo: str) -> tuple[str, int | None, list[str]]:
    """InfoHash, file scelto (`so=`) e tracker web di un magnet; il resto si ignora."""
    u = urlparse(testo.strip())
    if u.scheme != "magnet":
        raise Errore("Torrent non valido.")
    q = parse_qs(u.query)
    m = next(
        (
            m
            for xt in q.get("xt", [])
            if (m := re.fullmatch(r"urn:btih:([0-9a-fA-F]{40})", xt))
        ),
        None,
    )
    if m is None:
        raise Errore("Torrent non valido.")
    so = q.get("so", [""])[0]
    scelto = int(so) if re.fullmatch(r"[0-9]{1,6}", so) else None
    web = [t for t in q.get("tr", []) if t.startswith(("http://", "https://"))]
    return m[1].lower(), scelto, list(dict.fromkeys(web + TRACKER))


def leggi_intervallo(testo: str | None, totale: int) -> tuple[int, int] | None:
    """Primo e ultimo byte chiesti; None se si vuole tutto. ValueError se è fuori."""
    m = re.fullmatch(r"bytes=(\d*)-(\d*)", (testo or "").strip())
    if m is None or not (m[1] or m[2]):
        return None
    if not m[1]:
        inizio, fine = max(0, totale - int(m[2])), totale - 1
    else:
        inizio = int(m[1])
        fine = min(int(m[2]), totale - 1) if m[2] else totale - 1
    if inizio >= totale or fine < inizio:
        raise ValueError("intervallo fuori dal file")
    return inizio, fine


def e_video(inizio: bytes) -> bool:
    """Vero se il file comincia come un video. Una playlist con il nome di un
    video farebbe aprire al player i suoi indirizzi, fuori dalla VPN."""
    return (
        inizio.startswith((b"\x1aE\xdf\xa3", b"\x30\x26\xb2\x75", b"\0\0\1\xba", b"\0\0\1\xb3"))
        or inizio[4:8] in (b"ftyp", b"moov", b"mdat", b"free", b"skip", b"wide")
        or (inizio[:4] == b"RIFF" and inizio[8:12] == b"AVI ")
        # MPEG-TS: un pacchetto ogni 188 byte, 192 nei .m2ts.
        or any(inizio[da::passo][:4] == b"GGGG" for da, passo in ((0, 188), (4, 192)))
    )


def impostazioni(proxy: str) -> dict:
    host, _, porta = proxy.rpartition(":")
    if host != "127.0.0.1" or not porta.isdigit() or not 0 < int(porta) < 65536:
        raise Errore("Serve il proxy locale della VPN.")
    s = lt.default_settings()
    s.update(
        {
            "proxy_type": int(lt.proxy_type_t.http),
            "proxy_hostname": host,
            "proxy_port": int(porta),
            "proxy_hostnames": True,
            "proxy_peer_connections": True,
            "proxy_tracker_connections": True,
            "anonymous_mode": True,
            # Nessuna porta aperta e nessuna strada che non passi dal proxy.
            "listen_interfaces": "",
            "enable_dht": False,
            "enable_lsd": False,
            "enable_upnp": False,
            "enable_natpmp": False,
            "enable_incoming_tcp": False,
            "enable_incoming_utp": False,
            "enable_outgoing_utp": False,
            "enable_outgoing_tcp": True,
            "dht_bootstrap_nodes": "",
            # Prima di scegliere il file non serve nulla da nessuno: senza questo
            # gli utenti appena trovati verrebbero scollegati.
            "close_redundant_connections": False,
            "min_reconnect_time": 10,
            "connections_limit": 200,
            "connection_speed": 30,
            "torrent_connect_boost": 50,
            "max_out_request_queue": 1500,
            "announce_to_all_trackers": True,
            "announce_to_all_tiers": True,
            "upload_rate_limit": UPLOAD,
            "alert_mask": lt.alert.category_t.status_notification
            | lt.alert.category_t.storage_notification
            | lt.alert.category_t.error_notification,
        }
    )
    return s


class Motore:
    """Un torrent alla volta."""

    def __init__(self, proxy: str, cartella: Path) -> None:
        parametri = impostazioni(proxy)
        self.cartella = cartella
        self._svuota()
        self.sessione = lt.session(parametri)
        self._blocco = threading.RLock()
        self._novita = threading.Condition()
        self._pezzi: OrderedDict[tuple[int, int], bytes] = OrderedDict()
        self._chiesti: set[tuple[int, int]] = set()
        self._cancellati = threading.Event()
        self.turno = 0
        self.handle = None
        self.info = None
        self.file = -1
        self.errore: str | None = None
        self._scelto: int | None = None
        self._verificato = -1
        self._vivo = True
        self._avvisi = threading.Thread(target=self._ascolta, daemon=True)
        self._avvisi.start()

    def _svuota(self) -> None:
        shutil.rmtree(self.cartella, ignore_errors=True)
        self.cartella.mkdir(parents=True, exist_ok=True)

    def apri(self, magnet: str) -> int:
        infohash, scelto, tracker = leggi_magnet(magnet)
        with self._blocco:
            self.ferma()
            p = lt.add_torrent_params()
            p.info_hashes = lt.info_hash_t(lt.sha1_hash(bytes.fromhex(infohash)))
            p.trackers = tracker
            p.save_path = str(self.cartella)
            p.storage_mode = lt.storage_mode_t.storage_mode_sparse
            f = lt.torrent_flags
            # Niente si scarica finché non si sa qual è il file.
            p.flags = f.default_dont_download | f.disable_dht | f.disable_lsd
            self._scelto = scelto
            self.errore = None
            self.handle = self.sessione.add_torrent(p)
            return self.turno

    def ferma(self) -> None:
        """Smette di scaricare e inviare, e cancella i file."""
        with self._blocco:
            self.turno += 1
            h, self.handle, self.info, self.file = self.handle, None, None, -1
            with self._novita:
                self._pezzi.clear()
                self._chiesti.clear()
                self._novita.notify_all()
            if h is None:
                return
            self._cancellati.clear()
            self.sessione.remove_torrent(h, lt.session.delete_files)
            self._cancellati.wait(5)
            for _ in range(10):
                self._svuota()
                if not any(self.cartella.iterdir()):
                    break
                time.sleep(0.2)

    def chiudi(self) -> None:
        self.ferma()
        self._vivo = False
        self._avvisi.join(2)
        shutil.rmtree(self.cartella, ignore_errors=True)

    def _ascolta(self) -> None:
        while self._vivo:
            self.sessione.wait_for_alert(500)
            for a in self.sessione.pop_alerts():
                if isinstance(a, lt.read_piece_alert):
                    with self._novita:
                        chiave = (self.turno, a.piece)
                        if chiave not in self._chiesti:
                            continue
                        self._chiesti.discard(chiave)
                        if a.error.value() == 0:
                            self._pezzi[chiave] = bytes(a.buffer)
                            while len(self._pezzi) > 6:
                                self._pezzi.popitem(last=False)
                        self._novita.notify_all()
                elif isinstance(a, (lt.torrent_deleted_alert, lt.torrent_delete_failed_alert)):
                    self._cancellati.set()
                elif isinstance(a, lt.file_error_alert):
                    self.errore = "Il disco non accetta il file."

    def _prepara(self) -> bool:
        """Sceglie il file appena si conosce il contenuto del torrent."""
        with self._blocco:
            if self.info is not None:
                return True
            if self.handle is None or not self.handle.status().has_metadata:
                return False
            info = self.handle.torrent_file()
            file = info.layout()
            video = [
                i
                for i in range(file.num_files())
                if Path(file.file_path(i)).suffix.lower() in TIPI
            ]
            if self._scelto is not None:
                scelto = self._scelto if self._scelto in video else None
            else:
                scelto = max(video, key=file.file_size, default=None)
            if scelto is None or file.file_size(scelto) <= 0:
                raise self._fallisce("Il torrent non contiene questo video.")
            if shutil.disk_usage(self.cartella).free < file.file_size(scelto) + MARGINE_DISCO:
                raise self._fallisce("Non c'è abbastanza spazio sul disco.")
            priorita = [0] * file.num_files()
            priorita[scelto] = 1
            self.handle.prioritize_files(priorita)
            self.handle.set_flags(lt.torrent_flags.sequential_download)
            self.file, self.info = scelto, info
            return True

    def _fallisce(self, motivo: str) -> Errore:
        self.errore = motivo
        return Errore(motivo)

    def aspetta_file(self, turno: int, interrotto) -> tuple[str, int]:
        """Nome e dimensione del file, quando si conoscono."""
        fine = time.monotonic() + ATTESA_INIZIO
        while time.monotonic() < fine:
            if turno != self.turno or interrotto():
                raise Errore("Interrotto.")
            if self.errore:
                raise Errore(self.errore)
            if self._prepara():
                f = self.info.layout()
                return Path(f.file_path(self.file)).name, f.file_size(self.file)
            time.sleep(0.2)
        raise Errore("Nessuno sta condividendo questo file.")

    def punta(self, turno: int, posizione: int, salto: bool) -> None:
        """Chiede per primi i pezzi da [posizione] in avanti."""
        with self._blocco:
            if turno != self.turno or self.info is None:
                return
            f, lungo = self.info.layout(), self.info.piece_length()
            base = f.file_offset(self.file)
            ultimo = (base + f.file_size(self.file) - 1) // lungo
            primo = (base + posizione) // lungo
            if salto:
                self.handle.clear_piece_deadlines()
            for n, p in enumerate(range(primo, min(ultimo, primo + max(4, ANTICIPO // lungo)) + 1)):
                if not self.handle.have_piece(p):
                    self.handle.set_piece_deadline(p, 200 + n * 150)

    def pezzo(self, turno: int, indice: int, interrotto) -> bytes:
        chiave = (turno, indice)
        fine = time.monotonic() + ATTESA_PEZZO
        while time.monotonic() < fine:
            if turno != self.turno or interrotto():
                raise Errore("Interrotto.")
            with self._novita:
                if chiave in self._pezzi:
                    self._pezzi.move_to_end(chiave)
                    return self._pezzi[chiave]
            h = self.handle
            if h is None:
                raise Errore("Interrotto.")
            if h.have_piece(indice):
                with self._novita:
                    if chiave not in self._chiesti:
                        self._chiesti.add(chiave)
                        h.read_piece(indice)
                    self._novita.wait(0.5)
            else:
                time.sleep(0.05)
        raise Errore("Il download si è fermato.")

    def verifica(self, turno: int, interrotto) -> None:
        """Aspetta l'inizio del file e accetta solo un video."""
        if self._verificato == turno:
            return
        with self._blocco:
            if turno != self.turno or self.info is None:
                raise Errore("Interrotto.")
            f, lungo = self.info.layout(), self.info.piece_length()
            base, resta = f.file_offset(self.file), min(1024, f.file_size(self.file))
        self.punta(turno, 0, True)
        inizio = b""
        while len(inizio) < resta:
            indice, da = divmod(base + len(inizio), lungo)
            parte = self.pezzo(turno, indice, interrotto)[da : da + resta - len(inizio)]
            if not parte:
                raise Errore("Pezzo incompleto.")
            inizio += parte
        with self._blocco:
            if turno != self.turno:
                raise Errore("Interrotto.")
            if not e_video(inizio):
                raise self._fallisce("Il file di questo torrent non è un video.")
            self._verificato = turno

    def stato(self) -> dict:
        with self._blocco:
            if self.handle is None:
                return {"attivo": False, "errore": self.errore}
            s = self.handle.status()
            return {
                "attivo": True,
                "errore": self.errore,
                "trovato": s.has_metadata,
                "utenti": s.num_peers,
                "velocita": s.download_payload_rate,
                "scaricati": s.total_wanted_done,
                "totale": s.total_wanted,
            }


def crea_server(motore: Motore, segreto: str) -> ThreadingHTTPServer:
    class Richiesta(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"
        timeout = 30

        def log_message(self, *_: object) -> None:
            pass

        def _parti(self) -> list[str] | None:
            parti = urlparse(self.path).path.strip("/").split("/")
            if not secrets.compare_digest(parti[0].encode(), segreto.encode()):
                self._testo(404, {})
                return None
            return parti[1:]

        def _testo(self, codice: int, corpo: dict) -> None:
            dati = json.dumps(corpo).encode()
            self.send_response(codice)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(dati)))
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(dati)

        def _interrotto(self) -> bool:
            """Vero se il player ha chiuso la connessione."""
            try:
                pronto, _, _ = select.select([self.connection], [], [], 0)
                return bool(pronto) and self.connection.recv(1, 2) == b""
            except OSError:
                return True

        def do_POST(self) -> None:
            lungo = min(int(self.headers.get("Content-Length") or 0), 65536)
            corpo = self.rfile.read(lungo)
            parti = self._parti()
            if parti is None:
                return
            try:
                if parti == ["apri"]:
                    turno = motore.apri(json.loads(corpo)["magnet"])
                    self._testo(200, {"link": f"/video/{turno}"})
                elif parti == ["ferma"]:
                    motore.ferma()
                    self._testo(200, {})
                else:
                    self._testo(404, {})
            except (Errore, ValueError, KeyError, TypeError) as e:
                self._testo(400, {"errore": str(e)})

        def do_HEAD(self) -> None:
            self.do_GET()

        def do_GET(self) -> None:
            parti = self._parti()
            if parti is None:
                return
            if parti == ["stato"]:
                return self._testo(200, motore.stato())
            if len(parti) != 2 or parti[0] != "video" or not parti[1].isdigit():
                return self._testo(404, {})
            self._video(int(parti[1]))

        def _video(self, turno: int) -> None:
            if turno != motore.turno or motore.handle is None:
                return self._testo(410, {})
            try:
                nome, totale = motore.aspetta_file(turno, self._interrotto)
                motore.verifica(turno, self._interrotto)
            except Errore as e:
                self.close_connection = True
                return self._testo(504, {"errore": str(e)})
            try:
                scelta = leggi_intervallo(self.headers.get("Range"), totale)
            except ValueError:
                self.send_response(416)
                self.send_header("Content-Range", f"bytes */{totale}")
                self.send_header("Content-Length", "0")
                return self.end_headers()
            inizio, fine = scelta or (0, totale - 1)
            self.send_response(206 if scelta else 200)
            self.send_header("Content-Type", TIPI[Path(nome).suffix.lower()])
            self.send_header("Accept-Ranges", "bytes")
            self.send_header("Content-Length", str(fine - inizio + 1))
            self.send_header("Content-Disposition", f"inline; filename*=UTF-8''{quote(nome)}")
            if scelta:
                self.send_header("Content-Range", f"bytes {inizio}-{fine}/{totale}")
            self.end_headers()
            if self.command != "HEAD":
                self._invia(turno, inizio, fine)

        def _invia(self, turno: int, inizio: int, fine: int) -> None:
            info = motore.info
            if info is None:
                self.close_connection = True
                return
            lungo = info.piece_length()
            base = info.layout().file_offset(motore.file)
            pos, salto = inizio, True
            # In pausa il player smette di leggere, anche a lungo.
            self.connection.settimeout(None)
            try:
                while pos <= fine:
                    motore.punta(turno, pos, salto)
                    salto = False
                    indice, da = divmod(base + pos, lungo)
                    dati = motore.pezzo(turno, indice, self._interrotto)
                    parte = dati[da : da + fine - pos + 1]
                    if not parte:
                        raise Errore("Pezzo incompleto.")
                    self.wfile.write(parte)
                    pos += len(parte)
            except (Errore, OSError):
                # Meno byte di quelli promessi: il player capisce che è interrotto.
                self.close_connection = True

    class Server(ThreadingHTTPServer):
        daemon_threads = True

        def handle_error(self, *_: object) -> None:
            pass

    return Server(("127.0.0.1", 0), Richiesta)


def main() -> int:
    a = argparse.ArgumentParser()
    a.add_argument("--proxy", required=True)
    a.add_argument("--cartella", required=True, type=Path)
    o = a.parse_args()
    try:
        motore = Motore(o.proxy, o.cartella)
    except Errore as e:
        print(json.dumps({"errore": str(e)}), flush=True)
        return 2
    segreto = secrets.token_urlsafe(24)
    server = crea_server(motore, segreto)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    print(json.dumps({"base": f"http://127.0.0.1:{server.server_port}/{segreto}"}), flush=True)
    sys.stdin.buffer.read()
    server.shutdown()
    motore.chiudi()
    return 0


if __name__ == "__main__":
    sys.exit(main())
