import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_tv/pagine/stream.dart';
import 'package:studio_tv/ponte.dart';
import 'package:studio_tv/stato.dart';
import 'package:studio_tv/stream.dart';

class _Stato extends StatoTv {
  _Stato(this.esiti)
    : super(
        Preferenze(Directory.systemTemp.path),
        Ponte(),
        const Capacita(quattroK: false, av1: false),
      );

  /// Che cosa succede aprendo ogni sorgente: un esito o un errore.
  final Map<String, Object> esiti;
  final aperte = <String>[];

  @override
  Future<List<SorgenteStream>> stream(RifOpera o) async => [
    for (final n in esiti.keys)
      SorgenteStream(
        addon: 'A',
        nome: n,
        url: 'https://h/$n',
        notWebReady: false,
      ),
  ];

  @override
  Future<String> guarda(
    RifOpera opera,
    SorgenteStream s, {
    bool Function()? ancora,
  }) async {
    aperte.add(s.nome!);
    await Future<void>.delayed(const Duration(milliseconds: 50));
    final e = esiti[s.nome]!;
    if (e is String && !e.startsWith('!')) return e;
    throw e;
  }
}

void main() {
  const opera = RifOpera(
    tipo: Tipo.film,
    addonId: 'tt1',
    episodioId: 'tt1',
    stagione: 0,
    episodio: 0,
    titolo: 'Prova',
  );

  Future<_Stato> apri(
    WidgetTester t,
    Map<String, Object> esiti, {
    int giu = 0,
  }) async {
    final stato = _Stato(esiti);
    await t.pumpWidget(
      Ambito(
        stato: stato,
        child: const MaterialApp(home: PaginaStream(opera)),
      ),
    );
    await t.pumpAndSettle();
    for (var i = 0; i < giu; i++) {
      await t.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await t.pumpAndSettle();
    }
    await t.sendKeyEvent(LogicalKeyboardKey.select);
    await t.pumpAndSettle();
    return stato;
  }

  testWidgets('se una sorgente è rotta passa da sola a quella buona', (
    t,
  ) async {
    final s = await apri(t, {'a': '!500', 'b': '!500', 'c': 'chiuso', 'd': ''});
    expect(s.aperte, ['a', 'b', 'c']);
    expect(find.byType(CircularProgressIndicator), findsNothing);
  });

  testWidgets('dopo l’ultima prova anche quelle prima, una volta sola', (
    t,
  ) async {
    final s = await apri(t, {'a': '!1', 'b': '!2', 'c': '!3'}, giu: 1);
    expect(s.aperte, ['b', 'c', 'a']);
    expect(find.textContaining('Nessuna sorgente funziona'), findsOneWidget);
  });

  testWidgets('se cade la rete si ferma', (t) async {
    final s = await apri(t, {'a': const VideoInterrotto(), 'b': 'chiuso'});
    expect(s.aperte, ['a']);
    expect(find.textContaining('il punto è salvato'), findsOneWidget);
  });
}
