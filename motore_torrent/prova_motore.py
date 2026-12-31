"""Prove del motore con uno sciame finto, tutto su questo PC.

python -m unittest prova_motore
"""

import json
import os
import re
import select
import shutil
import socket
import socketserver
import subprocess
import sys
import tempfile
import threading
import time
import unittest
import urllib.error
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import libtorrent as lt

import studio_torrent as st

QUI = Path(__file__).parent
PROGRAMMA = os.environ.get("STUDIO_TORRENT")


class Proxy(socketserver.ThreadingTCPServer):
    """Come quello della VPN: CONNECT e richieste HTTP complete."""

    daemon_threads = True
    allow_reuse_address = True

    def __init__(self):
        self.passati = []
        self.aperti = set()
        super().__init__(("127.0.0.1", 0), Passaggio)
        threading.Thread(target=self.serve_forever, daemon=True).start()

    def spegni(self):
        self.shutdown()
        self.server_close()
        for s in list(self.aperti):
            try:
                s.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass


class Passaggio(socketserver.BaseRequestHandler):
    def handle(self):
        c = self.request
        self.server.aperti.add(c)
        try:
            testa = b""
            while b"\r\n\r\n" not in testa:
                d = c.recv(4096)
                if not d:
                    return
                testa += d
            metodo, dove = testa.split(b" ")[:2]
            self.server.passati.append((metodo.decode(), dove.decode()))
            if metodo == b"CONNECT":
                host, _, porta = dove.decode().rpartition(":")
            else:
                host, porta = re.match(r"http://([^:/]+):?(\d*)", dove.decode()).groups()
            if host != "127.0.0.1":
                return
            with socket.create_connection((host, int(porta or 80)), 5) as r:
                if metodo == b"CONNECT":
                    c.sendall(b"HTTP/1.1 200 OK\r\n\r\n")
                else:
                    r.sendall(re.sub(rb" http://[^/]+", b" ", testa, count=1))
                while True:
                    for s in select.select([c, r], [], [])[0]:
                        d = s.recv(65536)
                        if not d:
                            return
                        (r if s is c else c).sendall(d)
        except OSError:
            pass
        finally:
            self.server.aperti.discard(c)


def tracker(porta_peer):
    class T(BaseHTTPRequestHandler):
        def do_GET(self):
            peer = bytes([127, 0, 0, 1]) + porta_peer.to_bytes(2, "big")
            corpo = lt.bencode({b"interval": 5, b"min interval": 5, b"peers": peer})
            self.send_response(200)
            self.send_header("Content-Length", str(len(corpo)))
            self.end_headers()
            self.wfile.write(corpo)

        def log_message(self, *_):
            pass

    s = ThreadingHTTPServer(("127.0.0.1", 0), T)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    return s


