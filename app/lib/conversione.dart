/// Adatta un video allo schermo della TV mentre lo si trasmette: le TV non
/// sanno ingrandirlo da sole. Lo converte FFmpeg, un pezzo alla volta.
library;

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;

import 'controllo.dart' show agentePredefinito;
import 'torrent.dart' show delMotore, formatiVideo;

/// Che cosa fare quando il video non ha le proporzioni dello schermo.
enum Formato { originale, riempi, allunga }

/// Le righe del video che riceve la TV; zero per non cambiarle.
enum Qualita {
  originale(0),
  uhd(2160),
  fullHd(1080),
  hd(720);

  const Qualita(this.righe);
  final int righe;
}

/// Un file del PC, o uno stream con le intestazioni che pretende.
typedef Origine = ({
  String indirizzo,
  bool remoto,
  Map<String, String>? intestazioni,
});

typedef Taglio = ({int larghezza, int altezza, int x, int y});

/// Ciò che serve sapere del video per convertirlo.
class Misure {
  const Misure({
    required this.larghezza,
    required this.altezza,
    this.pixel = 1,
    this.hdr = false,
    this.durata = Duration.zero,
  });

  final int larghezza;
  final int altezza;

  /// Quanto è largo un pixel rispetto all'altezza: nei DVD non è uno.
  final double pixel;
  final bool hdr;
  final Duration durata;

  /// Legge quello che FFmpeg scrive di un file. Nullo se non c'è un video.
  static Misure? leggi(String testo) {
    for (final riga in testo.split('\n')) {
      if (!riga.contains('Video: ') || riga.contains('(attached pic)')) {
        continue;
      }
      final d = RegExp(r'[ ,](\d{2,5})x(\d{2,5})[ ,\r\n]').firstMatch('$riga ');
      if (d == null) continue;
      final sar = RegExp(r'SAR (\d+):(\d+)').firstMatch(riga);
      final (n, su) = (int.parse(sar?[1] ?? '1'), int.parse(sar?[2] ?? '1'));
      final t = RegExp(r'Duration: (\d+):(\d+):(\d+)\.(\d\d)')
          .firstMatch(testo);
      return Misure(
        larghezza: int.parse(d[1]!),
        altezza: int.parse(d[2]!),
        pixel: n > 0 && su > 0 ? n / su : 1,
        hdr: riga.contains('smpte2084') || riga.contains('arib-std-b67'),
        durata: t == null
            ? Duration.zero
            : Duration(
                hours: int.parse(t[1]!),
                minutes: int.parse(t[2]!),
                seconds: int.parse(t[3]!),
                milliseconds: int.parse(t[4]!) * 10,
              ),
      );
    }
    return null;
  }
}

/// I filtri di FFmpeg e le righe dello schermo da riempire. [taglio] toglie le
/// bande nere che fanno già parte del video.
({String filtri, int righe}) filtriPer(
  Misure m,
  Formato formato,
  Qualita qualita, {
  Taglio? taglio,
}) {
  int pari(num n) => (n / 2).round() * 2;
  final alto = taglio?.altezza ?? m.altezza;
  final largo = (taglio?.larghezza ?? m.larghezza) * m.pixel;
  // Uno schermo 16:9 che contiene il video senza rimpicciolirlo.
  final righe = qualita.righe > 0
      ? qualita.righe
      : min(2160, pari(max(alto, largo * 9 / 16)));
  final colonne = pari(righe * 16 / 9);
  final misura = '$colonne:$righe';
  return (
    righe: righe,
    filtri: [
      if (taglio != null)
        'crop=${taglio.larghezza}:${taglio.altezza}:${taglio.x}:${taglio.y}',
      if (m.pixel != 1) "scale='trunc(iw*sar/2)*2':ih,setsar=1",
      switch (formato) {
        Formato.originale =>
          'scale=$misura:force_original_aspect_ratio=decrease'
              ':force_divisible_by=2',
        Formato.riempi =>
          'scale=$misura:force_original_aspect_ratio=increase,crop=$misura',
        Formato.allunga => 'scale=$misura',
      },
      'setsar=1',
    ].join(','),
  );
}

class ErroreConversione implements Exception {
  const ErroreConversione(this.motivo);
  final String motivo;
  @override
  String toString() => motivo;
}

typedef _Codificatore = ({String nome, List<String> opzioni, bool scheda});

