import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio/conversione.dart';

void main() {
  test('legge misure, durata e HDR', () {
    final m = Misure.leggi(
      '  Duration: 01:02:03.50, start: 0.000000, bitrate: 9 kb/s\n'
      '  Stream #0:0: Video: mjpeg, yuvj420p, 600x900, 90k tbr (attached pic)\n'
      '  Stream #0:1(eng): Video: hevc (Main 10) (hev1 / 0x31766568), '
      'yuv420p10le(tv, bt2020nc/bt2020/smpte2084), 3840x1600 [SAR 1:1 DAR '
      '12:5], 24 fps\n',
    )!;
    expect((m.larghezza, m.altezza, m.hdr, m.pixel), (3840, 1600, true, 1));
    expect(m.durata, const Duration(milliseconds: 3723500));
    expect(Misure.leggi('Stream #0:0: Audio: aac, 48000 Hz'), isNull);
  });

  test('sceglie lo schermo da riempire', () {
    const m = Misure(larghezza: 1920, altezza: 800);
    final r = filtriPer(m, Formato.riempi, Qualita.originale);
    expect(r.righe, 1080);
    expect(r.filtri, contains('increase,crop=1920:1080'));
    final a = filtriPer(m, Formato.allunga, Qualita.hd);
    expect((a.righe, a.filtri), (720, 'scale=1280:720,setsar=1'));
    final o = filtriPer(m, Formato.originale, Qualita.uhd);
    expect(
      o.filtri,
      contains('3840:2160:force_original_aspect_ratio=decrease'),
    );
  });

  final c = Convertitore();
  group('con FFmpeg', () {
    late Directory cartella;

    Future<String> crea(String nome, String filtro) async {
      final file = '${cartella.path}/$nome';
      final r = await Process.run(c.programma!, [
        ...['-v', 'error', '-f', 'lavfi', '-i', filtro],
        ...['-f', 'lavfi', '-i', 'sine=440:d=120'],
        ...['-c:v', 'libx264', '-preset', 'ultrafast', '-c:a', 'aac', file],
      ]);
      expect(r.exitCode, 0, reason: '${r.stderr}');
      return file;
    }

    Future<Conversione> prepara(
      String file,
      Formato f,
      Qualita q, {
      Duration da = Duration.zero,
    }) async {
      final x = await c.prepara(
        (indirizzo: file, remoto: false, intestazioni: null),
        f,
        q,
        durata: Duration.zero,
        da: da,
      );
      addTearDown(x.chiudi);
      return x;
    }

    /// Scrive il pezzo come lo vedrebbe la TV e lo fa descrivere a FFmpeg.
    Future<(Misure, double)> guarda(Conversione x, int n) async {
      final f = File('${cartella.path}/pezzo.mp4')
        ..writeAsBytesSync([...?await x.iniziale(), ...?await x.pezzo(n)]);
      final r = await Process.run(c.programma!, [
        ...['-hide_banner', '-copyts', '-i', f.path],
        ...['-vf', 'showinfo', '-frames:v', '1', '-f', 'null', '-'],
      ]);
      final testo = '${r.stderr}';
      final inizio = RegExp(r'pts_time:\s*([\d.]+)').firstMatch(testo)![1]!;
      return (Misure.leggi(testo)!, double.parse(inizio));
    }

    setUp(() => cartella = Directory.systemTemp.createTempSync('conv'));
    tearDown(() => cartella.deleteSync(recursive: true));

    test('converte da dove serve e salta avanti e indietro', () async {
      final file = await crea(
        'a.mkv',
        'testsrc2=s=1920x800:r=24000/1001:d=120',
      );
      final x = await prepara(
        file,
        Formato.riempi,
        Qualita.hd,
        da: const Duration(seconds: 21),
      );
      expect(x.pezzi, 30);
      expect('#EXTINF'.allMatches(x.playlist), hasLength(30));
      expect(x.playlist, endsWith('29.m4s\n#EXT-X-ENDLIST\n'));
      for (final n in [5, 6, 28, 29, 0, 1]) {
        final (m, inizio) = await guarda(x, n);
        expect((m.larghezza, m.altezza), (1280, 720));
        expect(inizio, closeTo(n * 4, .1), reason: 'pezzo $n');
      }
      expect(await x.pezzo(30), isNull);
    });

    test('toglie anche le bande nere dentro al video', () async {
      final file = await crea(
        'b.mkv',
        'testsrc2=s=1280x536:r=24:d=30,pad=1280:720:0:92:black',
      );
      final x = await prepara(file, Formato.riempi, Qualita.originale);
      File('${cartella.path}/b.mp4')
          .writeAsBytesSync([...?await x.iniziale(), ...?await x.pezzo(1)]);
      final r = await Process.run(c.programma!, [
        ...['-hide_banner', '-i', '${cartella.path}/b.mp4'],
        ...['-vf', 'cropdetect=round=2', '-f', 'null', '-'],
      ]);
      expect('${r.stderr}', contains('crop=1280:720:0:0'));
    });

    test('chiudendo non lascia nulla', () async {
      Set<String> cartelle() => {
        for (final d in Directory.systemTemp.listSync())
          if (d.path.contains('studio-conversione-')) d.path,
      };
      final prima = cartelle();
      final file = await crea('c.mkv', 'testsrc2=s=640x360:r=24:d=120');
      final x = await prepara(file, Formato.allunga, Qualita.hd);
      expect(cartelle().difference(prima), hasLength(1));
      await x.chiudi();
      expect(cartelle().difference(prima), isEmpty);
      expect(await x.pezzo(0), isNull);
    });

    test('dice se il video non si legge', () async {
      final file = File('${cartella.path}/d.mkv')..writeAsStringSync('no');
      await expectLater(
        prepara(file.path, Formato.riempi, Qualita.hd),
        throwsA(isA<ErroreConversione>()),
      );
    });
  }, skip: c.disponibile ? false : 'manca FFmpeg');
}