class Semplici(unittest.TestCase):
    H = "a" * 40

    def test_magnet(self):
        h, f, t = st.leggi_magnet(
            f"magnet:?xt=urn:btih:{self.H.upper()}&so=0&tr=udp%3A%2F%2Fa%2Fb&tr=http%3A%2F%2Fc%2Fannounce"
        )
        self.assertEqual((h, f, t[0]), (self.H, 0, "http://c/announce"))
        self.assertFalse([x for x in t if x.startswith("udp")])
        self.assertIsNone(st.leggi_magnet(f"magnet:?xt=urn:btih:{self.H}")[1])
        for no in ["http://a/b", "magnet:?xt=urn:btih:abc", "magnet:?dn=x"]:
            with self.assertRaises(st.Errore):
                st.leggi_magnet(no)

    def test_intervallo(self):
        self.assertIsNone(st.leggi_intervallo(None, 10))
        self.assertEqual(st.leggi_intervallo("bytes=2-", 10), (2, 9))
        self.assertEqual(st.leggi_intervallo("bytes=2-4", 10), (2, 4))
        self.assertEqual(st.leggi_intervallo("bytes=-3", 10), (7, 9))
        with self.assertRaises(ValueError):
            st.leggi_intervallo("bytes=10-", 10)

    def test_solo_video_veri(self):
        ts = b"G" + bytes(187)
        for si in [
            b"\x1aE\xdf\xa3" + bytes(900),
            bytes([0, 0, 0, 32]) + b"ftypisom" + bytes(900),
            b"RIFF\0\0\0\0AVI LIST" + bytes(900),
            bytes.fromhex("3026b2758e66cf11") + bytes(900),
            bytes.fromhex("000001ba") + bytes(900),
            ts * 4,
            (bytes(4) + ts) * 4,
        ]:
            self.assertTrue(st.e_video(si), si[:12])
        for no in [
            b"#EXTM3U\nhttp://a/b.ts\n".ljust(1024),
            b"<?xml version='1.0'?><MPD>".ljust(1024),
            b"ffconcat version 1.0\nfile http://a\n".ljust(1024),
            b"[playlist]\nFile1=http://a".ljust(1024),
            b"# mpv EDL v0\nhttp://a".ljust(1024),
            b"GG http://a".ljust(1024),
            b"RIFF\0\0\0\0WAVE" + bytes(900),
            b"",
        ]:
            self.assertFalse(st.e_video(no), no[:12])

    def test_senza_proxy_non_parte(self):
        for no in ["", "127.0.0.1:0", "10.0.0.1:80", "esempio.it:80"]:
            with self.assertRaises(st.Errore):
                st.impostazioni(no)


