/// Aggiornamenti dell'app, dalle release di GitHub, e della lista dei canali.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

const _progetto = 'WillSenpai/ore-libere-hf';
const _release = 'https://api.github.com/repos/$_progetto/releases/latest';
const _lista =
    'https://raw.githubusercontent.com/$_progetto/master/app/canali/italia.m3u';
const _installer = 'Studio-installa.exe';

class Aggiornamento {
  const Aggiornamento(this.versione, this.indirizzo, this.impronta);

  final String versione;
  final String indirizzo;

  /// SHA-256 dell'installer, dichiarata da GitHub.
  final String impronta;
}

/// Si aggiorna da sola solo la copia installata: le build di prova no.
bool get aggiornabile =>
    Platform.isWindows &&
    File('${File(Platform.resolvedExecutable).parent.path}\\unins000.exe')
        .existsSync();

bool piuRecente(String etichetta, String versione) {
  List<int>? numeri(String v) {
    final parti = v.replaceFirst('v', '').split('.').map(int.tryParse).toList();
    return parti.contains(null) ? null : parti.cast<int>();
  }

  final a = numeri(etichetta), b = numeri(versione);
  if (a == null || b == null) return false;
  for (var i = 0; i < a.length || i < b.length; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}

/// L'aggiornamento descritto da una release, se è più nuovo di [versione].
Aggiornamento? leggiRelease(Map<String, Object?> release, String versione) {
  final etichetta = release['tag_name'];
  if (etichetta is! String || !piuRecente(etichetta, versione)) return null;
  for (final file in release['assets'] as List? ?? const []) {
    if (file
        case {
          'name': _installer,
          'browser_download_url': final String indirizzo,
          'digest': final String impronta,
        }
        when impronta.startsWith('sha256:')) {
      return Aggiornamento(
        etichetta.replaceFirst('v', ''),
        indirizzo,
        impronta.substring('sha256:'.length),
      );
    }
  }
  return null;
}

bool listaValida(String testo) =>
    testo.startsWith('#EXTM3U') && testo.contains('#EXTINF');

Future<List<int>> _scarica(String indirizzo, Duration limite) async {
  final http = HttpClient()
    ..userAgent = 'studio'
    ..connectionTimeout = const Duration(seconds: 10);
  try {
    return await () async {
      final risposta = await (await http.getUrl(Uri.parse(indirizzo))).close();
      if (risposta.statusCode != HttpStatus.ok) {
        throw HttpException('risposta ${risposta.statusCode}');
      }
      return [await for (final pezzo in risposta) ...pezzo];
    }().timeout(limite);
  } finally {
    http.close(force: true);
  }
}

/// La lista dei canali pubblicata, o nulla se non si riesce ad averla.
Future<String?> scaricaLista() async {
  try {
    final testo = utf8.decode(
      await _scarica(_lista, const Duration(seconds: 20)),
    );
    return listaValida(testo) ? testo : null;
  } catch (_) {
    return null;
  }
}

Future<Aggiornamento?> cercaAggiornamento(String versione) async {
  final dati = await _scarica(_release, const Duration(seconds: 20));
  return leggiRelease(
    jsonDecode(utf8.decode(dati)) as Map<String, Object?>,
    versione,
  );
}

/// Scarica l'installer, lo controlla e lo avvia. Poi l'app va chiusa.
Future<void> installa(Aggiornamento nuovo) async {
  final http = HttpClient()..userAgent = 'studio';
  final file = File(
    '${Directory.systemTemp.createTempSync('studio').path}'
    '${Platform.pathSeparator}$_installer',
  );
  try {
    final risposta = await (await http.getUrl(Uri.parse(nuovo.indirizzo)))
        .close();
    if (risposta.statusCode != HttpStatus.ok) {
      throw HttpException('risposta ${risposta.statusCode}');
    }
    // Su disco a pezzi: sono decine di MB.
    await risposta.timeout(const Duration(seconds: 30)).pipe(file.openWrite());
  } finally {
    http.close(force: true);
  }
  final impronta = await sha256.bind(file.openRead()).first;
  if (impronta.toString() != nuovo.impronta) {
    throw const FileSystemException('il file scaricato è danneggiato');
  }
  await Process.start(file.path, const [
    '/SILENT',
    '/SUPPRESSMSGBOXES',
    '/CLOSEAPPLICATIONS',
    '/RIAVVIA=1',
  ], mode: ProcessStartMode.detached);
}
