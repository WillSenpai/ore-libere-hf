import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/cataloghi.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_tv/elementi.dart';
import 'package:studio_tv/pagine/cerca.dart';
import 'package:studio_tv/pagine/griglia.dart';
import 'package:studio_tv/ponte.dart';
import 'package:studio_tv/stato.dart';
import 'package:studio_tv/stream.dart';

class _Voci extends CaricatoreVoci {
  _Voci() : super(tipo: 'movie', addons: () async => const []) {
    voci = [
      VoceFonte(_voce('Alfa', 1972, 'Drama', 6), 'Netflix'),
      VoceFonte(_voce('Beta', 2020, 'Drama', 9), 'Disney+'),
      VoceFonte(_voce('Gamma', 2020, 'Comedy', 7), 'Netflix'),
    ];
    generi = ['Commedia', 'Dramma'];
    piattaforme = ['Disney+', 'Netflix'];
  }

  static VoceCanale _voce(String nome, int anno, String genere, double nota) =>
      VoceCanale(
        id: nome,
        nome: nome,
        anno: anno,
        generi: [genere],
        nota: nota,
      );

  FiltriVoci chiesti = const FiltriVoci();

  @override
  Future<void> carica(FiltriVoci filtri) async => chiesti = filtri;
}

class _Stato extends StatoTv {
  _Stato()
    : super(
        Preferenze(Directory.systemTemp.path),
        Ponte(),
        const Capacita(quattroK: false, av1: false),
      );

  final catalogo = _Voci();

  @override
  CaricatoreVoci voci(String tipo) => catalogo;
}

void main() {
  const ok = LogicalKeyboardKey.select, giu = LogicalKeyboardKey.arrowDown;
  const su = LogicalKeyboardKey.arrowUp, dx = LogicalKeyboardKey.arrowRight;

  Future<void> premi(WidgetTester t, List<LogicalKeyboardKey> tasti) async {
    for (final k in tasti) {
      await t.sendKeyEvent(k);
      await t.pumpAndSettle();
    }
  }

  Future<_Stato> avvia(WidgetTester t, Widget pagina) async {
    t.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1.33;
    addTearDown(t.view.reset);
    final stato = _Stato();
    await t.pumpWidget(
      Ambito(
        stato: stato,
        child: MaterialApp(home: Scaffold(body: pagina)),
      ),
    );
    await t.pumpAndSettle();
    return stato;
  }

  /// Il testo del pulsante selezionato.
  String? attivo() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<Pulsante>()
      ?.testo;
  List<String> titoli(WidgetTester t) => [
    for (final l in t.widgetList<Locandina>(find.byType(Locandina))) l.titolo,
  ];
  Future<void> vaiA(WidgetTester t, String testo) async {
    Focus.of(
      t.element(
        find.descendant(
          of: find.widgetWithText(Pulsante, testo),
          matching: find.text(testo),
        ),
      ),
    ).requestFocus();
    await t.pumpAndSettle();
  }

  testWidgets('i filtri si scelgono, si sommano e si cancellano', (t) async {
    final stato = await avvia(t, const PaginaGriglia('movie'));
    await vaiA(t, 'Genere: tutti');
    await premi(t, [dx]);
    expect(attivo(), 'Anno: tutti');
    await premi(t, [dx]);
    expect(attivo(), 'Piattaforma: tutte');

    await premi(t, [ok, giu, giu, ok]);
    expect(attivo(), 'Piattaforma: Netflix');
    expect(titoli(t), ['Alfa', 'Gamma']);
    expect(stato.catalogo.chiesti.piattaforma, 'Netflix');

    await vaiA(t, 'Ordina: predefinito');
    await premi(t, [ok, giu, giu, giu, giu, ok]);
    expect(attivo(), 'Ordina: Valutazione');
    expect(titoli(t), ['Gamma', 'Alfa']);

    await vaiA(t, 'Cancella filtri');
    await premi(t, [ok]);
    expect(titoli(t), ['Alfa', 'Beta', 'Gamma']);
    expect(attivo(), 'Ordina: predefinito');
    expect(stato.catalogo.chiesti.attivi, isFalse);
  });

  testWidgets('l’elenco si riapre sulla voce scelta, anche se lontana', (
    t,
  ) async {
    await avvia(
      t,
      Builder(
        builder: (context) => Pulsante(
          'Apri',
          autofocus: true,
          onTap: () => scegli(context, 'Anno', [
            for (var a = 2026; a >= 1920; a--) ('$a', '$a'),
          ], scelta: '1921'),
        ),
      ),
    );
    await premi(t, [ok]);
    expect(attivo(), '1921');
    await premi(t, [su]);
    expect(attivo(), '1922');
    await premi(t, [giu, giu]);
    expect(attivo(), '1920');
  });

  testWidgets('la ricerca chiede il testo ad Android', (t) async {
    final chieste = <MethodCall>[];
    const canale = MethodChannel('studio/tv');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(canale, (
      c,
    ) async {
      chieste.add(c);
      return null;
    });
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        canale,
        null,
      ),
    );
    await avvia(t, const PaginaCerca());
    await vaiA(t, 'Cerca un film o una serie');
    await premi(t, [ok]);
    expect(chieste.single.method, 'scrivi');
    expect(find.byType(TextField), findsNothing);
    // Annullata: si resta dov'era.
    expect(attivo(), 'Cerca un film o una serie');
  });
}
