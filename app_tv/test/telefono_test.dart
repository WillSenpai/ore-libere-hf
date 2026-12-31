import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio_tv/telefono.dart';

void main() {
  final chiavi = <String>[];
  final addon = <String>[];
  late ServerTelefono server;

  Future<(int, String)> chiedi(
    String percorso, {
    Object? corpo,
    String metodo = 'POST',
  }) async {
    final c = HttpClient();
    try {
      final r = await c.open(metodo, '127.0.0.1', server.porta, percorso);
      if (corpo != null) r.write(corpo is String ? corpo : jsonEncode(corpo));
      final a = await r.close();
      return (a.statusCode, await utf8.decodeStream(a));
    } finally {
      c.close(force: true);
    }
  }

  setUp(() async {
    chiavi.clear();
    addon.clear();
    server = await ServerTelefono.apri(
      durata: const Duration(seconds: 2),
      usaChiave: (t) async {
        if (t != 'buona') throw 'token TMDB non valido';
        chiavi.add(t);
      },
      aggiungiAddon: (i) async {
        addon.add(i);
        return 'Prova';
      },
      addon: () => [('Mio', 'https://host.it/SEGRETO/manifest')],
      cambiato: () {},
    );
  });
  tearDown(() => server.chiudi());

  test('senza il codice giusto non risponde nulla di utile', () async {
    for (final p in [
      '/',
      '/xxxxxxxx',
      '/xxxxxxxx/chiave',
      '/${server.codice}x',
    ]) {
      final (stato, testo) = await chiedi(p, corpo: {'valore': 'buona'});
      expect(stato, 404, reason: p);
      expect(testo, isEmpty);
    }
    expect(chiavi, isEmpty);
  });

  test('chi prova codici a caso chiude il server', () async {
    for (var i = 0; i < ServerTelefono.erroriMassimi; i++) {
      await chiedi('/no$i', metodo: 'GET').then((_) {}, onError: (_) {});
    }
    await expectLater(
      chiedi('/${server.codice}', metodo: 'GET'),
      throwsA(isA<SocketException>()),
    );
    expect(server.aperto, isFalse);
  });

  test('chiave e addon arrivano, e gli errori si leggono', () async {
    var (stato, testo) = await chiedi(
      '/${server.codice}/chiave',
      corpo: {'valore': ' buona \n'},
    );
    expect((stato, jsonDecode(testo)['ok']), (200, true));
    expect(chiavi, ['buona']);
    (stato, testo) = await chiedi(
      '/${server.codice}/chiave',
      corpo: {'valore': 'cattiva'},
    );
    expect(jsonDecode(testo), {'ok': false, 'testo': 'token TMDB non valido'});
    (stato, testo) = await chiedi(
      '/${server.codice}/addon',
      corpo: {'valore': 'https://a/manifest.json'},
    );
    expect(jsonDecode(testo)['testo'], contains('Prova'));
    expect(addon, ['https://a/manifest.json']);
  });

  test('corpi sbagliati o enormi si rifiutano', () async {
    for (final c in [
      'non json',
      '[]',
      '{"valore":3}',
      '{"valore":""}',
      '{"valore":"${'x' * 20000}"}',
    ]) {
      final (stato, _) = await chiedi('/${server.codice}/chiave', corpo: c);
      expect(stato, 400, reason: c);
    }
    expect(chiavi, isEmpty);
  });

  test('la pagina non rivela mai i valori salvati', () async {
    await chiedi('/${server.codice}/chiave', corpo: {'valore': 'buona'});
    final (stato, testo) = await chiedi('/${server.codice}', metodo: 'GET');
    expect(stato, 200);
    expect(testo, contains('host.it'));
    expect(testo, isNot(contains('SEGRETO')));
    expect(testo, isNot(contains('buona')));
  });

  test('dopo un po’ si chiude da solo', () async {
    await Future<void>.delayed(const Duration(milliseconds: 2300));
    expect(server.aperto, isFalse);
    await expectLater(
      chiedi('/${server.codice}', metodo: 'GET'),
      throwsA(isA<SocketException>()),
    );
  });
}
