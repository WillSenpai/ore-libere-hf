import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../stato.dart';

class PaginaBenvenuto extends StatefulWidget {
  const PaginaBenvenuto({super.key, this.errore, this.annullabile = false});

  final String? errore;

  /// Vero quando si cambia un token già impostato.
  final bool annullabile;

  @override
  State<PaginaBenvenuto> createState() => _PaginaBenvenutoState();
}

class _PaginaBenvenutoState extends State<PaginaBenvenuto> {
  final _token = TextEditingController();
  late String? _errore = widget.errore;
  bool _attesa = false;

  @override
  void dispose() {
    _token.dispose();
    super.dispose();
  }

  Future<void> _conferma() async {
    if (_attesa || _token.text.trim().isEmpty) return;
    setState(() {
      _attesa = true;
      _errore = null;
    });
    try {
      await Ambito.di(context).usaToken(_token.text.trim());
      if (mounted && widget.annullabile) Navigator.pop(context);
    } catch (e) {
      if (mounted) setState(() => _errore = '$e');
    } finally {
      if (mounted) setState(() => _attesa = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final testi = Theme.of(context).textTheme;
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: 16,
              children: [
                Text('Collega TMDB', style: testi.headlineMedium),
                const Text(
                  'Locandine, trame e cast arrivano da TMDB. Incolla il tuo '
                  '"API Read Access Token", quello lungo: resta solo su questo '
                  'computer.',
                ),
                TextField(
                  controller: _token,
                  autofocus: true,
                  obscureText: true,
                  onSubmitted: (_) => _conferma(),
                  decoration: InputDecoration(
                    border: const OutlineInputBorder(),
                    labelText: 'API Read Access Token',
                    errorText: _errore,
                    errorMaxLines: 4,
                  ),
                ),
                Row(
                  spacing: 12,
                  children: [
                    FilledButton(
                      onPressed: _attesa ? null : _conferma,
                      child: Text(_attesa ? 'Verifica in corso…' : 'Continua'),
                    ),
                    TextButton(
                      onPressed: () => launchUrl(
                        Uri.parse('https://www.themoviedb.org/settings/api'),
                      ),
                      child: const Text('Dove lo trovo'),
                    ),
                    if (widget.annullabile)
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Annulla'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
