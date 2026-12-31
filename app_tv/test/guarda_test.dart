import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_tv/ponte.dart';
import 'package:studio_tv/stato.dart';
import 'package:studio_tv/stream.dart';

class _Studio implements Studio {
  final salvati = <(int, int)>[];
  int posizione = 0;

  @override
  Future<int?> registra({required Riproduzione riproduzione}) async {
    salvati.add((riproduzione.posizioneMs, riproduzione.durataMs));
    return 1;
  }

  @override
  Future<Visione?> visione({required RifOpera opera}) async => posizione == 0
      ? null
      : Visione(
          opera: opera,
          posizioneMs: posizione,
          durataMs: 100000,
          visto: false,
        );

  @override
  Future<List<StatoTitolo>> stati() async => const [];
  @override
  Future<void> completaVisioni() async {}
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

typedef _Segui = void Function(Duration, Duration, bool);

class _Ponte implements Ponte {
  final inizi = <Duration>[];
  late EsitoVisione Function(_Segui segui) copione;

  @override
  Future<EsitoVisione> guarda(
    String indirizzo, {
    required String titolo,
    required String lingua,
    required Map<String, String> intestazioni,
    required Duration inizio,
    required _Segui segui,
    bool paziente = false,
  }) async {
    inizi.add(inizio);
    return copione(segui);
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

const _s = Duration(seconds: 1);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  late _Studio studio;
  late _Ponte ponte;
  late StatoTv stato;
  const opera = RifOpera(
    tipo: Tipo.film,
    addonId: 'tt1',
    episodioId: 'tt1',
    stagione: 0,
    episodio: 0,
    titolo: 'Prova',
  );
  // Porta chiusa: se serve il motivo del fallimento la risposta è immediata.
  const stream = SorgenteStream(
    addon: 'A',
    url: 'http://127.0.0.1:9/film.mp4',
    notWebReady: false,
  );

  setUp(() {
    studio = _Studio();
    ponte = _Ponte();
    stato = StatoTv(
      Preferenze(Directory.systemTemp.createTempSync('studio_tv').path),
      ponte,
      const Capacita(quattroK: false, av1: false),
    )..usaStudio(studio);
  });

  test('salva mentre si guarda e quando si esce', () async {
    ponte.copione = (segui) {
      segui(_s * 10, _s * 100, true);
      segui(_s * 20, _s * 100, true);
      return EsitoVisione('chiuso', _s * 25, _s * 100);
    };
    expect(await stato.guarda(opera, stream), 'chiuso');
    expect(studio.salvati, [(10000, 100000), (20000, 100000), (25000, 100000)]);
    expect(ponte.inizi, [Duration.zero]);
  });

  test('riprende dal punto salvato, ma non dai primi secondi', () async {
    ponte.copione = (_) =>
        const EsitoVisione('chiuso', Duration.zero, Duration.zero);
    studio.posizione = 60000;
    await stato.guarda(opera, stream);
    studio.posizione = 3000;
    await stato.guarda(opera, stream);
    expect(ponte.inizi, [_s * 60, Duration.zero]);
  });

  test('chi esce prima che parta non perde il punto', () async {
    studio.posizione = 60000;
    ponte.copione = (segui) {
      segui(_s * 60, _s * 100, false);
      return const EsitoVisione(
        'chiuso',
        Duration.zero,
        Duration(seconds: 100),
      );
    };
    await stato.guarda(opera, stream);
    expect(studio.salvati, isEmpty);
  });

  test('uno stream finito a metà non vale come visto', () async {
    ponte.copione = (segui) {
      segui(_s * 10, _s * 6000, true);
      return EsitoVisione('finito', _s * 1000, _s * 6000);
    };
    await stato.guarda(opera, stream);
    expect(studio.salvati.last, (1000000, 6000000));
    ponte.copione = (segui) {
      segui(_s * 10, _s * 6000, true);
      return EsitoVisione('finito', _s * 5999, _s * 6000);
    };
    await stato.guarda(opera, stream);
    expect(studio.salvati.last, (6000000, 6000000));
  });

  test('se non parte si legge un motivo e non si salva nulla', () async {
    ponte.copione = (_) =>
        const EsitoVisione('errore', Duration.zero, Duration.zero, errore: 'X');
    await expectLater(stato.guarda(opera, stream), throwsA(isA<String>()));
    expect(studio.salvati, isEmpty);
  });

  test('una sorgente rotta a metà va in fondo, la rete caduta no', () async {
    const altra = SorgenteStream(
      addon: 'A',
      url: 'http://127.0.0.1:9/altro.mp4',
      notWebReady: false,
    );
    EsitoVisione caduta(_Segui segui, int? http) {
      segui(_s * 10, _s * 100, true);
      return EsitoVisione('errore', _s * 30, _s * 100, errore: 'X', http: http);
    }

    ponte.copione = (segui) => caduta(segui, null);
    await expectLater(
      stato.guarda(opera, stream),
      throwsA(isA<VideoInterrotto>()),
    );
    expect(stato.rottiInFondo([stream, altra]), [stream, altra]);
    ponte.copione = (segui) => caduta(segui, 500);
    await expectLater(stato.guarda(opera, stream), throwsA(isA<String>()));
    expect(stato.rottiInFondo([stream, altra]), [altra, stream]);
    expect(studio.salvati.last, (30000, 100000));
  });

  test('chi torna indietro mentre si cerca non si ritrova il video', () async {
    ponte.copione = (_) => throw StateError('aperto');
    expect(await stato.guarda(opera, stream, ancora: () => false), 'chiuso');
    expect(ponte.inizi, isEmpty);
  });

  test('le preferenze restano dopo il riavvio e un file rotto non blocca', () {
    final cartella = stato.preferenze.cartella;
    stato.preferenze
      ..lingua = 'en-US'
      ..addon = const [
        Addon(id: 'https://a', nome: 'A', base: 'https://a', tipi: ['movie']),
      ];
    final lette = Preferenze(cartella);
    expect((lette.lingua, lette.addon.single.nome), ('en-US', 'A'));
    File('$cartella/preferenze.json').writeAsStringSync('{rotto');
    expect(Preferenze(cartella).addon, isEmpty);
  });
}
