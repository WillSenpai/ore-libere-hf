import 'package:flutter_test/flutter_test.dart';
import 'package:studio_comune/core.dart';
import 'package:studio_tv/stream.dart';

SorgenteStream s(
  String nome, {
  String? url,
  String? hash,
  String? fuori,
  bool forse = false,
  String addon = 'A',
}) => SorgenteStream(
  addon: addon,
  nome: nome,
  url: url ?? (hash == null && fuori == null ? 'https://h/$nome' : null),
  infoHash: hash,
  externalUrl: fuori,
  notWebReady: forse,
);

void main() {
  const jvc = Capacita(quattroK: false, av1: false);
  const potente = Capacita(quattroK: true, av1: true);
  List<String?> nomi(List<SorgenteStream> v, Capacita c) => [
    for (final x in ordinaStream(v, c)) x.nome,
  ];

  test('restano gli stream apribili, con i torrent in fondo', () {
    expect(
      nomi([
        s('torrent', url: 'magnet:?xt=urn:btih:abc', hash: 'abc'),
        s('grezzo', hash: 'abc'),
        s('file', url: 'file:///data/x.mp4'),
        s('buono'),
        s('fuori', fuori: 'https://h/p'),
      ], potente),
      ['buono', 'fuori', 'torrent'],
    );
  });

  test('4K e AV1 in fondo solo se il dispositivo non li regge', () {
    final v = [
      s('Film 4K HDR'),
      s('Film 2160p'),
      s('Film AV1 1080p'),
      s('Film 1080p'),
    ];
    expect(nomi(v, jvc), [
      'Film 1080p',
      'Film 4K HDR',
      'Film 2160p',
      'Film AV1 1080p',
    ]);
    expect(nomi(v, potente), [for (final x in v) x.nome]);
    expect(adatto(s('4KHDHub 1080p'), jvc), isTrue);
  });

  test(
    'per il resto vale l’ordine di Windows, e a pari merito quello degli addon',
    () {
      expect(
        nomi([
          s('forse', forse: true),
          s('uno'),
          s('due'),
          s('ToastFlix', addon: 'ToastFlix', forse: true),
        ], jvc),
        ['ToastFlix', 'uno', 'due', 'forse'],
      );
    },
  );
}
