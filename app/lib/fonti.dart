import 'src/rust/api.dart';
import 'src/rust/stremio.dart';

/// Catalogo integrato: non chiede chiave né configurazione e fornisce i
/// cataloghi di film e serie (i più noti, tra cui "Top") senza dipendere da
/// addon che l'utente deve aggiungere.
const Addon cinemeta = Addon(
  id: 'cinemeta',
  nome: 'Cinemeta',
  base: 'https://v3-cinemeta.strem.io',
  tipi: ['movie', 'series'],
);

/// Interroga tutti [addons] in parallelo e unisce i risultati, togliendo i
/// duplicati. Un errore di una singola fonte non affonda le altre: quella
/// fonte semplicemente non contribuisce.
Future<List<SorgenteStream>> flussiDaTutti(
  List<Addon> addons, {
  required String tipo,
  required String id,
}) async {
  final risultati = await Future.wait([
    for (final a in addons)
      flussiStremio(
        addon: a,
        tipo: tipo,
        id: id,
      ).catchError((_) => const <SorgenteStream>[]),
  ]);
  final visti = <String>{};
  final tutti = <SorgenteStream>[];
  for (final flussi in risultati) {
    for (final s in flussi) {
      // 🔧 FIX: Elimina gli stream FHD con 🚀 (non funzionanti)
      final nome = (s.nome ?? '').trim();
      if (nome.contains('🚀') && nome.contains('FHD')) {
        continue;
      }
      final chiave =
          s.url ?? s.infoHash ?? s.externalUrl ?? '${s.addon}:${s.nome}';
      if (visti.add(chiave)) tutti.add(s);
    }
  }
  return tutti;
}

/// Gli episodi della prima fonte che li elenca: molti cataloghi non li
/// forniscono, quindi non ci si lega a un solo addon.
Future<List<EpisodioAddon>> episodiDaTutti(
  List<Addon> addons, {
  required String id,
}) async {
  for (final a in addons) {
    try {
      final episodi = await episodiStremio(addon: a, id: id);
      if (episodi.isNotEmpty) return episodi;
    } catch (_) {
      // Si prova la fonte successiva.
    }
  }
  return const [];
}

/// Il primo addon che ha un catalogo per [tipo], con i suoi cataloghi. Se
/// nessuno ne ha, restituisce il primo addon disponibile senza cataloghi: la
/// pagina mostra comunque il messaggio giusto invece di rimanere muta.
Future<(Addon?, List<CatalogoAddon>)> catalogoPrimaFonte(
  List<Addon> addons, {
  required String tipo,
}) async {
  for (final a in addons) {
    try {
      final cataloghi = await cataloghiStremio(addon: a, tipo: tipo);
      if (cataloghi.isNotEmpty) return (a, cataloghi);
    } catch (_) {
      // Si prova la fonte successiva.
    }
  }
  return (addons.isEmpty ? null : addons.first, const <CatalogoAddon>[]);
}
