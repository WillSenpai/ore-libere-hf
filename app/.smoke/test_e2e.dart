import 'dart:io';
import '../lib/estrattore.dart';

Future<void> main() async {
  // Provider dd - usa cookie hardcoded
  final dd = await risolviPagina('https://tvvoo.online/proxy?url=https%3A%2F%2Fvidsrc.me%2Fembed.php%3Fv%3Dtt0111161');
  if (dd != null) {
    print('✅ dd: ${dd.indirizzo.substring(0, 60)}...');
  } else {
    print('❌ dd: null');
  }
  
  // Provider gx - MixDrop con P.A.C.K.E.R
  final gx = await risolviPagina('https://tvvoo.online/proxy?url=https%3A%2F%2Fembed.su%2Fembed%2Fplay%2Ftt0111161');
  if (gx != null) {
    print('✅ gx: ${gx.indirizzo.substring(0, 60)}...');
  } else {
    print('❌ gx: null');
  }
  
  // Provider voe - rot13 + doppio base64 + shift
  final voe = await risolviPagina('https://tvvoo.online/proxy?url=https%3A%2F%2Fvoe.sx%2Fe%2Ftest123');
  if (voe != null) {
    print('✅ voe: ${voe.indirizzo.substring(0, 60)}...');
  } else {
    print('❌ voe: null');
  }
}
