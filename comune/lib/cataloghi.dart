// Le voci dei cataloghi, degli addon e integrato, scaricate quanto serve ai
// filtri.
//
// Senza filtri bastano le prime pagine di ogni catalogo. Con un filtro si
// scorrono i cataloghi fino in fondo, cosi si vedono tutti i titoli che
// corrispondono e non solo quelli capitati nelle prime pagine.

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'genre.dart';
import 'src/rust/api.dart';
import 'src/rust/modelli.dart';
import 'src/rust/stremio.dart';

/// Una voce del catalogo con i cataloghi (Netflix, Prime Video, ecc.) in cui
/// compare: lo stesso titolo può stare su più piattaforme.
class VoceFonte {
  VoceFonte(this.voce, String fonte) : fonti = [fonte];

  const VoceFonte._(this.voce, this.fonti);

  final VoceCanale voce;
  final List<String> fonti;

  /// Lo stesso titolo trovato anche in [fonte]: si aggiunge la piattaforma e
  /// si completano i dati che mancavano, perché non tutti gli addon
  /// dichiarano generi, anno e voto.
  VoceFonte unita(VoceCanale altra, String fonte) => VoceFonte._(
    VoceCanale(
      id: voce.id,
      nome: voce.nome ?? altra.nome,
      immagine: voce.immagine ?? altra.immagine,
      anno: voce.anno ?? altra.anno,
      generi: {...voce.generi, ...altra.generi}.toList(),
      nota: voce.nota ?? altra.nota,
    ),
    fonti.contains(fonte) ? fonti : [...fonti, fonte],
  );
}

/// I filtri scelti; vuoto significa "nessuno".
class FiltriVoci {
  const FiltriVoci({
    this.genere = '',
    this.anno = '',
    this.piattaforma = '',
    this.ordinamento = '',
  });

  final String genere;
  final String anno;
  final String piattaforma;
  final String ordinamento;

  /// Anche l'ordinamento conta: "Valutazione" deve mettere davanti i più
  /// votati di tutto il catalogo, non delle sole prime pagine.
  bool get attivi =>
      genere.isNotEmpty ||
      anno.isNotEmpty ||
      piattaforma.isNotEmpty ||
      ordinamento.isNotEmpty;
}

/// I servizi streaming riconosciuti nei nomi dei cataloghi: i nomi composti
/// ("Prime Video") stanno prima di quelli più corti ("Prime").
const _serviziNoti = [
  'Amazon Prime Video',
  'Prime Video',
  'Paramount+',
  'Crunchyroll',
  'Apple TV+',
  'Netflix',
  'Disney+',
  'HBO Max',
  'Now',
  'Prime',
];

/// Il servizio di streaming che un catalogo rappresenta (es. "Netflix" per
/// "Netflix • Movies"), o null se non ne rappresenta uno.
String? servizioDiCatalogo(String nomeCatalogo) {
  final basso = nomeCatalogo.toLowerCase();
  for (final s in _serviziNoti) {
    if (basso.contains(s.toLowerCase())) return s;
  }
  return null;
}

/// Fa da addon per i cataloghi che il core legge direttamente da TMDB.
const _integrato = Addon(
  id: 'studio.integrato',
  nome: 'Studio',
  base: '',
  tipi: ['movie', 'series'],
);

/// Un catalogo con l'addon a cui chiederlo.
class _Catalogo {
  _Catalogo(this.addon, this.dati)
    : etichetta =
          servizioDiCatalogo(dati.nome) ??
          (dati.nome.isEmpty ? addon.nome : dati.nome);

  final Addon addon;
  final CatalogoAddon dati;

  /// Il nome mostrato nel filtro "Piattaforma".
  final String etichetta;

  bool get integrato => identical(addon, _integrato);

  /// Una piattaforma integrata: i suoi titoli sono già in "Tutti i titoli".
  bool get piattaformaIntegrata => integrato && dati.id != 'tutti';

  String chiave(String? genere, String anno) =>
      '${addon.id}|${addon.base}|${dati.id}|${genere ?? ''}|$anno';
}

/// Poche richieste alla volta, qualunque sia il numero di cataloghi: gli
/// addon non vanno sommersi.
class _Fila {
  int _liberi = 8;
  final _attese = Queue<Completer<void>>();

  Future<T> esegui<T>(Future<T> Function() lavoro) async {
    if (_liberi > 0) {
      _liberi--;
    } else {
      final attesa = Completer<void>();
      _attese.add(attesa);
      await attesa.future;
    }
    try {
      return await lavoro();
    } finally {
      if (_attese.isEmpty) {
        _liberi++;
      } else {
        _attese.removeFirst().complete();
      }
    }
  }
}

