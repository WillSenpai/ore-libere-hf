import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/estrattore.dart' show FlussoEstratto, paginaChiusa, unpackPacker;
import 'package:studio/flusso_rete.dart';
import 'package:studio/src/rust/stremio.dart';

String _manifesto(List<String> lingue) => [
  '#EXTM3U',
  for (final l in lingue)
    '#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="$l",LANGUAGE="$l",URI="s/$l.m3u8"',
  '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",NAME="It",LANGUAGE="it",URI="a/it.m3u8"',
  '#EXT-X-STREAM-INF:BANDWIDTH=1,AUDIO="a",SUBTITLES="subs",CODECS="avc1"',
  'v/1080.m3u8',
].join('\n');

void main() {
  final base = Uri.parse('https://p.it/x/manifest.m3u8?k=1');
  const molte = ['nb', 'tr', 'zh', 'sv', 'es', 'ru'];

  group('manifesto', () {
    test('tiene italiano e inglese, con indirizzi completi', () {
      final m = alleggerisciManifesto(_manifesto([...molte, 'it', 'en']), base)!;
      expect('TYPE=SUBTITLES'.allMatches(m), hasLength(2));
      expect(m, contains('URI="https://p.it/x/s/it.m3u8"'));
      expect(m, contains('URI="https://p.it/x/a/it.m3u8"'));
      expect(m, contains('\nhttps://p.it/x/v/1080.m3u8'));
      expect(m, contains('SUBTITLES="subs"'));
    });

    test('senza lingue utili toglie anche il riferimento', () {
      final m = alleggerisciManifesto(_manifesto(molte), base)!;
      expect(m, isNot(contains('SUBTITLES')));
      expect(m, contains('AUDIO="a",CODECS="avc1"'));
    });

    test('rifiuta i manifesti con indirizzi non web', () {
      for (final u in ['file:///C:/x.ts', r'\\\\host\\c\\x.ts', 'smb://h/x']) {
        final m = _manifesto(molte);
        expect(
          alleggerisciManifesto(m.replaceFirst('v/1080.m3u8', u), base),
          anyOf(isNull, isNot(contains(u))),
          reason: u,
        );
        expect(
          alleggerisciManifesto(m.replaceFirst('a/it.m3u8', u), base),
          anyOf(isNull, isNot(contains(u))),
          reason: u,
        );
      }
      expect(
        alleggerisciManifesto(
          _manifesto(molte).replaceFirst('v/1080.m3u8', 'file:///C:/x.ts'),
          base,
        ),
        isNull,
      );
    });

    test('non riscrive ciò che non capisce del tutto', () {
      final m = _manifesto(molte);
      for (final strano in [
        m.replaceFirst('URI="a/it.m3u8"', 'URI=file:///C:/x.m3u8'),
        m.replaceFirst('v/1080', 'v/\x0010'),
      ]) {
        expect(alleggerisciManifesto(strano, base), isNull);
      }
    });

    test('lascia stare quelli già leggeri e le playlist di segmenti', () {
      expect(alleggerisciManifesto(_manifesto(['it', 'fr']), base), isNull);
      expect(alleggerisciManifesto('#EXTM3U\n#EXTINF:4,\na.ts', base), isNull);
      expect(alleggerisciManifesto('<html>', base), isNull);
    });
  });

  test("conta solo l'errore dell'indirizzo aperto", () {
    const u = 'https://p.it/m.m3u8';
    expect(aperturaFallita('Failed to open $u.', u), isTrue);
    expect(aperturaFallita('Failed to recognize file format.', u), isTrue);
    expect(aperturaFallita('Failed to open https://p.it/sub.m3u8.', u), isFalse);
    expect(aperturaFallita('Failed to open ${u}x.', u), isFalse);
  });

  group('con un server', () {
    late HttpServer server;
    late String indirizzo;
    late FutureOr<void> Function(HttpRequest) rispondi;
    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      indirizzo = 'http://127.0.0.1:${server.port}';
      server.listen((r) => rispondi(r));
    });
    tearDown(() => server.close(force: true));

    test('spiega perché uno stream non si apre', () async {
      for (final (codice, testo) in [
        (410, 'scaduto'),
        (403, 'rifiutato'),
        (404, 'non trovato'),
        (502, '502'),
        (200, 'non si apre'),
      ]) {
        rispondi = (r) {
          expect(r.headers.value('referer'), 'https://r.it/');
          r.response.statusCode = codice;
          r.response.close();
        };
        expect(
          await motivoDelFallimento('$indirizzo/v.mp4', {
            'Referer': 'https://r.it/',
          }),
          contains(testo),
        );
      }
    });

    test('dice se mancano i pezzi di un video che si apre', () async {
      for (final (codice, testo) in [(200, 'danneggiato'), (404, 'trovato')]) {
        rispondi = (r) {
          r.response.statusCode = codice;
          r.response.close();
        };
        expect(
          await motivoDelFallimento('$indirizzo/v.m3u8', null, nelVideo: 500),
          contains(testo),
        );
      }
    });

    test('un server muto non trattiene oltre il tetto', () async {
      rispondi = (_) {};
      final orologio = Stopwatch()..start();
      expect(
        await motivoDelFallimento('$indirizzo/v.mp4', null),
        contains('non risponde'),
      );
      expect(orologio.elapsed, lessThan(const Duration(seconds: 4)));
      expect(await serverRisponde('$indirizzo/v.mp4', null), isFalse);
      rispondi = (r) {
        r.response.statusCode = 403;
        r.response.close();
      };
      expect(await serverRisponde('$indirizzo/v.mp4', null), isTrue);
      rispondi = (_) {};
      expect(
        await manifestoLeggero(
          '$indirizzo/m.m3u8',
          null,
          tetto: const Duration(milliseconds: 200),
        ),
        isNull,
      );
    });

    test('il manifesto alleggerito finisce in un file', () async {
      rispondi = (r) {
        r.response.write(_manifesto(molte));
        r.response.close();
      };
      final f = (await manifestoLeggero('$indirizzo/x/m.m3u8?a=1', null))!;
      addTearDown(() => f.parent.deleteSync(recursive: true));
      expect(f.readAsStringSync(), contains('$indirizzo/x/v/1080.m3u8'));
      expect(await manifestoLeggero('$indirizzo/v.mp4', null), isNull);
    });
  });

  test('uno script compresso ostile non blocca', () {
    String script(String base, String quante) =>
        "eval(function(p,a,c,k,e,d){return p}('0 1=2',$base,$quante,"
        "'var|wurl|x'.split('|')))";
    expect(unpackPacker(script('62', '3')), 'var wurl=x');
    expect(unpackPacker(script('62', '99999999999999999999')), 'var wurl=x');
    for (final base in ['0', '1', '63', '99999999999999999999']) {
      expect(unpackPacker(script(base, '3')), isNull, reason: base);
    }
  });

  test('lo stream è danneggiato quando mancano due pezzi', () {
    final pezzi = PezziMancanti();
    List<bool> prova(String errore, int volte) => [
      for (var i = 0; i < volte; i++) pezzi.conta(errore),
    ];
    // Un pezzo solo si tollera, e così i tentativi poi riusciti.
    expect(prova('Failed to open https://s/1.ts.', 6), everyElement(isFalse));
    expect(prova('Failed to open https://s/2.ts.', 2), everyElement(isFalse));
    expect(prova('Failed to open sub.srt.', 9), everyElement(isFalse));
    expect(prova('Failed to open https://s/3.ts.', 4), [
      false,
      false,
      true,
      false,
    ]);
  });

  test('da soli si passa solo a sorgenti web, nell’ordine', () {
    const torrent = SorgenteStream(
      addon: 'a',
      url: 'magnet:?xt=urn:btih:x',
      notWebReady: true,
    );
    const uno = SorgenteStream(addon: 'a', url: 'https://1', notWebReady: true);
    const due = SorgenteStream(
      addon: 'a',
      externalUrl: 'https://2',
      notWebReady: true,
    );
    expect(prossimaDaSola([torrent, uno, due]), uno);
    expect(prossimaDaSola([torrent, due]), due);
    expect(prossimaDaSola([torrent]), isNull);
    expect(prossimaDaSola([]), isNull);
  });

  test('le pagine che nessun player può aprire non si propongono', () {
    expect(paginaChiusa('https://h/x/extractor/cl6?t=1'), isTrue);
    expect(paginaChiusa('https://h/x/extractor/dd'), isTrue);
    expect(paginaChiusa('https://h/x/extractor/gx?t=cl6'), isFalse);
    expect(paginaChiusa('https://h/x/extractor'), isFalse);
    expect(paginaChiusa('https://h/dd/v.mp4'), isFalse);
    expect(paginaChiusa(null), isFalse);
    // Un addon con un indirizzo malformato non deve fermare gli altri.
    expect(paginaChiusa('https://h/%FF/v.mp4'), isFalse);
    expect(paginaChiusa('https://h/%FF/extractor/dd'), isTrue);
  });

  test("dall'estrattore si accettano solo indirizzi web", () async {
    const s = SorgenteStream(
      addon: 'a',
      url: 'https://h/extractor/gx',
      notWebReady: true,
    );
    for (final (u, buono) in [
      ('https://s.it/v.m3u8', true),
      ('file:///C:/x.mp4', false),
      (r'\\host\cartella\x.mp4', false),
      ('//host/cartella/x.mp4', false),
      (r'C:\x.mp4', false),
    ]) {
      final f = await risolviSorgente(
        s,
        estrai: (_) async => FlussoEstratto(u, const {}),
      );
      expect(f?.indirizzo, buono ? u : null, reason: u);
    }
  });

  test('uno stream diretto si usa subito, con le sue intestazioni', () async {
    final f = await risolviSorgente(
      const SorgenteStream(
        addon: 'a',
        nome: '🎯',
        url: 'https://h/v.mp4',
        intestazioni: {'Referer': 'https://r.it/'},
        notWebReady: true,
      ),
    );
    expect(f!.indirizzo, 'https://h/v.mp4');
    expect(f.intestazioni, {'Referer': 'https://r.it/'});
    expect(
      await risolviSorgente(
        const SorgenteStream(addon: 'a', infoHash: 'h', notWebReady: false),
      ),
      isNull,
    );
  });

  test('uno stream caduto a metà non è un film finito', () {
    const ora = Duration(hours: 1);
    expect(arrivatoInFondo(const Duration(minutes: 20), ora), isFalse);
    expect(arrivatoInFondo(Duration.zero, Duration.zero), isFalse);
    expect(arrivatoInFondo(const Duration(minutes: 59, seconds: 58), ora), isTrue);
    expect(arrivatoInFondo(ora, ora), isTrue);
  });
}