/// Prima quelli della scheda video, che non pesano sul processore. I pezzi
/// iniziano solo dove si decide: niente fotogrammi chiave spontanei.
const _codificatori = <bool, List<_Codificatore>>{
  false: [
    (
      nome: 'h264_nvenc',
      opzioni: ['-preset', 'p4', '-forced-idr', '1', '-no-scenecut', '1'],
      scheda: true,
    ),
    (nome: 'h264_amf', opzioni: ['-forced_idr', '1'], scheda: true),
    (
      nome: 'h264_qsv',
      opzioni: ['-preset', 'veryfast', '-forced_idr', '1'],
      scheda: true,
    ),
    (
      nome: 'libx264',
      opzioni: [
        ...['-preset', 'veryfast', '-forced-idr', '1'],
        ...['-sc_threshold', '0'],
      ],
      scheda: false,
    ),
  ],
  true: [
    (
      nome: 'hevc_nvenc',
      opzioni: ['-preset', 'p4', '-forced-idr', '1', '-no-scenecut', '1'],
      scheda: true,
    ),
    (nome: 'hevc_amf', opzioni: ['-forced_idr', '1'], scheda: true),
    (
      nome: 'hevc_qsv',
      opzioni: ['-preset', 'veryfast', '-forced_idr', '1'],
      scheda: true,
    ),
    (
      nome: 'libx265',
      opzioni: [
        ...['-preset', 'ultrafast', '-forced-idr', '1'],
        ...['-x265-params', 'scenecut=0:open-gop=0:log-level=error'],
      ],
      scheda: false,
    ),
  ],
};

class Convertitore {
  Convertitore({this.lega});

  /// Riceve il pid di FFmpeg: non deve restare aperto senza Studio.
  final Future<void> Function(int pid)? lega;

  static const _nome = 'studio-ffmpeg.exe';
  static const _prefisso = 'studio-conversione-';

  /// Quello installato con Studio, altrimenti quello del sistema.
  late final String? programma = _trova();

  static String? _trova() {
    final qui = File(Platform.resolvedExecutable).parent.path;
    final divisore = Platform.isWindows ? ';' : ':';
    final nome = Platform.isWindows ? 'ffmpeg.exe' : 'ffmpeg';
    return [
      '$qui${Platform.pathSeparator}$_nome',
      for (final c in (Platform.environment['PATH'] ?? '').split(divisore))
        if (c.isNotEmpty) '$c${Platform.pathSeparator}$nome',
    ].where((p) => File(p).existsSync()).firstOrNull;
  }

  bool get disponibile => programma != null;

  final _scelti = <bool, _Codificatore>{};

  /// Il primo che funziona davvero su questo PC.
  Future<_Codificatore> _codificatore(bool hevc) async {
    if (_scelti[hevc] case final c?) return c;
    for (final c in _codificatori[hevc]!) {
      final (codice, _) = await _esegui([
        ...['-f', 'lavfi', '-i', 'color=s=640x360'],
        ...['-frames:v', '3', '-c:v', c.nome, ...c.opzioni],
        ...['-f', 'null', '-'],
      ]);
      if (codice == 0) return _scelti[hevc] = c;
    }
    throw const ErroreConversione('Questo PC non riesce a convertire i video.');
  }

  /// Esegue FFmpeg fino alla fine: codice di uscita e testo.
  Future<(int, String)> _esegui(
    List<String> argomenti, {
    Duration limite = const Duration(seconds: 20),
  }) async {
    final p = await Process.start(programma!, [
      '-hide_banner',
      '-nostdin',
      ...argomenti,
    ]);
    _lega(p);
    unawaited(p.stdout.drain<void>());
    final testo = p.stderr
        .transform(const SystemEncoding().decoder)
        .join()
        .catchError((_) => '');
    final codice = await p.exitCode.timeout(
      limite,
      onTimeout: () {
        p.kill();
        return -1;
      },
    );
    return (codice, await testo);
  }

  void _lega(Process p) => unawaited(
    lega?.call(p.pid).catchError((Object e) {
      debugPrint('Conversione: $e');
    }),
  );

  static List<String> _ingresso(Origine o) {
    // «file:» evita che un nome con i due punti sembri un protocollo.
    if (!o.remoto) return ['-i', 'file:${o.indirizzo}'];
    var agente = agentePredefinito;
    final righe = StringBuffer();
    for (final MapEntry(:key, :value) in (o.intestazioni ?? {}).entries) {
      if ('$key$value'.contains(RegExp(r'[\r\n]'))) continue;
      key.toLowerCase() == 'user-agent'
          ? agente = value
          : righe.write('$key: $value\r\n');
    }
    return [
      // Una playlist non deve poter leggere i file del PC.
      ...['-protocol_whitelist', 'http,https,tcp,tls,crypto'],
      if (delMotore(o.indirizzo)) ...['-format_whitelist', formatiVideo],
      ...['-user_agent', agente],
      if (righe.isNotEmpty) ...['-headers', '$righe'],
      ...['-i', o.indirizzo],
    ];
  }

