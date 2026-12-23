import 'package:flutter_test/flutter_test.dart';
import 'package:studio/opzioni.dart';

void main() {
  test('senza argomenti decide la preferenza', () {
    final o = Opzioni.leggi([]);
    expect(o.motore, isNull);
    expect(o.sorgente, isNull);
  });

  test('legge motore, file e opzioni di mpv', () {
    final o = Opzioni.leggi([
      '--motore=nativo',
      '--mpv=ao=null',
      '--mpv=vf=a=b',
      'film con spazi.mkv',
    ]);
    expect(o.motore, Motore.nativo);
    expect(o.sorgente, 'film con spazi.mkv');
    expect(o.mpv, {'ao': 'null', 'vf': 'a=b'});
  });

  test('rifiuta valori sbagliati', () {
    expect(() => Opzioni.leggi(['--motore=x']), throwsFormatException);
    expect(() => Opzioni.leggi(['--mpv=vuoto']), throwsFormatException);
  });

  test('formatta i tempi', () {
    expect(formattaTempo(const Duration(seconds: 65)), '01:05');
    expect(formattaTempo(const Duration(hours: 1, seconds: 9)), '1:00:09');
  });
}
