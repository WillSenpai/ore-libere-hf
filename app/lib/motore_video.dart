import 'dart:io' show File;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'controllo.dart' show agentePredefinito, indirizzoEffettivo;
import 'opzioni.dart';
import 'torrent.dart' show delMotore, formatiVideo;

/// Un solo player mpv, con l'uscita video scelta da [Motore].
class MotoreVideo {
  MotoreVideo(this.motore, {this.opzioniMpv = const {}});

  static const _canale = MethodChannel('studio/finestra');

  static const proprietaMisurate = [
    'mpv-version',
    'current-vo',
    'current-gpu-context',
    'target-colorspace-hint',
    'hwdec-current',
    'video-params/pixelformat',
    'video-params/gamma',
    'video-params/primaries',
    'video-target-params/pixelformat',
    'video-target-params/gamma',
    'video-target-params/primaries',
    'container-fps',
    'estimated-vf-fps',
    'frame-drop-count',
    'decoder-frame-drop-count',
    'mistimed-frame-count',
    'osd-width',
    'osd-height',
    'time-pos',
  ];

  final Motore motore;
  final Map<String, String> opzioniMpv;

  /// I sottotitoli li disegna mpv: vale per entrambi i motori e rispetta gli
  /// stili ASS.
  final Player player = Player(
    configuration: const PlayerConfiguration(title: 'Studio', libass: true),
  );

  /// Presente solo con [Motore.texture].
  VideoController? controller;

  NativePlayer get _mpv => player.platform! as NativePlayer;

  /// Punto di partenza in percentuale per il prossimo file.
  double? _percento;

  /// Decide se FFmpeg può leggere file. media_kit lo permette sempre, ma così
  /// una playlist in rete aprirebbe file del PC e cartelle di rete, a cui
  /// Windows manda le credenziali: solo i video della libreria possono.
  /// Con [soloVideo] valgono solo [formatiVideo] e i sottotitoli aggiunti.
  Future<void> _limita({required bool rete, bool soloVideo = false}) =>
      _mpv.setProperty(
    'demuxer-lavf-o',
    'seg_max_retry=5,strict=experimental,allowed_extensions=ALL,'
        'protocol_whitelist=[udp,rtp,tcp,tls,data,http,https,crypto'
        '${rete ? '' : ',file'}]'
        '${soloVideo ? ',format_whitelist=[$formatiVideo,srt,ass,webvtt]' : ''}',
  );

  Future<void> prepara() async {
    _mpv.onLoadHooks.add(() async {
      final p = _percento;
      _percento = null;
      if (p != null) await _mpv.setProperty('start', '$p%');
    });
    // Carica anche i file .srt e .ass che stanno accanto al video.
    await _mpv.setProperty('sub-auto', 'fuzzy');
    await _mpv.setProperty('slang', 'it,ita,en,eng');
    for (final o in opzioniMpv.entries) {
      await _mpv.setProperty(o.key, o.value);
    }
    switch (motore) {
      case Motore.texture:
        controller = VideoController(player);
      case Motore.nativo:
        final id = await _canale.invokeMethod<int>('idFinestraVideo');
        if (id == null) {
          throw StateError('Motore nativo non disponibile su questo sistema.');
        }
        // L'ordine conta: `wid` va impostato prima di creare il VO.
        await _mpv.setProperty('wid', '$id');
        await _mpv.setProperty('input-vo-keyboard', 'no');
        await _mpv.setProperty('input-cursor', 'no');
        await _mpv.setProperty('hwdec', 'auto-safe');
        await _mpv.setProperty('vo', 'gpu-next');
        // media_kit parte con il video disattivato.
        await _mpv.setProperty('vid', 'auto');
    }
  }

  /// Apre un canale dal vivo. [agente] e [provenienza] sono le intestazioni
  /// che alcuni server pretendono, [intestazioni] le altre. [opzioni] sono
  /// proprietà di mpv: mai valori che vengono da una lista o da un addon.
  Future<void> apriDiretta(
    String indirizzo, {
    String? agente,
    String? provenienza,
    String? proxy,
    Map<String, String>? intestazioni,
    Map<String, String> opzioni = const {},
  }) async {
    indirizzo = indirizzoEffettivo(indirizzo);
    final dash = Uri.tryParse(indirizzo)?.path.endsWith('.mpd') ?? false;
    for (final (nome, valore) in [
      ('user-agent', agente ?? agentePredefinito),
      ('referrer', provenienza ?? ''),
      ('http-proxy', proxy == null ? '' : 'http://$proxy'),
      ('network-timeout', '15'),
      // La copia su disco crescerebbe per tutta la durata della diretta.
      ('cache-on-disk', 'no'),
      // Con DASH FFmpeg non aspetta i segmenti non ancora pubblicati: li salta e
      // perde la diretta. Parte 60 s indietro, quindi basta non correre avanti.
      ('cache-secs', dash ? '20' : '3600000'),
      for (final o in opzioni.entries) (o.key, o.value),
    ]) {
      await _mpv.setProperty(nome, valore);
    }
    await _limita(rete: true);
    await player.open(Media(indirizzo, httpHeaders: intestazioni));
  }

