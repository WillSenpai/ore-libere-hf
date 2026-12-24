import 'package:material_ui/material_ui.dart';

import 'addon.dart';

/// Pagina per sfogliare e guardare film dagli addon Stremio.
class PaginaFilm extends StatelessWidget {
  const PaginaFilm({super.key});

  @override
  Widget build(BuildContext context) => const PaginaAddon(
    key: ValueKey('movie'),
    tipo: 'movie',
    icona: Icons.movie_outlined,
    plurale: 'film',
  );
}
