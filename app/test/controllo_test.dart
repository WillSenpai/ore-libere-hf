import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/controllo.dart';
import 'package:studio/src/rust/tv.dart';

Canale canale(int id, [String? indirizzo]) => Canale(
  id: id,
  nome: 'Canale $id',
  nota: '',
  gruppi: const [],
  indirizzo: indirizzo ?? 'https://v$id.it/live',
  preferito: false,
  manuale: false,
);

void main() {
  late Directory cartella;
  setUp(() => cartella = Directory.systemTemp.createTempSync('studio'));
  tearDown(() => cartella.deleteSync(recursive: true));

  test('il relinker Rai passa a https, gli altri no', () {
    expect(
      indirizzoEffettivo('http://mediapolis.rai.it/relinker?cont=1'),
      'https://mediapolis.rai.it/relinker?cont=1',
    );
    expect(indirizzoEffettivo('http://v.it/a'), 'http://v.it/a');
  });

  test('segue le playlist fino al segmento', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final agenti = <String?>{};
    server.listen((r) {
      agenti.add(r.headers.value('user-agent'));
      final risposta = r.response;
      switch (r.uri.path) {
        case '/salta':
          risposta.redirect(Uri.parse('/a/master.m3u8'));
          return;
        case '/a/master.m3u8':
          risposta.write('#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nv.m3u8\n');
        case '/a/v.m3u8':
          risposta.write('#EXTM3U\n#EXTINF:4,\nvecchio.ts\n#EXTINF:4,\nb.ts\n');
        case '/a/b.ts':
          risposta.add(List.filled(9000, 71));
        case '/rotto.m3u8':
          risposta.write('#EXTM3U\n#EXTINF:4,\nmanca.ts\n');
        case '/pagina':
          risposta.write('<html>${'x' * 500}</html>');
        case '/dash.mpd':
          risposta.write('<?xml version="1.0"?><MPD></MPD>');
        default:
          risposta.statusCode = 404;
      }
      risposta.close();
    });
    Future<bool?> prova(String p) =>
        rispondeCanale(canale(1, 'http://127.0.0.1:${server.port}$p'));
    expect(await prova('/salta'), isTrue);
    expect(await prova('/dash.mpd'), isTrue);
    expect(await prova('/rotto.m3u8'), isFalse);
    expect(await prova('/pagina'), isFalse);
    expect(await prova('/niente'), isFalse);
    expect(await rispondeCanale(canale(1, 'udp://239.0.0.1:1')), isNull);
    expect(agenti, {agentePredefinito});
    await server.close(force: true);
  });

  test('distingue spenti, lenti e raggiungibili solo con la VPN', () async {
    final viste = <int>{};
    final c = Controllo(
      cartella.path,
      prova: (c, {proxy}) async => switch (c.id) {
        1 => true,
        // Va al secondo tentativo.
        2 => !viste.add(2),
        3 => proxy != null,
        _ => false,
      },
    );
    final canali = [for (var i = 1; i <= 4; i++) canale(i)];
    expect(await c.esegui(canali, proxy: () => 'p'), isNull);
    // Si rileggono dal disco.
    final letto = Controllo(cartella.path);
    expect(canali.map(letto.spento), [false, false, false, true]);
    expect(canali.map(letto.viaVpn), [false, false, true, false]);
    expect(letto.daFare, isFalse);
    // Il player lo ha aperto: non è più spento.
    expect(letto.riuscito(canali[3], vpn: false), isTrue);
    expect(letto.spento(canali[3]), isFalse);
  });

  test('senza rete non segna nulla', () async {
    final c = Controllo(cartella.path, prova: (_, {proxy}) async => false);
    expect(await c.esegui([canale(1), canale(2)]), isNotNull);
    expect(c.spento(canale(1)), isFalse);
    expect(c.daFare, isTrue);
  });

  test('se la rete cade a metà resta il risultato di prima', () async {
    final canali = [for (var i = 1; i <= 40; i++) canale(i)];
    var chiamate = 0;
    final c = Controllo(
      cartella.path,
      prova: (_, {proxy}) async => ++chiamate <= 20,
    );
    expect(await c.esegui(canali), contains('interrotta'));
    expect(canali.where(c.spento), isEmpty);
    expect(c.daFare, isTrue);
  });

  test('con la VPN per tutti non si collega mai direttamente', () async {
    final usati = <String?>{};
    final c = Controllo(
      cartella.path,
      prova: (c, {proxy}) async {
        usati.add(proxy);
        return c.id == 1;
      },
    );
    expect(await c.esegui([canale(1)], soloVpn: true), isNotNull);
    expect(usati, isEmpty);
    await c.esegui([canale(1), canale(2)], soloVpn: true, proxy: () => 'p');
    expect(usati, {'p'});
  });
}
