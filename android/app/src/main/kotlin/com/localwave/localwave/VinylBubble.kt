package com.localwave.localwave

import android.animation.ValueAnimator
import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.*
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.text.TextUtils
import android.util.TypedValue
import android.view.*
import android.view.animation.DecelerateInterpolator
import android.view.animation.LinearInterpolator
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import io.flutter.plugin.common.MethodChannel
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.min

/** A record that spins while music plays: cover art as the center label. */
class VinylView(context: Context) : View(context) {
    private var art: Bitmap? = null
    private val discPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#111111") }
    private val groovePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Color.parseColor("#2A2A2A")
        strokeWidth = 1.2f
    }
    private val shinePaint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val labelPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#1ED760") }
    private val holePaint = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#0A0A0A") }
    private val rimPaint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        style = Paint.Style.STROKE
        color = Color.parseColor("#55FFFFFF")
        strokeWidth = 2f
    }
    private val artMatrix = Matrix()
    private var angle = 0f
    private val spinner = ValueAnimator.ofFloat(0f, 360f).apply {
        duration = 6000L // one turn every 6s
        repeatCount = ValueAnimator.INFINITE
        interpolator = LinearInterpolator()
        addUpdateListener {
            angle = it.animatedValue as Float
            invalidate()
        }
    }

    fun setArt(bitmap: Bitmap?) {
        art = bitmap
        invalidate()
    }

    fun setSpinning(spin: Boolean) {
        if (spin) {
            if (spinner.isPaused) spinner.resume() else if (!spinner.isStarted) spinner.start()
        } else if (spinner.isRunning) {
            spinner.pause() // stop where it is, like lifting the needle
        }
    }

    fun release() = spinner.cancel()

    override fun onDraw(canvas: Canvas) {
        val cx = width / 2f
        val cy = height / 2f
        val r = min(width, height) / 2f - 2f

        canvas.save()
        canvas.rotate(angle, cx, cy)
        canvas.drawCircle(cx, cy, r, discPaint)
        // Grooves
        var gr = r * 0.95f
        while (gr > r * 0.45f) {
            canvas.drawCircle(cx, cy, gr, groovePaint)
            gr -= r * 0.07f
        }
        // Center label = cover art (or green label without art)
        val labelR = r * 0.42f
        val bmp = art
        if (bmp != null) {
            val path = Path().apply { addCircle(cx, cy, labelR, Path.Direction.CW) }
            canvas.save()
            canvas.clipPath(path)
            val scale = (labelR * 2) / min(bmp.width, bmp.height).toFloat()
            artMatrix.reset()
            artMatrix.postScale(scale, scale)
            artMatrix.postTranslate(cx - bmp.width * scale / 2f, cy - bmp.height * scale / 2f)
            canvas.drawBitmap(bmp, artMatrix, null)
            canvas.restore()
        } else {
            canvas.drawCircle(cx, cy, labelR, labelPaint)
        }
        canvas.drawCircle(cx, cy, r * 0.06f, holePaint)
        canvas.restore()

        // Light reflection (doesn't rotate)
        shinePaint.shader = LinearGradient(
            cx - r, cy - r, cx + r, cy + r,
            intArrayOf(Color.parseColor("#33FFFFFF"), Color.TRANSPARENT, Color.parseColor("#22FFFFFF")),
            floatArrayOf(0f, 0.5f, 1f), Shader.TileMode.CLAMP
        )
        canvas.drawCircle(cx, cy, r, shinePaint)
        canvas.drawCircle(cx, cy, r, rimPaint)
    }
}


