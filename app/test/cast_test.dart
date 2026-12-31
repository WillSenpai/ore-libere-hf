import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/cast.dart';
import 'package:studio/conversione.dart';
import 'package:studio/ripetitore.dart';
import 'package:studio/src/rust/modelli.dart';
import 'package:studio/src/rust/servizi.dart';
import 'package:studio/src/rust/tv.dart';
import 'package:studio/trasmissione.dart';

final _qui = InternetAddress.loopbackIPv4;

Canale _canale(String indirizzo) => Canale(
  id: 1,
  nome: 'Prova Uno',
  nota: '',
  gruppi: const [],
  indirizzo: indirizzo,
  agente: 'Agente/1',
  provenienza: 'https://v.it/',
  preferito: false,
  manuale: false,
);

Future<(int, String, HttpHeaders)> _prendi(
  String indirizzo, {
  String metodo = 'GET',
  String? intervallo,
}) async {
  final http = HttpClient();
  try {
    final r = await http.openUrl(metodo, Uri.parse(indirizzo));
    if (intervallo != null) r.headers.set('range', intervallo);
    final x = await r.close();
    return (
      x.statusCode,
      await x.transform(const Latin1Decoder()).join(),
      x.headers,
    );
  } finally {
    http.close(force: true);
  }
}

/// Il server di un canale: risponde solo con le intestazioni giuste.
Future<HttpServer> _emittente({List<String>? chieste}) async {
  final s = await HttpServer.bind(_qui, 0);
  s.listen((r) {
    chieste?.add(r.uri.path);
    final x = r.response;
    // Come i server veri: a chi chiede un intervallo risponde in parte.
    if (r.headers.value('range') != null) x.statusCode = 206;
    if (r.headers.value('referer') != 'https://v.it/' ||
        r.headers.value('user-agent') != 'Agente/1') {
      x.statusCode = 403;
    } else {
      switch (r.uri.path) {
        case '/relinker.htm':
          x
            ..statusCode = 302
            ..headers.set('location', '/live/master.m3u8?t=1');
        case '/live/master.m3u8':
          x.write(
            '#EXTM3U\n'
            '#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="a",URI="audio/it.m3u8"\n'
            '#EXT-X-STREAM-INF:BANDWIDTH=1\nalta/index.m3u8\n',
          );
        case '/live/alta/index.m3u8':
          x.write(
            '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="/chiave"\n'
            '#EXT-X-MAP:URI="init.mp4"\n#EXTINF:4,\nseg1.m4s?x=1\n',
          );
        case '/live/alta/seg1.m4s':
          x
            ..headers.contentType = ContentType('video', 'mp4')
            ..add(List.filled(3000, 65));
        case '/dash/canale.mpd':
          x.write(
            '<?xml version="1.0"?><MPD><Period>'
            '<BaseURL>http://${s.address.address}:${s.port}/dash/v/</BaseURL>'
            r'<SegmentTemplate media="$Number$.m4s"/></Period></MPD>',
          );
        case '/dash/v/7.m4s':
          x.write('segmento');
        case '/grezzo.ts':
          x.add(List.filled(2000, 0x47));
        default:
          x.statusCode = 404;
      }
    }
    unawaited(x.close());
  });
  addTearDown(() => s.close(force: true));
  return s;
}

/// Una TV finta, con il protocollo vero ma senza TLS.
class TvFinta {
  TvFinta._(this._server) {
    _server.listen((presa) {
      _presa = presa;
      var resto = <int>[];
      presa.listen((pezzo) {
        resto = [...resto, ...pezzo];
        while (resto.length >= 4) {
          final n = ByteData.sublistView(Uint8List.fromList(resto))
              .getUint32(0);
          if (resto.length < 4 + n) break;
          final m = leggiMessaggio(Uint8List.fromList(resto.sublist(4, 4 + n)));
          resto = resto.sublist(4 + n);
          _rispondi(m!.corpo);
        }
      }, onError: (_) {});
    });
  }

