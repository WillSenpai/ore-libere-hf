import 'dart:io' show File, Platform;

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'opzioni.dart';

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
  final Player player = Player();

  /// Presente solo con [Motore.texture].
  VideoController? controller;

  NativePlayer get _mpv => player.platform! as NativePlayer;

  Future<void> prepara() async {
    for (final o in opzioniMpv.entries) {
      await _mpv.setProperty(o.key, o.value);
    }
    switch (motore) {
      case Motore.texture:
        controller = VideoController(player);
      case Motore.nativo:
        final id = await _canale.invokeMethod<int>('idFinestraVideo');
        if (id == null) {
          throw StateError(
            'Motore nativo non disponibile: servono X11 (o XWayland) e un compositor '
            'attivo. Usa --motore=texture.',
          );
        }
        // L'ordine conta: `wid` va impostato prima di creare il VO.
        await _mpv.setProperty('wid', '$id');
        await _mpv.setProperty('input-vo-keyboard', 'no');
        await _mpv.setProperty('input-cursor', 'no');
        await _mpv.setProperty('hwdec', 'auto-safe');
        if (Platform.isWindows) {
          // Il mpv incluso (2023) non riconosce da solo lo schermo HDR.
          final hdr = await _canale.invokeMethod<bool>('hdrAttivo') ?? false;
          await _mpv.setProperty('target-colorspace-hint', hdr ? 'yes' : 'no');
        }
        await _mpv.setProperty('vo', 'gpu-next');
        // media_kit parte con il video disattivato.
        await _mpv.setProperty('vid', 'auto');
    }
  }

  Future<void> apri(String sorgente) async {
    await player.setPlaylistMode(PlaylistMode.single);
    // media_kit risolve i percorsi relativi rispetto alla cartella temporanea.
    final file = File(sorgente);
    await player.open(Media(file.existsSync() ? file.absolute.path : sorgente));
  }

  /// mpv non segnala in modo affidabile un VO che non parte: resta il nero.
  Future<bool> uscitaVideoAttiva() async =>
      (await _mpv.getProperty('current-vo')).isNotEmpty;

  Future<bool> alternaSchermoIntero() async =>
      await _canale.invokeMethod<bool>('schermoIntero') ?? false;

  Future<Map<String, String>> metriche() async => {
    'motore': motore.name,
    for (final p in proprietaMisurate) p: await _mpv.getProperty(p),
  };

  Future<void> chiudi() => player.dispose();
}
