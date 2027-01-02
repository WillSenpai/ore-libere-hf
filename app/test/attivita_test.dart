// L'attività mostrata nelle pagine: segni, "Continua a guardare", visto a mano.
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/attivita.dart';
import 'package:studio/cataloghi.dart';
import 'package:studio/elementi.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/dettaglio.dart';
import 'package:studio/pagine/home.dart';
import 'package:studio/pagine/impostazioni.dart';
import 'package:studio/pagine/scoperta.dart';
import 'package:studio/src/rust/api.dart';
import 'package:studio/src/rust/modelli.dart';
import 'package:studio/src/rust/stremio.dart';
import 'package:studio/stato.dart';

const _titolo = Titolo(
  tipo: Tipo.serie,
  tmdbId: 7,
  titolo: 'Dark',
  titoloOriginale: 'Dark',
  trama: '',
  voto: 0,
  popolarita: 0,
);

RifOpera _opera(int episodio) => RifOpera(
  tipo: Tipo.serie,
  tmdbId: 7,
  addonId: 'tt7',
  episodioId: 'tt7:1:$episodio',
  stagione: 1,
  episodio: episodio,
  titolo: 'Dark',
);

Visione _visione(int episodio, {int posizione = 0, bool visto = false}) =>
    Visione(
      opera: _opera(episodio),
      posizioneMs: posizione,
      durataMs: 100,
      visto: visto,
      guardatoIl: 1000 + episodio,
    );

class _Studio implements Studio {
  List<Visione> visioni = [];
  bool nascosta = false;
  bool registra_ = true;
  bool cancellata = false;
  List<StatoTitolo> segni = [];
  final salvate = <Riproduzione>[];

  @override
  Future<List<VoceContinua>> continuaAGuardare() async => [
    if (!nascosta)
      for (final v in visioni)
        if (v.posizioneMs > 0) VoceContinua(titolo: _titolo, visione: v),
  ];
  @override
  Future<void> nascondi({required RifOpera opera}) async => nascosta = true;
  @override
  Future<List<StatoTitolo>> stati() async => segni;
  @override
  Future<void> inviaModifiche() async {}
  @override
  Future<bool> registraAttivita() async => registra_;
  @override
  Future<void> impostaRegistraAttivita({required bool attiva}) async =>
      registra_ = attiva;
  @override
  Future<void> cancellaAttivita({RifOpera? titolo}) async => cancellata = true;
  @override
  Future<int?> registra({required Riproduzione riproduzione}) async {
    await Future<void>.delayed(const Duration(milliseconds: 5));
    salvate.add(riproduzione);
    return 42;
  }

  @override
  Future<void> segnaOpere({
    required List<RifOpera> opere,
    required bool visto,
  }) async => visioni = [
    for (final v in visioni)
      if (!opere.any((o) => o.episodio == v.opera.episodio)) v,
    for (final o in opere) _visione(o.episodio, visto: visto),
  ];
  @override
  Future<List<Visione>> visioniDi({
    required Tipo tipo,
    int? tmdbId,
    String? addonId,
  }) async => visioni;
  @override
  Future<Dettaglio> dettaglio({required Tipo tipo, required int id}) async =>
      const Dettaglio(
        titolo: _titolo,
        generi: [],
        autori: [],
        cast: [],
        stagioni: [Stagione(numero: 1, nome: 'Stagione 1', episodi: 3)],
        imdbId: 'tt7',
        streaming: [],
      );
  @override
  Future<List<Video>> videoDi({required Tipo tipo, required int id}) async =>
      const [];
  @override
  Future<bool> inLista({required Tipo tipo, required int id}) async => false;
  @override
  Future<List<Episodio>> episodi({
    required int serie,
    required int stagione,
  }) async => const [
    Episodio(numero: 1, nome: 'Uno', trama: '', data: '2017-12-01'),
    Episodio(numero: 2, nome: 'Due', trama: '', data: '2017-12-08'),
    Episodio(numero: 3, nome: 'Tre', trama: '', data: '2999-01-01'),
  ];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Stato extends Stato {
  _Stato(super.preferenze, super.motore);
  @override
  final _Studio studio = _Studio();
  @override
  bool get pronto => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<_Stato> apri(
    WidgetTester t,
    Widget pagina, {
    void Function(_Studio)? prima,
  }) async {
    t.view.physicalSize = const Size(1400, 1600);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('studio/finestra'),
      (_) async => null,
    );
    final cartella = Directory.systemTemp.createTempSync('studio-attivita');
    final stato = _Stato(Preferenze(cartella.path), Motore.texture);
    prima?.call(stato.studio);
    await stato.attivitaCambiata();
    await t.pumpWidget(
      Ambito(
        stato: stato,
        child: MaterialApp(home: Scaffold(body: pagina)),
      ),
    );
    await t.pumpAndSettle();
    addTearDown(() {
      stato.dispose();
      cartella.deleteSync(recursive: true);
    });
    return stato;
  }

  StatoTitolo segno({bool visto = false, double? avanzamento, int? rimasti}) =>
      StatoTitolo(
        tipo: Tipo.serie,
        tmdbId: 7,
        addonId: const ['tt7'],
        visto: visto,
        avanzamento: avanzamento,
        rimasti: rimasti,
      );

