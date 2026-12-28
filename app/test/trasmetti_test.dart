import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/cast.dart';
import 'package:studio/conversione.dart';
import 'package:studio/main.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/trasmetti.dart';
import 'package:studio/src/rust/servizi.dart';
import 'package:studio/src/rust/tv.dart';
import 'package:studio/stato.dart';
import 'package:studio/trasmissione.dart';

/// Annota i comandi, senza una TV.
class _Finta extends Trasmissione {
  _Finta()
    : super(salva: (_, _, _) {}, segnala: (_, _, _, _) {}, sveglio: (_) {});

  final fatti = <String>[];
  bool completa = true;

  @override
  bool get puoTracce => completa;
  @override
  bool get puoVelocita => completa;
  @override
  bool get puoScorrere => completa;
  @override
  bool get puoAdattare => completa && contenuto?.canale == null;
  @override
  Future<void> adatta(Formato f, Qualita q) async =>
      fatti.add('adatta ${f.name} ${q.name}');
  @override
  Duration get posizione => const Duration(seconds: 50);

  void parte({bool diretta = false}) {
    ricevitore = Ricevitore(
      nome: 'Salotto',
      modello: 'Chromecast',
      indirizzo: '127.0.0.1',
      porta: 1,
      locale: InternetAddress.loopbackIPv4,
    );
    contenuto = diretta
        ? Contenuto.canale(
            const Canale(
              id: 1,
              nome: 'Uno',
              nota: '',
              gruppi: [],
              indirizzo: 'http://x',
              preferito: false,
              manuale: false,
            ),
            () => (vpn: false, proxy: null),
          )
        : const Contenuto.indirizzo('http://x', 'Il film');
    durata = Duration(seconds: diretta ? 0 : 100);
    volume = 0.4;
    attiva = true;
    avviso = null;
    notifyListeners();
  }

  void finisce([String? motivo]) {
    attiva = false;
    contenuto = null;
    ricevitore = null;
    avviso = motivo;
    notifyListeners();
  }

  @override
  Future<void> ferma({Fase fase = Fase.pausa}) async => fatti.add('ferma');
  @override
  void pausaORiprendi() => fatti.add('pausa');
  @override
  void vai(Duration a) => fatti.add('vai ${a.inSeconds}');
  @override
  void impostaVolume(double livello) =>
      fatti.add('volume ${(livello * 100).round()}');
  @override
  void alternaMuto() => fatti.add('muto');
  @override
  void impostaVelocita(double v) => fatti.add('velocità $v');
  @override
  void scegliTraccia(TipoTraccia tipo, int? id) =>
      fatti.add('${tipo.name} $id');
}

