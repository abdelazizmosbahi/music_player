package com.localwave.localwave

import android.media.audiofx.Visualizer
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

/**
 * Real-time spectrum of the app's OWN playback (Android Visualizer attached to
 * the player's audio session). Android requires RECORD_AUDIO for this API, but
 * nothing is recorded from the microphone.
 *
 * Streams [BANDS] log-spaced levels (0..1) to Dart about 20 times a second.
 */
object AudioVisualizer : EventChannel.StreamHandler {
    private const val BANDS = 48
    private val main = Handler(Looper.getMainLooper())
    private var sink: EventChannel.EventSink? = null
    private var visualizer: Visualizer? = null
    private var sessionId = -1
    private val peak = FloatArray(BANDS) { 1e-3f } // slow auto-gain per band

    override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
        sink = events
    }

    override fun onCancel(arguments: Any?) {
        sink = null
        stop()
    }

    /** Returns false if the visualizer couldn't be created (no permission, etc.). */
    fun start(session: Int): Boolean {
        if (session == sessionId && visualizer != null) return true
        stop()
        return try {
            val v = Visualizer(session)
            v.enabled = false
            v.captureSize = Visualizer.getCaptureSizeRange()[1].coerceAtMost(1024)
            v.setDataCaptureListener(object : Visualizer.OnDataCaptureListener {
                override fun onWaveFormDataCapture(vis: Visualizer?, waveform: ByteArray?, rate: Int) {}
                override fun onFftDataCapture(vis: Visualizer?, fft: ByteArray?, rate: Int) {
                    if (fft != null) emit(bands(fft))
                }
            }, Visualizer.getMaxCaptureRate(), false, true)
            v.enabled = true
            visualizer = v
            sessionId = session
            true
        } catch (e: Throwable) {
            visualizer = null
            sessionId = -1
            false
        }
    }

    fun stop() {
        try {
            visualizer?.enabled = false
            visualizer?.release()
        } catch (_: Throwable) {}
        visualizer = null
        sessionId = -1
    }

    private fun emit(levels: DoubleArray) {
        main.post { sink?.success(levels.toList()) }
    }

    /** FFT bytes → log-spaced band levels with per-band auto-gain. */
    private fun bands(fft: ByteArray): DoubleArray {
        val n = fft.size / 2 // complex bins
        val mags = FloatArray(n)
        for (k in 1 until n) {
            val re = fft[2 * k].toFloat()
            val im = fft[2 * k + 1].toFloat()
            mags[k] = hypot(re, im)
        }
        val out = DoubleArray(BANDS)
        val minBin = 1.0
        val maxBin = (n - 1).toDouble()
        for (b in 0 until BANDS) {
            val lo = (minBin * (maxBin / minBin).pow(b.toDouble() / BANDS)).toInt()
            val hi = max(lo + 1, (minBin * (maxBin / minBin).pow((b + 1).toDouble() / BANDS)).toInt())
            var sum = 0f
            var count = 0
            for (k in lo until min(hi, n)) { sum += mags[k]; count++ }
            val avg = if (count > 0) sum / count else 0f
            // dB-ish compression, then normalize by a slowly decaying peak.
            val v = log10(1f + avg) .toFloat()
            peak[b] = max(v, peak[b] * 0.995f)
            out[b] = (v / max(peak[b], 0.15f)).toDouble().coerceIn(0.0, 1.0)
        }
        return out
    }
}
