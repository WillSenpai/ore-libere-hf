package it.studio.tv

import android.app.Activity
import android.graphics.Color
import android.graphics.Typeface
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.FrameLayout
import android.widget.TextView
import androidx.annotation.OptIn
import androidx.media3.common.AudioAttributes
import androidx.media3.common.C
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.common.PlaybackException
import androidx.media3.common.Player
import androidx.media3.common.util.UnstableApi
import androidx.media3.datasource.DefaultHttpDataSource
import androidx.media3.datasource.HttpDataSource
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory
import androidx.media3.exoplayer.source.ProgressiveMediaSource
import androidx.media3.ui.PlayerView
import androidx.media3.ui.R

/** Riproduce uno stream di rete e riferisce a Flutter la posizione. */
@OptIn(UnstableApi::class)
class PlayerActivity : Activity() {
    private lateinit var player: ExoPlayer
    private lateinit var vista: PlayerView
    private val orologio = Handler(Looper.getMainLooper())
    private var concluso = false

    /** I comandi sono apparsi per un salto: le frecce continuano a saltare. */
    private var saltando = false

    /** Molti addon non dicono il formato: se l'indirizzo non basta si prova. */
    private val formati = ArrayDeque(listOf(null, MimeTypes.APPLICATION_M3U8, MimeTypes.APPLICATION_MPD))

    private val battito = object : Runnable {
        override fun run() {
            riferisci()
            orologio.postDelayed(this, 10_000)
        }
    }

    /** Un server che non manda nulla non deve lasciare lo schermo nero. */
    private val resa = Runnable { chiudi("errore") }

    override fun onCreate(stato: Bundle?) {
        super.onCreate(stato)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        val intestazioni = intent.getBundleExtra("intestazioni")
            ?.let { b -> b.keySet().associateWith { b.getString(it).orEmpty() } }.orEmpty()
        val agente = intestazioni.entries.firstOrNull { it.key.equals("User-Agent", true) }?.value
        // Un torrent deve ancora scaricare i pezzi: il motore si arrende dopo 90 s.
        val torrent = intent.getBooleanExtra("paziente", false)
        val pazienza = if (torrent) 100_000 else 0
        // Solo rete: una playlist non può far aprire i file della TV.
        val rete = DefaultHttpDataSource.Factory()
            .setAllowCrossProtocolRedirects(true)
            .setConnectTimeoutMs(15_000)
            .setReadTimeoutMs(maxOf(20_000, pazienza))
            .setUserAgent(agente ?: "libmpv")
            .setDefaultRequestProperties(intestazioni.filterKeys { !it.equals("User-Agent", true) })

        // Il file di un torrent può essere una playlist travestita da video: i suoi
        // indirizzi si aprirebbero fuori dalla VPN. Vale solo come file.
        if (torrent) formati.apply { clear(); add(null) }
        val sorgenti = if (torrent) ProgressiveMediaSource.Factory(rete) else DefaultMediaSourceFactory(rete)
        player = ExoPlayer.Builder(this, sorgenti)
            .setSeekBackIncrementMs(10_000)
            .setSeekForwardIncrementMs(10_000)
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(C.USAGE_MEDIA)
                    .setContentType(C.AUDIO_CONTENT_TYPE_MOVIE)
                    .build(),
                true,
            )
            .build()
        player.trackSelectionParameters = player.trackSelectionParameters.buildUpon()
            .setPreferredAudioLanguage(intent.getStringExtra("lingua"))
            .build()
        player.addListener(object : Player.Listener {
            override fun onIsPlayingChanged(avanza: Boolean) = riferisci()

            override fun onPlaybackStateChanged(stato: Int) {
                if (stato == Player.STATE_READY) orologio.removeCallbacks(resa)
                if (stato == Player.STATE_ENDED) chiudi("finito")
            }

            override fun onPlayerError(errore: PlaybackException) {
                val formato = errore.errorCode in setOf(
                    PlaybackException.ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED,
                    PlaybackException.ERROR_CODE_PARSING_MANIFEST_MALFORMED,
                )
                if (formato && player.duration == C.TIME_UNSET && formati.isNotEmpty()) apri()
                else chiudi("errore", errore)
            }
        })