final _fila = _Fila();

/// Scarica e tiene insieme le voci di tutti i cataloghi di un tipo.
///
/// Le voci scaricate restano: cambiare filtro non svuota mai l'elenco,
/// aggiunge soltanto quello che manca.
class CaricatoreVoci extends ChangeNotifier {
  CaricatoreVoci({required this.tipo, required this.addons, this.studio});

  /// Nome del protocollo: "movie" o "series".
  final String tipo;
  final Future<List<Addon>> Function() addons;

  /// Se c'è, si aggiungono i cataloghi integrati: tutti i titoli di TMDB e le
  /// piattaforme di streaming.
  final Studio Function()? studio;

  Tipo get _tipo => tipo == 'movie' ? Tipo.film : Tipo.serie;

  /// Pagine per catalogo quando non c'è nessun filtro.
  static const pagineIniziali = 3;

  /// Oltre non si va: ferma un addon che inventa voci nuove all'infinito.
  static const _skipMassimo = 200000;

  /// Ogni quanto si mostrano le voci arrivate mentre si scorre il resto.
  static const _ritmo = Duration(milliseconds: 400);

  final _raccolta = <String, VoceFonte>{};

  /// Da ogni id e titolo già visto alla sua chiave in [_raccolta].
  final _chiavi = <String, String>{};
  final _cataloghi = <(String, String), List<_Catalogo>>{};
  final _completi = <String>{};
  int _giro = 0;
  bool _chiuso = false;

  List<VoceFonte> voci = const [];
  List<String> generi = const [];
  List<String> piattaforme = const [];
  bool inCorso = false;

  /// Il primo errore dell'ultimo caricamento: l'elenco può essere incompleto.
  Object? errore;

  /// Scarica quello che serve per mostrare tutti i titoli di [filtri]. Una
  /// nuova chiamata ferma la precedente.
  Future<void> carica(FiltriVoci filtri) async {
    final giro = ++_giro;
    bool attivo() => !_chiuso && giro == _giro;
    inCorso = true;
    errore = null;
    notifyListeners();
    try {
      final cataloghi = await _elenca(attivo);
      if (!attivo()) return;
      if (filtri.attivi) {
        await _caricaTutto(cataloghi, filtri, attivo);
      } else {
        await _caricaInizio(cataloghi, attivo);
      }
    } catch (e) {
      if (attivo()) errore ??= e;
    }
    if (!attivo()) return;
    inCorso = false;
    _pubblica();
  }

  /// I cataloghi di ogni addon; un addon che non risponde non ferma gli altri.
  Future<List<_Catalogo>> _elenca(bool Function() attivo) async {
    final tutti = [if (studio != null) _integrato, ...await addons()];
    await Future.wait([
      for (final a in tutti)
        if (!_cataloghi.containsKey((a.id, a.base)))
          () async {
            try {
              final trovati = identical(a, _integrato)
                  ? await studio!().cataloghiTmdb(tipo: _tipo)
                  : await cataloghiStremio(addon: a, tipo: tipo);
              _cataloghi[(a.id, a.base)] = [
                for (final c in trovati) _Catalogo(a, c),
              ];
            } catch (e) {
              if (attivo()) errore ??= e;
            }
          }(),
    ]);
    return [for (final a in tutti) ...?_cataloghi[(a.id, a.base)]];
  }

  Future<void> _caricaInizio(
    List<_Catalogo> cataloghi,
    bool Function() attivo,
  ) async {
    // Si aggiungono alla fine e in ordine: l'elenco non deve dipendere da
    // quale catalogo ha risposto per primo.
    final gruppi = await Future.wait([
      for (final c in cataloghi)
        if (!c.piattaformaIntegrata)
          () async {
            final arrivate = <VoceCanale>[];
            await _scorri(
              c,
              null,
              '',
              attivo,
              arrivate.addAll,
              pagine: pagineIniziali,
            );
            return (c, arrivate);
          }(),
    ]);
    for (final (c, arrivate) in gruppi) {
      _aggiungi(c, arrivate);
    }
  }

  Future<void> _caricaTutto(
    List<_Catalogo> cataloghi,
    FiltriVoci filtri,
    bool Function() attivo,
  ) async {
    final orologio = Stopwatch()..start();
    await Future.wait([
      for (final c in cataloghi)
        if (filtri.piattaforma.isEmpty
            ? !c.piattaformaIntegrata
            : c.etichetta == filtri.piattaforma)
          for (final genere in _richieste(c, filtri.genere))
            // Gli addon non sanno filtrare per anno, TMDB sì.
            _scorri(c, genere, c.integrato ? filtri.anno : '', attivo, (
              arrivate,
            ) {
              _aggiungi(c, arrivate);
              if (attivo() && orologio.elapsed > _ritmo) {
                orologio.reset();
                _pubblica();
              }
            }),
    ]);
  }