  static Future<TvFinta> accesa() async =>
      TvFinta._(await ServerSocket.bind(_qui, 0));

  final ServerSocket _server;
  Socket? _presa;
  final ricevuti = <Map<String, dynamic>>[];

  /// Ripete nello stato le tracce attive: il protocollo non lo impone.
  bool ripeteAttive = true;

  /// Cambia a ogni video, come nelle TV vere.
  int sessione = 6;
  bool _inCorso = false;

  /// Che cosa fa quando le si chiede un video.
  Future<void> Function(TvFinta tv, Map<String, dynamic> media) carica =
      (tv, media) async {
        final (codice, _, _) = await _prendi(media['contentId'] as String);
        codice == 200 || codice == 206
            ? tv.stato('PLAYING', durata: 100)
            : tv.media({'type': 'LOAD_FAILED'});
      };

  Ricevitore get ricevitore => Ricevitore(
    nome: 'TV',
    modello: 'Finta',
    indirizzo: _qui.address,
    porta: _server.port,
    locale: _qui,
  );

  List<Object?> get tipi => [
    for (final m in ricevuti)
      if (m['type'] != 'PING') m['type'],
  ];

  // I ricevitori veri mettono al loro posto mittente e destinatario: a chi
  // riceve interessa solo il mittente.
  void _manda(String da, String spazio, Map<String, Object?> corpo) {
    final intero = scriviMessaggio('x', spazio, corpo);
    final mittente = utf8.encode('sender-studio');
    final i = 4 + 2 + 2;
    final nuovo = [
      ...intero.sublist(4, 6),
      0x12, da.length, ...utf8.encode(da), //
      ...intero.sublist(i + mittente.length),
    ];
    _presa?.add([
      ...(ByteData(4)..setUint32(0, nuovo.length)).buffer.asUint8List(),
      ...nuovo,
    ]);
  }

  void media(Map<String, Object?> corpo) =>
      _manda('trasporto', spazioMedia, corpo);

  void stato(
    String fase, {
    double tempo = 0,
    double? durata,
    String? motivo,
    int? comandi,
    double? velocita,
    List<Map<String, Object?>>? tracce,
    List<int>? attive,
    int? sessione,
  }) {
    _inCorso = fase != 'IDLE';
    media({
        'type': 'MEDIA_STATUS',
        'status': [
          {
            'mediaSessionId': sessione ?? this.sessione,
            'playerState': fase,
            'currentTime': tempo,
            'idleReason': ?motivo,
            'supportedMediaCommands': ?comandi,
            'playbackRate': ?velocita,
            'activeTrackIds': ?attive,
            if (durata != null) 'media': {'duration': durata, 'tracks': ?tracce},
          },
        ],
      });
  }

  void ricevitoreCon(String? sessione, {bool muto = false}) =>
      _manda('receiver-0', spazioRicevitore, {
        'type': 'RECEIVER_STATUS',
        'status': {
          'volume': {'level': 0.4, 'muted': muto},
          'applications': [
            if (sessione != null)
              {
                'appId': 'CC1AD845',
                'sessionId': sessione,
                'transportId': 'trasporto',
              },
          ],
        },
      });

