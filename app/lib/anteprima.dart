/// Anteprima dal vivo dei canali TV: un solo video per volta, senza audio.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'motore_video.dart';
import 'opzioni.dart';
import 'src/rust/tv.dart';

/// Ciò che riproduce l'anteprima; nelle prove è finto.
abstract interface class FonteAnteprima {
  /// Chiama [esito] quando il video si muove davvero, o se non si apre.
  Future<void> apri(
    Canale canale, {
    String? proxy,
    required bool grande,
    required ValueChanged<bool> esito,
  });
  Future<void> ferma();
  Future<void> chiudi();
  Widget video();
}

class _FonteMpv implements FonteAnteprima {
  final _motore = MotoreVideo(
    Motore.texture,
    opzioniMpv: const {
      'aid': 'no',
      'sid': 'no',
      'ao': 'null',
      'demuxer-max-bytes': '16MiB',
      'demuxer-max-back-bytes': '0',
    },
  );
  late final _pronto = _motore.prepara();
  var _ascolti = <StreamSubscription<Object?>>[];

  void _dimentica() {
    for (final a in _ascolti) {
      unawaited(a.cancel());
    }
    _ascolti = [];
  }

  @override
  Future<void> apri(
    Canale canale, {
    String? proxy,
    required bool grande,
    required ValueChanged<bool> esito,
  }) async {
    await _pronto;
    _dimentica();
    final player = _motore.player;
    var avanzamenti = 0;
    _ascolti = [
      player.stream.position.listen((p) {
        // La prima posizione può essere solo un salto iniziale.
        if (p > Duration.zero &&
            player.state.width != null &&
            ++avanzamenti == 2) {
          esito(true);
        }
      }),
      player.stream.error.listen((e) {
        if (e.startsWith('Failed to open')) esito(false);
      }),
    ];
    await _motore.apriDiretta(
      canale.indirizzo,
      agente: canale.agente,
      provenienza: canale.provenienza,
      proxy: proxy,
      opzioni: {
        // In un riquadro piccolo basta la qualità minima.
        'hls-bitrate': grande ? 'max' : 'min',
        'cache-secs': '10',
      },
    );
  }

  @override
  Future<void> ferma() async {
    _dimentica();
    await _motore.player.stop();
  }

  @override
  Future<void> chiudi() async {
    _dimentica();
    await _motore.chiudi();
  }

  @override
  Widget video() {
    final controller = _motore.controller;
    if (controller == null) return const SizedBox.shrink();
    return IgnorePointer(
      child: Video(
        controller: controller,
        controls: NoVideoControls,
        fit: BoxFit.cover,
        wakelock: false,
        pauseUponEnteringBackgroundMode: false,
      ),
    );
  }
}

enum FaseAnteprima { ferma, avvio, video, assente }

class Anteprima extends ChangeNotifier {
  Anteprima({
    required this.attiva,
    required this.via,
    required this.riuscito,
    this.crea = _FonteMpv.new,
  });

  static const sosta = Duration(milliseconds: 800);
  static const pazienza = Duration(seconds: 12);

  /// Vero se l'utente la vuole e nessun video è aperto.
  final bool Function() attiva;

  /// Se il canale passa dalla VPN, e il suo proxy se è collegata.
  final ({bool vpn, String? proxy}) Function(Canale) via;
  final void Function(Canale canale, {required bool vpn}) riuscito;
  final FonteAnteprima Function() crea;

  /// Resta per tutta la vita dell'app: ogni player chiuso lascia occupati
  /// circa 35 MB, mentre riusarne uno solo non ne aggiunge.
  FonteAnteprima? _fonte;

  /// Le operazioni sul player vanno una dopo l'altra.
  Future<void> _coda = Future.value();

  /// Cresce a ogni cambio: ciò che appartiene a un turno passato si scarta.
  int _turno = 0;
  Object? _posto;
  Canale? _canale;
  bool _grande = false;
  FaseAnteprima _fase = FaseAnteprima.ferma;
  final _sospesa = <Object>{};
  Timer? _attesa;
  bool _chiusa = false;

  /// Lo stesso canale può comparire in più riquadri: conta il [posto].
  FaseAnteprima fase(Object posto) =>
      identical(posto, _posto) ? _fase : FaseAnteprima.ferma;

  Widget video() => _fonte?.video() ?? const SizedBox.shrink();

  /// Mostra [canale] in [posto] dopo una breve sosta.
  void mostra(Object posto, Canale canale, {bool grande = false}) {
    if (_chiusa) return;
    if (identical(posto, _posto) &&
        _canale?.id == canale.id &&
        _canale?.indirizzo == canale.indirizzo) {
      return;
    }
    _ferma();
    _posto = posto;
    _canale = canale;
    _grande = grande;
    _prepara();
  }