class Sciame(unittest.TestCase):
    def setUp(self):
        self.t = Path(tempfile.mkdtemp())
        self.addCleanup(shutil.rmtree, self.t, ignore_errors=True)
        origine = self.t / "origine" / "Serie"
        origine.mkdir(parents=True)
        inizio = b"\x1aE\xdf\xa3"
        self.dati = [inizio + os.urandom(8_999_997), inizio + os.urandom(12_345_674)]
        (origine / "finto.mkv").write_bytes(b"#EXTM3U\nhttp://127.0.0.1/a.ts\n" * 20_000)
        (origine / "e1.mkv").write_bytes(self.dati[0])
        (origine / "e2.mkv").write_bytes(self.dati[1])
        (origine / "leggimi.txt").write_bytes(b"x" * 100)
        fs = lt.file_storage()
        lt.add_files(fs, str(origine))
        ct = lt.create_torrent(fs, 256 * 1024, lt.create_torrent.v1_only)
        lt.set_piece_hashes(ct, str(origine.parent))
        info = lt.torrent_info(lt.bdecode(lt.bencode(ct.generate())))
        nomi = [info.files().file_path(i) for i in range(info.files().num_files())]
        self.indice = {Path(n).name: i for i, n in enumerate(nomi)}
        self.seme = lt.session(
            {
                "listen_interfaces": "127.0.0.1:0",
                "enable_dht": False,
                "enable_lsd": False,
                "enable_upnp": False,
                "enable_natpmp": False,
                "allow_multiple_connections_per_ip": True,
            }
        )
        p = lt.add_torrent_params()
        p.ti, p.save_path = info, str(origine.parent)
        self.semina = self.seme.add_torrent(p)
        while not self.semina.status().is_seeding:
            time.sleep(0.05)
        self.tracker = tracker(self.seme.listen_port())
        self.addCleanup(self.tracker.shutdown)
        self.proxy = Proxy()
        self.addCleanup(self.proxy.spegni)
        self.hash = str(info.info_hashes().v1)
        self.cartella = self.t / "motore"
        self.cartella.mkdir()
        (self.cartella / "resto.part").write_bytes(b"vecchio")
        cmd = [PROGRAMMA] if PROGRAMMA else [sys.executable, str(QUI / "studio_torrent.py")]
        self.p = subprocess.Popen(
            [*cmd, "--proxy", f"127.0.0.1:{self.proxy.server_address[1]}", "--cartella", str(self.cartella)],
            stdin=subprocess.PIPE,
            stdout=subprocess.PIPE,
        )
        self.addCleanup(self._termina)
        self.base = json.loads(self.p.stdout.readline())["base"]

    def _termina(self):
        # Terminato di colpo, l'eseguibile lascerebbe i suoi file temporanei.
        self.p.stdin.close()
        try:
            self.p.wait(15)
        except subprocess.TimeoutExpired:
            self.p.kill()
            self.p.wait()
        self.p.stdout.close()

    def chiama(self, via, corpo=None, base=None, **testa):
        r = urllib.request.Request(
            (base or self.base) + via,
            None if corpo is None else json.dumps(corpo).encode(),
            {k.replace("_", "-"): v for k, v in testa.items()},
        )
        return urllib.request.urlopen(r, timeout=40)

    def apri(self, nome="e2.mkv"):
        tr = f"http%3A%2F%2F127.0.0.1%3A{self.tracker.server_port}%2Fannounce"
        m = f"magnet:?xt=urn:btih:{self.hash}&tr={tr}&so={self.indice[nome]}"
        return json.load(self.chiama("/apri", {"magnet": m}))["link"]

    def test_file_scelto_salto_e_cancellazione(self):
        self.assertFalse((self.cartella / "resto.part").exists())
        link = self.apri()
        with self.chiama(link, Range="bytes=9000000-9099999") as r:
            self.assertEqual(r.status, 206)
            self.assertEqual(r.headers["Content-Range"], "bytes 9000000-9099999/12345678")
            self.assertEqual(r.read(), self.dati[1][9000000:9100000])
        with self.chiama(link) as r:
            self.assertEqual(r.headers["Content-Type"], "video/x-matroska")
            self.assertEqual(r.read(), self.dati[1])
        stato = json.load(self.chiama("/stato"))
        self.assertTrue(stato["trovato"])
        self.assertLess(stato["totale"], 14_000_000, "solo il file scelto")
        self.assertTrue(any(m == "CONNECT" for m, _ in self.proxy.passati))
        self.chiama("/ferma", {})
        self.assertEqual(list(self.cartella.iterdir()), [])
        with self.assertRaises(urllib.error.HTTPError) as e:
            self.chiama(link)
        self.assertEqual(e.exception.code, 410)

    def test_segreto_e_file_non_video(self):
        radice = self.base.rsplit("/", 1)[0]
        for via in ["/stato", "/x/stato", "/"]:
            with self.assertRaises(urllib.error.HTTPError) as e:
                self.chiama(via, base=radice)
            self.assertEqual(e.exception.code, 404)
        with self.assertRaises(urllib.error.HTTPError) as e:
            self.chiama(self.apri("leggimi.txt"))
        self.assertEqual(e.exception.code, 504)

    def test_playlist_travestita_da_video(self):
        link = self.apri("finto.mkv")
        for testa in [{}, {"Range": "bytes=5000-5999"}]:
            with self.assertRaises(urllib.error.HTTPError) as e:
                self.chiama(link, **testa)
            self.assertEqual(e.exception.code, 504)
            self.assertNotIn(b"EXTM3U", e.exception.read())
        self.assertIn("non è un video", json.load(self.chiama("/stato"))["errore"])
        # Il motore resta buono per il prossimo.
        with self.chiama(self.apri("e1.mkv"), Range="bytes=0-9") as r:
            self.assertEqual(r.read(), self.dati[0][:10])

    def test_chiusura_con_studio(self):
        link = self.apri()
        self.chiama(link, Range="bytes=0-999").read()
        self.p.stdin.close()
        self.assertEqual(self.p.wait(15), 0)
        self.assertFalse(self.cartella.exists())
        self.p.stdin = open(os.devnull, "wb")

    def test_nessuna_fuga_e_proxy_caduto(self):
        self.semina.set_upload_limit(400_000)
        link = self.apri()
        self.chiama(link, Range="bytes=0-999").read()
        script = (
            f"$i=@({self.p.pid})+@(Get-CimInstance Win32_Process -Filter 'ParentProcessId={self.p.pid}'|% ProcessId);"
            "Get-NetTCPConnection|?{$i -contains $_.OwningProcess}|%{'T '+$_.State+' '+$_.LocalAddress+' '+$_.RemoteAddress+' '+$_.RemotePort};"
            "Get-NetUDPEndpoint|?{$i -contains $_.OwningProcess}|%{'U '+$_.LocalAddress}"
        )
        righe = subprocess.run(
            ["powershell", "-NoProfile", "-Command", script], capture_output=True, text=True
        ).stdout.split("\n")
        righe = [r.split() for r in righe if r.strip()]
        self.assertTrue(righe)
        # libtorrent tiene comunque una porta UDP: che resti muta lo dice la classe Udp.
        righe = [r for r in righe if r[0] == "T" and r[1] != "Bound"]
        fuori = [r for r in righe if r[2] != "127.0.0.1" or r[3] not in ("127.0.0.1", "0.0.0.0")]
        self.assertEqual(fuori, [])
        # Diretto al seme sarebbe una fuga: si passa solo dal proxy.
        seme = str(self.seme.listen_port())
        self.assertEqual([r for r in righe if r[4] == seme], [])
        self.assertEqual(len([r for r in righe if r[1] == "Listen"]), 1)
        self.proxy.spegni()
        time.sleep(2)
        prima = json.load(self.chiama("/stato"))["scaricati"]
        time.sleep(6)
        dopo = json.load(self.chiama("/stato"))
        self.assertLess(prima, len(self.dati[1]))
        self.assertEqual(dopo["scaricati"], prima)


