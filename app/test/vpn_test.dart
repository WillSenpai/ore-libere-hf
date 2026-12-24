import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/controllo.dart';
import 'package:studio/src/rust/tv.dart';
import 'package:studio/vpn.dart';

// Chiavi generate per questa prova: non aprono nulla.
const _privataServer = 'UPlHCbfwK2ouqiA48Lq9gkzVb3XYVhncDw7+r0e+nEE=';
const _pubblicaServer = 'Tz0hnmwsiorfsAF5qkXNYn5JoGtHtibewjjJZauldE0=';
const _privataClient = 'gB6cbI73V2M9kxNR/IzfgOKCYiypTkuVFG3IPwfjdG0=';
const _pubblicaClient = '1KRV3tLUyaK5NGi6TFgA7x1O4SkUG9Gz1Y38u49dDmQ=';

String _file({String endpoint = '127.0.0.1:1', String extra = ''}) =>
    '''
[Interface]
# Nome del server
PrivateKey = $_privataClient
Address = 10.9.0.2/32, fd00::2/128
DNS = 10.9.0.1, esempio.lan
$extra

[Peer]
PublicKey = $_pubblicaServer
AllowedIPs = 0.0.0.0/0, ::/0
Endpoint = $endpoint
''';

Canale _canale(String indirizzo) => Canale(
  id: 1,
  nome: 'Uno',
  nota: '',
  gruppi: const [],
  indirizzo: indirizzo,
  preferito: false,
  manuale: false,
);

Future<int> _portaLibera() async {
  final s = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final porta = s.port;
  await s.close();
  return porta;
}

void main() {
  test('la configurazione per il client non contiene la chiave privata', () {
    final c = ConfigurazioneVpn(_file(extra: 'PostUp = calc.exe'));
    final testo = c.perIlClient(1234);
    expect(testo, isNot(contains(_privataClient)));
    expect(c.ambiente['STUDIO_VPN_CHIAVE'], _privataClient);
    expect(testo, contains('DNS = 10.9.0.1\n'));
    expect(testo, contains('BindAddress = 127.0.0.1:1234'));
    expect(testo, isNot(contains('calc')));
  });

  test('rifiuta un file incompleto o con variabili', () {
    expect(() => ConfigurazioneVpn('ciao'), throwsA(isA<String>()));
    expect(
      () => ConfigurazioneVpn(_file(extra: r'MTU = $PATH')),
      throwsA(isA<String>()),
    );
  });

  // Il client si scarica con strumenti/vpn.ps1.
  final programma = File('build/windows/x64/runner/Release/studio-vpn.exe')
      .absolute;
  test(
    'passa dal tunnel, e senza tunnel il canale non risponde',
    () async {
      final cartella = Directory.systemTemp.createTempSync('studio-vpn');
      final segmenti = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      segmenti.listen((r) => (r.response..add(List.filled(4096, 71))).close());
      final origine = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      origine.listen((r) {
        r.response.write(
          r.uri.path == '/trace'
              ? 'fl=1\nloc=NL\n'
              : '#EXTM3U\n#EXTINF:4,\nhttp://10.9.0.1:81/a.ts\n',
        );
        r.response.close();
      });
      final porta = await _portaLibera();
      final conf = File('${cartella.path}/server.conf')
        ..writeAsStringSync('''
[Interface]
PrivateKey = $_privataServer
Address = 10.9.0.1/32
ListenPort = $porta
[Peer]
PublicKey = $_pubblicaClient
AllowedIPs = 10.9.0.2/32
[TCPServerTunnel]
ListenPort = 80
Target = 127.0.0.1:${origine.port}
[TCPServerTunnel]
ListenPort = 81
Target = 127.0.0.1:${segmenti.port}
''');
      final copia = programma.copySync('${cartella.path}/server.exe');
      Future<Process> avvia() async {
        final p = await Process.start(copia.path, ['-s', '-c', conf.path]);
        p.stdout.drain<void>();
        p.stderr.drain<void>();
        await Future<void>.delayed(const Duration(seconds: 1));
        return p;
      }

      var server = await avvia();
      final legati = <int>[];
      final vpn = Vpn(
        cartella: cartella.path,
        cambiata: () {},
        lega: (pid) async => legati.add(pid),
        programma: programma.path,
        verifica: Uri.parse('http://10.9.0.1/trace'),
        attesa: const Duration(seconds: 8),
        pausa: const Duration(seconds: 1),
      );
      try {
        await vpn.collega(_file(endpoint: '127.0.0.1:$porta'));
        expect(vpn.errore, isNull);
        expect(vpn.fase, FaseVpn.collegata);
        expect(vpn.paese, 'NL');
        expect(legati, hasLength(1));
        expect(
          cartella.listSync().where((f) => f.path.contains('vpn-')),
          isEmpty,
        );
        final canale = _canale('http://10.9.0.1/live.m3u8');
        expect(await rispondeCanale(canale, proxy: vpn.proxy), isTrue);
        expect(
          await rispondeCanale(canale, limite: const Duration(seconds: 2)),
          isFalse,
        );

        // Il server cade: niente proxy. Torna: ci si ricollega da soli.
        Future<void> aspetta(bool collegata) async {
          final fine = DateTime.now().add(const Duration(seconds: 40));
          while ((vpn.proxy != null) != collegata) {
            expect(DateTime.now().isBefore(fine), isTrue);
            await Future<void>.delayed(const Duration(milliseconds: 200));
          }
        }

        server.kill();
        await server.exitCode;
        await aspetta(false);
        server = await avvia();
        await aspetta(true);
        expect(await rispondeCanale(canale, proxy: vpn.proxy), isTrue);

        await vpn.ferma();
        expect(vpn.proxy, isNull);
      } finally {
        await vpn.ferma();
        server.kill();
        await server.exitCode;
        await origine.close(force: true);
        await segmenti.close(force: true);
        cartella.deleteSync(recursive: true);
      }
      // Il client può ripartire prima del server, e riuscire al giro dopo.
    },
    timeout: const Timeout(Duration(seconds: 90)),
    skip: programma.existsSync() ? false : 'manca studio-vpn.exe',
  );

  test('un server che non risponde è un errore, non un collegamento', () async {
    final cartella = Directory.systemTemp.createTempSync('studio-vpn');
    final vpn = Vpn(
      cartella: cartella.path,
      cambiata: () {},
      programma: programma.path,
      verifica: Uri.parse('http://10.9.0.1/trace'),
      attesa: const Duration(seconds: 2),
    );
    await vpn.collega(_file());
    expect(vpn.fase, FaseVpn.errore);
    expect(vpn.proxy, isNull);
    expect(cartella.listSync(), isEmpty);
    await vpn.ferma();
    cartella.deleteSync();
  }, skip: programma.existsSync() ? false : 'manca studio-vpn.exe');
}
