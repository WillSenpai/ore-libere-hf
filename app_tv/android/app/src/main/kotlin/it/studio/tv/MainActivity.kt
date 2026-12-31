package it.studio.tv

import android.app.AlertDialog
import android.content.Context
import android.content.Intent
import android.graphics.drawable.GradientDrawable
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.os.Bundle
import android.text.InputType
import android.view.ContextThemeWrapper
import android.view.Gravity
import android.view.WindowManager
import android.view.inputmethod.EditorInfo
import android.widget.EditText
import android.widget.FrameLayout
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
                    "programmi" -> esito.success(applicationInfo.nativeLibraryDir)
                    "capacita" -> esito.success(capacita())
                    "sveglia" -> {
                        val tieni = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                        if (chiamata.arguments == true) window.addFlags(tieni)
                        else window.clearFlags(tieni)
                        esito.success(null)
                    }
                    "scrivi" -> scrivi(
                        chiamata.argument<String>("titolo").orEmpty(),
                        chiamata.argument<String>("iniziale").orEmpty(),
                        esito,
                    )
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
                                .putExtra("paziente", chiamata.argument<Boolean>("paziente") == true)
                                .putExtra("intestazioni", intestazioni),
                        )
                        esito.success(null)
                    }
                    else -> esito.notImplemented()
                }
            }
        }
    }

    /**
     * Chiede un testo con un campo di Android: in quelli di Flutter le frecce
     * del telecomando non raggiungono la tastiera della TV.
     */
    private fun scrivi(titolo: String, iniziale: String, esito: MethodChannel.Result) {
        var testo: String? = null
        val campo = EditText(ContextThemeWrapper(this, R.style.FinestraTesto)).apply {
            setText(iniziale)
            setSelection(text.length)
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT
            imeOptions = EditorInfo.IME_ACTION_SEARCH
            // Scendendo si arriva a "Conferma", non ad "Annulla".
            nextFocusDownId = android.R.id.button1
        }
        val bordo = (20 * resources.displayMetrics.density).toInt()
        val finestra = AlertDialog.Builder(this, R.style.FinestraTesto)
            .setTitle(titolo)
            .setView(FrameLayout(this).apply {
                setPadding(bordo, bordo / 2, bordo, 0)
                addView(campo)
            })
            .setPositiveButton("Conferma") { _, _ -> testo = campo.text.toString() }
            .setNegativeButton("Annulla", null)
            // Si passa sempre di qui, anche con Indietro: chi aspetta riceve
            // una risposta sola.
            .setOnDismissListener { esito.success(testo) }
            .create()
        campo.setOnEditorActionListener { _, _, _ ->
            testo = campo.text.toString()
            finestra.dismiss()
            true
        }
        finestra.window?.apply {
            setGravity(Gravity.TOP)
            setBackgroundDrawable(GradientDrawable().apply {
                setColor(getColor(R.color.rialzo))
                cornerRadius = bordo / 2f
            })
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE)
        }
        finestra.show()
        campo.requestFocus()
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
