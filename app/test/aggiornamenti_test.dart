import 'package:flutter_test/flutter_test.dart';
import 'package:studio/aggiornamenti.dart';

void main() {
  test('confronta le versioni per numero, non per testo', () {
    expect(piuRecente('v1.10.0', '1.9.0'), isTrue);
    expect(piuRecente('v1.3.0', '1.3.0'), isFalse);
    expect(piuRecente('v1.2.0', '1.3.0'), isFalse);
    expect(piuRecente('prova', '1.3.0'), isFalse);
  });

  test('legge la release solo se ha installer e impronta', () {
    Map<String, Object> release(List<Object> file) => {
      'tag_name': 'v1.4.0',
      'assets': file,
    };
    const installer = {
      'name': 'Studio-installa.exe',
      'browser_download_url': 'https://github.com/x.exe',
      'digest': 'sha256:ab',
    };
    final a = leggiRelease(release([installer]), '1.3.0');
    expect((a?.versione, a?.impronta), ('1.4.0', 'ab'));
    expect(leggiRelease(release([installer]), '1.4.0'), isNull);
    expect(leggiRelease(release([]), '1.3.0'), isNull);
    expect(
      leggiRelease(
        release([
          {...installer}..remove('digest'),
        ]),
        '1.3.0',
      ),
      isNull,
    );
  });

  test('accetta solo liste di canali', () {
    expect(listaValida('#EXTM3U\n#EXTINF:-1,A\nhttps://a'), isTrue);
    expect(listaValida('<html>404</html>'), isFalse);
    expect(listaValida('#EXTM3U\n'), isFalse);
  });
}
