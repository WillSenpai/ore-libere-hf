import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:studio/opzioni.dart';
import 'package:studio/pagine/addon.dart';
import 'package:studio/pagine/film.dart';
import 'package:studio/pagine/serie_tv.dart';
import 'package:studio/src/rust/frb_generated.dart';
import 'package:studio/src/rust/stremio.dart';
import 'package:studio/stato.dart';
import 'package:studio/torrent.dart';

Addon _addon(String id, List<String> tipi) =>
    Addon(id: id, nome: 'Addon $id', base: 'http://finto', tipi: tipi);

class _TorrentFinto extends Torrent {
  _TorrentFinto() : super(cartella: '.', proxy: () => null);
  bool acceso = false;
  final aperti = <String>[];

  @override
  bool get pronto => acceso;

  @override
  Future<String> apri(String magnet) async {
    aperti.add(magnet);
    throw 'motivo del torrent';
  }
}

class _StatoFinto extends Stato {
  _StatoFinto(super.preferenze, super.motore);

  final _finto = _TorrentFinto();

  @override
  _TorrentFinto get torrent => _finto;
}

class _Finta implements CoreApi {
  List<Addon> addons = [];
  bool rotto = false;
  List<SorgenteStream> flussi = [];
  Completer<List<VoceCanale>>? lento;
  final richieste = <String>[];

  /// I generi che le voci finte dichiarano: servono ai test del filtro
  /// per genere, perche il menu compare solo se ci sono generi.
  List<String> generi = const [];

  @override
  Future<List<Addon>> crateApiAddonsStremio() async => addons;

  @override
  Future<List<CatalogoAddon>> crateApiCataloghiStremio({
    required Addon addon,
    required String tipo,
  }) async => [
    CatalogoAddon(id: 'top', nome: 'Popolari', generi: generi),
    CatalogoAddon(id: 'nuovi', nome: 'Novità', generi: generi),
  ];

  @override
  Future<List<VoceCanale>> crateApiCanaliStremio({
    required Addon addon,
    required String tipo,
    required String catalogo,
    List<String>? extra,
  }) async {
    richieste.add(
      '$tipo/$catalogo/${addon.id}'
      '${extra == null || extra.isEmpty ? '' : '?${extra.join('&')}'}',
    );
    if (rotto) throw 'addon spento';
    if (catalogo == 'top' && lento != null) return lento!.future;
    return [
      VoceCanale(
        id: 'tt1',
        nome: 'Titolo $catalogo ${addon.id}',
        generi: generi,
      ),
    ];
  }

  @override
  Future<List<EpisodioAddon>> crateApiEpisodiStremio({
    required Addon addon,
    required String id,
  }) async => const [
    EpisodioAddon(id: 'tt1:1:1', titolo: 'Primo', stagione: 1, numero: 1),
    EpisodioAddon(id: 'tt1:2:3', titolo: 'Terzo', stagione: 2, numero: 3),
  ];

  @override
  Future<List<SorgenteStream>> crateApiFlussiStremio({
    required Addon addon,
    required String tipo,
    required String id,
  }) async {
    richieste.add('$tipo/$id');
    return flussi;
  }

  @override
  Future<Addon> crateApiLeggiAddonStremio({required String indirizzo}) async =>
      indirizzo.startsWith('http')
      ? Addon(
          id: indirizzo,
          nome: 'Liberi',
          base: indirizzo,
          tipi: const ['movie'],
        )
      : throw 'indirizzo non valido';

  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final api = _Finta();
  setUpAll(() => Core.initMock(api: api));
  late Directory cartella;
  late Stato stato;
  setUp(() {
    cartella = Directory.systemTemp.createTempSync('studio-addon');
    stato = Stato(Preferenze(cartella.path), Motore.texture);
    api
      ..addons = [
        _addon('a', ['movie', 'series']),
      ]
      ..rotto = false
      ..lento = null
      ..flussi = []
      ..generi = const []
      ..richieste.clear();
  });

  tearDown(() {
    stato.dispose();
    cartella.deleteSync(recursive: true);
  });

  Widget app(Widget pagina) => Ambito(
    stato: stato,
    child: MaterialApp(home: Scaffold(body: pagina)),
  );

  Future<void> apri(WidgetTester t, Widget pagina) async {
    await t.pumpWidget(app(pagina));
    await t.pumpAndSettle();
  }

  testWidgets('un errore si vede, e si può riprovare', (t) async {
    api.rotto = true;
    await apri(t, const PaginaFilm());
    expect(find.textContaining('addon spento'), findsOneWidget);
    api.rotto = false;
    await t.tap(find.text('Riprova'));
    await t.pumpAndSettle();
    expect(find.text('Titolo top a'), findsOneWidget);
  });

