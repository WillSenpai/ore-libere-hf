import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

/// La pagina, sulla rete di casa, da cui il telefono manda alla TV la chiave
/// TMDB, gli addon e la VPN. Vive poco e risponde solo a chi conosce il codice.
class ServerTelefono {
  ServerTelefono._(
    this._server,
    this.codice,
    this._usaChiave,
    this._aggiungiAddon,
    this._addon,
    this._importaVpn,
    this._cambiato,
    Duration durata,
  ) : porta = _server.port {
    _scadenza = Timer(durata, chiudi);
    _server.listen(_rispondi, onError: (_) {});
  }

  static Future<ServerTelefono> apri({
    Duration durata = const Duration(minutes: 10),
    required Future<void> Function(String chiave) usaChiave,

    /// Aggiunge l'addon a un indirizzo e ne dà il nome.
    required Future<String> Function(String indirizzo) aggiungiAddon,

    /// Nome e indirizzo degli addon salvati.
    required List<(String, String)> Function() addon,

    /// Conserva una configurazione WireGuard. La pagina non la mostra mai.
    required Future<void> Function(String testo) importaVpn,
    required void Function() cambiato,
  }) async {
    final caso = Random.secure();
    // Senza lettere e cifre che si confondono: può servire copiarlo a mano.
    const segni = 'abcdefghjkmnpqrstuvwxyz23456789';
    return ServerTelefono._(
      await HttpServer.bind(InternetAddress.anyIPv4, 0),
      [for (var i = 0; i < 8; i++) segni[caso.nextInt(segni.length)]].join(),
      usaChiave,
      aggiungiAddon,
      addon,
      importaVpn,
      cambiato,
      durata,
    );
  }

  static const erroriMassimi = 30;
  static const _corpoMassimo = 8 << 10;

  final HttpServer _server;
  final String codice;
  final Future<void> Function(String) _usaChiave;
  final Future<String> Function(String) _aggiungiAddon;
  final List<(String, String)> Function() _addon;
  final Future<void> Function(String) _importaVpn;
  final void Function() _cambiato;
  late final Timer _scadenza;
  int _errori = 0;

  bool aperto = true;
  final int porta;

  Future<void> chiudi() async {
    if (!aperto) return;
    aperto = false;
    _scadenza.cancel();
    await _server.close(force: true);
    _cambiato();
  }

  /// L'indirizzo da aprire sul telefono, o null senza una rete.
  Future<String?> indirizzo() async {
    final reti = await NetworkInterface.list(type: InternetAddressType.IPv4);
    // Prima Wi-Fi e cavo: le altre sono reti virtuali.
    int posto(String nome) =>
        nome.startsWith('wlan') || nome.startsWith('eth') ? 0 : 1;
    reti.sort((a, b) => posto(a.name) - posto(b.name));
    final primo = reti.expand((r) => r.addresses).firstOrNull;
    return primo == null ? null : 'http://${primo.address}:$porta/$codice';
  }

  Future<void> _rispondi(HttpRequest r) async {
    try {
      r.response.headers
        ..set('Cache-Control', 'no-store')
        ..set('Referrer-Policy', 'no-referrer')
        ..set('X-Content-Type-Options', 'nosniff')
        ..set('X-Frame-Options', 'DENY');
      final parti = r.uri.pathSegments;
      if (parti.firstOrNull != codice) {
        // I browser chiedono da soli l'icona: non è un tentativo.
        if (r.uri.path != '/favicon.ico' && ++_errori >= erroriMassimi) {
          return await chiudi();
        }
        r.response.statusCode = HttpStatus.notFound;
      } else {
        switch ((r.method, parti.length == 2 ? parti[1] : '')) {
          case ('GET', '') when parti.length == 1:
            r.response.headers.contentType = ContentType.html;
            r.response.write(_pagina());
          case ('POST', 'chiave'):
            await _esegui(r, (v) async {
              await _usaChiave(v);
              return 'Chiave salvata.';
            });
          case ('POST', 'addon'):
            await _esegui(
              r,
              (v) async => '${await _aggiungiAddon(v)} aggiunto.',
            );
          case ('POST', 'vpn'):
            await _esegui(r, (v) async {
              await _importaVpn(v);
              return 'VPN salvata: la TV si collega.';
            });
          default:
            r.response.statusCode = HttpStatus.notFound;
        }
      }
      await r.response.close();
    } catch (_) {
      // Il telefono ha chiuso la connessione.
    }
  }