  /// Le bande nere già dentro al video, guardandolo in tre punti: in una scena
  /// scura sembrerebbe tutto banda, quindi vale il riquadro più grande.
  Future<Taglio?> _bande(Origine o, Misure m) async {
    final trovati = await Future.wait([
      for (final parte in const [0.2, 0.5, 0.8])
        _esegui([
          ...['-ss', '${(m.durata * parte).inSeconds}', ..._ingresso(o)],
          ...['-map', '0:V:0', '-vf', 'cropdetect=round=2'],
          ...['-frames:v', '48', '-f', 'null', '-'],
        ]),
    ]);
    int? x, y, x2, y2;
    for (final (_, testo) in trovati) {
      final c = RegExp(r'crop=(\d+):(\d+):(\d+):(\d+)')
          .allMatches(testo)
          .lastOrNull;
      if (c == null) continue;
      final [w, h, a, b] = [for (var i = 1; i < 5; i++) int.parse(c[i]!)];
      x = min(x ?? a, a);
      y = min(y ?? b, b);
      x2 = max(x2 ?? 0, a + w);
      y2 = max(y2 ?? 0, b + h);
    }
    if (x == null || y == null) return null;
    final (w, h) = (x2! - x, y2! - y);
    final intero = w >= m.larghezza && h >= m.altezza;
    // Un ritaglio così stretto è un errore, non una banda.
    if (intero || w * 2 < m.larghezza || h * 2 < m.altezza) return null;
    return (larghezza: w, altezza: h, x: x, y: y);
  }

  /// Avvia la conversione da [da]. Lancia [ErroreConversione] se non parte.
  Future<Conversione> prepara(
    Origine origine,
    Formato formato,
    Qualita qualita, {
    required Duration durata,
    Duration da = Duration.zero,
  }) async {
    if (!disponibile) throw const ErroreConversione('Manca FFmpeg.');
    unawaited(_pulisci());
    // Senza un'uscita FFmpeg descrive il file e si ferma con un errore.
    final (_, testo) = await _esegui(_ingresso(origine));
    final m = Misure.leggi(testo);
    if (m == null) {
      throw const ErroreConversione('Il video non si lascia leggere.');
    }
    final lunga = m.durata > Duration.zero ? m.durata : durata;
    if (lunga <= Duration.zero) {
      throw const ErroreConversione('Il video non ha una durata.');
    }
    final taglio = formato == Formato.originale
        ? null
        : await _bande(origine, m);
    final (:filtri, :righe) = filtriPer(m, formato, qualita, taglio: taglio);
    // Le TV leggono il 4K e l'HDR solo in HEVC.
    final hevc = m.hdr || righe > 1080;
    final c = await _codificatore(hevc);
    final colori = m.hdr
        ? (c.scheda ? 'p010le' : 'yuv420p10le')
        : (c.scheda ? 'nv12' : 'yuv420p');
    final banda = righe > 1080
        ? 30
        : righe > 720
        ? 10
        : 5;
    final conversione = Conversione._(
      this,
      await Directory.systemTemp.createTemp(_prefisso),
      durata: lunga,
      ingresso: _ingresso(origine),
      uscita: [
        ...['-map', '0:V:0', '-map', '0:a:0?', '-map_metadata', '-1'],
        ...['-map_chapters', '-1', '-vf', '$filtri,format=$colori'],
        ...['-c:v', c.nome, ...c.opzioni, '-bf', '0', '-g', '9999'],
        ...['-b:v', '${banda}M', '-maxrate', '${banda * 3 ~/ 2}M'],
        ...['-bufsize', '${banda * 2}M', '-tag:v', hevc ? 'hvc1' : 'avc1'],
        ...['-c:a', 'aac', '-ac', '2', '-b:a', '192k'],
      ],
    );
    try {
      await conversione._prima(da);
    } catch (_) {
      await conversione.chiudi();
      rethrow;
    }
    return conversione;
  }

  bool _pulito = false;

