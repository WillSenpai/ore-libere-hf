/// I torrent sulla TV: il motore è nel core, e lavora solo attraverso la VPN.
library;

import 'dart:async';

import 'package:studio_comune/core.dart';

const vpnMancante = 'Per i torrent serve la VPN: collegala nelle Impostazioni.';
const vpnCaduta =
    'La VPN si è scollegata: il torrent è stato fermato. '
    'Ricollegala nelle Impostazioni e riprova.';

/// Chi guardava è andato via prima che partisse.
class TorrentInterrotto implements Exception {
  const TorrentInterrotto();
}

/// Un torrent alla volta. Gli errori sono `String` da mostrare.
class Torrent {
  Torrent({
    required this.cartella,
    required this.proxy,
    required this.collega,
    this.apriCore = apriMagnet,
    this.statoCore = statoTorrent,
    this.fermaCore = fermaTorrent,
    this.passo = const Duration(milliseconds: 500),
  });

  final String cartella;

  /// Il SOCKS5 della VPN, nullo se non è collegata.
  final String? Function() proxy;

  /// Prova a collegare la VPN, se è accesa.
  final Future<void> Function() collega;
  final Future<String> Function({
    required String magnet,
    String? proxy,
    required String cartella,
  })
  apriCore;
  final Future<StatoMagnet> Function() statoCore;
  final Future<void> Function() fermaCore;
  final Duration passo;

  /// Il proxy del torrent aperto.
  String? _via;

  /// Apre [magnet] e restituisce il link quando il player può partire. Chi
  /// chiama usa [ferma] alla fine, anche dopo un errore.
  Future<String> apri(
    String magnet, {
    bool Function()? ancora,
    void Function(String testo)? segui,
  }) async {
    if (proxy() == null) {
      segui?.call('Collego la VPN…');
      await collega();
    }
    final via = proxy();
    if (via == null) throw vpnMancante;
    if (ancora != null && !ancora()) throw const TorrentInterrotto();
    _via = via;
    final link = await apriCore(magnet: magnet, proxy: via, cartella: cartella);
    while (true) {
      if (ancora != null && !ancora()) throw const TorrentInterrotto();
      if (proxy() != via) throw vpnCaduta;
      final s = await statoCore();
      if (s.errore case final errore?) throw errore;
      if (s.pronto) return link;
      segui?.call(testo(s));
      await Future<void>.delayed(passo);
    }
  }

  /// Smette di scaricare e inviare, e cancella i file.
  Future<void> ferma() async {
    if (_via == null) return;
    _via = null;
    await fermaCore();
  }

  /// Da chiamare quando cambia la VPN: senza, o con un'altra porta, ci si ferma.
  /// [_via] resta, così [motivo] sa che cosa è successo.
  void vpnCambiata() {
    if (_via != null && proxy() != _via) unawaited(fermaCore());
  }

  /// Perché il video non parte o si è fermato.
  Future<String> motivo() async {
    if (proxy() == null || proxy() != _via) return vpnCaduta;
    final s = await statoCore();
    if (s.errore case final errore?) return errore;
    if (s.utenti == 0) {
      return 'Nessuno sta più condividendo questo file, almeno tra gli utenti '
          'raggiungibili con la VPN. Prova un altro stream.';
    }
    return 'Il video non va avanti (${testo(s)}): il torrent è troppo lento o '
        'la TV non ne regge il formato. Prova un altro stream.';
  }

  static String testo(StatoMagnet s) => !s.trovato
      ? 'Cerco chi condivide il file…'
      : '${s.utenti} ${s.utenti == 1 ? 'utente' : 'utenti'} · '
            '${(s.velocita / 1e6).toStringAsFixed(1).replaceAll('.', ',')} MB/s';
}
