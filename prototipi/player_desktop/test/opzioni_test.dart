import 'package:flutter_test/flutter_test.dart';
import 'package:player_desktop/opzioni.dart';

void main() {
  test('senza argomenti usa la texture', () {
    final o = Opzioni.leggi([]);
    expect(o.motore, Motore.texture);
    expect(o.sorgente, isNull);
  });

  test('legge motore, sorgente e rapporto', () {
    final o = Opzioni.leggi([
      '--motore=nativo',
      '--rapporto=/tmp/r.json',
      '--dopo=3',
      'film.mkv',
    ]);
    expect(o.motore, Motore.nativo);
    expect(o.sorgente, 'film.mkv');
    expect(o.rapporto, '/tmp/r.json');
    expect(o.dopo, const Duration(seconds: 3));
  });

  test('rifiuta un motore sconosciuto', () {
    expect(() => Opzioni.leggi(['--motore=vlc']), throwsFormatException);
  });

  test('raccoglie le opzioni mpv, anche con = nel valore', () {
    final o = Opzioni.leggi(['--mpv=gpu-sw=yes', '--mpv=a=b=c']);
    expect(o.mpv, {'gpu-sw': 'yes', 'a': 'b=c'});
    expect(() => Opzioni.leggi(['--mpv=senza']), throwsFormatException);
  });

  test('formatta i tempi', () {
    expect(formattaTempo(const Duration(seconds: 65)), '01:05');
    expect(formattaTempo(const Duration(hours: 2, minutes: 3)), '2:03:00');
  });
}