  testWidgets('i segni compaiono su ogni locandina e si aggiornano', (t) async {
    final stato = await apri(
      t,
      Row(
        children: [
          const SizedBox(width: 140, height: 245, child: Locandina(_titolo)),
          SizedBox(
            width: 140,
            height: 245,
            child: VoceAddonCard(
              VoceFonte(const VoceCanale(id: 'tt7', nome: 'Dark', generi: []), 'A'),
              tipo: 'series',
            ),
          ),
        ],
      ),
      prima: (s) => s.segni = [segno(avanzamento: 0.4, rimasti: 3)],
    );
    expect(find.text('3'), findsNWidgets(2));
    expect(find.byType(LinearProgressIndicator), findsNWidgets(2));
    expect(find.bySemanticsLabel(RegExp('Dark, 3 da vedere')), findsWidgets);
    stato.studio.segni = [segno(visto: true, rimasti: 0)];
    await stato.attivitaCambiata();
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.check), findsNWidgets(2));
    expect(find.text('3'), findsNothing);
  });

  testWidgets('il titolo si vede tutto, anche se è lungo', (t) async {
    final lungo = 'Borat - Studio culturale sull\'America ' * 2 + 'a beneficio';
    await apri(
      t,
      Row(
        children: [
          SizedBox(
            width: Locandina.larghezza,
            height: Locandina.altezza,
            child: Locandina(
              Titolo(
                tipo: Tipo.film,
                tmdbId: 9,
                titolo: lungo,
                titoloOriginale: lungo,
                trama: '',
                anno: 2006,
                voto: 0,
                popolarita: 0,
              ),
            ),
          ),
          SizedBox(
            width: Locandina.larghezza,
            height: Locandina.altezza,
            child: VoceAddonCard(
              VoceFonte(VoceCanale(id: 'tmdb:9', nome: lungo, generi: []), 'A'),
              tipo: 'movie',
            ),
          ),
        ],
      ),
    );
    expect(t.takeException(), isNull);
    expect(find.text(lungo), findsNWidgets(2));
    for (final e in find.text(lungo).evaluate()) {
      final testo = e.renderObject! as RenderParagraph;
      expect(testo.didExceedMaxLines, isFalse);
      expect(testo.size.height, greaterThan(60));
    }
  });

  testWidgets('Continua a guardare: una riga sola, e si può togliere', (
    t,
  ) async {
    final stato = await apri(
      t,
      const RigaContinua(),
      prima: (s) => s.visioni = [_visione(2, posizione: 40)],
    );
    expect(find.text('Continua a guardare'), findsOneWidget);
    expect(find.text('Riprendi · S1 E2 · streaming'), findsOneWidget);
    await t.tap(find.byTooltip('Togli da qui'));
    await t.pumpAndSettle();
    expect(find.text('Continua a guardare'), findsNothing);
    // Ricompare da sola quando si ricomincia.
    stato.studio.nascosta = false;
    await stato.attivitaCambiata();
    await t.pumpAndSettle();
    expect(find.text('Continua a guardare'), findsOneWidget);
  });

  testWidgets('episodi senza file: visto a mano, uno o tutta la stagione', (
    t,
  ) async {
    final stato = await apri(
      t,
      const PaginaDettaglio(_titolo),
      prima: (s) => s.visioni = [_visione(1, posizione: 40)],
    );
    expect(find.text('Riprendi S1 E1 in streaming'), findsOneWidget);
    expect(find.byTooltip('Segna come visto'), findsNWidgets(3));
    await t.tap(find.byTooltip('Segna come visto').first);
    await t.pumpAndSettle();
    expect(find.byTooltip('Segna come non visto'), findsOneWidget);
    expect(find.text('Riprendi S1 E1 in streaming'), findsNothing);
    await t.tap(find.text('Segna la stagione come vista'));
    await t.pumpAndSettle();
    // Il terzo non è ancora uscito.
    expect(
      [
        for (final v in stato.studio.visioni)
          if (v.visto) v.opera.episodio,
      ]..sort(),
      [1, 2],
    );
    expect(find.text('Segna la stagione come non vista'), findsOneWidget);
  });

  testWidgets('pausa e cancellazione dalle impostazioni', (t) async {
    final stato = await apri(t, const SezioneAttivita());
    await t.tap(find.byType(Switch));
    await t.pumpAndSettle();
    expect(stato.studio.registra_, isFalse);
    expect(t.widget<Switch>(find.byType(Switch)).value, isFalse);
    await t.tap(find.text('Cancella'));
    await t.pumpAndSettle();
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(stato.studio.cancellata, isFalse);
    await t.tap(find.text('Cancella'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Cancella'));
    await t.pumpAndSettle();
    expect(stato.studio.cancellata, isTrue);
  });

  test('una riproduzione resta sulla stessa sessione', () async {
    final studio = _Studio();
    final r = Registrazione(studio, opera: _opera(1));
    // Chiesti insieme: il secondo aspetta l'id dato dal primo.
    r.scorre(true);
    await Future.wait([
      r.salva(const Duration(seconds: 15), const Duration(minutes: 40)),
      r.salva(const Duration(seconds: 30), const Duration(minutes: 40)),
    ]);
    r.scorre(false);
    expect([for (final s in studio.salvate) s.sessione], [null, 42]);
    // Un salto in avanti non è tempo guardato.
    expect(studio.salvate.last.guardatiMs, lessThan(5000));
  });
}