  test('il vecchio Studio Catalogo salvato si ignora', () {
    stato.preferenze.addon = [
      for (final base in [
        'http://127.0.0.1:7979',
        'http://localhost:7979',
        'http://127.0.0.1:79790',
        'https://sito.it',
      ])
        Addon(id: base, nome: 'x', base: base, tipi: const ['movie']),
    ];
    expect(
      [for (final a in stato.preferenze.addon) a.base],
      ['http://127.0.0.1:79790', 'https://sito.it'],
    );
  });

  testWidgets('tutti i cataloghi si caricano insieme', (t) async {
    final lento = api.lento = Completer();
    await t.pumpWidget(app(const PaginaFilm()));
    await t.pump();
    await t.pump();
    // Finche un catalogo e lento la griglia aspetta: niente mezze liste.
    expect(find.byType(CircularProgressIndicator), findsWidgets);
    expect(find.text('Titolo top a'), findsNothing);
    lento.complete(const [VoceCanale(id: 'x', nome: 'Vecchio', generi: [])]);
    await t.pumpAndSettle();
    // Il catalogo lento ('top') consegna finalmente 'Vecchio'; il catalogo
    // veloce 'nuovi' mostra intanto 'Titolo nuovi a'.
    expect(find.text('Vecchio'), findsOneWidget);
    expect(find.text('Titolo nuovi a'), findsOneWidget);
  });

  testWidgets("il genere scelto raggiunge l'addon come extra", (t) async {
    api.generi = const ['Azione'];
    await apri(t, const PaginaFilm());
    expect(api.richieste, isNot(contains('movie/top/a?genre=Azione')));
    await t.tap(find.byType(DropdownButton<String>).first);
    await t.pumpAndSettle();
    await t.tap(find.text('Azione').last);
    await t.pumpAndSettle();
    // La pagina ha ricaricato i cataloghi passando genre= all'addon.
    expect(api.richieste, contains('movie/top/a?genre=Azione'));
  });

  testWidgets('i doppioni tra addon si scartano', (t) async {
    api.addons = [
      _addon('a', ['movie']),
      _addon('b', ['movie']),
      _addon('c', ['tv']),
    ];
    await apri(t, const PaginaFilm());
    // 'a' ed 'b' elencano lo stesso titolo (stesso id tt1): conta uno.
    expect(find.text('Titolo top a'), findsOneWidget);
    expect(find.text('Titolo top b'), findsNothing);
    // L'addon 'c' e di tipo 'tv': non compare nella pagina film.
    expect(find.textContaining('top c'), findsNothing);
  });

  testWidgets('prima i diretti; torrent e file locali non si aprono', (
    t,
  ) async {
    SorgenteStream s(
      String nome, {
      String? url,
      String? hash,
      bool no = false,
    }) => SorgenteStream(
      addon: 'a',
      nome: nome,
      url: url,
      infoHash: hash,
      notWebReady: no,
    );
    api.flussi = [
      s('torrent', hash: 'h'),
      s('locale', url: 'file:///C:/x.mp4'),
      s('forse', url: 'https://h/p', no: true),
      s('diretto', url: 'https://h/d'),
    ];
    await apri(t, const PaginaFilm());
    await t.tap(find.text('Titolo top a'));
    await t.pumpAndSettle();
    final voci = t.widgetList<ListTile>(find.byType(ListTile)).toList();
    expect(
      [for (final v in voci) (v.title! as Text).data],
      ['diretto', 'forse', 'torrent', 'locale'],
    );
    expect([for (final v in voci) v.enabled], [true, true, false, false]);
  });