  /// I valori di `genre=` da chiedere al catalogo, scritti come li dichiara
  /// lui. Se non sa filtrare per quel genere si scorre tutto (null) e sceglie
  /// il filtro locale.
  static List<String?> _richieste(_Catalogo c, String genere) {
    if (genere.isEmpty) return const [null];
    final adatti = [
      for (final g in c.dati.generi)
        if (generiCanonici(g).contains(genere)) g,
    ];
    // TMDB conosce i suoi generi: se manca, non c'è niente da scorrere.
    return adatti.isEmpty && !c.integrato ? const [null] : adatti;
  }

  /// Scorre un catalogo pagina per pagina: fino in fondo, o per [pagine].
  Future<void> _scorri(
    _Catalogo c,
    String? genere,
    String anno,
    bool Function() attivo,
    void Function(List<VoceCanale>) consegna, {
    int? pagine,
  }) async {
    if (_completi.contains(c.chiave(genere, anno)) ||
        // TMDB dà al massimo 10.000 titoli per ricerca: averli scorsi senza
        // filtri non vuol dire averli tutti.
        !c.integrato && _completi.contains(c.chiave(null, anno))) {
      return;
    }
    final prima = await _pagina(c, genere, anno, 0, attivo);
    if (prima == null) return;
    consegna(prima);
    if (prima.isEmpty) {
      _completi.add(c.chiave(genere, anno));
      return;
    }
    String id(VoceCanale v) => v.id.isNotEmpty ? v.id : 'nome:${v.nome}';
    final visti = prima.map(id).toSet();
    // Il protocollo prevede pagine da 100, ma c'è chi le fa da 50 o da 20.
    // Una pagina un po' più corta non è l'ultima: gli addon tolgono le voci
    // che non vanno dopo averle contate.
    final passo = prima.length <= 20 ? 20 : (prima.length <= 50 ? 50 : 100);
    final insieme = pagine == null ? 4 : pagine - 1;
    var senzaNovita = 0;
    var fallite = 0;
    for (var skip = passo; skip < _skipMassimo; skip += passo * insieme) {
      final blocco = await Future.wait([
        for (var i = 0; i < insieme; i++)
          _pagina(c, genere, anno, skip + i * passo, attivo),
      ]);
      if (!attivo()) return;
      for (final pagina in blocco) {
        if (pagina == null) {
          if (++fallite == 3) return;
          continue;
        }
        final nuove = [
          for (final v in pagina)
            if (visti.add(id(v))) v,
        ];
        consegna(nuove);
        senzaNovita = nuove.isEmpty ? senzaNovita + passo : 0;
        // Cento posizioni senza niente di nuovo: il catalogo è finito, o
        // l'addon ignora lo skip e ripete le stesse voci.
        if (senzaNovita >= 100) {
          if (fallite == 0) _completi.add(c.chiave(genere, anno));
          return;
        }
      }
      if (pagine != null) return;
    }
  }