  /// Toglie ciò che è rimasto dopo una chiusura improvvisa.
  Future<void> _pulisci() async {
    if (_pulito) return;
    _pulito = true;
    final ieri = DateTime.now().subtract(const Duration(days: 1));
    try {
      await for (final c in Directory.systemTemp.list()) {
        if (c is! Directory ||
            !c.uri.pathSegments.any((p) => p.startsWith(_prefisso)) ||
            (await c.stat()).modified.isAfter(ieri)) {
          continue;
        }
        await c.delete(recursive: true);
      }
    } on FileSystemException catch (e) {
      debugPrint('Conversione: ${e.osError?.message}');
    }
  }
}

/// Un video convertito a pezzi di quattro secondi. La TV vede da subito il
/// film intero; i pezzi nascono quando li chiede, e se salta lontano FFmpeg
/// riparte da lì.
class Conversione {
  Conversione._(
    this._convertitore,
    this._cartella, {
    required this.durata,
    required this.ingresso,
    required this.uscita,
  }) {
    _guardia = Timer.periodic(const Duration(seconds: 3), (_) => _frena());
  }

  static const secondi = 4;

  /// Quanti pezzi si aspettano: più avanti si fa prima a ripartire.
  static const _vicino = 3;

  /// Quanti pezzi tenere pronti: cinque minuti bastano, e il disco ringrazia.
  static const _scorta = 75;

  /// Quanti tenerne dietro, per tornare indietro di poco.
  static const _dietro = 15;

  final Convertitore _convertitore;
  final Directory _cartella;
  final Duration durata;
  final List<String> ingresso;
  final List<String> uscita;
  late final Timer _guardia;

  /// Un avanzo di pochi istanti potrebbe non produrre un pezzo.
  late final int pezzi = max(
    1,
    ((durata.inMilliseconds - 500) / (secondi * 1000)).ceil(),
  );

  _Giro? _giro;
  int _giri = 0;
  int _errori = 0;
  int _chiesto = 0;
  bool _chiusa = false;
  Uint8List? _iniziale;

  String get playlist {
    final b = StringBuffer(
      '#EXTM3U\n#EXT-X-VERSION:7\n#EXT-X-TARGETDURATION:${secondi + 1}\n'
      '#EXT-X-MEDIA-SEQUENCE:0\n#EXT-X-PLAYLIST-TYPE:VOD\n'
      '#EXT-X-INDEPENDENT-SEGMENTS\n#EXT-X-MAP:URI="init.mp4"\n',
    );
    for (var i = 0; i < pezzi; i++) {
      final resto = durata.inMilliseconds / 1000 - i * secondi;
      final lungo = i + 1 < pezzi
          ? secondi.toDouble()
          : min(resto, secondi + .5);
      b.write('#EXTINF:${lungo.toStringAsFixed(3)},\n$i.m4s\n');
    }
    b.write('#EXT-X-ENDLIST\n');
    return '$b';
  }

  Future<void> _prima(Duration da) async {
    _chiesto = (da.inSeconds ~/ secondi).clamp(0, pezzi - 1);
    if (await pezzo(_chiesto) == null || await iniziale() == null) {
      throw const ErroreConversione('La conversione del video non parte.');
    }
  }

  /// L'intestazione comune a tutti i pezzi.
  Future<Uint8List?> iniziale() async {
    if (_iniziale == null) await pezzo(_chiesto);
    return _iniziale;
  }

  /// Il pezzo [n], appena è pronto. Nullo se non arriverà.
  Future<Uint8List?> pezzo(int n) async {
    if (_chiusa || n < 0 || n >= pezzi) return null;
    _chiesto = n;
    if (!(_giro?.copre(n) ?? false)) _riparti(n);
    final fine = DateTime.now().add(const Duration(seconds: 35));
    while (!_chiusa && DateTime.now().isBefore(fine)) {
      final giro = _giro!;
      // Nel frattempo si è saltati altrove.
      if (!giro.copre(n)) return null;
      if (giro.pronto(n)) {
        try {
          _iniziale ??= await giro.file('init.mp4').readAsBytes();
          final dati = await giro.file('$n.m4s').readAsBytes();
          _errori = 0;
          giro.sfoltisci(n - _dietro);
          return dati;
        } on FileSystemException {
          return null;
        }
      }
      if (giro.uscita case final codice?) {
        // Finito prima del previsto: il video è più corto di quanto dichiara.
        if (codice == 0 || ++_errori > 2) return null;
        _riparti(n);
      }
      await Future<void>.delayed(const Duration(milliseconds: 80));
    }
    return null;
  }