/** Slim handle docked on the screen edge, with little equalizer lines. */
class EdgeBarView(context: Context) : View(context) {
    private val bg = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#E6181818") }
    private val accent = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = Color.parseColor("#1ED760") }
    private var phase = 0f
    private var playing = false
    var onRightEdge = true
        set(v) { field = v; invalidate() }
    private val anim = ValueAnimator.ofFloat(0f, (2 * Math.PI).toFloat()).apply {
        duration = 1200
        repeatCount = ValueAnimator.INFINITE
        interpolator = LinearInterpolator()
        addUpdateListener { phase = it.animatedValue as Float; invalidate() }
    }

    fun setPlaying(p: Boolean) {
        playing = p
        if (p) { if (anim.isPaused) anim.resume() else if (!anim.isStarted) anim.start() }
        else if (anim.isRunning) anim.pause()
        invalidate()
    }

    fun release() = anim.cancel()

    override fun onDraw(canvas: Canvas) {
        val w = width.toFloat()
        val h = height.toFloat()
        val r = w // rounded on the inner side only
        val path = Path()
        if (onRightEdge) {
            path.addRoundRect(RectF(0f, 0f, w + r, h), r, r, Path.Direction.CW)
        } else {
            path.addRoundRect(RectF(-r, 0f, w, h), r, r, Path.Direction.CW)
        }
        canvas.save()
        canvas.clipRect(0f, 0f, w, h)
        canvas.drawPath(path, bg)
        canvas.restore()
        // Three equalizer lines
        val barW = w * 0.16f
        val gap = w * 0.12f
        val total = barW * 3 + gap * 2
        var x = (w - total) / 2
        for (i in 0 until 3) {
            val level = if (playing) 0.35f + 0.65f * (0.5f + 0.5f * kotlin.math.sin(phase + i * 1.9f)) else 0.3f
            val bh = h * 0.42f * level
            canvas.drawRoundRect(RectF(x, h / 2 - bh / 2, x + barW, h / 2 + bh / 2), barW, barW, accent)
            x += barW + gap
        }
    }
}

/**
 * Floating player over other apps while music plays.
 *
 * Collapsed: a slim bar docked on the screen edge.
 * Tap the bar → expands to the spinning vinyl + song/artist.
 * Tap again (or wait) → collapses back to the bar.
 * Long-press → opens LocalWave. Drag to move along the edges; drop on ✕ to hide.
 */
object VinylBubble {
    var channel: MethodChannel? = null

    private const val AUTO_COLLAPSE_MS = 6000L
    private val main = Handler(Looper.getMainLooper())
    private var wm: WindowManager? = null
    private var appContext: Context? = null
    private var root: LinearLayout? = null
    private var vinyl: VinylView? = null
    private var bar: EdgeBarView? = null
    private var info: LinearLayout? = null
    private var titleView: TextView? = null
    private var artistView: TextView? = null
    private var params: WindowManager.LayoutParams? = null
    private var closeTarget: View? = null
    private var onRight = true
    private var expanded = false
    private var playing = false
    private var appInForeground = false
    private val autoCollapse = Runnable { setExpanded(false) }

    private fun dp(ctx: Context, v: Float) =
        TypedValue.applyDimension(TypedValue.COMPLEX_UNIT_DIP, v, ctx.resources.displayMetrics)

    fun canShow(ctx: Context) =
        Build.VERSION.SDK_INT < 23 || Settings.canDrawOverlays(ctx)

    /** Shows (or updates) the floating player. */
    fun update(ctx: Context, title: String, artist: String, isPlaying: Boolean, art: ByteArray?) {
        if (!canShow(ctx)) return
        if (root == null) create(ctx.applicationContext)
        titleView?.text = title
        artistView?.text = artist
        titleView?.isSelected = true // starts the marquee
        if (art != null) {
            val bmp = try { BitmapFactory.decodeByteArray(art, 0, art.size) } catch (_: Throwable) { null }
            vinyl?.setArt(bmp)
        }
        setPlaying(isPlaying)
    }

    fun setPlaying(isPlaying: Boolean) {
        playing = isPlaying
        vinyl?.setSpinning(isPlaying && expanded)
        bar?.setPlaying(isPlaying)
    }

    fun clearArt() = vinyl?.setArt(null)

    /** Hide while LocalWave itself is on screen (the in-app player is there). */
    fun setAppInForeground(foreground: Boolean) {
        appInForeground = foreground
        val r = root ?: return
        r.visibility = if (foreground) View.GONE else View.VISIBLE
        if (foreground) {
            setExpanded(false)
            removeCloseTarget()
        }
    }

    fun hide() {
        main.removeCallbacks(autoCollapse)
        vinyl?.release()
        bar?.release()
        try { root?.let { wm?.removeView(it) } } catch (_: Exception) {}
        removeCloseTarget()
        root = null
        vinyl = null
        bar = null
        info = null
        expanded = false
    }

    private fun overlayType() =
        if (Build.VERSION.SDK_INT >= 26) WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY
        else @Suppress("DEPRECATION") WindowManager.LayoutParams.TYPE_PHONE

