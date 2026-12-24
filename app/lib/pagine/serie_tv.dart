import 'package:material_ui/material_ui.dart';

import 'addon.dart';

/// Pagina per sfogliare e guardare serie TV dagli addon Stremio.
class PaginaSerieTv extends StatelessWidget {
  const PaginaSerieTv({super.key});

  @override
  Widget build(BuildContext context) => const PaginaAddon(
    key: ValueKey('series'),
    tipo: 'series',
    icona: Icons.tv_outlined,
    plurale: 'serie TV',
  );
}