  void _riparti(int n) {
    _giro?.ferma();
    final cartella = Directory(
      '${_cartella.path}${Platform.pathSeparator}${_giri++}',
    )..createSync();
    final da = '${n * secondi}';
    _giro = _Giro(cartella, n)
      ..avvia(_convertitore, [
        ...['-hide_banner', '-nostdin', '-v', 'error', '-hwaccel', 'auto'],
        // Appena più veloce della visione, dopo una partenza a tutta forza.
        ...['-readrate', '1.5', '-readrate_initial_burst', '40'],
        ...['-ss', da, ...ingresso, ...uscita],
        ...['-force_key_frames', 'expr:gte(t,n_forced*$secondi)'],
        ...['-output_ts_offset', da, '-f', 'hls'],
        // Più corto dei pezzi: così ognuno finisce al fotogramma chiave.
        ...['-hls_time', '1', '-hls_list_size', '0'],
        ...['-hls_segment_type', 'fmp4', '-hls_fmp4_init_filename', 'init.mp4'],
        ...['-hls_segment_options', 'movflags=+frag_discont'],
        // Un file prende il suo nome solo quando è completo.
        ...['-hls_flags', 'temp_file', '-start_number', '$n'],
        ...['-hls_segment_filename', '%d.m4s', 'elenco.m3u8'],
      ]);
  }

  /// Con la TV in pausa non si converte tutto il film.
  void _frena() {
    final giro = _giro;
    if (giro != null && giro.prossimo > _chiesto + _scorta) giro.sospendi();
  }

  @visibleForTesting
  Directory get cartella => _cartella;

  Future<void> chiudi() async {
    if (_chiusa) return;
    _chiusa = true;
    _guardia.cancel();
    await _giro?.ferma();
    try {
      await _cartella.delete(recursive: true);
    } on FileSystemException catch (e) {
      debugPrint('Conversione: ${e.osError?.message}');
    }
  }
}

/// FFmpeg al lavoro da un punto del film in poi, nella sua cartella.
class _Giro {
  _Giro(this.cartella, this.da) : _prossimo = da, _tolti = da;

  final Directory cartella;
  final int da;
  int _prossimo;
  int _tolti;
  Process? _processo;
  bool _fermo = false;
  bool _sospeso = false;
  Future<void>? _avvio;

  /// Il codice con cui FFmpeg è finito da solo.
  int? uscita;

  File file(String nome) =>
      File('${cartella.path}${Platform.pathSeparator}$nome');

  /// Il primo pezzo non ancora pronto.
  int get prossimo {
    while (file('$_prossimo.m4s').existsSync()) {
      _prossimo++;
    }
    return _prossimo;
  }

  bool pronto(int n) => n >= _tolti && n < prossimo;

  /// Vero se il pezzo c'è già o arriverà a breve.
  bool copre(int n) =>
      !_fermo &&
      n >= _tolti &&
      (n < prossimo || !_sospeso && n < _prossimo + Conversione._vicino);

  void avvia(Convertitore c, List<String> argomenti) =>
      _avvio = _avvia(c, argomenti);

  Future<void> _avvia(Convertitore c, List<String> argomenti) async {
    try {
      final p = await Process.start(
        c.programma!,
        argomenti,
        workingDirectory: cartella.path,
      );
      _processo = p;
      c._lega(p);
      unawaited(p.stdout.drain<void>());
      // Può contenere l'indirizzo con le credenziali: non si scrive.
      unawaited(p.stderr.drain<void>());
      unawaited(
        p.exitCode.then((codice) {
          if (!_fermo && !_sospeso) uscita = codice;
        }),
      );
      if (_fermo) p.kill();
    } on ProcessException {
      uscita = -1;
    }
  }

  void sospendi() {
    if (_sospeso || uscita != null) return;
    _sospeso = true;
    _processo?.kill();
  }

  void sfoltisci(int fino) {
    for (; _tolti < fino; _tolti++) {
      try {
        file('$_tolti.m4s').deleteSync();
      } on FileSystemException {
        // La TV lo sta ancora leggendo: se ne va con la cartella.
      }
    }
  }

  Future<void> ferma() async {
    _fermo = true;
    await _avvio;
    _processo?.kill();
    await _processo?.exitCode.timeout(
      const Duration(seconds: 3),
      onTimeout: () => -1,
    );
    try {
      await cartella.delete(recursive: true);
    } on FileSystemException {
      // Se ne va con quella principale.
    }
  }
}