        vista = PlayerView(this).apply {
            player = this@PlayerActivity.player
            setShowSubtitleButton(true)
            setShowNextButton(false)
            setShowPreviousButton(false)
            setShowBuffering(PlayerView.SHOW_BUFFERING_ALWAYS)
            controllerShowTimeoutMs = 4_000
        }
        val titolo = TextView(this).apply {
            text = intent.getStringExtra("titolo")
            textSize = 20f
            typeface = Typeface.DEFAULT_BOLD
            setTextColor(Color.WHITE)
            setShadowLayer(6f, 0f, 0f, Color.BLACK)
        }
        vista.setControllerVisibilityListener(
            PlayerView.ControllerVisibilityListener {
                titolo.visibility = it
                if (it != View.VISIBLE) saltando = false
            },
        )
        val margine = (32 * resources.displayMetrics.density).toInt()
        // I comandi di Media3 toccano i bordi, che le TV tagliano.
        val basso = margine / 2
        for (id in listOf(R.id.exo_bottom_bar, R.id.exo_progress)) {
            val pezzo = vista.findViewById<View>(id) ?: continue
            pezzo.layoutParams = (pezzo.layoutParams as ViewGroup.MarginLayoutParams)
                .apply { setMargins(margine, topMargin, margine, bottomMargin + basso) }
        }
        setContentView(
            FrameLayout(this).apply {
                addView(vista)
                addView(
                    titolo,
                    FrameLayout.LayoutParams(-2, -2, Gravity.TOP or Gravity.START)
                        .apply { setMargins(margine, margine, margine, 0) },
                )
            },
        )
        vista.requestFocus()

        player.seekTo(intent.getLongExtra("inizio", 0))
        apri()
        orologio.postDelayed(battito, 10_000)
        orologio.postDelayed(resa, maxOf(40_000L, pazienza.toLong()))
    }

    private fun apri() {
        val media = MediaItem.Builder()
            .setUri(intent.getStringExtra("indirizzo"))
            .setMimeType(formati.removeFirst())
            .build()
        player.setMediaItem(media, false)
        player.prepare()
        player.play()
    }

    /** Destra e sinistra spostano subito, senza dover cercare i comandi. */
    override fun dispatchKeyEvent(tasto: KeyEvent): Boolean {
        val verso = when (tasto.keyCode) {
            KeyEvent.KEYCODE_DPAD_LEFT -> -1
            KeyEvent.KEYCODE_DPAD_RIGHT -> 1
            else -> 0
        }
        if (verso == 0) saltando = false
        if (verso != 0 && (saltando || !vista.isControllerFullyVisible)) {
            if (tasto.action == KeyEvent.ACTION_DOWN) {
                saltando = true
                if (verso > 0) player.seekForward() else player.seekBack()
                vista.showController()
            }
            return true
        }
        if (tasto.keyCode == KeyEvent.KEYCODE_BACK) return super.dispatchKeyEvent(tasto)
        return vista.dispatchKeyEvent(tasto) || super.dispatchKeyEvent(tasto)
    }

    private fun dati() = mapOf(
        "posizione" to player.currentPosition,
        "durata" to player.duration.coerceAtLeast(0),
        "avanza" to player.isPlaying,
    )

    private fun riferisci() {
        if (!concluso) MainActivity.riferisci("posizione", dati())
    }

    private fun chiudi(esito: String, errore: PlaybackException? = null) {
        if (concluso) return
        val codice = generateSequence<Throwable>(errore) { it.cause }
            .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
            .firstOrNull()?.responseCode
        MainActivity.riferisci(
            "fine",
            dati() + mapOf("esito" to esito, "http" to codice, "errore" to errore?.errorCodeName),
        )
        concluso = true
        finish()
    }

    /** Col tasto Home si libera la memoria: il punto è salvato. */
    override fun onStop() {
        chiudi("chiuso")
        super.onStop()
    }

    override fun onDestroy() {
        orologio.removeCallbacksAndMessages(null)
        vista.visibility = View.GONE
        player.release()
        super.onDestroy()
    }
}
