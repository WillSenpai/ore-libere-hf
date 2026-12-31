import 'dart:async';

import 'package:flutter/services.dart';

import 'stream.dart';

/// Com'è finita una riproduzione.
class EsitoVisione {
  const EsitoVisione(
    this.esito,
    this.posizione,
    this.durata, {
    this.errore,
    this.http,
  });

  /// "chiuso", "finito" o "errore".
  final String esito;
  final Duration posizione;
  final Duration durata;
  final String? errore;
  final int? http;
}

/// Ciò che si chiede ad Android: cartella dei dati, formati e player.
class Ponte {
  Ponte() {
    _canale.setMethodCallHandler(_ricevi);
  }

  static const _canale = MethodChannel('studio/tv');

  void Function(Duration posizione, Duration durata, bool avanza)? _segui;
  Completer<EsitoVisione>? _fine;

  Future<String> cartella() async =>
      (await _canale.invokeMethod<String>('cartella'))!;

  /// Dove Android tiene i programmi dell'app: gli unici che si possono avviare.
  Future<String> programmi() async =>
      (await _canale.invokeMethod<String>('programmi'))!;

  Future<Capacita> capacita() async {
    final m = await _canale.invokeMapMethod<String, bool>('capacita');
    return Capacita(quattroK: m?['4k'] ?? false, av1: m?['av1'] ?? false);
  }

  /// Tiene acceso lo schermo: la TV si spegne se nessuno tocca il telecomando.
  Future<void> sveglia(bool si) => _canale.invokeMethod('sveglia', si);

  /// Chiede un testo con la tastiera della TV; null se si annulla.
  Future<String?> scrivi(String titolo, String iniziale) =>
      _canale.invokeMethod('scrivi', {'titolo': titolo, 'iniziale': iniziale});

  /// Apre il player; termina quando si chiude. Con [paziente] aspetta a lungo i
  /// dati che mancano: un torrent li deve ancora scaricare.
  Future<EsitoVisione> guarda(
    String indirizzo, {
    required String titolo,
    required String lingua,
    required Map<String, String> intestazioni,
    required Duration inizio,
    required void Function(Duration posizione, Duration durata, bool avanza)
    segui,
    bool paziente = false,
  }) async {
    final fine = _fine = Completer();
    _segui = segui;
    await _canale.invokeMethod<void>('guarda', {
      'indirizzo': indirizzo,
      'titolo': titolo,
      'lingua': lingua,
      'intestazioni': intestazioni,
      'inizio': inizio.inMilliseconds,
      'paziente': paziente,
    });
    return fine.future;
  }

  Future<void> _ricevi(MethodCall c) async {
    final d = (c.arguments as Map).cast<String, Object?>();
    Duration ms(String nome) => Duration(milliseconds: d[nome] as int? ?? 0);
    switch (c.method) {
      case 'posizione':
        _segui?.call(ms('posizione'), ms('durata'), d['avanza'] == true);
      case 'fine':
        _segui = null;
        _fine?.complete(
          EsitoVisione(
            d['esito'] as String,
            ms('posizione'),
            ms('durata'),
            errore: d['errore'] as String?,
            http: d['http'] as int?,
          ),
        );
        _fine = null;
    }
  }
}
