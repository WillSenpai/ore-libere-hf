import 'dart:convert';
import 'dart:io';

import 'src/rust/api.dart';
import 'src/rust/modelli.dart';
import 'src/rust/stremio.dart';

/// Il titolo su TMDB che corrisponde alla voce di un addon, o `null`. [cerca] è
/// la ricerca per nome del catalogo.
Future<Titolo?> titoloDiVoce(
  Future<List<Titolo>> Function(String nome) cerca, {
  required String cartella,
  required String tipo,
  required VoceCanale voce,
}) async {
  final wanted = tipo == 'movie' ? Tipo.film : Tipo.serie;
  final nome = (voce.nome ?? '').trim();
  // Il resto lo carica la scheda.
  Titolo titolo(int id) => Titolo(
    tipo: wanted,
    tmdbId: id,
    titolo: nome,
    titoloOriginale: nome,
    trama: '',
    voto: 0,
    popolarita: 0,
  );

  // Con l'id di TMDB non c'è niente da cercare: il nome può trarre in inganno.
  final suo = RegExp(r'^tmdb:(\d+)$').firstMatch(voce.id);
  if (suo != null) return titolo(int.parse(suo[1]!));

  // 1) Con l'id IMDb, TMDB lo traduce col proprio endpoint di ricerca.
  if (RegExp(r'^tt\d+').hasMatch(voce.id)) {
    try {
      final token = (await tokenSalvato(cartellaDati: cartella))?.trim();
      if (token != null && token.isNotEmpty) {
        final id = await _trovaIdImdb(token, voce.id);
        if (id != null) {
          return titolo(id);
        }
      }
    } catch (_) {
      // Chiave assente o rete che non risponde: si prova col nome.
    }
  }

  // 2) Col nome: la ricerca di TMDB, tenendo il primo risultato del tipo
  //    giusto. L'anteprima carica i dati veri dalla pagina di dettaglio.
  if (nome.isNotEmpty) {
    try {
      final risultati = await cerca(nome).timeout(const Duration(seconds: 8));
      for (final r in risultati) {
        if (r.tipo == wanted) return r;
      }
    } catch (_) {
      // Errore di rete: nessun anteprima, si ripiega sullo stream.
    }
  }
  return null;
}

/// L'id TMDB di un titolo noto per il suo id IMDb, o `null`.
Future<int?> _trovaIdImdb(String token, String externalId) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 6);
  try {
    final richiesta = await client.getUrl(
      Uri.parse(
        'https://api.themoviedb.org/3/find/$externalId'
        '?external_source=imdb_id&language=it-IT',
      ),
    );
    richiesta.headers.set(HttpHeaders.authorizationHeader, 'Bearer $token');
    richiesta.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final risposta = await richiesta.close().timeout(
      const Duration(seconds: 8),
    );
    if (risposta.statusCode != 200) return null;
    final dati = jsonDecode(
      await risposta.transform(utf8.decoder).join(),
    ) as Map<String, dynamic>;
    for (final chiave in const ['movie_results', 'tv_results']) {
      final elenco = dati[chiave] as List?;
      if (elenco == null || elenco.isEmpty || elenco.first is! Map) continue;
      final id = (elenco.first as Map<String, dynamic>)['id'];
      if (id is int) return id;
      return int.tryParse(id?.toString() ?? '');
    }
    return null;
  } finally {
    client.close(force: true);
  }
}