  /// [percento] serve quando la durata del file non è ancora nota.
  /// [intestazioni] accompagna la richiesta quando lo stream la pretende.
  /// [rete] dice che il contenuto viene da fuori, anche se [sorgente] è un file.
  /// [pazienza] è quanto aspettare i dati: poco, tranne che per i torrent.
  Future<void> apri(
    String sorgente, {
    Duration? da,
    double? percento,
    Map<String, String>? intestazioni,
    bool rete = false,
    Duration pazienza = const Duration(seconds: 5),
  }) async {
    await _mpv.setProperty('network-timeout', '${pazienza.inSeconds}');
    _percento = da == null ? percento : null;
    // media_kit risolve i percorsi relativi rispetto alla cartella temporanea.
    final file = File(sorgente);
    await _limita(
      rete: rete || !file.existsSync(),
      soloVideo: delMotore(sorgente),
    );
    await player.open(
      Media(
        file.existsSync() ? file.absolute.path : sorgente,
        start: da,
        httpHeaders: intestazioni,
      ),
    );
  }

  /// mpv non segnala in modo affidabile un VO che non parte: resta il nero.
  Future<bool> uscitaVideoAttiva() async =>
      (await _mpv.getProperty('current-vo')).isNotEmpty;

  /// Avvisa quando si passa a un'altra app, e quando si torna a Studio.
  static void ascoltaPrimoPiano(ValueChanged<bool> cambiato) =>
      _canale.setMethodCallHandler((chiamata) async {
        if (chiamata.method == 'inPrimoPiano') {
          cambiato(chiamata.arguments as bool);
        }
      });

  /// Fa terminare il processo [pid] insieme a Studio, comunque si chiuda.
  static Future<void> legaProcesso(int pid) async {
    if (await _canale.invokeMethod<bool>('legaProcesso', pid) != true) {
      debugPrint('Processo $pid non legato a Studio.');
    }
  }

  static bool _intero = false;
  static bool get schermoIntero => _intero;

  static Future<void> impostaSchermoIntero(bool intero) async {
    if (intero == _intero) return;
    _intero = await _canale.invokeMethod<bool>('schermoIntero') ?? false;
  }

  static bool _riquadro = false;
  static bool _tornaIntero = false;

  /// La finestra è ridotta a un riquadro sempre in primo piano.
  static bool get riquadro => _riquadro;

  /// Riduce la finestra con le proporzioni del video, in [area] se è nota.
  /// Se è già ridotta cambia solo le proporzioni.
  static Future<void> apriRiquadro(
    int larghezza,
    int altezza, {
    List<int>? area,
  }) async {
    if (!_riquadro) {
      _tornaIntero = _intero;
      await impostaSchermoIntero(false);
    }
    _riquadro =
        await _canale.invokeMethod<bool>(
          'riquadro',
          Int32List.fromList([
            larghezza,
            altezza,
            ...area?.length == 4 ? area! : const [0, 0, 0, 0],
          ]),
        ) ??
        false;
  }

  /// Riporta la finestra com'era; con [nascondi] la lascia nella barra delle
  /// applicazioni, per non coprire quello che si sta facendo.
  static Future<void> chiudiRiquadro({bool nascondi = false}) async {
    if (!_riquadro) return;
    _riquadro = false;
    await _canale.invokeMethod<void>('finestra', nascondi);
    if (_tornaIntero && !nascondi) await impostaSchermoIntero(true);
  }

  /// Segue il mouse finché si lascia il pulsante; [bordo] è un WMSZ_* di
  /// Windows, zero per spostare. Restituisce la nuova area.
  static Future<List<int>> trascinaRiquadro([int bordo = 0]) async =>
      await _canale.invokeListMethod<int>('trascina', bordo) ?? const [];

  /// Il PC non si sospende finché [attivo].
  static Future<void> restaSveglio(bool attivo) =>
      _canale.invokeMethod<void>('sveglio', attivo);

  Future<Map<String, String>> metriche() async => {
    'motore': motore.name,
    for (final p in proprietaMisurate) p: await _mpv.getProperty(p),
  };

  Future<void> chiudi() => player.dispose();
}
