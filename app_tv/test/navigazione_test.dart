import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio_tv/elementi.dart';
import 'package:studio_tv/pagine/principale.dart';
import 'package:studio_tv/ponte.dart';
import 'package:studio_tv/stato.dart';
import 'package:studio_tv/stream.dart';

/// Righe di locandine come nella Home; ognuna apre una pagina.
class _Righe extends StatelessWidget {
  const _Righe({super.key});

  @override
  Widget build(BuildContext context) => ListView.builder(
    itemCount: 8,
    itemBuilder: (_, r) => RigaTv(
      nome: 'Riga $r',
      numero: 20,
      elemento: (i) => Locandina(
        titolo: '$r-$i',
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              body: Pulsante('Dentro', autofocus: true, onTap: () {}),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  /// Il titolo della locandina selezionata, o null se la selezione è altrove.
  String? attiva() => FocusManager.instance.primaryFocus?.context
      ?.findAncestorWidgetOfExactType<Locandina>()
      ?.titolo;
  String? menu() => FocusManager.instance.primaryFocus?.debugLabel;

  Future<void> avvia(WidgetTester t) async {
    t.view
      ..physicalSize = const Size(1280, 720)
      ..devicePixelRatio = 1.33;
    addTearDown(t.view.reset);
    await t.pumpWidget(
      Ambito(
        stato: StatoTv(
          Preferenze(Directory.systemTemp.path),
          Ponte(),
          const Capacita(quattroK: false, av1: false),
        ),
        child: const MaterialApp(
          home: Principale(
            pagine: [
              (Icons.home, 'Home', _Righe()),
              (Icons.search, 'Cerca', Center(child: Text('vuota'))),
              (Icons.tv, 'Altro', _Righe(key: Key('altro'))),
            ],
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> premi(WidgetTester t, List<LogicalKeyboardKey> tasti) async {
    for (final k in tasti) {
      await t.sendKeyEvent(k);
      await t.pumpAndSettle();
    }
  }

  const su = LogicalKeyboardKey.arrowUp, giu = LogicalKeyboardKey.arrowDown;
  const sx = LogicalKeyboardKey.arrowLeft, dx = LogicalKeyboardKey.arrowRight;
  const ok = LogicalKeyboardKey.select;

  testWidgets('dal menu al contenuto e ritorno, allo stesso posto', (t) async {
    await avvia(t);
    expect(menu(), 'Home');
    await premi(t, [dx]);
    expect(attiva(), '0-0');
    await premi(t, [dx, dx, giu]);
    final prima = attiva();
    expect(prima, startsWith('1-'));
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(menu(), 'Home');
    await premi(t, [dx]);
    expect(attiva(), prima);
  });

  testWidgets('a sinistra della prima locandina c’è il menu', (t) async {
    await avvia(t);
    await premi(t, [dx, giu, sx]);
    expect(menu(), 'Home');
  });

  testWidgets('Indietro da una pagina torna alla locandina di prima', (
    t,
  ) async {
    await avvia(t);
    await premi(t, [dx, giu, giu, giu, dx, dx, dx]);
    final prima = attiva();
    expect(prima, startsWith('3-'));
    await premi(t, [ok]);
    expect(find.text('Dentro'), findsOneWidget);
    await t.binding.handlePopRoute();
    await t.pumpAndSettle();
    expect(attiva(), prima);
  });

  testWidgets('una pagina vuota non blocca il telecomando', (t) async {
    await avvia(t);
    await premi(t, [giu, ok, dx]);
    await premi(t, [sx]);
    expect(menu(), 'Cerca');
    await premi(t, [giu, ok, dx]);
    expect(attiva(), isNotNull);
  });

  testWidgets('la selezione resta sempre sullo schermo', (t) async {
    await avvia(t);
    await premi(t, [dx]);
    for (final k in [giu, giu, giu, dx, dx, dx, dx, dx, dx, giu, giu, su]) {
      await premi(t, [k]);
      final r = FocusManager.instance.primaryFocus!.rect;
      final schermo = t.view.physicalSize / t.view.devicePixelRatio;
      expect((Offset.zero & schermo).contains(r.center), isTrue);
      expect(attiva(), isNotNull);
    }
  });
}
