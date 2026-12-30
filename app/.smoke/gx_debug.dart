import 'dart:convert';
import 'dart:io';
import '../lib/estrattore.dart';

Future<void> main() async {
  final urls = jsonDecode(await File('/tmp/urls.json').readAsString()) as Map<String, dynamic>;
  final flusso = await risolviPagina(urls['gx'] as String);
  if (flusso == null) { print('null'); return; }
  print('URL: ${flusso.indirizzo}');
  print('Headers: ${flusso.intestazioni}');
}
