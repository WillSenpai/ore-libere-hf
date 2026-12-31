// I filtri dei cataloghi: i nomi dei generi, il filtro locale e la ricerca
// di tutti i titoli negli addon.
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/cataloghi.dart';
import 'package:studio/genre.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/cerca.dart';
import 'package:studio/pagine/film.dart';
import 'package:studio/pagine/home.dart';
import 'package:studio/pagine/scoperta.dart';
import 'package:studio/src/rust/api.dart';
import 'package:studio/src/rust/frb_generated.dart';
import 'package:studio/src/rust/modelli.dart';
import 'package:studio/src/rust/stremio.dart';
import 'package:studio/src/rust/tv.dart';
import 'package:studio/stato.dart';
import 'package:studio_comune/titolo_voce.dart';

final _oggi = DateTime.now().year;

VoceCanale voce(
  String id, {
  String? nome,
  List<String> generi = const [],
  int? anno,
  double? nota,
}) => VoceCanale(
  id: id,
  nome: nome ?? 'Film $id',
  generi: generi,
  anno: anno,
  nota: nota,
);

/// Un catalogo finto: le voci, i generi che dichiara e la sua pagina.
class _Catalogo {
  _Catalogo(
    this.voci, {
    this.generi = const [],
    this.pagina = 100,
    this.scarta = 0,
    this.ignoraSkip = false,
  });

  final List<VoceCanale> voci;
  final List<String> generi;
  final int pagina;

  /// Voci tolte da ogni pagina dopo averle contate.
  final int scarta;
  final bool ignoraSkip;
}

class _Finta implements CoreApi {
  Map<String, _Catalogo> cataloghi = {};
  final richieste = <String>[];
  String? rotta;

  @override
  Future<List<Addon>> crateApiAddonsStremio() async => const [
    Addon(id: 'a', nome: 'A', base: 'http://a', tipi: ['movie', 'series']),
  ];

  @override
  Future<List<CatalogoAddon>> crateApiCataloghiStremio({
    required Addon addon,
    required String tipo,
  }) async => [
    if (addon.id == 'a')
      for (final MapEntry(:key, :value) in cataloghi.entries)
        CatalogoAddon(id: key, nome: key, generi: value.generi),
  ];

  @override
  Future<List<VoceCanale>> crateApiCanaliStremio({
    required Addon addon,
    required String tipo,
    required String catalogo,
    List<String>? extra,
  }) async {
    final richiesta = '$catalogo?${(extra ?? const []).join('&')}';
    richieste.add(richiesta);
    if (richiesta == rotta) throw 'pagina rotta';
    final c = cataloghi[catalogo]!;
    final campi = Uri.splitQueryString((extra ?? const []).join('&'));
    final genere = campi['genre'];
    final skip = c.ignoraSkip ? 0 : int.parse(campi['skip'] ?? '0');
    final tutte = [
      for (final v in c.voci)
        if (genere == null || v.generi.contains(genere)) v,
    ];
    final fine = min(skip + c.pagina, tutte.length);
    if (skip >= fine) return const [];
    return tutte.sublist(skip, max(skip, fine - c.scarta));
  }

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

/// Un catalogo principale vuoto o quasi: qui contano solo gli addon.
class _Studio implements Studio {
  final richieste = <String>[];

  @override
  Future<List<CatalogoAddon>> cataloghiTmdb({required Tipo tipo}) async => [
    for (final (id, nome) in [('tutti', 'Tutti i titoli'), ('hbo', 'HBO Max')])
      CatalogoAddon(id: id, nome: nome, generi: const ['Azione', 'Dramma']),
  ];

  @override
  Future<List<VoceCanale>> vociTmdb({
    required Tipo tipo,
    required String catalogo,
    String? genere,
    int? anno,
    required int salta,
  }) async {
    richieste.add('$catalogo|${genere ?? ''}|${anno ?? ''}|$salta');
    return [
      for (var i = salta; i < min(salta + 100, 450); i++)
        voce('tmdb:$i', nome: 'Film $i', generi: ['Azione'], anno: anno ?? 2000),
    ];
  }