void main() {
  late _Finta tv;
  late ValueNotifier<bool> nascosto;
  final navigatore = GlobalKey<NavigatorState>();

  setUp(() {
    tv = _Finta();
    nascosto = ValueNotifier(false);
  });

  // Come in main.dart: fuori dal Navigator.
  Future<void> apri(WidgetTester t) => t.pumpWidget(
    MaterialApp(
      navigatorKey: navigatore,
      builder: (_, pagine) => Overlay.wrap(
        child: Stack(
          fit: StackFit.expand,
          children: [
            pagine!,
            PannelloTrasmissione(tv, nascosto: nascosto),
          ],
        ),
      ),
      home: const Scaffold(body: Text('casa')),
    ),
  );

  Future<void> parte(WidgetTester t, {bool diretta = false}) async {
    tv.parte(diretta: diretta);
    await t.pumpAndSettle();
  }

  testWidgets('si apre da solo, si riduce e si riapre', (t) async {
    await apri(t);
    expect(find.byType(Slider), findsNothing);
    await parte(t);
    expect(find.text('Il film'), findsOneWidget);
    expect(find.text('Salotto · Chromecast · In riproduzione'), findsOneWidget);
    await t.tap(find.byIcon(Icons.expand_more));
    await t.pumpAndSettle();
    expect(find.text('Il film'), findsNothing);
    expect(find.text('Salotto'), findsOneWidget);
    expect(tv.fatti, isEmpty);
    // Un aggiornamento della TV non lo riapre, un'altra trasmissione sì.
    tv.letto();
    await t.pumpAndSettle();
    expect(find.text('Il film'), findsNothing);
    await t.tap(find.byIcon(Icons.expand_less));
    await t.pumpAndSettle();
    expect(find.text('Il film'), findsOneWidget);
    await t.tap(find.byIcon(Icons.expand_more));
    tv.finisce();
    await t.pumpAndSettle();
    expect(find.byIcon(Icons.expand_less), findsNothing);
    await parte(t);
    expect(find.text('Il film'), findsOneWidget);
  });

  testWidgets('resta sopra alle altre pagine senza bloccarle', (t) async {
    await apri(t);
    await parte(t);
    var premuto = false;
    navigatore.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: Align(
            alignment: Alignment.topLeft,
            child: TextButton(
              onPressed: () => premuto = true,
              child: const Text('scheda'),
            ),
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('scheda'));
    expect(premuto, isTrue);
    await t.tap(find.byTooltip('Pausa'));
    expect(tv.fatti, ['pausa']);
  });

  testWidgets('ogni comando arriva alla TV', (t) async {
    tv.tracce = [
      (id: 1, tipo: TipoTraccia.audio, nome: 'Italiano'),
      (id: 2, tipo: TipoTraccia.audio, nome: 'Inglese'),
      (id: 3, tipo: TipoTraccia.sottotitoli, nome: 'Forzati'),
    ];
    await apri(t);
    await parte(t);
    await t.tap(find.byTooltip('Indietro di 10 secondi'));
    await t.tap(find.byTooltip('Avanti di 10 secondi'));
    await t.tap(find.byTooltip('Silenzia la TV'));
    expect(tv.fatti, ['vai 40', 'vai 60', 'muto']);
    tv.fatti.clear();

    for (final (menu, voce) in [
      ('Velocità 1×', '1,5×'),
      ('Audio', 'Inglese'),
      ('Sottotitoli', 'Forzati'),
      ('Sottotitoli', 'Nessuno'),
      ('Formato', 'Riempi lo schermo (taglia i bordi)'),
      ('Risoluzione', '1080p'),
    ]) {
      await t.tap(find.text(menu));
      await t.pumpAndSettle();
      await t.tap(find.text(voce));
      await t.pumpAndSettle();
    }
    expect(tv.fatti, [
      'velocità 1.5',
      'audio 2',
      'sottotitoli 3',
      'sottotitoli null',
      'adatta riempi originale',
      'adatta originale fullHd',
    ]);
    await t.tap(find.byTooltip('Interrompi la trasmissione'));
    expect(tv.fatti.last, 'ferma');
  });

  testWidgets('i cursori mandano solo il rilascio', (t) async {
    await apri(t);
    await parte(t);
    for (final nome in ['volume', 'avanzamento']) {
      tv.fatti.clear();
      final cursore = find.byKey(ValueKey(nome));
      final dito = await t.startGesture(t.getCenter(cursore));
      await dito.moveBy(const Offset(30, 0));
      await dito.moveBy(const Offset(30, 0));
      await t.pump();
      final scelto = t.widget<Slider>(cursore).value;
      // Il battito di ogni secondo non riporta indietro il cursore.
      tv.letto();
      await t.pump();
      expect(t.widget<Slider>(cursore).value, scelto);
      expect(tv.fatti, isEmpty);
      await dito.up();
      await t.pumpAndSettle();
      expect(tv.fatti, hasLength(1));
      expect(tv.fatti.single, startsWith(nome == 'volume' ? 'volume' : 'vai'));
    }
  });

  testWidgets('non toglie la tastiera alla pagina', (t) async {
    var premuti = 0;
    await apri(t);
    navigatore.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => CallbackShortcuts(
          bindings: {
            const SingleActivator(LogicalKeyboardKey.f5): () => premuti++,
          },
          child: const Focus(autofocus: true, child: Scaffold()),
        ),
      ),
    );
    await parte(t);
    await t.drag(
      find.byKey(const ValueKey('volume')),
      const Offset(40, 0),
      kind: PointerDeviceKind.mouse,
    );
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    expect(premuti, 1);
    await t.tap(find.text('Velocità 1×'));
    await t.pumpAndSettle();
    await t.tap(find.text('2×'));
    await t.pumpAndSettle();
    await t.sendKeyEvent(LogicalKeyboardKey.f5);
    expect(premuti, 2);
  });

  testWidgets('mostra solo ciò che si può fare', (t) async {
    await apri(t);
    await parte(t, diretta: true);
    expect(find.text('IN DIRETTA'), findsOneWidget);
    expect(find.byKey(const ValueKey('avanzamento')), findsNothing);
    expect(find.byTooltip('Avanti di 10 secondi'), findsNothing);
    expect(find.textContaining('Velocità'), findsNothing);
    tv.completa = false;
    await parte(t);
    expect(find.textContaining('Velocità'), findsNothing);
    expect(find.text('Sottotitoli'), findsNothing);
    expect(find.byKey(const ValueKey('volume')), findsOneWidget);
  });

  testWidgets('mentre adatta non si sceglie altro', (t) async {
    await apri(t);
    tv.adattando = true;
    await parte(t);
    expect(find.textContaining('Adatto il video…'), findsOneWidget);
    await t.tap(find.text('Formato'));
    await t.pumpAndSettle();
    expect(find.text('Originale'), findsNothing);
    tv
      ..adattando = false
      ..erroreAdatta = 'Non va.';
    await parte(t);
    expect(find.text('Non va.'), findsOneWidget);
  });

  testWidgets('dice perché è finita anche se era ridotto', (t) async {
    await apri(t);
    await parte(t);
    await t.tap(find.byIcon(Icons.expand_more));
    await t.pumpAndSettle();
    tv.finisce('Collegamento con la TV perso.');
    await t.pumpAndSettle();
    expect(find.text('Collegamento con la TV perso.'), findsOneWidget);
    await t.tap(find.byTooltip('Chiudi'));
    await t.pumpAndSettle();
    expect(find.text('Collegamento con la TV perso.'), findsNothing);
  });

  testWidgets('si nasconde durante un video e ci sta in finestre piccole', (
    t,
  ) async {
    t.view
      ..physicalSize = const Size(300, 220)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await apri(t);
    nascosto.value = true;
    await parte(t);
    expect(find.text('Il film'), findsNothing);
    nascosto.value = false;
    await t.pumpAndSettle();
    expect(find.text('Il film'), findsOneWidget);
  });

  testWidgets('l’app lo monta e lo nasconde quando si apre un player', (
    t,
  ) async {
    final cartella = Directory.systemTemp.createTempSync('studio-cast');
    final stato = Stato(Preferenze(cartella.path), Motore.texture);
    addTearDown(() {
      stato.dispose();
      cartella.deleteSync(recursive: true);
    });
    await t.pumpWidget(App(stato: stato, opzioni: const Opzioni()));
    expect(find.byType(PannelloTrasmissione), findsOneWidget);
    stato.inVisione++;
    await t.pumpWidget(App(stato: stato, opzioni: const Opzioni()));
    expect(stato.playerAperto.value, isTrue);
    stato.inVisione--;
    await t.pumpWidget(App(stato: stato, opzioni: const Opzioni()));
    expect(stato.playerAperto.value, isFalse);
  });
}
