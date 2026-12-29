import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';

/// Un punto di visione: dove ci si è arrivati in un titolo degli addon.
class Punto {
  const Punto({
    required this.chiave,
    required this.posizioneMs,
    required this.durataMs,
    required this.visto,
    required this.titolo,
    required this.quando,
  });

  /// La chiave del titolo: l'id Stremio (es. "tt1375666" per un film,
  /// "tt1375666:2:5" per un episodio). Gli stream non hanno un'id nel
  /// database del core, quindi qui si tiene traccia a parte.
  final String chiave;

  /// Posizione in millisecondi, o zero se finita.
  final int posizioneMs;

  /// Durata totale in millisecondi, per sapere quanto manca alla fine.
  final int durataMs;

  /// Vero oltre il 90% della durata: il punto si azzera e non si riprende.
  final bool visto;

  /// Il titolo, per mostrarlo dove serve.
  final String titolo;

  /// Momento dell'ultimo salvataggio: decide il più recente in cima.
  final int quando;

  Map<String, Object?> aJson() => {
    'chiave': chiave,
    'posizioneMs': posizioneMs,
    'durataMs': durataMs,
    'visto': visto,
    'titolo': titolo,
    'quando': quando,
  };

  static Punto daJson(Map<String, Object?> json) => Punto(
    chiave: json['chiave']! as String,
    posizioneMs: json['posizioneMs']! as int,
    durataMs: json['durataMs']! as int,
    visto: json['visto']! as bool,
    titolo: json['titolo']! as String,
    quando: json['quando']! as int,
  );
}

/// Ricorda dove ci si è arrivati nei titoli degli addon, che nel database del
/// core non esistono: un file JSON in cartella, accanto a controllo.json, una
/// voce per titolo. Serve alla ripresa da dove si era interrotto e alla
/// sezione "in corso".
class Cronologia {
  Cronologia(this.cartella) {
    try {
      final lista = jsonDecode(_file.readAsStringSync()) as List;
      for (final v in lista) {
        final punto = Punto.daJson(v as Map<String, Object?>);
        _punti[punto.chiave] = punto;
      }
    } catch (_) {
      // Mai eseguito, o file vecchio: si riparte da zero.
    }
  }

  final String cartella;
  final Map<String, Punto> _punti = {};

  File get _file => File('$cartella${Platform.pathSeparator}cronologia.json');

  /// Conserva il punto di visione. Oltre il 90% della durata il titolo è
  /// finito: la posizione si azzera e non si propone più la ripresa.
  void salva({
    required String chiave,
    required int posizioneMs,
    required int durataMs,
    required String titolo,
  }) {
    if (durataMs <= 0) return;
    final visto = posizioneMs * 10 >= durataMs * 9;
    _punti[chiave] = Punto(
      chiave: chiave,
      posizioneMs: visto ? 0 : posizioneMs,
      durataMs: durataMs,
      visto: visto,
      titolo: titolo,
      quando: DateTime.now().millisecondsSinceEpoch,
    );
    try {
      final lista = _punti.values.map((p) => p.aJson()).toList();
      _file.writeAsStringSync(jsonEncode(lista));
    } catch (e) {
      debugPrint('Cronologia: salvataggio fallito: $e');
    }
  }

  /// Da dove riprendere, o null se il titolo è nuovo o finito.
  Duration? posizioneDi(String chiave) {
    final punto = _punti[chiave];
    if (punto == null || punto.visto) return null;
    final d = Duration(milliseconds: punto.posizioneMs);
    return d > const Duration(seconds: 5) ? d : null;
  }

  /// True se il titolo è stato portato fino alla fine.
  bool visto(String chiave) => _punti[chiave]?.visto ?? false;

  /// I titoli a cui si è arrivati ma non finiti, dal più recente.
  List<Punto> inCorso({int max = 10}) {
    final lista = _punti.values.where((p) => !p.visto).toList()
      ..sort((a, b) => b.quando.compareTo(a.quando));
    return lista.take(max).toList();
  }
}