  @override
  Future<List<VoceContinua>> continuaAGuardare() async => const [];
  @override
  Future<List<Canale>> canali() async => const [
    Canale(
      id: 1,
      nome: 'Rai Uno',
      gruppi: [],
      nota: '',
      indirizzo: 'http://h/1',
      preferito: true,
      manuale: false,
    ),
  ];
  @override
  Future<List<Titolo>> lista() async => const [];
  @override
  Future<List<Riga>> home() async => const [];
  @override
  Future<List<Titolo>> cercaLocale({required String testoCercato}) async =>
      const [];
  @override
  Future<List<Titolo>> cerca({required String testoCercato}) async => const [];
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

class _Stato extends Stato {
  _Stato(super.preferenze, super.motore);
  @override
  final Studio studio = _Studio();

  /// Da vero mostra anche il catalogo integrato.
  @override
  bool pronto = false;
}

void main() {
  final api = _Finta();
  setUpAll(() => Core.initMock(api: api));
  setUp(() {
    api
      ..cataloghi = {}
      ..rotta = null
      ..richieste.clear();
  });

  group('generi', () {
    test('scritture diverse, un solo nome', () {
      for (final g in [
        'Sci-Fi',
        'sci-fi',
        'Science Fiction',
        'science-fiction',
        'Fantascienza',
      ]) {
        expect(generiCanonici(g), {'Fantascienza'}, reason: g);
      }
      expect(generiCanonici('azione'), generiCanonici('Action'));
    });

    test("un'etichetta doppia vale due generi", () {
      expect(generiCanonici('Action & Adventure'), {'Azione', 'Avventura'});
      expect(generiCanonici('Sci-Fi & Fantasy'), {'Fantascienza', 'Fantasy'});
    });

    test('sconosciuti e vuoti', () {
      expect(generiCanonici('noir'), {'Noir'});
      expect(generiCanonici(' '), isEmpty);
    });
  });

  group('filtro locale', () {
    final voci = [
      VoceFonte(voce('1', generi: ['Action'], anno: 2020, nota: 5), 'Netflix'),
      VoceFonte(
        voce('2', generi: ['Azione', 'Drama'], anno: 2021, nota: 9),
        'Now',
      ),
      VoceFonte(voce('3', generi: ['Horror'], anno: 2020), 'Netflix'),
    ];
    List<String> id(FiltriVoci f) => [
      for (final v in filtraVoci(voci, f)) v.voce.id,
    ];

    test('da soli e combinati', () {
      expect(id(const FiltriVoci()), ['1', '2', '3']);
      expect(id(const FiltriVoci(genere: 'Azione')), ['1', '2']);
      expect(id(const FiltriVoci(anno: '2020')), ['1', '3']);
      expect(id(const FiltriVoci(piattaforma: 'Now')), ['2']);
      expect(id(const FiltriVoci(genere: 'Azione', anno: '2020')), ['1']);
      expect(id(const FiltriVoci(ordinamento: 'valutazione')), ['2', '1', '3']);
    });

    test('un titolo su due piattaforme risponde a entrambe', () {
      final unita = VoceFonte(
        voce('1'),
        'Netflix',
      ).unita(voce('1', generi: ['Horror'], anno: 1999), 'HBO Max');
      for (final p in ['Netflix', 'HBO Max']) {
        expect(filtraVoci([unita], FiltriVoci(piattaforma: p)), hasLength(1));
      }
      // I dati che mancavano arrivano dall'altra copia.
      expect(unita.voce.anno, 1999);
      expect(unita.voce.generi, ['Horror']);
    });
  });

  group('tutti i titoli del catalogo', () {
    Future<CaricatoreVoci> carica(FiltriVoci filtri) async {
      final c = CaricatoreVoci(
        tipo: 'movie',
        addons: api.crateApiAddonsStremio,
      );
      addTearDown(c.dispose);
      await c.carica(filtri);
      return c;
    }

    List<VoceCanale> film(int n, {String genere = 'Azione', String da = 'f'}) =>
        [
          for (var i = 0; i < n; i++)
            voce('$da$i', generi: [genere], anno: 2000 + i % 20),
        ];

    test('senza filtri solo le prime pagine', () async {
      api.cataloghi = {'Netflix': _Catalogo(film(1000))};
      final c = await carica(const FiltriVoci());
      expect(c.voci, hasLength(300));
      expect(c.inCorso, isFalse);
    });

    test('con un genere si arriva in fondo, anche con pagine corte', () async {
      for (final (pagina, scarta) in [(100, 0), (50, 0), (20, 0), (50, 1)]) {
        api.cataloghi = {
          'Netflix': _Catalogo(
            film(1230),
            generi: ['Azione'],
            pagina: pagina,
            scarta: scarta,
          ),
        };
        final c = await carica(const FiltriVoci(genere: 'Azione'));
        final pagine = (1230 / pagina).ceil();
        expect(c.voci, hasLength(1230 - pagine * scarta), reason: '$pagina');
        expect(c.errore, isNull);
      }
    });

    test('il genere si chiede come lo scrive il catalogo', () async {
      api.cataloghi = {
        'Netflix': _Catalogo(
          film(150, genere: 'Science Fiction', da: 'n'),
          generi: ['Science Fiction'],
        ),
        'Now': _Catalogo(
          film(150, genere: 'Sci-Fi & Fantasy', da: 'w'),
          generi: ['Sci-Fi & Fantasy'],
        ),
      };
      final c = await carica(const FiltriVoci(genere: 'Fantascienza'));
      expect(api.richieste, contains('Netflix?genre=Science%20Fiction'));
      expect(api.richieste, contains('Now?genre=Sci-Fi%20%26%20Fantasy'));
      expect(
        filtraVoci(c.voci, const FiltriVoci(genere: 'Fantascienza')),
        hasLength(300),
      );
      expect(c.generi, ['Fantascienza', 'Fantasy']);
    });

    test('se il catalogo non sa filtrare si scorre tutto', () async {
      api.cataloghi = {
        'Netflix': _Catalogo([
          ...film(900),
          ...film(3, genere: 'Horror', da: 'h'),
        ]),
      };
      final c = await carica(const FiltriVoci(genere: 'Horror'));
      expect(
        filtraVoci(c.voci, const FiltriVoci(genere: 'Horror')),
        hasLength(3),
      );
    });

    test("anno e ordinamento guardano l'intero catalogo", () async {
      api.cataloghi = {'Netflix': _Catalogo(film(1000))};
      final c = await carica(const FiltriVoci(anno: '2005'));
      expect(filtraVoci(c.voci, const FiltriVoci(anno: '2005')), hasLength(50));
      expect(
        (await carica(const FiltriVoci(ordinamento: 'titolo'))).voci,
        hasLength(1000),
      );
    });

    test('per una piattaforma si scorre solo il suo catalogo', () async {
      api.cataloghi = {
        'Netflix': _Catalogo(film(500)),
        'Now': _Catalogo(film(500)),
      };
      final c = await carica(const FiltriVoci(piattaforma: 'Now'));
      expect(c.voci, hasLength(500));
      expect(api.richieste.where((r) => r.startsWith('Netflix')), isEmpty);
    });

    test('un addon che ignora lo skip non fa girare a vuoto', () async {
      api.cataloghi = {'Netflix': _Catalogo(film(100), ignoraSkip: true)};
      final c = await carica(const FiltriVoci(anno: '2005'));
      expect(c.voci, hasLength(100));
      expect(api.richieste.length, lessThanOrEqualTo(5));
    });

    test('una pagina rotta si segnala e non ferma le altre', () async {
      api
        ..cataloghi = {'Netflix': _Catalogo(film(1000))}
        ..rotta = 'Netflix?skip=300';
      final c = await carica(const FiltriVoci(anno: '2005'));
      expect(c.voci, hasLength(900));
      expect(c.errore, 'pagina rotta');
      // Riprovando arriva anche quella che mancava.
      api.rotta = null;
      await c.carica(const FiltriVoci(anno: '2005'));
      expect(c.voci, hasLength(1000));
      expect(c.errore, isNull);
    });

    test('un filtro nuovo ferma la ricerca precedente', () async {
      api.cataloghi = {'Netflix': _Catalogo(film(5000))};
      final c = CaricatoreVoci(
        tipo: 'movie',
        addons: api.crateApiAddonsStremio,
      );
      addTearDown(c.dispose);
      final prima = c.carica(const FiltriVoci(anno: '2005'));
      await c.carica(const FiltriVoci());
      await prima;
      expect(api.richieste.length, lessThan(12));
      expect(c.inCorso, isFalse);
    });
  });

  group('catalogo integrato', () {
    late _Studio studio;
    Future<CaricatoreVoci> carica(FiltriVoci filtri) async {
      studio = _Studio();
      final c = CaricatoreVoci(
        tipo: 'movie',
        addons: api.crateApiAddonsStremio,
        studio: () => studio,
      );
      addTearDown(c.dispose);
      await c.carica(filtri);
      return c;
    }

    test('le piattaforme si leggono solo se scelte', () async {
      final c = await carica(const FiltriVoci());
      expect(c.voci, hasLength(300));
      expect(c.piattaforme, ['HBO Max']);
      expect(studio.richieste, everyElement(startsWith('tutti|')));
      studio.richieste.clear();
      const hbo = FiltriVoci(piattaforma: 'HBO Max');
      await c.carica(hbo);
      expect(studio.richieste, everyElement(startsWith('hbo|')));
      expect(filtraVoci(c.voci, hbo), hasLength(450));
    });

    test('genere e anno li filtra TMDB, anche dopo aver scorso tutto', () async {
      final c = await carica(const FiltriVoci(ordinamento: 'titolo'));
      expect(c.voci, hasLength(450));
      studio.richieste.clear();
      await c.carica(const FiltriVoci(genere: 'Azione', anno: '1999'));
      expect(studio.richieste, contains('tutti|Azione|1999|0'));
      studio.richieste.clear();
      await c.carica(const FiltriVoci(genere: 'Noir'));
      expect(studio.richieste, isEmpty);
    });

    test('id diversi dello stesso film fanno una voce sola', () async {
      api.cataloghi = {
        'Netflix': _Catalogo([
          voce('tt1', nome: 'FILM 1!', anno: 2000),
          voce('tt2', nome: 'Film 2', anno: 1950),
          voce('tt3', nome: 'Omonimo', anno: 2000),
          voce('tt4', nome: 'Omonimo', anno: 2000),
        ]),
      };
      final c = await carica(const FiltriVoci());
      expect(c.voci, hasLength(303));
      final uno = c.voci.firstWhere((v) => v.voce.id == 'tmdb:1');
      expect(uno.fonti, contains('Netflix'));
    });
  });

  test("con l'id di TMDB la scheda si apre senza cercare il nome", () async {
    final t = await titoloDiVoce(
      (_) => throw 'non serve',
      cartella: '',
      tipo: 'series',
      voce: voce('tmdb:42', nome: 'Dune'),
    );
    expect((t!.tipo, t.tmdbId, t.titolo), (Tipo.serie, 42, 'Dune'));
  });

  group('pagina', () {
    late Directory cartella;
    late Stato stato;
    setUp(() {
      cartella = Directory.systemTemp.createTempSync('studio-filtri');
      stato = _Stato(Preferenze(cartella.path), Motore.texture);
      api.cataloghi = {
        'Netflix': _Catalogo(
          [
            voce('x', generi: ['Horror'], anno: _oggi),
            voce('y', generi: ['Azione'], anno: _oggi),
            voce('z', generi: ['Azione'], anno: _oggi - 1),
          ],
          generi: ['Azione', 'Horror', 'Western'],
        ),
      };
    });
    tearDown(() {
      stato.dispose();
      cartella.deleteSync(recursive: true);
    });

    Future<void> apri(
      WidgetTester t, [
      Widget pagina = const PaginaFilm(),
    ]) async {
      await t.pumpWidget(
        Ambito(
          stato: stato,
          child: MaterialApp(home: Scaffold(body: pagina)),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> scegli(WidgetTester t, int menu, String valore) async {
      await t.tap(find.byType(DropdownButton<String>).at(menu));
      await t.pumpAndSettle();
      final voce = find.text(valore).last;
      await t.ensureVisible(voce);
      await t.tap(voce);
      await t.pumpAndSettle();
    }

    testWidgets('i filtri restano scelti e si combinano', (t) async {
      await apri(t);
      await scegli(t, 1, '$_oggi');
      expect(find.text('2 titoli'), findsOneWidget);
      await scegli(t, 0, 'Azione');
      // La scelta dell'anno non si perde quando si aggiunge il genere.
      expect(find.text('1 titolo'), findsOneWidget);
      expect(find.text('Film y'), findsOneWidget);
      expect(find.text('Film x'), findsNothing);
      expect(find.byTooltip('Cancella il filtro “Genere”'), findsOneWidget);
      expect(find.byTooltip('Cancella il filtro “Anno”'), findsOneWidget);

      await t.tap(find.text('Cancella tutti'));
      await t.pumpAndSettle();
      expect(find.byType(VoceAddonCard), findsNWidgets(3));
    });

    testWidgets('senza addon basta il catalogo integrato', (t) async {
      api.cataloghi = {};
      (stato as _Stato).pronto = true;
      await apri(t);
      expect(find.text('Film 0'), findsOneWidget);
      await scegli(t, 2, 'HBO Max');
      expect(find.text('450 titoli'), findsOneWidget);
    });

    testWidgets('senza risultati i filtri restano a portata', (t) async {
      await apri(t);
      await scegli(t, 0, 'Western');
      expect(find.text('Nessun titolo con questi filtri.'), findsOneWidget);
      await t.tap(find.byTooltip('Cancella il filtro “Genere”'));
      await t.pumpAndSettle();
      expect(find.byType(VoceAddonCard), findsNWidgets(3));
    });

    testWidgets('in Home e Cerca film e serie si filtrano da soli', (t) async {
      t.view.physicalSize = const Size(1200, 2400);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      for (final pagina in const [PaginaHome(), PaginaCerca()]) {
        await apri(t, pagina);
        expect(find.byType(VoceAddonCard), findsNWidgets(6));
        await scegli(t, 0, 'Horror');
        // Uno dei film, e tutte e tre le serie.
        expect(find.byType(VoceAddonCard), findsNWidgets(4));
        await scegli(t, 0, 'Western');
        expect(find.text('Nessun titolo con questi filtri.'), findsOneWidget);
        expect(find.byType(VoceAddonCard), findsNWidgets(3));
      }
    });

    testWidgets('cercando un testo i filtri degli addon restano', (t) async {
      await apri(t, const PaginaCerca());
      await scegli(t, 0, 'Horror');
      await t.enterText(find.byType(TextField), 'niente');
      await t.pump(const Duration(milliseconds: 300));
      await t.pumpAndSettle();
      expect(find.text('Nessun risultato.'), findsOneWidget);
      await t.drag(find.byType(CustomScrollView), const Offset(0, -200));
      await t.pumpAndSettle();
      expect(find.byTooltip('Cancella il filtro “Genere”'), findsOneWidget);
    });
  });
}
