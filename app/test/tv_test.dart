import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/tv.dart';
import 'package:studio/src/rust/api.dart';
import 'package:studio/src/rust/tv.dart';
import 'package:studio/stato.dart';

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
  _Stato(this.core) : super(Preferenze('non-usata'), Motore.texture);

  final _Core core;

  @override
  Studio get studio => core;
}

void main() {
  Future<_Core> apri(WidgetTester t) async {
    t.view.physicalSize = const Size(900, 700);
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
}