class Udp(unittest.TestCase):
    """Con il proxy la porta UDP di libtorrent non manda e non risponde."""

    @staticmethod
    def porte() -> set[int]:
        script = f"Get-NetUDPEndpoint|?{{$_.OwningProcess -eq {os.getpid()}}}|% LocalPort"
        uscita = subprocess.run(
            ["powershell", "-NoProfile", "-Command", script], capture_output=True, text=True
        ).stdout
        return {int(x) for x in uscita.split()}

    def parla(self, **cambia) -> int:
        fuori = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        fuori.bind(("127.0.0.1", 0))
        fuori.settimeout(0.2)
        self.addCleanup(fuori.close)
        s = st.impostazioni("127.0.0.1:9")
        s.update(cambia)
        # La sessione di un'altra prova si chiude con calma, e risponderebbe lei.
        fine = time.monotonic() + 20
        while self.porte() - {fuori.getsockname()[1]}:
            self.assertLess(time.monotonic(), fine)
            time.sleep(0.5)
        sessione = lt.session(s)
        p = lt.add_torrent_params()
        p.info_hashes = lt.info_hash_t(lt.sha1_hash(bytes(range(20))))
        p.trackers = [f"udp://127.0.0.1:{fuori.getsockname()[1]}/announce"]
        p.save_path = tempfile.gettempdir()
        sessione.add_torrent(p)
        time.sleep(1)
        porte = self.porte() - {fuori.getsockname()[1]}
        self.assertTrue(porte)
        ping = lt.bencode({b"t": b"aa", b"y": b"q", b"q": b"ping", b"a": {b"id": bytes(20)}})
        syn = bytes.fromhex("4100") + bytes(10) + (65535).to_bytes(4, "big") + bytes(4)
        for porta in porte:
            for dati in (ping, syn):
                fuori.sendto(dati, ("127.0.0.1", porta))
        avuti, fine = 0, time.monotonic() + 8
        while time.monotonic() < fine:
            try:
                fuori.recvfrom(2048)
                avuti += 1
            except (TimeoutError, ConnectionResetError):
                pass
        return avuti

    def test_muta(self):
        self.assertEqual(self.parla(), 0)

    def test_controprova_senza_proxy(self):
        self.assertGreater(self.parla(proxy_type=0, listen_interfaces="127.0.0.1:0"), 0)


if __name__ == "__main__":
    unittest.main()