    @SuppressLint("ClickableViewAccessibility")
    private fun create(ctx: Context) {
        appContext = ctx
        val wm = ctx.getSystemService(Context.WINDOW_SERVICE) as WindowManager
        this.wm = wm
        val size = dp(ctx, 60f).toInt()

        val vinyl = VinylView(ctx).apply {
            layoutParams = LinearLayout.LayoutParams(size, size).apply {
                marginStart = dp(ctx, 4f).toInt(); marginEnd = dp(ctx, 4f).toInt()
            }
            elevation = dp(ctx, 6f)
            visibility = View.GONE
        }
        val bar = EdgeBarView(ctx).apply {
            layoutParams = LinearLayout.LayoutParams(dp(ctx, 18f).toInt(), dp(ctx, 72f).toInt())
        }
        val title = TextView(ctx).apply {
            setTextColor(Color.WHITE)
            setTypeface(typeface, Typeface.BOLD)
            textSize = 14f
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.MARQUEE // long titles slide
            marqueeRepeatLimit = -1
            isSelected = true
            maxWidth = dp(ctx, 190f).toInt()
        }
        val artist = TextView(ctx).apply {
            setTextColor(Color.parseColor("#B3B3B3"))
            textSize = 12f
            isSingleLine = true
            ellipsize = TextUtils.TruncateAt.END
            maxWidth = dp(ctx, 190f).toInt()
        }
        val info = LinearLayout(ctx).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(dp(ctx, 14f).toInt(), dp(ctx, 8f).toInt(), dp(ctx, 14f).toInt(), dp(ctx, 8f).toInt())
            background = GradientDrawable().apply {
                setColor(Color.parseColor("#E6181818"))
                cornerRadius = dp(ctx, 20f)
            }
            addView(title)
            addView(artist)
            visibility = View.GONE
        }
        // Order for the RIGHT edge: [info][vinyl][bar]; flipped with layoutDirection on the left.
        val root = LinearLayout(ctx).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.CENTER_VERTICAL
            addView(info)
            addView(vinyl)
            addView(bar)
        }

        val metrics = ctx.resources.displayMetrics
        val p = WindowManager.LayoutParams(
            ViewGroup.LayoutParams.WRAP_CONTENT,
            ViewGroup.LayoutParams.WRAP_CONTENT,
            overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_LAYOUT_NO_LIMITS,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.TOP or Gravity.START
            y = (metrics.heightPixels * 0.35f).toInt()
        }

        val touch = makeTouchListener(ctx, root, p)
        vinyl.setOnTouchListener(touch)
        bar.setOnTouchListener(touch)
        info.setOnTouchListener(touch)

        wm.addView(root, p)
        this.root = root
        this.vinyl = vinyl
        this.bar = bar
        this.info = info
        this.titleView = title
        this.artistView = artist
        this.params = p
        onRight = true
        expanded = false
        if (appInForeground) root.visibility = View.GONE
        main.post { relayout() }
    }

    /** Tap / drag / long-press, shared by the bar, the record and the label. */
    @SuppressLint("ClickableViewAccessibility")
    private fun makeTouchListener(ctx: Context, root: View, p: WindowManager.LayoutParams): View.OnTouchListener {
        val slop = ViewConfiguration.get(ctx).scaledTouchSlop
        var downX = 0f; var downY = 0f; var startX = 0; var startY = 0
        var dragging = false
        var longPressed = false
        val longPress = Runnable {
            longPressed = true
            openApp(ctx)
        }
        return View.OnTouchListener { _, e ->
            when (e.actionMasked) {
                MotionEvent.ACTION_DOWN -> {
                    downX = e.rawX; downY = e.rawY
                    startX = p.x; startY = p.y
                    dragging = false; longPressed = false
                    main.postDelayed(longPress, 550)
                    true
                }
                MotionEvent.ACTION_MOVE -> {
                    val dx = e.rawX - downX
                    val dy = e.rawY - downY
                    if (!dragging && (abs(dx) > slop || abs(dy) > slop)) {
                        dragging = true
                        main.removeCallbacks(longPress)
                        main.removeCallbacks(autoCollapse)
                        showCloseTarget(ctx)
                    }
                    if (dragging) {
                        p.x = startX + dx.toInt()
                        p.y = startY + dy.toInt()
                        try { wm?.updateViewLayout(root, p) } catch (_: Exception) {}
                        highlightClose(isOverClose(ctx, e.rawX, e.rawY))
                    }
                    true
                }
                MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                    main.removeCallbacks(longPress)
                    if (dragging) {
                        dragging = false
                        val drop = isOverClose(ctx, e.rawX, e.rawY)
                        removeCloseTarget()
                        if (drop) {
                            hide()
                            channel?.invokeMethod("bubbleDismissed", null)
                        } else {
                            // After the touch finishes: changing layout during a touch crashed.
                            main.post { snapToEdge(ctx) }
                        }
                    } else if (!longPressed && e.actionMasked == MotionEvent.ACTION_UP) {
                        main.post { setExpanded(!expanded) }
                    }
                    true
                }
                else -> false
            }
        }
    }

    /** Collapsed = bar only. Expanded = vinyl + song/artist (bar hidden). */
    private fun setExpanded(show: Boolean) {
        main.removeCallbacks(autoCollapse)
        expanded = show
        vinyl?.visibility = if (show) View.VISIBLE else View.GONE
        info?.visibility = if (show) View.VISIBLE else View.GONE
        bar?.visibility = if (show) View.GONE else View.VISIBLE
        vinyl?.setSpinning(show && playing)
        if (show) {
            titleView?.isSelected = true
            main.postDelayed(autoCollapse, AUTO_COLLAPSE_MS)
        }
        relayout()
    }

    /** Keeps whatever is showing flush against its edge. */
    private fun relayout() {
        val ctx = appContext ?: return
        val root = root ?: return
        val p = params ?: return
        root.layoutDirection = if (onRight) View.LAYOUT_DIRECTION_LTR else View.LAYOUT_DIRECTION_RTL
        bar?.onRightEdge = onRight
        root.measure(View.MeasureSpec.UNSPECIFIED, View.MeasureSpec.UNSPECIFIED)
        val screenW = ctx.resources.displayMetrics.widthPixels
        val margin = if (expanded) dp(ctx, 6f).toInt() else 0
        p.x = if (onRight) screenW - root.measuredWidth - margin else margin
        try { wm?.updateViewLayout(root, p) } catch (_: Exception) {}
    }

    private fun snapToEdge(ctx: Context) {
        val root = root ?: return
        val p = params ?: return
        val m = ctx.resources.displayMetrics
        onRight = p.x + root.width / 2 > m.widthPixels / 2
        p.y = p.y.coerceIn(dp(ctx, 40f).toInt(), m.heightPixels - root.height - dp(ctx, 80f).toInt())
        relayout()
    }

    // ─── ✕ drop target while dragging ──────────────────────────
    private fun showCloseTarget(ctx: Context) {
        if (closeTarget != null) return
        val size = dp(ctx, 56f).toInt()
        val view = TextView(ctx).apply {
            text = "✕"
            textSize = 22f
            setTextColor(Color.WHITE)
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.parseColor("#CC333333"))
            }
        }
        val p = WindowManager.LayoutParams(
            size, size, overlayType(),
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = dp(ctx, 60f).toInt()
        }
        try { wm?.addView(view, p) } catch (_: Exception) {}
        closeTarget = view
    }

    private fun highlightClose(over: Boolean) {
        val v = closeTarget ?: return
        (v.background as? GradientDrawable)?.setColor(
            Color.parseColor(if (over) "#CCE94560" else "#CC333333")
        )
        v.scaleX = if (over) 1.2f else 1f
        v.scaleY = if (over) 1.2f else 1f
    }

    private fun isOverClose(ctx: Context, x: Float, y: Float): Boolean {
        val m = ctx.resources.displayMetrics
        val cx = m.widthPixels / 2f
        val cy = m.heightPixels - dp(ctx, 60f) - dp(ctx, 28f)
        return hypot(x - cx, y - cy) < dp(ctx, 70f)
    }

    private fun removeCloseTarget() {
        try { closeTarget?.let { wm?.removeView(it) } } catch (_: Exception) {}
        closeTarget = null
    }

    private fun openApp(ctx: Context) {
        try {
            ctx.startActivity(
                Intent(ctx, MainActivity::class.java).addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_REORDER_TO_FRONT
                )
            )
        } catch (_: Exception) {}
    }
}