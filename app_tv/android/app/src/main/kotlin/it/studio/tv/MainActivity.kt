package it.studio.tv

import android.content.Context
import android.content.Intent
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private var motore: FlutterEngine? = null
        private var canale: MethodChannel? = null

        /** Ciò che accade nel player, per chi salva la posizione. */
        fun riferisci(evento: String, dati: Map<String, Any?>) {
            canale?.invokeMethod(evento, dati)
        }
    }

    /**
     * Il motore di Flutter vive quanto l'app, non quanto questa schermata: con
     * poca memoria Android può chiuderla mentre il player è aperto, e la
     * posizione non si salverebbe più.
     */
    override fun provideFlutterEngine(context: Context): FlutterEngine =
        motore ?: FlutterEngine(context.applicationContext).also {
            it.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
            motore = it
        }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        canale = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "studio/tv").apply {
            setMethodCallHandler { chiamata, esito ->
                when (chiamata.method) {
                    "cartella" -> esito.success(filesDir.path)
                    "capacita" -> esito.success(capacita())
                    "sveglia" -> {
                        val tieni = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (chiamata.arguments == true) window.addFlags(tieni)
                        else window.clearFlags(tieni)
                        esito.success(null)
                    }
                    "guarda" -> {
                        val intestazioni = Bundle()
                        chiamata.argument<Map<String, String>>("intestazioni")
                            ?.forEach { (nome, valore) -> intestazioni.putString(nome, valore) }
                        startActivity(
                            Intent(this@MainActivity, PlayerActivity::class.java)
                                .putExtra("indirizzo", chiamata.argument<String>("indirizzo"))
                                .putExtra("titolo", chiamata.argument<String>("titolo"))
                                .putExtra("lingua", chiamata.argument<String>("lingua"))
                                .putExtra("inizio", chiamata.argument<Number>("inizio")?.toLong() ?: 0L)
                                .putExtra("intestazioni", intestazioni),
                        )
                        esito.success(null)
                    }
                    else -> esito.notImplemented()
                }
            }
        }
    }

    /** Quello che il chip video regge: il software non basterebbe. */
    private fun capacita(): Map<String, Boolean> {
        val decoder = MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos
            .filter { !it.isEncoder && !software(it) }
        fun per(tipo: String) = decoder.filter { d -> d.supportedTypes.any { it.equals(tipo, true) } }
        fun quattroK(tipo: String) = per(tipo).any {
            it.getCapabilitiesForType(tipo).videoCapabilities?.isSizeSupported(3840, 2160) == true
        }
        return mapOf("4k" to quattroK("video/hevc"), "av1" to per("video/av01").isNotEmpty())
    }

    private fun software(d: MediaCodecInfo) =
        if (Build.VERSION.SDK_INT >= 29) d.isSoftwareOnly
        else d.name.startsWith("OMX.google.") || d.name.startsWith("c2.android.")
}