  void _rispondi(Map<String, dynamic> m) {
    ricevuti.add(m);
    switch (m['type']) {
      case 'LAUNCH':
        // Prima di aprire il lettore manda lo stato vecchio.
        ricevitoreCon(null);
        ricevitoreCon('s1');
      case 'LOAD':
        // Quella di prima finisce, e la TV lo dice.
        sessione++;
        if (_inCorso) {
          stato('IDLE', motivo: 'INTERRUPTED', sessione: sessione - 1);
        }
        // A prova finita può trovare il ripetitore già chiuso.
        unawaited(
          carica(this, m['media'] as Map<String, dynamic>).catchError((_) {}),
        );
      case 'PAUSE':
        stato('PAUSED', tempo: 12);
      case 'SEEK':
        stato('PLAYING', tempo: (m['currentTime'] as num).toDouble());
      case 'SET_VOLUME':
        if ((m['volume'] as Map)['muted'] case final bool muto) {
          ricevitoreCon('s1', muto: muto);
        }
      case 'SET_PLAYBACK_RATE':
        stato(
          'PLAYING',
          tempo: 20,
          velocita: (m['playbackRate'] as num).toDouble(),
        );
      case 'EDIT_TRACKS_INFO':
        stato(
          'PLAYING',
          attive: ripeteAttive
              ? (m['activeTrackIds'] as List).cast<int>()
              : null,
        );
    }
  }

  void stacca() => _presa?.destroy();
}

