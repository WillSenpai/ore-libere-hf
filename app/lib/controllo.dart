/// Controllo dei canali TV: dice quali non rispondono, e quali solo con la VPN.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

import 'src/rust/tv.dart';

/// L'agente con cui il player si presenta se la lista non ne indica uno.
const agentePredefinito = 'libmpv';

final _rai = RegExp(r'^http://(?=mediapolis(event)?\.rai\.it/)');

/// La Rai ha spento la versione http, che molte liste usano ancora.
String indirizzoEffettivo(String indirizzo) =>
    indirizzo.replaceFirst(_rai, 'https://');

/// Un client che passa da [proxy], se c'è.
HttpClient clientHttp({String? proxy}) => HttpClient()
  ..connectionTimeout = const Duration(seconds: 10)
  ..findProxy = ((_) => proxy == null ? 'DIRECT' : 'PROXY $proxy');

class _Risposta {
  _Risposta(this.indirizzo, this.dati);

  final Uri indirizzo;
  final List<int> dati;
  late final String testo = utf8.decode(dati, allowMalformed: true);
}

const _limitePlaylist = 4 << 20;

Future<_Risposta?> _leggi(
  HttpClient http,
  Uri indirizzo,
  String? provenienza,
) async {
  final richiesta = await http.getUrl(indirizzo);
  // Il proxy della VPN serve un solo server per connessione.
  richiesta.persistentConnection = false;
  if (provenienza != null) {
    richiesta.headers.set(HttpHeaders.refererHeader, provenienza);
  }
  final risposta = await richiesta.close();
  if (risposta.statusCode != HttpStatus.ok) return null;
  final dati = <int>[];
  await for (final pezzo in risposta) {
    dati.addAll(pezzo);
    // Le playlist si leggono intere; di un video bastano i primi byte.
    final playlist = utf8
        .decode(dati.take(16).toList(), allowMalformed: true)
        .trimLeft()
        .startsWith('#EXTM3U');
    if (dati.length >= (playlist ? _limitePlaylist : 4096)) break;
  }
  final fine = risposta.redirects.fold(
    indirizzo,
    (da, r) => da.resolveUri(r.location),
  );
  return _Risposta(fine, dati);
}

/// Vero se il canale manda davvero un video: segue le playlist fino al primo
/// segmento. Nullo se il tipo di indirizzo non si può controllare.
Future<bool?> rispondeCanale(
  Canale canale, {
  String? proxy,
  Duration limite = const Duration(seconds: 20),
}) async {
  var indirizzo = Uri.tryParse(indirizzoEffettivo(canale.indirizzo));
  if (indirizzo == null ||
      !indirizzo.isScheme('http') && !indirizzo.isScheme('https')) {
    return null;
  }
  final http = clientHttp(proxy: proxy)
    ..userAgent = canale.agente ?? agentePredefinito;
  Future<bool> segui() async {
    for (var livello = 0; livello < 4; livello++) {
      final r = await _leggi(http, indirizzo!, canale.provenienza);
      if (r == null) return false;
      final testo = r.testo.trimLeft();
      if (!testo.startsWith('#EXTM3U')) {
        if (testo.contains('<MPD')) return true;
        // Una pagina o un messaggio al posto del video.
        return r.dati.length >= 188 && !testo.startsWith('<');
      }
      final righe = const LineSplitter()
          .convert(testo)
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty && !l.startsWith('#'));
      if (righe.isEmpty) return false;
      // In una diretta l'ultimo segmento è quello che esiste di sicuro.
      indirizzo = r.indirizzo.resolve(
        testo.contains('#EXTINF') ? righe.last : righe.first,
      );
    }
    return false;
  }

  try {
    return await segui().timeout(limite);
  } catch (_) {
    return false;
  } finally {
    http.close(force: true);
  }
}

typedef Prova = Future<bool?> Function(Canale canale, {String? proxy});

class Controllo {
  Controllo(this.cartella, {this.prova = rispondeCanale}) {
    try {
      final v = jsonDecode(_file.readAsStringSync()) as Map;
      _quando = DateTime.tryParse(v['quando'] as String);
      _spenti = {...(v['spenti'] as List).cast<String>()};
      _vpn = {...(v['vpn'] as List).cast<String>()};
    } catch (_) {
      // Mai eseguito.
    }
  }

  final String cartella;
  final Prova prova;

  DateTime? _quando;
  Set<String> _spenti = {};
  Set<String> _vpn = {};

  /// Canali provati e totale, mentre controlla.
  final avanzamento = ValueNotifier<(int, int)?>(null);

  File get _file => File('$cartella${Platform.pathSeparator}controllo.json');

  DateTime? get quando => _quando;

  bool get daFare =>
      _quando == null ||
      DateTime.now().difference(_quando!) > const Duration(hours: 24);

  /// L'indirizzo può contenere credenziali: se ne conserva l'impronta.
  static String _chiave(Canale c) =>
      sha1.convert(utf8.encode(c.indirizzo)).toString();

