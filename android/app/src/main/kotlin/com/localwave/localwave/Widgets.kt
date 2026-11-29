package com.localwave.localwave

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.view.KeyEvent
import android.widget.RemoteViews
import java.io.File
import kotlin.math.min

/** Home-screen widgets: state store + rendering shared by all three. */
object LocalWaveWidgets {
    private const val PREFS = "localwave_widgets"
    private const val ART_FILE = "widget_art.png"

    /** Called from Dart whenever the song, play state or lyric line changes. */
    fun update(ctx: Context, title: String, artist: String, line: String, playing: Boolean, art: ByteArray?, clearArt: Boolean) {
        ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit()
            .putString("title", title)
            .putString("artist", artist)
            .putString("line", line)
            .putBoolean("playing", playing)
            .apply()
        val f = File(ctx.filesDir, ART_FILE)
        if (art != null) {
            try {
                val bmp = BitmapFactory.decodeByteArray(art, 0, art.size)
                if (bmp != null) f.outputStream().use { bmp.compress(Bitmap.CompressFormat.PNG, 100, it) }
            } catch (_: Throwable) {}
        } else if (clearArt && f.exists()) {
            f.delete()
        }
        refreshAll(ctx)
    }

    fun refreshAll(ctx: Context) {
        val mgr = AppWidgetManager.getInstance(ctx)
        val art = loadArt(ctx)
        for ((cls, render) in listOf<Pair<Class<*>, (Context, Bitmap?) -> RemoteViews>>(
            NowPlayingWidget::class.java to ::nowPlayingViews,
            VinylWidget::class.java to ::vinylViews,
            LyricsWidget::class.java to ::lyricsViews,
        )) {
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, cls))
            if (ids.isNotEmpty()) mgr.updateAppWidget(ids, render(ctx, art))
        }
    }

    private fun prefs(ctx: Context) = ctx.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    private fun loadArt(ctx: Context): Bitmap? {
        val f = File(ctx.filesDir, ART_FILE)
        return if (f.exists()) try { BitmapFactory.decodeFile(f.path) } catch (_: Throwable) { null } else null
    }

    // ─── Pending intents ──────────────────────────────────────
    private fun openApp(ctx: Context): PendingIntent = PendingIntent.getActivity(
        ctx, 100,
        Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
    )

    /** Sends a media key to audio_service's receiver (works even if the app is closed). */
    private fun mediaKey(ctx: Context, keyCode: Int): PendingIntent {
        val intent = Intent(Intent.ACTION_MEDIA_BUTTON)
            .setComponent(ComponentName(ctx, com.ryanheise.audioservice.MediaButtonReceiver::class.java))
            .putExtra(Intent.EXTRA_KEY_EVENT, KeyEvent(KeyEvent.ACTION_DOWN, keyCode))
        return PendingIntent.getBroadcast(ctx, keyCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun playIcon(playing: Boolean) = if (playing) R.drawable.ic_w_pause else R.drawable.ic_w_play

    // ─── Layouts ──────────────────────────────────────────────
    private fun nowPlayingViews(ctx: Context, art: Bitmap?): RemoteViews {
        val p = prefs(ctx)
        val v = RemoteViews(ctx.packageName, R.layout.widget_now_playing)
        v.setTextViewText(R.id.w_title, p.getString("title", null) ?: "LocalWave")
        v.setTextViewText(R.id.w_artist, p.getString("artist", null) ?: "Tap to open")
        v.setTextViewText(R.id.w_line, p.getString("line", "") ?: "")
        if (art != null) v.setImageViewBitmap(R.id.w_art, rounded(art, 220, 28f))
        else v.setImageViewResource(R.id.w_art, R.mipmap.ic_launcher)
        v.setImageViewResource(R.id.w_play, playIcon(p.getBoolean("playing", false)))
        v.setOnClickPendingIntent(R.id.w_root, openApp(ctx))
        v.setOnClickPendingIntent(R.id.w_play, mediaKey(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        v.setOnClickPendingIntent(R.id.w_next, mediaKey(ctx, KeyEvent.KEYCODE_MEDIA_NEXT))
        v.setOnClickPendingIntent(R.id.w_prev, mediaKey(ctx, KeyEvent.KEYCODE_MEDIA_PREVIOUS))
        return v
    }

    private fun vinylViews(ctx: Context, art: Bitmap?): RemoteViews {
        val p = prefs(ctx)
        val v = RemoteViews(ctx.packageName, R.layout.widget_vinyl)
        v.setImageViewBitmap(R.id.w_vinyl, vinyl(art, 360))
        v.setImageViewResource(R.id.w_play, playIcon(p.getBoolean("playing", false)))
        v.setOnClickPendingIntent(R.id.w_root, openApp(ctx))
        v.setOnClickPendingIntent(R.id.w_vinyl, openApp(ctx))
        v.setOnClickPendingIntent(R.id.w_play, mediaKey(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        return v
    }

    private fun lyricsViews(ctx: Context, art: Bitmap?): RemoteViews {
        val p = prefs(ctx)
        val v = RemoteViews(ctx.packageName, R.layout.widget_lyrics)
        val line = p.getString("line", "") ?: ""
        val title = p.getString("title", null)
        v.setTextViewText(R.id.w_line, if (line.isNotBlank()) line else if (title != null) "♪" else "Play a song in LocalWave")
        v.setTextViewText(R.id.w_title, if (title != null) "$title · ${p.getString("artist", "")}" else "LocalWave")
        v.setImageViewResource(R.id.w_play, playIcon(p.getBoolean("playing", false)))
        v.setOnClickPendingIntent(R.id.w_root, openApp(ctx))
        v.setOnClickPendingIntent(R.id.w_play, mediaKey(ctx, KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE))
        return v
    }

    // ─── Bitmaps ──────────────────────────────────────────────
    private fun rounded(src: Bitmap, size: Int, radius: Float): Bitmap {
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        val paint = Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG)
        val s = min(src.width, src.height)
        val srcRect = Rect((src.width - s) / 2, (src.height - s) / 2, (src.width + s) / 2, (src.height + s) / 2)
        val dst = RectF(0f, 0f, size.toFloat(), size.toFloat())
        c.drawRoundRect(dst, radius, radius, paint)
        paint.xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC_IN)
        c.drawBitmap(src, srcRect, dst, paint)
        return out
    }

    /** Black record with grooves; the cover is the center label. */
    private fun vinyl(art: Bitmap?, size: Int): Bitmap {
        val out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        val c = Canvas(out)
        val cx = size / 2f
        val r = size / 2f - 2f
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        p.color = Color.parseColor("#0E0E0E")
        c.drawCircle(cx, cx, r, p)
        val groove = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE; strokeWidth = 1.4f; color = Color.parseColor("#2A2A2A")
        }
        var gr = r * 0.95f
        while (gr > r * 0.46f) { c.drawCircle(cx, cx, gr, groove); gr -= r * 0.06f }
        // Shine
        p.shader = LinearGradient(0f, 0f, size.toFloat(), size.toFloat(),
            intArrayOf(Color.parseColor("#30FFFFFF"), Color.TRANSPARENT, Color.parseColor("#20FFFFFF")),
            floatArrayOf(0f, 0.5f, 1f), Shader.TileMode.CLAMP)
        c.drawCircle(cx, cx, r, p)
        p.shader = null
        // Label
        val labelR = r * 0.42f
        if (art != null) {
            val label = rounded(art, (labelR * 2).toInt(), labelR)
            c.drawBitmap(label, cx - labelR, cx - labelR, Paint(Paint.ANTI_ALIAS_FLAG or Paint.FILTER_BITMAP_FLAG))
        } else {
            p.color = Color.parseColor("#1ED760"); c.drawCircle(cx, cx, labelR, p)
        }
        p.color = Color.parseColor("#0A0A0A")
        c.drawCircle(cx, cx, r * 0.05f, p)
        val rim = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            style = Paint.Style.STROKE; strokeWidth = 2f; color = Color.parseColor("#44FFFFFF")
        }
        c.drawCircle(cx, cx, r, rim)
        return out
    }
}

class NowPlayingWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        LocalWaveWidgets.refreshAll(context)
}

class VinylWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        LocalWaveWidgets.refreshAll(context)
}

class LyricsWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) =
        LocalWaveWidgets.refreshAll(context)
}