  void lascia(Object posto) {
    if (!identical(posto, _posto)) return;
    _posto = null;
    _canale = null;
    _ferma();
  }

  /// Ferma il video finché [motivo] non chiama [riprendi]. Al termine la
  /// connessione è chiusa: alcuni server ne accettano una sola.
  Future<void> sospendi(Object motivo) {
    _sospesa.add(motivo);
    _ferma();
    return _coda.timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  void riprendi(Object motivo) {
    if (_sospesa.remove(motivo)) _prepara();
  }

  void _prepara() {
    _attesa?.cancel();
    if (_chiusa || _canale == null || _sospesa.isNotEmpty) return;
    final turno = _turno;
    _attesa = Timer(sosta, () => _avvia(turno));
  }

  void _avvia(int turno) {
    final canale = _canale;
    if (turno != _turno || canale == null || !attiva()) return;
    final (:vpn, :proxy) = via(canale);
    // Mai in diretta di nascosto.
    if (vpn && proxy == null) return _passa(turno, FaseAnteprima.assente);
    _passa(turno, FaseAnteprima.avvio);
    _attesa = Timer(pazienza, () => _rinuncia(turno));
    _accoda(() async {
      if (turno != _turno) return;
      try {
        await (_fonte ??= crea()).apri(
          canale,
          proxy: proxy,
          grande: _grande,
          esito: (partito) {
            if (turno != _turno || _fase != FaseAnteprima.avvio) return;
            if (!partito) return _rinuncia(turno);
            _attesa?.cancel();
            _passa(turno, FaseAnteprima.video);
            riuscito(canale, vpn: vpn);
          },
        );
      } catch (e) {
        debugPrint('Anteprima: $e');
        _rinuncia(turno);
      }
    });
  }

  /// Non parte: può essere solo lento, quindi non si segna come spento.
  void _rinuncia(int turno) {
    if (turno != _turno) return;
    _ferma();
    _passa(_turno, FaseAnteprima.assente);
  }

  void _ferma() {
    _turno++;
    _attesa?.cancel();
    final aperta = _fase == FaseAnteprima.avvio || _fase == FaseAnteprima.video;
    _passa(_turno, FaseAnteprima.ferma);
    if (!aperta) return;
    _accoda(() async => _fonte?.ferma());
  }

  void _accoda(Future<void> Function() operazione) {
    _coda = _coda.then((_) => operazione()).catchError((Object e) {
      debugPrint('Anteprima: $e');
    });
  }

  void _passa(int turno, FaseAnteprima fase) {
    if (turno != _turno || fase == _fase) return;
    _fase = fase;
    // Si può arrivare qui mentre un widget viene tolto.
    scheduleMicrotask(() {
      if (!_chiusa) notifyListeners();
    });
  }

  /// Chiude il player; dopo non mostra più nulla.
  Future<void> chiudi() {
    if (!_chiusa) {
      _posto = null;
      _canale = null;
      _ferma();
      _chiusa = true;
      _accoda(() async => _fonte?.chiudi());
    }
    return _coda.timeout(const Duration(seconds: 2), onTimeout: () {});
  }

  @override
  void dispose() {
    unawaited(chiudi());
    super.dispose();
  }
}

/// Il video di [posto] sopra [sotto], che resta visibile finché non parte.
class VistaAnteprima extends StatelessWidget {
  const VistaAnteprima({
    super.key,
    required this.anteprima,
    required this.posto,
    required this.sotto,
    this.velo = false,
  });

  final Anteprima anteprima;
  final Object posto;
  final Widget sotto;

  /// Scurisce il bordo alto del video, dove stanno i pulsanti.
  final bool velo;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: anteprima,
    child: sotto,
    builder: (context, sotto) => Stack(
      fit: StackFit.expand,
      children: [
        sotto!,
        ...switch (anteprima.fase(posto)) {
          FaseAnteprima.ferma => const [],
          FaseAnteprima.avvio => const [
            Align(
              alignment: Alignment.bottomCenter,
              child: LinearProgressIndicator(minHeight: 2),
            ),
          ],
          FaseAnteprima.video => [
            anteprima.video(),
            if (velo)
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.center,
                    colors: [Colors.black87, Colors.transparent],
                  ),
                ),
              ),
          ],
          FaseAnteprima.assente => [
            Align(
              alignment: Alignment.bottomCenter,
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  'Anteprima non disponibile',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
              ),
            ),
          ],
        },
      ],
    ),
  );
}