  Future<void> _esegui(
    HttpRequest r,
    Future<String> Function(String valore) lavoro,
  ) async {
    final valore = await _valore(r);
    if (valore == null) {
      r.response.statusCode = HttpStatus.badRequest;
      return;
    }
    Map<String, Object> esito;
    try {
      esito = {'ok': true, 'testo': await lavoro(valore)};
      _cambiato();
    } catch (e) {
      esito = {'ok': false, 'testo': '$e'};
    }
    r.response.headers.contentType = ContentType.json;
    r.response.write(jsonEncode(esito));
  }

  Future<String?> _valore(HttpRequest r) async {
    final byte = <int>[];
    var troppo = false;
    // Si legge comunque tutto: il telefono riceve la risposta, non un errore.
    await for (final pezzo in r) {
      troppo = troppo || byte.length + pezzo.length > _corpoMassimo;
      if (!troppo) byte.addAll(pezzo);
    }
    if (troppo) return null;
    try {
      if (jsonDecode(utf8.decode(byte)) case {'valore': final String v}) {
        return v.trim().isEmpty ? null : v.trim();
      }
    } on FormatException {
      // Sotto.
    }
    return null;
  }

  String _pagina() {
    const sicuro = HtmlEscape();
    // Il resto dell'indirizzo può contenere chiavi personali.
    final elenco = [
      for (final (nome, indirizzo) in _addon())
        '<li>${sicuro.convert(nome)} <small>'
            '${sicuro.convert(Uri.tryParse(indirizzo)?.host ?? '')}</small></li>',
    ].join();
    return '''
<!DOCTYPE html><html lang="it"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1"><title>Studio TV</title>
<style>body{font:17px system-ui;background:#12110f;color:#eee;max-width:32em;margin:auto;padding:1.2em}
h1{color:#e0a458}textarea,input,button{font:inherit;width:100%;box-sizing:border-box;padding:.7em;border-radius:.5em;border:1px solid #555;background:#1d1b18;color:#eee;margin:.4em 0}
button{background:#e0a458;color:#12110f;border:0;font-weight:600}small,.n{color:#aaa}output{display:block;min-height:1.5em}.no{color:#ff8a80}</style>
<h1>Studio TV</h1>
<form data-dove="chiave"><h2>Chiave TMDB</h2><p class="n">L'«API Read Access Token» dalle impostazioni del tuo account su themoviedb.org.</p>
<textarea rows="4" required autocomplete="off" spellcheck="false"></textarea><button>Salva la chiave</button><output></output></form>
<form data-dove="addon"><h2>Addon</h2><p class="n">Usa addon con titoli che hai il diritto di vedere.</p><ul>$elenco</ul>
<input type="url" required placeholder="https://…/manifest.json" autocomplete="off"><button>Aggiungi l'addon</button><output></output></form>
<form data-dove="vpn"><h2>VPN</h2><p class="n">Serve solo per i torrent. Scegli o incolla un file WireGuard (.conf) creato apposta per la TV: lo stesso file su due dispositivi accesi insieme li scollega a vicenda.</p>
<input type="file" accept=".conf,text/plain"><textarea rows="4" required autocomplete="off" spellcheck="false"></textarea><button>Salva la VPN</button><output></output></form>
<p class="n">I dati passano in chiaro sulla tua rete di casa: non usare questa pagina su un Wi-Fi pubblico. Quando hai finito, premi Continua sulla TV.</p>
<script>for(const f of document.forms)f.onsubmit=async e=>{e.preventDefault();const c=f.querySelector('textarea,input[type=url]'),b=f.querySelector('button'),o=f.querySelector('output');
b.disabled=true;o.className='';o.textContent='Controllo…';try{const r=await fetch('/$codice/'+f.dataset.dove,{method:'POST',body:JSON.stringify({valore:c.value})});
const d=r.ok?await r.json():{ok:false,testo:'Valore non valido.'};o.textContent=d.testo;o.className=d.ok?'':'no';if(d.ok)c.value=''}
catch{o.textContent='La TV non risponde: riapri la pagina dal codice QR.';o.className='no'}b.disabled=false}
const s=document.querySelector('input[type=file]');s.onchange=async()=>{if(s.files[0])s.form.querySelector('textarea').value=await s.files[0].text();s.value=''}</script></html>''';
  }
}
