import 'dart:io';

import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/anteprima.dart';
import 'package:studio/controllo.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/tv.dart';
import 'package:studio/pagine/tv_categoria.dart';
import 'package:studio/src/rust/api.dart';
import 'package:studio/src/rust/tv.dart';
import 'package:studio/stato.dart';

import 'anteprima_test.dart' show FonteFinta;

class _Core implements Studio {
  final rimossi = <int>[];
  final categorie = <int, String>{};

  @override
  Future<List<Canale>> canali() async => [
    for (final (id, nome, gruppo) in [
      (1, 'Uno', 'Sport'),
      (2, 'Due', 'Sport'),
      (3, 'Tre', 'Film'),
    ])
      if (!rimossi.contains(id))
        Canale(
          id: id,
          nome: nome,
          nota: '',
          gruppi: [categorie[id] ?? gruppo],
          indirizzo: 'https://v.it/$id',
          preferito: false,
          manuale: false,
        ),
  ];

  @override
  Future<void> rimuoviCanale({required int id}) async => rimossi.add(id);

  @override
  Future<void> impostaGruppiCanale({
    required int id,
    required String gruppi,
  }) async => categorie[id] = gruppi;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Stato extends Stato {
  _Stato(this.core)
    : super(
        Preferenze(Directory.systemTemp.createTempSync('studio').path),
        Motore.texture,
      );

  final _Core core;
  Controllo? finto;

  @override
  Controllo get controllo => finto ?? super.controllo;

  final fonte = FonteFinta();

  @override
  Anteprima get anteprima => _anteprima;
  late final _anteprima = Anteprima(
    attiva: () => preferenze.anteprima,
    via: via,
    riuscito: canaleRiuscito,
    crea: () => fonte,
  );

  @override
  Studio get studio => core;
}

void main() {
  Future<_Core> apri(WidgetTester t, {double larghezza = 900}) async {
    t.view.physicalSize = Size(larghezza, 700);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final core = _Core();
    final stato = _Stato(core);
    addTearDown(stato.dispose);
    await t.pumpWidget(
      Ambito(
        stato: stato,
        child: const MaterialApp(home: Scaffold(body: PaginaTv())),
      ),
    );
    await t.pumpAndSettle();
    return core;
  }

  testWidgets('la pagina TV non importa, aggiunge o esporta', (t) async {
    await apri(t);
    for (final testo in ['Importa lista', 'Aggiungi canale', 'Esporta']) {
      expect(find.text(testo), findsNothing);
    }
  });

  testWidgets('seleziona tutti quelli mostrati e li rimuove', (t) async {
    final core = await apri(t);
    await t.tap(find.text('Sport  2'));
    await t.pumpAndSettle();
    await t.tap(find.text('Seleziona'));
    await t.pumpAndSettle();
    await t.tap(find.text('Seleziona tutti'));
    await t.pumpAndSettle();
    expect(find.text('2 selezionati'), findsOneWidget);
    await t.tap(find.text('Rimuovi'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Rimuovi').last);
    await t.pumpAndSettle();
    expect(core.rimossi, [1, 2]);
    expect(find.text('Seleziona'), findsOneWidget);
  });

  testWidgets('cambia la categoria ai soli canali scelti', (t) async {
    final core = await apri(t);
    await t.tap(find.text('Seleziona'));
    await t.pumpAndSettle();
    await t.tap(find.text('Uno').last);
    await t.tap(find.text('Tre').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Cambia categoria'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Cucina');
    await t.tap(find.text('Salva'));
    await t.pumpAndSettle();
    expect(core.categorie, {1: 'Cucina', 3: 'Cucina'});
  });

  Future<void> gestisci(
    WidgetTester t,
    String pulsante,
    String categoria,
  ) async {
    await t.tap(find.text('Categorie'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('$pulsante $categoria'));
    await t.pumpAndSettle();
  }

  testWidgets('rinomina una categoria su tutti i suoi canali', (t) async {
    final core = await apri(t);
    await gestisci(t, 'Rinomina', 'Sport');
    await t.enterText(find.byType(TextField).last, 'Calcio');
    await t.tap(find.text('Salva'));
    await t.pumpAndSettle();
    expect(core.categorie, {1: 'Calcio', 2: 'Calcio'});
    expect(find.text('Calcio  2'), findsOneWidget);
  });

  testWidgets('la rinomina vale anche per i canali arrivati dopo', (t) async {
    final core = await apri(t);
    await gestisci(t, 'Rinomina', 'Sport');
    await t.enterText(find.byType(TextField).last, 'Calcio');
    await t.tap(find.text('Salva'));
    await t.pumpAndSettle();
    // La lista riletta riporta il nome originale.
    core.categorie.clear();
    Ambito.di(t.element(find.byType(PaginaTv))).ridisegna();
    await t.pumpAndSettle();
    expect(find.text('Calcio  2'), findsOneWidget);
    expect(find.text('Sport  2'), findsNothing);
  });

  testWidgets('elimina una categoria senza togliere i canali', (t) async {
    final core = await apri(t);
    await gestisci(t, 'Elimina', 'Film');
    await t.tap(find.widgetWithText(FilledButton, 'Elimina'));
    await t.pumpAndSettle();
    expect(core.rimossi, isEmpty);
    expect(core.categorie, {3: 'Altro'});
    expect(find.text('Tutti  3'), findsOneWidget);
    expect(find.text('Film  1'), findsNothing);
  });

  testWidgets('crea una categoria e ci mette i canali scelti', (t) async {
    final core = await apri(t);
    await t.tap(find.text('Categorie'));
    await t.pumpAndSettle();
    await t.tap(find.text('Nuova categoria'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Calcio');
    await t.tap(find.text('Scegli i canali'));
    await t.pumpAndSettle();
    await t.tap(find.text('Tre').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Metti in Calcio'));
    await t.pumpAndSettle();
    expect(core.categorie, {3: 'Calcio'});
    expect(find.text('Calcio  1'), findsOneWidget);
  });

  testWidgets('mostra a parte i canali che non rispondono', (t) async {
    await apri(t);
    final stato = Ambito.di(t.element(find.byType(PaginaTv)));
    final controllo = Controllo(
      stato.preferenze.cartella,
      prova: (c, {proxy}) async => c.id != 3,
    );
    await t.runAsync(() async => controllo.esegui(await stato.studio.canali()));
    (stato as _Stato).finto = controllo;
    stato.ridisegna();
    await t.pumpAndSettle();
    expect(find.text('Tre'), findsNothing);
    expect(find.text('Film  1'), findsNothing);
    expect(find.text('Tutti  2'), findsOneWidget);
    await t.tap(find.text('Non rispondono  1'));
    await t.pumpAndSettle();
    expect(find.text('Non risponde'), findsOneWidget);
    expect(find.text('Uno'), findsNothing);
    // Il gestore le conta tutte.
    await t.tap(find.text('Categorie'));
    await t.pumpAndSettle();
    expect(find.byTooltip('Rinomina Film'), findsOneWidget);
  });

  testWidgets('la selezione resta cambiando ricerca', (t) async {
    final core = await apri(t);
    await t.tap(find.text('Seleziona'));
    await t.pumpAndSettle();
    for (final nome in ['Uno', 'Tre']) {
      await t.enterText(find.byType(TextField).first, nome);
      await t.pumpAndSettle();
      await t.tap(find.text('Seleziona tutti'));
      await t.pumpAndSettle();
    }
    expect(find.text('2 selezionati'), findsOneWidget);
    await t.tap(find.text('Cambia categoria'));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField).last, 'Cucina');
    await t.tap(find.text('Salva'));
    await t.pumpAndSettle();
    expect(core.categorie, {1: 'Cucina', 3: 'Cucina'});
  });

  testWidgets('le frecce scorrono le categorie', (t) async {
    final core = await apri(t, larghezza: 420);
    core.categorie.addAll({
      1: 'Una categoria dal nome lungo',
      2: 'Un\'altra categoria lunga',
    });
    Ambito.di(t.element(find.byType(PaginaTv))).ridisegna();
    await t.pumpAndSettle();
    final film = find.text('Film  1');
    final prima = t.getTopLeft(film).dx;
    await t.tap(find.byTooltip('Categorie successive'));
    await t.pumpAndSettle();
    expect(t.getTopLeft(film).dx, lessThan(prima));
  });

  testWidgets('una riga per categoria, dalle più cercate', (t) async {
    final core = await apri(t);
    core.categorie.addAll({1: 'Locali', 2: 'Cucina'});
    final stato = Ambito.di(t.element(find.byType(PaginaTv)));
    stato.visto(await core.canali().then((c) => c[1]));
    stato.ridisegna();
    await t.pumpAndSettle();
    final alti = [
      for (final n in ['Visti di recente', 'Film', 'Cucina', 'Locali'])
        t.getTopLeft(find.text(n, skipOffstage: false)).dy,
    ];
    expect(alti, [...alti]..sort());
    expect(alti.toSet().length, 4);
  });

  testWidgets('vedi tutti apre l\'elenco, e Tutti torna alle righe', (t) async {
    await apri(t, larghezza: 1200);
    final fonte = (Ambito.di(t.element(find.byType(PaginaTv))) as _Stato).fonte;
    await t.tap(find.text('Vedi tutti').first);
    await t.pumpAndSettle();
    expect(find.byType(ElencoCanali), findsOneWidget);
    expect(find.text('Tre'), findsNothing);
    // Il primo canale parte da solo.
    await t.pump(Anteprima.sosta);
    expect(fonte.fatti, ['apri 1']);
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.text('Due').first));
    await t.pump();
    await t.pump(Anteprima.sosta);
    expect(fonte.fatti, ['apri 1', 'ferma', 'apri 2']);
    await t.tap(find.byTooltip('Tutti i canali'));
    await t.pump();
    await t.pump();
    expect(find.byType(ElencoCanali), findsNothing);
    expect(fonte.fatti.last, 'ferma');
  });

  testWidgets('in una finestra stretta la categoria resta una griglia', (
    t,
  ) async {
    await apri(t, larghezza: 700);
    await t.tap(find.text('Sport  2'));
    await t.pumpAndSettle();
    expect(find.byType(ElencoCanali), findsNothing);
    expect(find.byType(RiquadroCanale), findsNWidgets(2));
  });

  testWidgets('l\'anteprima parte fermandosi su un riquadro', (t) async {
    await apri(t);
    final fonte = (Ambito.di(t.element(find.byType(PaginaTv))) as _Stato).fonte;
    final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    addTearDown(mouse.removePointer);
    await mouse.moveTo(t.getCenter(find.byType(RiquadroCanale).first));
    await t.pump();
    await t.pump(Anteprima.sosta);
    expect(fonte.fatti, ['apri 1']);
    Future<void> davanti(bool si) =>
        t.binding.defaultBinaryMessenger.handlePlatformMessage(
          'studio/finestra',
          const StandardMethodCodec().encodeMethodCall(
            MethodCall('inPrimoPiano', si),
          ),
          (_) {},
        );
    // Passando a un'altra app si ferma, e riprende al ritorno.
    await davanti(false);
    await t.pump(Anteprima.sosta);
    expect(fonte.fatti, ['apri 1', 'ferma']);
    await davanti(true);
    await t.pump(Anteprima.sosta);
    expect(fonte.fatti, ['apri 1', 'ferma', 'apri 1']);
    await mouse.moveTo(Offset.zero);
    await t.pump();
    await t.pump();
    expect(fonte.fatti.last, 'ferma');
  });
}