Future<void> _finche(bool Function() vero) async {
  for (var i = 0; i < 300 && !vero(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(vero(), isTrue);
}

void main() {
  test('trova nome, porta e schermo in una risposta mDNS', () {
    List<int> testo(String s) => [s.length, ...s.codeUnits];
    Uint8List risposta(String ca) {
      final txt = [
        ...testo('fn=Camera'), ...testo('md=Android TV'), ...testo('ca=$ca'), //
      ];
      return Uint8List.fromList([
        0, 0, 0x84, 0, 0, 0, 0, 1, 0, 0, 0, 1, //
        ...testo('tv1'), ...testo('_googlecast'), ...testo('_tcp'),
        ...testo('local'), 0, 0, 16, 0, 1, 0, 0, 0, 9, 0, txt.length, ...txt,
        // Il nome è un rimando a quello di prima.
        0xC0, 12, 0, 33, 0, 1, 0, 0, 0, 9, 0, 8, 0, 0, 0, 0, 0x1F, 0x90, 1, 0,
      ]);
    }

    final trovata = leggiMdns(risposta('264197'), '10.0.0.5', _qui).single;
    expect(
      (trovata.nome, trovata.modello, trovata.indirizzo, trovata.porta),
      ('Camera', 'Android TV', '10.0.0.5', 8080),
    );
    // Un altoparlante.
    expect(leggiMdns(risposta('199172'), '10.0.0.6', _qui), isEmpty);
    // Pacchetti rotti: tagliati, o con un rimando a sé stesso.
    final intera = risposta('1');
    for (var n = 0; n < intera.length; n++) {
      leggiMdns(Uint8List.sublistView(intera, 0, n), 'x', _qui);
    }
    expect(
      leggiMdns(
        Uint8List.fromList([0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0xC0, 12]),
        'x',
        _qui,
      ),
      isEmpty,
    );
  });

  test('un messaggio lungo torna uguale', () {
    final corpo = {'type': 'LOAD', 'x': 'è' * 400};
    final dati = scriviMessaggio('a', 'spazio', corpo);
    final m = leggiMessaggio(Uint8List.sublistView(dati, 4))!;
    expect((m.da, m.spazio), ('sender-studio', 'spazio'));
    expect(m.corpo, corpo);
  });

  group('ripetitore', () {
    late Ripetitore r;
    setUp(() async => r = await Ripetitore.apri(_qui, _qui));
    tearDown(() => r.chiudi());
    Via diretta() => (vpn: false, proxy: null);

    test('manda il file a pezzi', () async {
      final cartella = Directory.systemTemp.createTempSync('cast');
      addTearDown(() => cartella.deleteSync(recursive: true));
      final file = File('${cartella.path}/film.mp4')
        ..writeAsStringSync('0123456789');
      final s = r.file(file.path);
      expect(s.tipo, 'video/mp4');
      expect((await _prendi(s.indirizzo)).$2, '0123456789');
      final (codice, testo, h) = await _prendi(
        s.indirizzo,
        intervallo: 'bytes=2-4',
      );
      expect(
        (codice, testo, h.value('content-range')),
        (206, '234', 'bytes 2-4/10'),
      );
      expect((await _prendi(s.indirizzo, intervallo: 'bytes=7-')).$2, '789');
      expect((await _prendi(s.indirizzo, intervallo: 'bytes=-2')).$2, '89');
      expect((await _prendi(s.indirizzo, intervallo: 'bytes=99-')).$1, 416);
      final testa = await _prendi(s.indirizzo, metodo: 'HEAD');
      expect((testa.$2, testa.$3.value('content-length')), ('', '10'));
      expect(testa.$3.value('access-control-allow-origin'), '*');
      expect(() => r.file('${cartella.path}/x.avi'), throwsA(isA<Exception>()));
    });

    test('risponde solo alla TV e solo con la chiave', () async {
      final s = await r.canale(
        _canale(
          'http://${_qui.address}:${(await _emittente()).port}/relinker.htm',
        ),
        diretta,
      );
      final uri = Uri.parse(s.indirizzo);
      expect((await _prendi('${uri.replace(path: '/altro/u/x/y')}')).$1, 404);
      final estraneo = await Ripetitore.apri(_qui, InternetAddress('10.9.9.9'));
      addTearDown(estraneo.chiudi);
      final cartella = Directory.systemTemp.createTempSync('cast');
      addTearDown(() => cartella.deleteSync(recursive: true));
      final file = File('${cartella.path}/a.mp4')..writeAsStringSync('x');
      expect((await _prendi(estraneo.file(file.path).indirizzo)).$1, 404);
      expect(estraneo.raggiunto, isFalse);
    });

    test('segue un canale HLS fino al segmento', () async {
      final e = await _emittente();
      final s = await r.canale(
        _canale('http://${_qui.address}:${e.port}/relinker.htm'),
        diretta,
      );
      expect((s.tipo, s.fmp4), ('application/x-mpegurl', true));
      final base = s.indirizzo.split('/u/').first;
      final elenco = (await _prendi(s.indirizzo, intervallo: 'bytes=0-')).$2;
      expect(elenco, contains('TYPE=AUDIO,GROUP-ID="a",URI="$base'));
      final interna = (await _prendi(elenco.trim().split('\n').last)).$2;
      expect(interna, contains('#EXT-X-KEY:METHOD=AES-128,URI="$base'));
      final (codice, segmento, h) = await _prendi(
        interna.trim().split('\n').last,
      );
      expect(
        (codice, segmento.length, h.value('content-type')),
        (200, 3000, 'video/mp4'),
      );
      // Nessun indirizzo porta la TV fuori dal PC.
      for (final riga in '$elenco\n$interna'.split('\n')) {
        for (final m in RegExp('https?://[^"]+').allMatches(riga)) {
          expect(m[0], startsWith(base));
        }
      }
    });

    test('non chiede indirizzi che non ha creato', () async {
      final chieste = <String>[];
      final e = await _emittente(chieste: chieste);
      final origine = 'http://${_qui.address}:${e.port}';
      final hls = (await r.canale(
        _canale('$origine/relinker.htm'),
        diretta,
      )).indirizzo;
      final dash = (await r.canale(
        _canale('$origine/dash/canale.mpd'),
        diretta,
      )).indirizzo;
      chieste.clear();
      String cifra(String t) =>
          base64Url.encode(utf8.encode(t)).replaceAll('=', '');
      final base = hls.split('/u/').first;
      final firma = hls.split('/u/').last.split('/').first.split('.').last;
      final firmaDash = dash.split('/d/').last.split('/').first;
      for (final falso in [
        '$base/u/${cifra('$origine/chiave')}/x',
        '$base/u/${cifra('$origine/chiave')}.$firma/x',
        // Una firma valida per una cartella non vale per un file.
        '$base/u/$firmaDash/x',
        '$base/d/$firmaDash/%2e%2e/%2e%2e/chiave',
      ]) {
        expect((await _prendi(falso)).$1, 404, reason: falso);
      }
      expect(chieste, isEmpty);
    });

    test('segue un canale DASH', () async {
      final e = await _emittente();
      final s = await r.canale(
        _canale('http://${_qui.address}:${e.port}/dash/canale.mpd'),
        diretta,
      );
      expect(s.tipo, 'application/dash+xml');
      final manifesto = (await _prendi(s.indirizzo)).$2;
      expect(manifesto, contains(r'media="$Number$.m4s"'));
      final cartella = RegExp('<BaseURL>(.*)</BaseURL>')
          .firstMatch(manifesto)![1]!;
      expect((await _prendi('${cartella}7.m4s')).$2, 'segmento');
    });

    test('rifiuta i formati che la TV non legge', () async {
      final e = await _emittente();
      await expectLater(
        r.canale(
          _canale('http://${_qui.address}:${e.port}/grezzo.ts'),
          diretta,
        ),
        throwsA(
          isA<FormatoNonAdatto>().having(
            (x) => x.motivo,
            'motivo',
            contains('formato'),
          ),
        ),
      );
    });

    test('se la VPN cade non passa in diretta', () async {
      final chieste = <String>[];
      final e = await _emittente(chieste: chieste);
      var via = diretta();
      final s = await r.canale(
        _canale('http://${_qui.address}:${e.port}/relinker.htm'),
        () => via,
      );
      chieste.clear();
      via = (vpn: true, proxy: null);
      expect((await _prendi(s.indirizzo)).$1, 502);
      expect(chieste, isEmpty);
    });
  });

  group('trasmissione', () {
    late TvFinta tv;
    late Trasmissione t;
    late List<String> fatti;
    late Directory cartella;
    late Video video;

    setUp(() async {
      tv = await TvFinta.accesa();
      fatti = [];
      cartella = Directory.systemTemp.createTempSync('cast');
      final file = File('${cartella.path}/film.mkv')..writeAsStringSync('film');
      video = Video(
        id: 5,
        percorso: file.path,
        nome: 'Film',
        tipo: Tipo.film,
        posizioneMs: 0,
        durataMs: 0,
        visto: false,
      );
      t = Trasmissione(
        salva: (v, p, d) => fatti.add('salva ${p.inSeconds}/${d.inSeconds}'),
        segnala: (v, f, p, d) => fatti.add(f.name),
        sveglio: (a) => fatti.add('sveglio $a'),
        collega: Socket.connect,
      );
    });
    tearDown(() async {
      await t.ferma();
      cartella.deleteSync(recursive: true);
    });

    Contenuto film() =>
        Contenuto.video(video, 'Film', da: const Duration(seconds: 10));

    test('riproduce, comanda, salva il punto e chiude', () async {
      await t.avvia(tv.ricevitore, film());
      expect((t.attiva, t.durata.inSeconds, t.volume), (true, 100, 0.4));
      final load = tv.ricevuti.firstWhere((m) => m['type'] == 'LOAD');
      expect(load['currentTime'], 10);
      expect((load['media'] as Map)['contentType'], 'video/x-matroska');
      t.pausaORiprendi();
      await _finche(() => t.inPausa);
      expect(t.posizione.inSeconds, 12);
      t.vai(const Duration(seconds: 50));
      await _finche(() => !t.inPausa && t.posizione.inSeconds == 50);
      t.impostaVolume(0.7);
      await t.ferma();
      await _finche(() => tv.tipi.last == 'STOP');
      expect(
        tv.tipi,
        containsAllInOrder(['PAUSE', 'SEEK', 'SET_VOLUME', 'STOP']),
      );
      expect(fatti, [
        'sveglio true',
        Fase.inizio.name,
        Fase.pausa.name,
        Fase.inizio.name,
        'salva 50/100',
        Fase.pausa.name,
        'sveglio false',
      ]);
    });

    test('toglie e rimette l\'audio; alzare il volume lo riattiva', () async {
      await t.avvia(tv.ricevitore, film());
      expect(t.muto, isFalse);
      t.alternaMuto();
      await _finche(() => t.muto);
      t.impostaVolume(0.6);
      await _finche(() => tv.tipi.where((x) => x == 'SET_VOLUME').length == 3);
      expect(t.muto, isFalse);
    });

    test('la posizione segue la velocità', () async {
      await t.avvia(tv.ricevitore, film());
      expect(t.puoVelocita, isFalse);
      tv.stato('PLAYING', comandi: 3 | 8192);
      await _finche(() => t.puoVelocita);
      t.impostaVelocita(2);
      await _finche(() => t.velocita == 2);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      expect(t.posizione.inMilliseconds, greaterThanOrEqualTo(20950));
    });

    test('si sposta senza uscire dal film', () async {
      await t.avvia(tv.ricevitore, film());
      t.sposta(const Duration(seconds: -10));
      expect(t.posizione.inSeconds, 0);
      t.sposta(const Duration(seconds: 500));
      expect(t.posizione.inSeconds, 100);
    });

    test('cambiare i sottotitoli non tocca l\'audio', () async {
      await t.avvia(tv.ricevitore, film());
      expect(t.puoTracce, isFalse);
      tv.stato(
        'PLAYING',
        durata: 100,
        comandi: 3 | 4096,
        attive: [2],
        tracce: [
          {'trackId': 1, 'type': 'AUDIO', 'language': 'en'},
          {'trackId': 2, 'type': 'AUDIO', 'name': 'Italiano'},
          {'trackId': 3, 'type': 'TEXT', 'name': 'Forzati'},
        ],
      );
      await _finche(() => t.tracce.length == 3);
      expect(t.puoTracce, isTrue);
      Future<void> scegli(TipoTraccia tipo, int? id) async {
        t.scegliTraccia(tipo, id);
        // Il tempo della conferma.
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }

      await scegli(TipoTraccia.sottotitoli, 3);
      expect(t.tracceAttive, {2, 3});
      // Questo stato non ripete l'elenco: resta quello di prima.
      expect(t.tracce, hasLength(3));
      await scegli(TipoTraccia.audio, 1);
      expect(t.tracceAttive, {1, 3});
      await scegli(TipoTraccia.sottotitoli, null);
      expect(t.tracceAttive, {1});
      await t.ferma();
      expect(t.tracce, isEmpty);
      expect(t.tracceAttive, isEmpty);
    });

    test('i sottotitoli tolti non tornano se la TV non li elenca', () async {
      await t.avvia(tv.ricevitore, film());
      tv
        ..ripeteAttive = false
        ..stato(
          'PLAYING',
          durata: 100,
          comandi: 3 | 4096,
          attive: [1, 3],
          tracce: [
            {'trackId': 1, 'type': 'AUDIO'},
            {'trackId': 2, 'type': 'AUDIO'},
            {'trackId': 3, 'type': 'TEXT'},
          ],
        );
      await _finche(() => t.tracce.length == 3);
      t.scegliTraccia(TipoTraccia.sottotitoli, null);
      t.scegliTraccia(TipoTraccia.audio, 2);
      await _finche(
        () => tv.tipi.where((x) => x == 'EDIT_TRACKS_INFO').length == 2,
      );
      expect(tv.ricevuti.last['activeTrackIds'], [2]);
      expect(t.tracceAttive, {2});
    });

    test('dice quando la TV sta caricando', () async {
      await t.avvia(tv.ricevitore, film());
      tv.stato('BUFFERING');
      await _finche(() => t.caricamento);
      tv.stato('PLAYING');
      await _finche(() => !t.caricamento);
    });

    test('trasmette uno stream che non chiede intestazioni', () async {
      final s = await HttpServer.bind(_qui, 0);
      addTearDown(() => s.close(force: true));
      s.listen((r) {
        r.response.headers.contentType = ContentType('video', 'mp4');
        r.response.add(List.filled(2000, 65));
        unawaited(r.response.close());
      });
      await t.avvia(
        tv.ricevitore,
        Contenuto.indirizzo(
          'http://${_qui.address}:${s.port}/film.mp4',
          'Film',
          da: const Duration(seconds: 30),
          opera: const RifOpera(
            tipo: Tipo.film,
            addonId: 'tt1',
            episodioId: 'tt1',
            stagione: 0,
            episodio: 0,
            titolo: 'Film',
          ),
        ),
      );
      expect(t.attiva, isTrue);
      final load = tv.ricevuti.firstWhere((m) => m['type'] == 'LOAD');
      expect(load['currentTime'], 30);
      // Anche uno stream lascia il punto, ma non passa da Trakt e Simkl.
      t.vai(const Duration(seconds: 35));
      await _finche(() => t.posizione.inSeconds == 35);
      fatti.clear();
      await t.ferma();
      expect(fatti, contains('salva 35/100'));
      expect(fatti, isNot(contains('pausa')));
    });

    group('adatta', () {
      final c = Convertitore();
      late File vero;
      late Trasmissione t;

      setUp(() async {
        vero = File('${cartella.path}/vero.mkv');
        await Process.run(c.programma!, [
          ...['-v', 'error', '-f', 'lavfi', '-i', 'testsrc2=s=640x266:d=100'],
          ...['-c:v', 'libx264', '-preset', 'ultrafast', vero.path],
        ]);
        t = Trasmissione(
          salva: (_, _, _) {},
          segnala: (_, _, _, _) {},
          sveglio: (_) {},
          collega: Socket.connect,
          convertitore: c,
        );
        await t.avvia(
          tv.ricevitore,
          Contenuto.video(
            Video(
              id: 5,
              percorso: vero.path,
              nome: 'Film',
              tipo: Tipo.film,
              posizioneMs: 0,
              durataMs: 0,
              visto: false,
            ),
            'Film',
          ),
        );
        tv.stato('PLAYING', tempo: 41, durata: 100);
        await _finche(() => t.posizione.inSeconds == 41);
      });
      tearDown(() => t.ferma());

      List<Map<String, dynamic>> video() => [
        for (final m in tv.ricevuti)
          if (m['type'] == 'LOAD') m,
      ];

      test('riprende dallo stesso punto e torna all\'originale', () async {
        expect(t.puoAdattare, isTrue);
        final cambio = t.adatta(Formato.riempi, Qualita.hd);
        expect(t.adattando, isTrue);
        await cambio;
        expect((t.attiva, t.adattando, t.erroreAdatta), (true, false, null));
        expect((t.formato, t.qualita), (Formato.riempi, Qualita.hd));
        final load = video().last;
        expect(load['currentTime'], greaterThanOrEqualTo(41));
        final indirizzo = (load['media'] as Map)['contentId'] as String;
        final (codice, playlist, _) = await _prendi(indirizzo);
        expect(codice, 200);
        expect(playlist, contains('24.m4s'));
        // Un lettore vero la riproduce, anche saltando.
        for (final da in ['41', '80', '4']) {
          final r = await Process.run(c.programma!, [
            ...['-v', 'error', '-ss', da, '-i', indirizzo],
            ...['-t', '9', '-f', 'null', '-'],
          ]);
          expect((r.exitCode, '${r.stderr}'), (0, ''));
        }
        final pezzo = indirizzo.replaceFirst('video.m3u8', '10.m4s');
        expect((await _prendi(pezzo)).$1, 200);

        await t.adatta(Formato.originale, Qualita.originale);
        expect((video().last['media'] as Map)['contentType'], 'video/x-matroska');
        expect((await _prendi(pezzo)).$1, 404);
        expect(t.attiva, isTrue);
      });

      test('se la TV rifiuta torna all\'originale', () async {
        final normale = tv.carica;
        tv.carica = (tv, media) async =>
            '${media['contentId']}'.endsWith('m3u8')
            ? tv.stato('IDLE', motivo: 'ERROR')
            : normale(tv, media);
        await t.adatta(Formato.riempi, Qualita.hd);
        expect(t.erroreAdatta, contains('non accetta'));
        expect((t.attiva, t.formato), (true, Formato.originale));
        expect(video(), hasLength(3));
      });

      test('se la conversione non parte la TV non se ne accorge', () async {
        vero.writeAsStringSync('rovinato');
        await t.adatta(Formato.riempi, Qualita.hd);
        expect(t.erroreAdatta, isNotNull);
        expect((t.attiva, video().length), (true, 1));
      });

      test('interrompere mentre si adatta chiude tutto', () async {
        final cambio = t.adatta(Formato.riempi, Qualita.hd);
        await t.ferma();
        await cambio;
        expect((t.attiva, t.adattando), (false, false));
        expect(video(), hasLength(1));
      });
    }, skip: Convertitore().disponibile ? false : 'manca FFmpeg');

    test('alla fine segna il film come finito', () async {
      await t.avvia(tv.ricevitore, film());
      tv.stato('IDLE', motivo: 'FINISHED');
      await _finche(() => !t.attiva);
      expect(fatti, containsAllInOrder(['salva 100/100', Fase.fine.name]));
      expect(t.avviso, isNull);
    });

    test('spiega perché non parte', () async {
      Future<String> errore(Contenuto c) async {
        try {
          await t.avvia(tv.ricevitore, c);
          return '';
        } on ErroreCast catch (e) {
          return e.motivo;
        }
      }

      tv.carica = (tv, media) async {
        await _prendi(media['contentId'] as String);
        tv.stato('IDLE', motivo: 'ERROR');
      };
      expect(await errore(film()), contains('non sa riprodurre questo file'));
      // La TV non arriva al PC: non chiede nulla.
      tv.carica = (tv, _) async => tv.media({'type': 'LOAD_FAILED'});
      expect(await errore(film()), contains('firewall'));
      expect((t.attiva, fatti.last), (false, 'sveglio false'));
      await tv._server.close();
      tv.stacca();
      expect(await errore(film()), 'TV non risponde.');
    });

    test('avvisa se cade il collegamento, non se la TV cambia app', () async {
      await t.avvia(tv.ricevitore, film());
      tv.ricevitoreCon(null);
      await _finche(() => !t.attiva);
      expect(t.avviso, isNull);
      await t.avvia(tv.ricevitore, film());
      tv.stacca();
      await _finche(() => !t.attiva);
      expect(t.avviso, 'Collegamento con la TV perso.');
    });

    test('annullare mentre si collega non lascia nulla acceso', () async {
      final chiesto = Completer<String>();
      tv.carica = (_, media) async =>
          chiesto.complete(media['contentId'] as String);
      final avvio = t.avvia(tv.ricevitore, film());
      final indirizzo = await chiesto.future;
      await t.ferma();
      await avvio;
      expect((t.attiva, t.avviso), (false, null));
      await expectLater(_prendi(indirizzo), throwsA(isA<SocketException>()));
    });

    test('un canale interrotto si riapre', () async {
      final e = await _emittente();
      await t.avvia(
        tv.ricevitore,
        Contenuto.canale(
          _canale('http://${_qui.address}:${e.port}/relinker.htm'),
          () => (vpn: false, proxy: null),
        ),
      );
      final media =
          tv.ricevuti.firstWhere((m) => m['type'] == 'LOAD')['media'] as Map;
      expect(
        (media['streamType'], media['hlsSegmentFormat']),
        ('LIVE', 'fmp4'),
      );
      tv.stato('IDLE', motivo: 'ERROR');
      await _finche(() => tv.tipi.where((x) => x == 'LOAD').length == 2);
      expect(t.attiva, isTrue);
    });
  });
}
