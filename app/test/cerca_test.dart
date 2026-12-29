import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/cerca.dart';
import 'package:studio/src/rust/api.dart';
import 'package:studio/src/rust/frb_generated.dart';
import 'package:studio/src/rust/modelli.dart';
import 'package:studio/src/rust/stremio.dart';
import 'package:studio/stato.dart';

class _Finta implements CoreApi {
  final richieste = <String>[];

  @override
  Future<List<Addon>> crateApiAddonsStremio() async => const [
    Addon(id: 'a', nome: 'A', base: 'http://finto', tipi: ['movie']),
  ];

  @override
  Future<List<CatalogoAddon>> crateApiCataloghiStremio({
    required Addon addon,
    required String tipo,
  }) async => const [CatalogoAddon(id: 'vetrina', nome: 'Vetrina')];

  @override
  Future<List<CatalogoAddon>> crateApiCataloghiRicercaStremio({
    required Addon addon,
    required String tipo,
  }) async => [
    if (addon.id == 'a') const CatalogoAddon(id: 'tutti', nome: 'Tutti'),
  ];

  @override
  Future<List<VoceCanale>> crateApiCanaliStremio({
    required Addon addon,
    required String tipo,
    required String catalogo,
    List<String>? extra,
  }) async {
    final campi = extra?.join('&') ?? '';
    richieste.add('$tipo/$catalogo/$campi');
    if (campi.contains('skip=')) return const [];
    if (campi.contains('search=niente')) return const [];
    return [
      // Il nome non contiene il testo: può averlo trovato per regista.
      if (catalogo == 'tutti') ...const [
        VoceCanale(id: 'tmdb:1', nome: 'Già sopra', generi: []),
        VoceCanale(id: 'tmdb:2', nome: 'Trovato', generi: []),
      ] else
        const VoceCanale(id: 'tt9', nome: 'In vetrina', generi: []),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Studio implements Studio {
  @override
  Future<List<Titolo>> cercaLocale({required String testoCercato}) async =>
      const [];

  @override
  Future<List<Titolo>> cerca({required String testoCercato}) async => const [
    Titolo(
      tipo: Tipo.film,
      tmdbId: 1,
      titolo: 'Da TMDB',
      titoloOriginale: 'Da TMDB',
      trama: '',
      voto: 0,
      popolarita: 0,
    ),
  ];

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Stato extends Stato {
  _Stato(super.preferenze, super.motore);

  @override
  Studio get studio => _Studio();
}

void main() {
  final api = _Finta();
  setUpAll(() => Core.initMock(api: api));

  testWidgets('il testo cercato arriva agli addon', (t) async {
    final cartella = Directory.systemTemp.createTempSync('studio-cerca');
    final stato = _Stato(Preferenze(cartella.path), Motore.texture);
    addTearDown(() {
      stato.dispose();
      cartella.deleteSync(recursive: true);
    });
    await t.pumpWidget(
      Ambito(
        stato: stato,
        child: const MaterialApp(home: Scaffold(body: PaginaCerca())),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('In vetrina'), findsWidgets);

    api.richieste.clear();
    await t.enterText(find.byType(TextField), 'la vita è');
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    // Solo il catalogo con la ricerca, col testo codificato, a più pagine.
    const testo = 'movie/tutti/search=la%20vita%20%C3%A8';
    expect(api.richieste, [testo, '$testo&skip=100', '$testo&skip=200']);
    expect(find.text('Trovato'), findsOneWidget);
    expect(find.text('In vetrina'), findsNothing);
    // Lo stesso titolo non compare due volte.
    expect(find.text('Da TMDB'), findsOneWidget);
    expect(find.text('Già sopra'), findsNothing);

    await t.enterText(find.byType(TextField), 'niente');
    await t.pump(const Duration(milliseconds: 300));
    await t.pumpAndSettle();
    expect(find.text('Trovato'), findsNothing);
  });
}
