import 'package:studio_comune/flusso.dart';
import 'package:studio_comune/core.dart';

/// Ciò che il chip video del dispositivo sa decodificare.
class Capacita {
  const Capacita({required this.quattroK, required this.av1});

  final bool quattroK;
  final bool av1;
}

final _quattroK = RegExp(r'\b(4k|2160p?|uhd)\b', caseSensitive: false);
final _av1 = RegExp(r'\bav1\b', caseSensitive: false);

/// Falso se il nome dichiara un formato che [c] non regge.
bool adatto(SorgenteStream s, Capacita c) {
  final nome = s.nome ?? '';
  return (c.quattroK || !_quattroK.hasMatch(nome)) &&
      (c.av1 || !_av1.hasMatch(nome));
}

/// Gli stream apribili, dal più promettente. I torrent stanno in fondo: sono
/// lenti a partire e chiedono la VPN.
List<SorgenteStream> ordinaStream(List<SorgenteStream> tutti, Capacita c) {
  final web = [
    for (final s in tutti)
      if (eWeb(s.url) || eWeb(s.externalUrl)) s,
  ];
  (int, int, int, int) posto(int i) {
    final s = web[i];
    return (
      adatto(s, c) ? 0 : 1,
      '${s.addon} ${s.nome ?? ''}'.toLowerCase().contains('toastflix') ? 0 : 1,
      !eWeb(s.url) ? 2 : (s.notWebReady ? 1 : 0),
      i,
    );
  }

  final posti = [for (var i = 0; i < web.length; i++) posto(i)]
    ..sort((a, b) {
      for (final d in [a.$1 - b.$1, a.$2 - b.$2, a.$3 - b.$3]) {
        if (d != 0) return d;
      }
      return a.$4 - b.$4;
    });
  final torrent = [
    for (final s in tutti)
      if (eTorrent(s.url)) s,
  ];
  return [
    for (final p in posti) web[p.$4],
    for (final s in torrent)
      if (adatto(s, c)) s,
    for (final s in torrent)
      if (!adatto(s, c)) s,
  ];
}