  /// Una pagina, con un secondo tentativo; null se non è arrivata.
  Future<List<VoceCanale>?> _pagina(
    _Catalogo c,
    String? genere,
    String anno,
    int skip,
    bool Function() attivo,
  ) async {
    final extra = [
      if (genere != null) 'genre=${Uri.encodeComponent(genere)}',
      if (skip > 0) 'skip=$skip',
    ];
    for (var prova = 0; ; prova++) {
      try {
        return await _fila.esegui(() async {
          if (!attivo()) return null;
          if (c.integrato) {
            return studio!().vociTmdb(
              tipo: _tipo,
              catalogo: c.dati.id,
              genere: genere,
              anno: int.tryParse(anno),
              salta: skip,
            );
          }
          return canaliStremio(
            addon: c.addon,
            tipo: tipo,
            catalogo: c.dati.id,
            extra: extra.isEmpty ? null : extra,
          );
        });
      } catch (e) {
        if (!attivo()) return null;
        if (prova == 1) {
          errore ??= e;
          return null;
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  void _aggiungi(_Catalogo c, List<VoceCanale> arrivate) {
    for (final v in arrivate) {
      _raccolta.update(
        _chiave(v),
        (gia) => gia.unita(v, c.etichetta),
        ifAbsent: () => VoceFonte(v, c.etichetta),
      );
    }
  }

  /// La chiave di [v], la stessa per tutte le copie: chi usa l'id di IMDb e
  /// chi quello di TMDB si riconoscono dal titolo con l'anno.
  String _chiave(VoceCanale v) {
    final id = _idCanonico(v), titolo = _chiaveTitolo(v);
    var chiave = _chiavi[id];
    if (chiave == null && _chiavi[titolo] != null) {
      final altro = _idCanonico(_raccolta[_chiavi[titolo]]!.voce);
      // Due id diversi dello stesso archivio sono due opere omonime.
      final omonimi =
          id != null &&
          altro != null &&
          id.startsWith('tt') == altro.startsWith('tt');
      if (!omonimi) chiave = _chiavi[titolo];
    }
    chiave ??= id ?? titolo!;
    if (id != null) _chiavi[id] = chiave;
    if (titolo != null) _chiavi.putIfAbsent(titolo, () => chiave!);
    return chiave;
  }

  void _pubblica() {
    voci = List.unmodifiable(_raccolta.values);
    final cataloghi = [for (final gruppo in _cataloghi.values) ...gruppo];
    generi = ({
      for (final c in cataloghi)
        for (final g in c.dati.generi)
          // Certi cataloghi usano "genre" per scegliere l'anno.
          if (int.tryParse(g) == null) ...generiCanonici(g),
      for (final v in voci)
        for (final g in v.voce.generi) ...generiCanonici(g),
    }.toList())..sort();
    piattaforme = {
      for (final c in cataloghi)
        if (!c.integrato || c.piattaformaIntegrata) c.etichetta,
    }.toList()..sort();
    notifyListeners();
  }

  @override
  void dispose() {
    _chiuso = true;
    super.dispose();
  }
}

final _canonico = RegExp(r'tt\d+|tmdb:\d+');
final _simboli = RegExp(r'[^\p{L}\p{N}]+', unicode: true);

/// L'id di IMDb (tt…) o di TMDB (tmdb:…), se l'addon ne usa uno.
String? _idCanonico(VoceCanale v) =>
    _canonico.firstMatch(v.id.toLowerCase())?[0];

/// Il titolo normalizzato con l'anno. Null se c'è un id e l'anno manca: il
/// titolo da solo confonderebbe un film con il suo rifacimento.
String? _chiaveTitolo(VoceCanale v) {
  if (v.anno == null && _idCanonico(v) != null) return null;
  final pulito = (v.nome ?? '').toLowerCase().replaceAll(_simboli, ' ').trim();
  if (pulito.isEmpty) return 'nome:${v.id.toLowerCase()}';
  return 'titolo:$pulito|${v.anno ?? ''}';
}

/// Gli anni da proporre, dal più recente: tutti, non solo quelli delle voci
/// già scaricate, perché scegliendone uno si cerca nel catalogo intero.
List<String> anniDi(List<VoceFonte> voci) {
  final anni = {
    for (var a = DateTime.now().year; a >= 1920; a--) a,
    for (final v in voci) ?v.voce.anno,
  }.toList()..sort((a, b) => b.compareTo(a));
  return [for (final a in anni) '$a'];
}

/// Applica i filtri e l'ordinamento alle voci. [FiltriVoci.genere] è un nome
/// di [generiCanonici]: vale per ogni modo in cui gli addon lo scrivono.
List<VoceFonte> filtraVoci(List<VoceFonte> voci, FiltriVoci filtri) {
  final FiltriVoci(:genere, :anno, :piattaforma, :ordinamento) = filtri;
  final uscite = [
    for (final v in voci)
      if (genere.isEmpty ||
          v.voce.generi.any((g) => generiCanonici(g).contains(genere)))
        if (anno.isEmpty || v.voce.anno?.toString() == anno)
          if (piattaforma.isEmpty || v.fonti.contains(piattaforma)) v,
  ];
  int titolo(VoceFonte a, VoceFonte b) =>
      (a.voce.nome ?? '').compareTo(b.voce.nome ?? '');
  final int Function(VoceFonte, VoceFonte)? confronto = switch (ordinamento) {
    'titolo' => titolo,
    'anno-desc' => (a, b) => (b.voce.anno ?? 0).compareTo(a.voce.anno ?? 0),
    'anno-asc' => (a, b) => (a.voce.anno ?? 99999).compareTo(
      b.voce.anno ?? 99999,
    ),
    'valutazione' => (a, b) => (b.voce.nota ?? 0).compareTo(a.voce.nota ?? 0),
    _ => null,
  };
  if (confronto != null) {
    // A pari merito decide il titolo: l'ordine non balla mentre arrivano
    // altre voci.
    uscite.sort((a, b) {
      final esito = confronto(a, b);
      return esito != 0 ? esito : titolo(a, b);
    });
  }
  return uscite;
}