  bool spento(Canale c) => _spenti.contains(_chiave(c));
  bool viaVpn(Canale c) => _vpn.contains(_chiave(c));

  /// Il canale è partito nel player: vale più del controllo. Con [soloVpn] non
  /// si sa se funzioni anche senza.
  bool riuscito(Canale c, {required bool vpn, bool soloVpn = false}) {
    final chiave = _chiave(c);
    var cambiato = _spenti.remove(chiave);
    if (!soloVpn) {
      cambiato |= vpn ? _vpn.add(chiave) : _vpn.remove(chiave);
    }
    if (cambiato) _salva();
    return cambiato;
  }

  /// Prova tutti i canali, due volte quelli che non rispondono e poi con la
  /// VPN. Con [soloVpn] non si collega mai direttamente. Restituisce un errore
  /// se non risponde nessuno: manca la rete, e il risultato di prima resta.
  Future<String?> esegui(
    List<Canale> canali, {
    String? Function()? proxy,
    bool soloVpn = false,
    bool Function()? occupato,
  }) async {
    if (avanzamento.value != null) return null;
    final unici = {for (final c in canali) _chiave(c): c};
    if (unici.isEmpty) return null;
    avanzamento.value = (0, unici.length);
    try {
      String? via() => proxy?.call();
      if (soloVpn && via() == null) return 'La VPN non è collegata.';
      Future<Map<String, Canale>> giro(
        Map<String, Canale> quali, {
        required bool vpn,
        int insieme = 12,
        bool conta = false,
      }) => _falliti(quali, insieme, occupato, (c) async {
        final p = vpn ? via() : null;
        final esito = vpn && p == null ? false : await prova(c, proxy: p);
        if (conta) {
          avanzamento.value = (avanzamento.value!.$1 + 1, unici.length);
        }
        return esito ?? true;
      });

      final primi = await giro(unici, vpn: soloVpn, conta: true);
      if (primi.length == unici.length) {
        return 'Nessun canale risponde: controlla la connessione.';
      }
      // Con meno richieste insieme: un server lento non è un canale spento.
      var falliti = await giro(primi, vpn: soloVpn, insieme: 6);
      final conVpn = <String>{};
      if (soloVpn) {
        conVpn.addAll(unici.keys.where((k) => !falliti.containsKey(k)));
        // Se è caduta a metà i risultati non dicono nulla.
        if (via() == null) return 'La VPN si è scollegata.';
      } else if (via() != null) {
        final ancora = await giro(falliti, vpn: true, insieme: 6);
        conVpn.addAll(falliti.keys.where((k) => !ancora.containsKey(k)));
        falliti = ancora;
      }
      // Se la rete è caduta a metà, non risponde più nemmeno chi andava.
      final buoni = Map.fromEntries(
        unici.entries.where((v) => !primi.containsKey(v.key)).take(5),
      );
      final persi = await giro(buoni, vpn: soloVpn);
      if (persi.length == buoni.length) {
        return 'La connessione si è interrotta: controllo da ripetere.';
      }
      _spenti = falliti.keys.toSet();
      // Senza VPN collegata si ricorda ciò che già si sapeva.
      _vpn = soloVpn
          ? _vpn
          : via() == null
          ? _vpn.where(_spenti.contains).toSet()
          : conVpn;
      _quando = DateTime.now();
      _salva();
      return null;
    } finally {
      avanzamento.value = null;
    }
  }

  /// I canali per cui [risponde] è falso; al massimo due per server insieme.
  static Future<Map<String, Canale>> _falliti(
    Map<String, Canale> canali,
    int insieme,
    bool Function()? occupato,
    Future<bool> Function(Canale) risponde,
  ) async {
    final coda = canali.entries.toList();
    final attivi = <String, int>{};
    final falliti = <String, Canale>{};
    Future<void> lavora() async {
      while (coda.isNotEmpty) {
        final i = occupato?.call() ?? false
            ? -1
            : coda.indexWhere((v) => (attivi[_server(v.value)] ?? 0) < 2);
        if (i < 0) {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          continue;
        }
        final MapEntry(:key, :value) = coda.removeAt(i);
        final server = _server(value);
        attivi.update(server, (n) => n + 1, ifAbsent: () => 1);
        try {
          if (!await risponde(value)) falliti[key] = value;
        } finally {
          attivi[server] = attivi[server]! - 1;
        }
      }
    }

    await Future.wait([for (var i = 0; i < insieme; i++) lavora()]);
    return falliti;
  }

  static String _server(Canale c) => Uri.tryParse(c.indirizzo)?.host ?? '';

  void _salva() {
    try {
      Directory(cartella).createSync(recursive: true);
      _file.writeAsStringSync(
        jsonEncode({
          'quando': (_quando ?? DateTime.fromMillisecondsSinceEpoch(0))
              .toIso8601String(),
          'spenti': [..._spenti],
          'vpn': [..._vpn],
        }),
      );
    } on FileSystemException catch (e) {
      debugPrint('Controllo non salvato: $e');
    }
  }
}