  testWidgets('un torrent chiede la VPN, poi conferma una volta sola', (
    t,
  ) async {
    const m = 'magnet:?xt=urn:btih:x&so=1';
    api.flussi = const [
      SorgenteStream(addon: 'a', nome: 'toastflix t', url: m, infoHash: 'x', notWebReady: true),
      SorgenteStream(addon: 'a', nome: 'esterno', externalUrl: 'https://h/e', notWebReady: false),
    ];
    final finto = _StatoFinto(Preferenze(cartella.path), stato.motore);
    addTearDown(finto.dispose);
    await t.pumpWidget(
      MaterialApp(
        builder: (_, figlio) => Ambito(stato: finto, child: figlio!),
        home: const Scaffold(body: PaginaFilm()),
      ),
    );
    await t.pumpAndSettle();
    Future<void> scegli() async {
      await t.tap(find.text('Titolo top a'));
      await t.pumpAndSettle();
    }

    await scegli();
    expect(find.text('Torrent: collega la VPN nelle Impostazioni'), findsOneWidget);
    await t.tap(find.text('toastflix t'), warnIfMissed: false);
    await t.pumpAndSettle();
    expect(find.text('Ho capito'), findsNothing);

    // La VPN si collega mentre l'elenco è aperto.
    finto.torrent.acceso = true;
    finto.ridisegna();
    await t.pumpAndSettle();
    final voci = t.widgetList<ListTile>(find.byType(ListTile)).toList();
    expect([for (final v in voci) (v.title! as Text).data], ['esterno', 'toastflix t']);
    await t.tap(find.text('toastflix t'));
    await t.pumpAndSettle();
    await t.tap(find.text('Annulla'));
    await t.pumpAndSettle();
    expect(finto.torrent.aperti, isEmpty);
    expect(finto.preferenze.torrentAccettati, isFalse);

    await scegli();
    await t.tap(find.text('toastflix t'));
    await t.pumpAndSettle();
    await t.tap(find.text('Ho capito'));
    await t.pumpAndSettle();
    expect(finto.torrent.aperti, [m]);
    expect(find.text('motivo del torrent'), findsOneWidget);

    await scegli();
    await t.tap(find.text('toastflix t'));
    await t.pumpAndSettle();
    expect(find.text('Ho capito'), findsNothing);
    expect(finto.torrent.aperti, [m, m]);
  });

  test('due file dello stesso pacchetto non sono lo stesso stream', () {
    SorgenteStream s(int i) => SorgenteStream(
      addon: 'a',
      url: 'magnet:?x&so=$i',
      infoHash: 'x',
      notWebReady: true,
    );
    expect(identico(s(1), s(1)), isTrue);
    expect(identico(s(1), s(2)), isFalse);
  });

  testWidgets('gli stream diretti 🎯 si vedono e si possono scegliere', (
    t,
  ) async {
    api.flussi = const [
      SorgenteStream(
        addon: 'a',
        nome: '🎯💾 HD',
        url: 'https://h/partite/manifest.m3u8?master=https%3A%2F%2Fs%2Fp.m3u8',
        notWebReady: true,
      ),
    ];
    await apri(t, const PaginaFilm());
    await t.tap(find.text('Titolo top a'));
    await t.pumpAndSettle();
    final voce = t.widget<ListTile>(find.widgetWithText(ListTile, '🎯💾 HD'));
    expect(voce.enabled, isTrue);
  });

  testWidgets('di una serie si scelgono stagione ed episodio', (t) async {
    await apri(t, const PaginaSerieTv());
    expect(api.richieste, contains('series/top/a'));
    await t.tap(find.text('Titolo top a'));
    await t.pumpAndSettle();
    expect(find.text('Primo'), findsOneWidget);
    await t.tap(find.text('Stagione 1'));
    await t.pumpAndSettle();
    await t.tap(find.text('Stagione 2').last);
    await t.pumpAndSettle();
    await t.tap(find.text('Terzo'));
    await t.pumpAndSettle();
    expect(api.richieste.last, 'series/tt1:2:3');
    expect(find.text('Nessuno stream disponibile.'), findsOneWidget);
  });

  testWidgets('un addon si aggiunge, resta salvato e si toglie', (t) async {
    api.addons = [];
    await apri(t, const SezioneAddon());
    await t.enterText(find.byType(TextField), 'ciao');
    await t.tap(find.text('Aggiungi'));
    await t.pumpAndSettle();
    expect(find.text('indirizzo non valido'), findsOneWidget);
    expect(stato.preferenze.addon, isEmpty);

    // Due volte lo stesso: resta uno solo. La chiave non si vede.
    for (var i = 0; i < 2; i++) {
      await t.enterText(find.byType(TextField), 'https://sito.it/chiave');
      await t.tap(find.text('Aggiungi'));
      await t.pumpAndSettle();
    }
    expect(find.text('sito.it · film'), findsOneWidget);
    expect(find.textContaining('chiave'), findsNothing);
    final salvati = Preferenze(cartella.path).addon;
    expect(salvati.single.base, 'https://sito.it/chiave');

    await apri(t, const PaginaFilm());
    expect(find.text('Titolo top https://sito.it/chiave'), findsOneWidget);

    await apri(t, const SezioneAddon());
    await t.tap(find.byTooltip('Togli'));
    await t.pumpAndSettle();
    expect(Preferenze(cartella.path).addon, isEmpty);
  });
}
