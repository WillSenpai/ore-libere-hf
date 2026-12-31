import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/flusso_rete.dart';
import 'package:studio/src/rust/stremio.dart';
import 'package:studio/torrent.dart';

/// Un motore finto: stesso dialogo, nessun torrent. Scrive ciò che gli succede.
const _finto = r'''
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> a) async {
  final diario = File(a[0]);
  void nota(String s) => diario.writeAsStringSync('$s\n', mode: FileMode.append);
  nota('acceso ${a.skip(1).join(' ')}');
  final s = await HttpServer.bind('127.0.0.1', 0);
  var n = 0;
  s.listen((r) async {
    final corpo = await utf8.decodeStream(r);
    nota('${r.uri.path} $corpo');
    final o = switch (r.uri.path) {
      '/x/apri' when corpo.contains('rotto') => {'errore': 'Torrent non valido.'},
      '/x/apri' => {'link': '/video/${++n}'},
      '/x/stato' => {'trovato': true, 'utenti': 0, 'velocita': 0, 'errore': null},
      _ => <String, Object?>{},
    };
    r.response.write(jsonEncode(o));
    await r.response.close();
  });
  print(jsonEncode({'base': 'http://127.0.0.1:${s.port}/x'}));
  await stdin.drain<void>();
  nota('spento');
  exit(0);
}
''';

void main() {
  late Directory cartella;
  late File diario;
  late Torrent motore;
  String? proxy;

  setUp(() {
    cartella = Directory.systemTemp.createTempSync('studio-torrent');
    diario = File('${cartella.path}\\diario.txt')..createSync();
    final script = File('${cartella.path}\\finto.dart')..writeAsStringSync(_finto);
    var dart = Platform.resolvedExecutable;
    if (!dart.endsWith('dart.exe')) {
      final cache = RegExp(r'^.*\\bin\\cache\\').stringMatch(dart)!;
      dart = '${cache}dart-sdk\\bin\\dart.exe';
    }
    final programma = File('${cartella.path}\\finto.bat')
      ..writeAsStringSync(
        '@"$dart" "${script.path}" "${diario.path}" %*\r\n',
      );
    proxy = '127.0.0.1:1111';
    motore = Torrent(
      cartella: cartella.path,
      proxy: () => proxy,
      programma: programma.path,
    );
  });

  tearDown(() async {
    await motore.chiudi();
    cartella.deleteSync(recursive: true);
  });

  List<String> righe() => const LineSplitter().convert(diario.readAsStringSync());

  test('senza VPN il motore non si avvia nemmeno', () async {
    proxy = null;
    expect(motore.pronto, isFalse);
    await expectLater(motore.apri('magnet:?a'), throwsA(contains('VPN')));
    expect(righe(), isEmpty);
  }, testOn: 'windows');

  test('apre, tiene ciò che c\'è, ferma solo il suo link', () async {
    final uno = await motore.apri('magnet:?uno');
    expect(uno, matches(r'^http://127\.0\.0\.1:\d+/x/video/1$'));
    expect(righe().first, contains('--proxy 127.0.0.1:1111 --cartella'));
    expect(motore.mio(uno), isTrue);
    expect(await motore.riapri(), uno);
    expect(await motore.motivo(), contains('Nessuno sta condividendo'));

    final due = await motore.apri('magnet:?due');
    await motore.ferma(uno);
    await motore.ferma('https://altro/video');
    expect(righe().where((r) => r.startsWith('/x/ferma')), isEmpty);
    await motore.ferma(due);
    await motore.ferma(due);
    expect(righe().where((r) => r.startsWith('/x/ferma')), hasLength(1));
    // Un solo processo per tutti.
    expect(righe().where((r) => r.startsWith('acceso')), hasLength(1));
    await expectLater(motore.apri('magnet:?rotto'), throwsA('Torrent non valido.'));
  }, testOn: 'windows');

  test('se la VPN cade si spegne, e riparte solo con quella nuova', () async {
    final uno = await motore.apri('magnet:?uno');
    motore.vpnCambiata();
    expect(await motore.riapri(), uno, reason: 'la VPN non è cambiata');
    proxy = null;
    motore.vpnCambiata();
    await motore.chiudi();
    expect(righe().last, 'spento');
    expect(await motore.motivo(), vpnCaduta);
    await expectLater(motore.riapri(), throwsA(contains('VPN')));
    proxy = '127.0.0.1:2222';
    final due = await motore.riapri();
    expect(due, isNot(uno));
    expect(righe().where((r) => r.startsWith('acceso')).last, contains(':2222'));
  }, testOn: 'windows');

  test('riconosce il link del motore, che va aperto solo come video', () {
    expect(delMotore('http://127.0.0.1:5000/aB-_9/video/12'), isTrue);
    for (final no in [
      'http://127.0.0.1:5000/aB/video/12/lista.m3u8',
      'http://127.0.0.1:5000/video/12',
      'http://esempio.it/a/video/12',
      r'C:\film\video\12',
      '',
    ]) {
      expect(delMotore(no), isFalse, reason: no);
    }
  });

  test('un torrent non arriva mai al player come indirizzo', () async {
    const s = SorgenteStream(
      addon: 'a',
      url: 'magnet:?xt=urn:btih:x',
      infoHash: 'x',
      notWebReady: true,
    );
    expect(await risolviSorgente(s), isNull);
    final f = await risolviSorgente(s, torrent: (_) async => 'http://127.0.0.1/v');
    expect(f!.indirizzo, 'http://127.0.0.1/v');
    expect(
      const StatoTorrent(trovato: true, utenti: 1, velocita: 3400000).testo,
      '1 utente · 3,4 MB/s',
    );
  });
}
