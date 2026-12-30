import 'package:flutter/foundation.dart';

import 'src/rust/api.dart';
import 'src/rust/modelli.dart';

/// Una riproduzione di un file o di uno stream: conta il tempo guardato davvero
/// e salva il punto, sempre sulla stessa sessione.
class Registrazione {
  Registrazione(this._studio, {this.video, this.opera});

  final Studio _studio;
  final int? video;
  final RifOpera? opera;

  final _guardato = Stopwatch();
  int? _sessione;

  /// I salvataggi vanno uno dopo l'altro: il primo dà l'id agli altri.
  Future<void> _coda = Future.value();

  /// Termina quando ogni salvataggio chiesto finora è avvenuto.
  Future<void> get salvato => _coda;

  /// Il video avanza: in pausa o in attesa di dati il tempo non conta.
  void scorre(bool si) => si ? _guardato.start() : _guardato.stop();

  /// Termina a salvataggio avvenuto. [guardato] sostituisce il conteggio di qui.
  Future<void> salva(
    Duration posizione,
    Duration durata, {
    Duration? guardato,
  }) {
    final r = (guardato ?? _guardato.elapsed).inMilliseconds;
    return _coda = _coda.then((_) async {
      try {
        _sessione =
            await _studio.registra(
              riproduzione: Riproduzione(
                video: video,
                opera: opera,
                posizioneMs: posizione.inMilliseconds,
                durataMs: durata.inMilliseconds,
                guardatiMs: r,
                sessione: _sessione,
              ),
            ) ??
            _sessione;
      } catch (e) {
        debugPrint('Punto non salvato: $e');
      }
    });
  }
}

/// Gli stati dei titoli, da cercare con l'id di TMDB o con quello degli addon.
class Segni {
  Segni(List<StatoTitolo> stati) {
    for (final s in stati) {
      if (s.tmdbId != null) _tmdb[(s.tipo, s.tmdbId!)] = s;
      for (final id in s.addonId) {
        _addon.putIfAbsent((s.tipo, id), () => s);
      }
    }
  }

  final _tmdb = <(Tipo, int), StatoTitolo>{};
  final _addon = <(Tipo, String), StatoTitolo>{};

  StatoTitolo? diTmdb(Tipo tipo, int id) => _tmdb[(tipo, id)];
  StatoTitolo? diAddon(Tipo tipo, String id) => _addon[(tipo, id)];
}

/// "S1 E2", o niente per un film.
String? siglaOpera(RifOpera o) =>
    o.tipo == Tipo.serie ? 'S${o.stagione} E${o.episodio}' : null;

String nomeOpera(RifOpera o) => [o.titolo, ?siglaOpera(o)].join(' · ');
