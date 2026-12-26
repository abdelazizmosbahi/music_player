package com.localwave.localwave

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.media.MediaScannerConnection
import android.media.audiofx.DynamicsProcessing
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.WindowManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import org.jaudiotagger.audio.AudioFileIO
import org.jaudiotagger.tag.FieldKey
import org.jaudiotagger.tag.TagOptionSingleton
import org.jaudiotagger.tag.images.ArtworkFactory
import java.io.File
import java.lang.ref.WeakReference
import java.util.concurrent.Executors
import java.util.logging.Level
import java.util.logging.Logger

/**
 * App-wide watcher for the full-screen lock-screen player. Lives as long as
 * the process (kept alive by the playback service), so it keeps working after
 * the app is swiped away and the activity is destroyed.
 */
object LockScreenWatcher {
    const val EXTRA_LOCK_PLAYER = "lockPlayer"

    var armed = false            // music playing + setting on (set from Dart)
    var showing = false
    var launchedFromBackground = false
    var channel: MethodChannel? = null
    var activity: WeakReference<MainActivity>? = null
    private var registered = false

    fun register(context: Context) {
        if (registered) return
        registered = true
        val app = context.applicationContext
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(ctx: Context, intent: Intent) {
                when (intent.action) {
                    Intent.ACTION_SCREEN_OFF -> if (armed) show(app)
                    Intent.ACTION_USER_PRESENT -> if (showing) {
                        channel?.invokeMethod("hideLockPlayer", null)
                        finish()
                    }
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_SCREEN_OFF)
            addAction(Intent.ACTION_USER_PRESENT)
        }
        if (Build.VERSION.SDK_INT >= 33) {
            app.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            app.registerReceiver(receiver, filter)
        }
    }

    /** Screen went off while music plays: put the player on top of the keyguard. */
    fun show(app: Context) {
        if (showing) return
        val act = activity?.get()
        val inForeground = act?.isInForeground == true
        showing = true
        launchedFromBackground = !inForeground
        act?.applyShowWhenLocked(true)
        if (!inForeground) {
            // Brings back (or re-creates) the activity over the lock screen.
            // Needs "Display over other apps" to start from the background.
            try {
                app.startActivity(
                    Intent(app, MainActivity::class.java)
                        .addFlags(
                            Intent.FLAG_ACTIVITY_NEW_TASK or
                                Intent.FLAG_ACTIVITY_REORDER_TO_FRONT or
                                Intent.FLAG_ACTIVITY_SINGLE_TOP
                        )
                        .putExtra(EXTRA_LOCK_PLAYER, true)
                )
            } catch (_: Exception) {}
        }
        channel?.invokeMethod("showLockPlayer", null)
    }

    /** Unlocked or closed: stop showing over the keyguard, return to previous app. */
    fun finish() {
        if (!showing) return
        showing = false
        val act = activity?.get()
        act?.applyShowWhenLocked(false)
        // Stay in LocalWave after unlocking (the lock player closes and the app's
        // last screen shows) instead of jumping back to the previous app.
    }
}

/**
 * Must extend AudioServiceActivity (not FlutterActivity), otherwise
 * AudioService.init() fails and no media notification is ever shown.
 */
class MainActivity : AudioServiceActivity() {
    private val nightFx = HashMap<Int, DynamicsProcessing>()
    private var speechResult: MethodChannel.Result? = null
    private val SPEECH_REQUEST = 4711

    // ─── Android 11+ without "All files access" (LocalWave Player) ───
    // To change a song file the user approves it in Android's own dialog
    // (once per file, or once for a whole batch). Approved files stay
    // writable for the rest of the session.
    private val GRANT_REQUEST = 4712
    private var grantCallback: ((Boolean) -> Unit)? = null
    private val granted = HashSet<android.net.Uri>()

    private fun needsGrant(): Boolean =
        Build.VERSION.SDK_INT >= 30 && !android.os.Environment.isExternalStorageManager()

    private fun audioUri(id: Long): android.net.Uri =
        android.content.ContentUris.withAppendedId(android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)

    /** Asks the user to let LocalWave change (or, with [delete], delete) these songs. Main thread. */
    private fun askGrant(ids: List<Long>, delete: Boolean, cb: (Boolean) -> Unit) {
        if (!needsGrant()) { cb(true); return }
        val uris = ids.map { audioUri(it) }.filter { delete || it !in granted }
        if (uris.isEmpty()) { cb(true); return }
        if (grantCallback != null) { cb(false); return }
        try {
            val pi = if (delete) android.provider.MediaStore.createDeleteRequest(contentResolver, uris)
                     else android.provider.MediaStore.createWriteRequest(contentResolver, uris)
            grantCallback = { ok -> if (ok && !delete) granted.addAll(uris); cb(ok) }
            @Suppress("DEPRECATION")
            startIntentSenderForResult(pi.intentSender, GRANT_REQUEST, null, 0, 0, 0)
        } catch (e: Throwable) {
            grantCallback = null
            cb(false)
        }
    }

    /** Writes [edited] (a changed copy) over the song through Android's media library. */
    private fun writeBack(id: Long, edited: File) {
        contentResolver.openOutputStream(audioUri(id), "wt")!!.use { out -> edited.inputStream().use { it.copyTo(out) } }
    }

    /** A working copy of [file] in the cache, for tag editing without direct write access. */
    private fun workCopy(file: File): File {
        val dir = File(cacheDir, "tag_edit").apply { mkdirs() }
        val copy = File(dir, file.name)
        file.copyTo(copy, overwrite = true)
        return copy
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == GRANT_REQUEST) {
            val cb = grantCallback
            grantCallback = null
            cb?.invoke(resultCode == RESULT_OK)
            return
        }
        if (requestCode != SPEECH_REQUEST) return
        val texts = data?.getStringArrayListExtra(android.speech.RecognizerIntent.EXTRA_RESULTS)
        speechResult?.success(if (resultCode == RESULT_OK) texts else null)
        speechResult = null
    }


    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var channel: MethodChannel? = null
    var isInForeground = false
        private set

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        LockScreenWatcher.register(this)
        LockScreenWatcher.activity = WeakReference(this)
        (getSystemService(Context.AUDIO_SERVICE) as AudioManager).registerAudioDeviceCallback(btCallback, Handler(Looper.getMainLooper()))
        handleLockIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleLockIntent(intent)
    }

    private fun handleLockIntent(intent: Intent?) {
        if (intent?.getBooleanExtra(LockScreenWatcher.EXTRA_LOCK_PLAYER, false) == true &&
            LockScreenWatcher.showing
        ) {
            applyShowWhenLocked(true)
        }
    }

    // Tells Dart when Android's music index changes (new download, file
    // copied, deleted…) so the library rescans in the background.
    private val mediaChanged = Runnable { channel?.invokeMethod("mediaChanged", null) }
    private val mediaObserver = object : android.database.ContentObserver(main) {
        override fun onChange(selfChange: Boolean) {
            main.removeCallbacks(mediaChanged)
            main.postDelayed(mediaChanged, 500) // let a burst of changes settle
        }
    }

    // ---- Instant library sync -------------------------------------------
    // Android's index can lag behind new files (USB copies, some apps), and
    // LocalWave only sees indexed songs. syncFolders walks the storage,
    // asks Android to index audio files it doesn't know yet, and watches
    // those folders while the app runs.
    private val audioExt = setOf("mp3", "m4a", "aac", "flac", "wav", "ogg", "opus", "wma", "aiff", "aif", "amr", "mka", "alac")
    private val skipTop = setOf("Android", "DCIM", "Pictures", "Movies")
    private val watchers = mutableListOf<android.os.FileObserver>()

    private fun isAudioName(n: String) = n.substringAfterLast('.', "").lowercase() in audioExt

    private fun walkAudio(dir: File, depth: Int, files: MutableList<File>, dirs: MutableList<File>) {
        if (depth > 10) return
        dirs.add(dir)
        val list = dir.listFiles() ?: return
        for (f in list) {
            if (f.name.startsWith(".")) continue // hidden, .nomedia, trash
            if (f.isDirectory) walkAudio(f, depth + 1, files, dirs)
            else if (isAudioName(f.name)) files.add(f)
        }
    }

    private fun indexedPaths(): HashSet<String> {
        val set = HashSet<String>()
        contentResolver.query(
            android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            arrayOf(android.provider.MediaStore.Audio.Media.DATA), null, null, null
        )?.use { c -> while (c.moveToNext()) c.getString(0)?.let { set.add(it) } }
        return set
    }

    /** Returns how many files Android was asked to index. */
    private fun syncFolders(): Int {
        val root = android.os.Environment.getExternalStorageDirectory()
        val files = mutableListOf<File>()
        val dirs = mutableListOf<File>()
        root.listFiles()?.forEach { top ->
            if (top.isDirectory && !top.name.startsWith(".") && top.name !in skipTop) walkAudio(top, 1, files, dirs)
        }
        val known = indexedPaths()
        val missing = files.map { it.absolutePath }.filter { it !in known }
        if (missing.isNotEmpty()) {
            val latch = java.util.concurrent.CountDownLatch(missing.size)
            MediaScannerConnection.scanFile(this, missing.toTypedArray(), null) { _, _ -> latch.countDown() }
            latch.await(15, java.util.concurrent.TimeUnit.SECONDS)
        }
        main.post { watchFolders(dirs) }
        return missing.size
    }

    @Suppress("DEPRECATION")
    private fun watchFolders(dirs: List<File>) {
        stopWatching()
        val mask = android.os.FileObserver.CLOSE_WRITE or android.os.FileObserver.MOVED_TO or
            android.os.FileObserver.DELETE or android.os.FileObserver.MOVED_FROM
        for (d in dirs.take(2000)) {
            val dirPath = d.absolutePath
            val w = object : android.os.FileObserver(dirPath, mask) {
                override fun onEvent(event: Int, name: String?) {
                    if (name == null || !isAudioName(name)) return
                    MediaScannerConnection.scanFile(this@MainActivity, arrayOf("$dirPath/$name"), null) { _, _ ->
                        main.removeCallbacks(mediaChanged)
                        main.postDelayed(mediaChanged, 500)
                    }
                }
            }
            w.startWatching()
            watchers.add(w)
        }
    }

    private fun stopWatching() {
        watchers.forEach { try { it.stopWatching() } catch (_: Exception) {} }
        watchers.clear()
    }

    // Car mode: tell Flutter when a Bluetooth audio device (car, headset…) connects.
    private val btCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(added: Array<out AudioDeviceInfo>) {
            for (d in added) if (d.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP) {
                channel?.invokeMethod("btAudioConnected", mapOf("name" to d.productName?.toString()))
            }
        }
    }

    private fun btAudioNames(): List<String> {
        val am = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        return am.getDevices(AudioManager.GET_DEVICES_OUTPUTS)
            .filter { it.type == AudioDeviceInfo.TYPE_BLUETOOTH_A2DP }
            .mapNotNull { it.productName?.toString() }.distinct()
    }

    override fun onDestroy() {
        try { (getSystemService(Context.AUDIO_SERVICE) as AudioManager).unregisterAudioDeviceCallback(btCallback) } catch (_: Exception) {}
        try { contentResolver.unregisterContentObserver(mediaObserver) } catch (_: Exception) {}
        main.removeCallbacks(mediaChanged)
        stopWatching()
        if (LockScreenWatcher.activity?.get() === this) LockScreenWatcher.activity = null
        super.onDestroy()
    }

    override fun onResume() {
        super.onResume()
        isInForeground = true
        VinylBubble.setAppInForeground(true)
    }

    override fun onPause() {
        super.onPause()
        isInForeground = false
        VinylBubble.setAppInForeground(false)
    }

    fun applyShowWhenLocked(enabled: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(enabled)
        } else {
            @Suppress("DEPRECATION")
            if (enabled) window.addFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
            else window.clearFlags(WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        Logger.getLogger("org.jaudiotagger").level = Level.OFF
        TagOptionSingleton.getInstance().isAndroid = true
        // WAV: read ID3 (or the INFO chunk when there's no ID3), and save both,
        // so other apps and a reinstalled LocalWave see the same info.
        TagOptionSingleton.getInstance().wavOptions = org.jaudiotagger.audio.wav.WavOptions.READ_ID3_UNLESS_ONLY_INFO
        TagOptionSingleton.getInstance().wavSaveOptions = org.jaudiotagger.audio.wav.WavSaveOptions.SAVE_BOTH

        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "localwave/native")
        channel = ch
        LockScreenWatcher.channel = ch
        VinylBubble.channel = ch
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "localwave/visualizer")
            .setStreamHandler(AudioVisualizer)
        if (LockScreenWatcher.showing) ch.invokeMethod("showLockPlayer", null)
        try {
            contentResolver.registerContentObserver(
                android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, true, mediaObserver)
        } catch (_: Exception) {}

        ch.setMethodCallHandler { call, result ->
                when (call.method) {
                    "setLockPlayerArmed" -> {
                        LockScreenWatcher.armed = call.argument<Boolean>("armed") ?: false
                        result.success(null)
                    }

                    "dismissKeyguard" -> {
                        val km = getSystemService(KeyguardManager::class.java)
                        if (km != null && km.isKeyguardLocked) {
                            // USER_PRESENT fires once unlocked → hideLockPlayer
                            km.requestDismissKeyguard(this, null)
                        } else {
                            channel?.invokeMethod("hideLockPlayer", null)
                            LockScreenWatcher.finish()
                        }
                        result.success(null)
                    }

                    "closeLockPlayer" -> {
                        LockScreenWatcher.finish()
                        result.success(null)
                    }

                    // Before a batch (moving many songs): one dialog for all of them.
                    "requestWrite" -> {
                        val ids = (call.argument<List<String>>("ids") ?: emptyList()).mapNotNull { it.toLongOrNull() }
                        askGrant(ids, false) { ok -> result.success(ok) }
                    }

                    "writeTags" -> {
                        val path = call.argument<String>("path")
                        if (path == null) { result.error("BAD_ARGS", "Missing path", null); return@setMethodCallHandler }
                        val fields = mapOf(
                            FieldKey.TITLE to call.argument<String>("title"),
                            FieldKey.ARTIST to call.argument<String>("artist"),
                            FieldKey.ALBUM to call.argument<String>("album"),
                            FieldKey.GENRE to call.argument<String>("genre"),
                            FieldKey.YEAR to call.argument<String>("year"),
                            // ID3 TIT3 / "subtitle": the standard tag for version info.
                            FieldKey.SUBTITLE to call.argument<String>("version"),
                        )
                        val artPath = call.argument<String>("artPath")
                        val removeArt = call.argument<Boolean>("removeArt") == true
                        val songId = call.argument<String>("id")?.toLongOrNull()
                        askGrant(listOfNotNull(songId), false) { allowed ->
                        if (!allowed) { result.error("WRITE_FAILED", "Not allowed to change this file", null); return@askGrant }
                        io.execute {
                            try {
                                val real = File(path)
                                // No direct access: edit a copy, then write it back through Android.
                                val viaCopy = !real.canWrite() && songId != null
                                if (!viaCopy && !real.canWrite()) throw SecurityException("Can't write to this file")
                                val file = if (viaCopy) workCopy(real) else real
                                val audio = AudioFileIO.read(file)
                                val tag = audio.tagOrCreateAndSetDefault
                                for ((key, value) in fields) {
                                    if (value == null) continue          // not edited
                                    if (value.isBlank()) tag.deleteField(key) else tag.setField(key, value)
                                }
                                if (removeArt && artPath.isNullOrBlank()) tag.deleteArtworkField()
                                if (!artPath.isNullOrBlank()) {
                                    val art = ArtworkFactory.createArtworkFromFile(File(artPath))
                                    tag.deleteArtworkField()
                                    tag.setField(art)
                                }
                                audio.commit()
                                // Read the file back: some formats/files silently drop tags.
                                val back = AudioFileIO.read(file).tag
                                for ((key, value) in fields) {
                                    if (value == null) continue
                                    val now = back?.getFirst(key) ?: ""
                                    if (now.trim() != value.trim()) throw IllegalStateException("The file didn't keep the new info")
                                }
                                if (viaCopy) { writeBack(songId!!, file); file.delete() }
                                // Refresh Android's media index so every app sees the new info.
                                MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                                main.post { result.success(true) }
                            } catch (e: Throwable) {
                                val msg = e.message ?: e.javaClass.simpleName
                                main.post { result.error("WRITE_FAILED", msg, null) }
                            }
                        }
                        }
                    }

                    "visualizerStart" -> {
                        result.success(AudioVisualizer.start(call.argument<Int>("session") ?: 0))
                    }

                    "visualizerStop" -> {
                        AudioVisualizer.stop()
                        result.success(null)
                    }

                    "widgetUpdate" -> {
                        LocalWaveWidgets.update(
                            applicationContext,
                            call.argument<String>("title") ?: "",
                            call.argument<String>("artist") ?: "",
                            call.argument<String>("line") ?: "",
                            call.argument<Boolean>("playing") ?: false,
                            call.argument<ByteArray>("art"),
                            call.argument<Boolean>("clearArt") == true,
                        )
                        result.success(null)
                    }

                    // ─── Floating vinyl bubble ─────────────────────
                    "bubbleUpdate" -> {
                        VinylBubble.update(
                            applicationContext,
                            call.argument<String>("title") ?: "",
                            call.argument<String>("artist") ?: "",
                            call.argument<Boolean>("playing") ?: false,
                            call.argument<ByteArray>("art"),
                        )
                        if (call.argument<Boolean>("clearArt") == true) VinylBubble.clearArt()
                        result.success(VinylBubble.canShow(applicationContext))
                    }

                    "bubblePlaying" -> {
                        VinylBubble.setPlaying(call.argument<Boolean>("playing") ?: false)
                        result.success(null)
                    }

                    "bubbleHide" -> {
                        VinylBubble.hide()
                        result.success(null)
                    }

                    "readLyrics" -> {
                        val path = call.argument<String>("path")
                        if (path == null) { result.success(null); return@setMethodCallHandler }
                        io.execute {
                            val lyrics = try {
                                AudioFileIO.read(File(path)).tag?.getFirst(FieldKey.LYRICS)
                            } catch (e: Throwable) {
                                null
                            }
                            main.post { result.success(if (lyrics.isNullOrBlank()) null else lyrics) }
                        }
                    }

                    "writeLyrics" -> {
                        val path = call.argument<String>("path")
                        val lyrics = call.argument<String>("lyrics") ?: ""
                        if (path == null) { result.error("BAD_ARGS", "Missing path", null); return@setMethodCallHandler }
                        val songId = call.argument<String>("id")?.toLongOrNull()
                        askGrant(listOfNotNull(songId), false) { allowed ->
                        if (!allowed) { result.error("WRITE_FAILED", "Not allowed to change this file", null); return@askGrant }
                        io.execute {
                            try {
                                val real = File(path)
                                val viaCopy = !real.canWrite() && songId != null
                                if (!viaCopy && !real.canWrite()) throw SecurityException("Can't write to this file")
                                val file = if (viaCopy) workCopy(real) else real
                                val audio = AudioFileIO.read(file)
                                val tag = audio.tagOrCreateAndSetDefault
                                if (lyrics.isBlank()) {
                                    tag.deleteField(FieldKey.LYRICS)
                                } else {
                                    tag.setField(FieldKey.LYRICS, lyrics)
                                }
                                audio.commit()
                                if (viaCopy) { writeBack(songId!!, file); file.delete() }
                                MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                                main.post { result.success(true) }
                            } catch (e: Throwable) {
                                val msg = e.message ?: e.javaClass.simpleName
                                main.post { result.error("WRITE_FAILED", msg, null) }
                            }
                        }
                        }
                    }

                    "setShowWhenLocked" -> {
                        applyShowWhenLocked(call.argument<Boolean>("enabled") ?: false)
                        result.success(null)
                    }

                    // Night mode: soften loud peaks on one player's audio session.
                    "nightLimiter" -> {
                        val session = call.argument<Int>("session") ?: 0
                        val on = call.argument<Boolean>("on") ?: false
                        try {
                            nightFx.remove(session)?.release()
                            if (on && session != 0 && Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                val cfg = DynamicsProcessing.Config.Builder(
                                    DynamicsProcessing.VARIANT_FAVOR_FREQUENCY_RESOLUTION, 2,
                                    false, 0, false, 0, false, 0, true
                                ).build()
                                // Peaks above -20 dB are squeezed 6:1, then the whole
                                // song is lifted a little so quiet parts stay audible.
                                val lim = DynamicsProcessing.Limiter(true, true, 0, 2f, 120f, 6f, -20f, 5f)
                                cfg.setLimiterAllChannelsTo(lim)
                                val dp = DynamicsProcessing(0, session, cfg)
                                dp.enabled = true
                                nightFx[session] = dp
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }

                    // Night mode: dim this app's window (-1 = back to the phone's setting).
                    "setBrightness" -> {
                        val v = (call.argument<Double>("value") ?: -1.0).toFloat()
                        val lp = window.attributes
                        lp.screenBrightness = if (v < 0) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE else v
                        window.attributes = lp
                        result.success(null)
                    }

                    "btAudioDevices" -> result.success(btAudioNames())

                    // Find by lyrics: the phone's own speech dialog (listens only while open).
                    "recognizeSpeech" -> {
                        val i = Intent(android.speech.RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
                            putExtra(android.speech.RecognizerIntent.EXTRA_LANGUAGE_MODEL,
                                android.speech.RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
                            putExtra(android.speech.RecognizerIntent.EXTRA_PROMPT, "Say a line of the song")
                            putExtra(android.speech.RecognizerIntent.EXTRA_MAX_RESULTS, 3)
                        }
                        try {
                            speechResult?.success(null)
                            speechResult = result
                            @Suppress("DEPRECATION")
                            startActivityForResult(i, SPEECH_REQUEST)
                        } catch (e: Exception) {
                            speechResult = null
                            result.success(null) // no speech service on this phone
                        }
                    }

                    "setKeepScreenOn" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        if (enabled) window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        else window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                        result.success(null)
                    }

                    "setRingtone" -> {
                        val path = call.argument<String>("path")
                        val type = when (call.argument<String>("type")) {
                            "notification" -> android.media.RingtoneManager.TYPE_NOTIFICATION
                            "alarm" -> android.media.RingtoneManager.TYPE_ALARM
                            else -> android.media.RingtoneManager.TYPE_RINGTONE
                        }
                        if (path == null) { result.success("error"); return@setMethodCallHandler }
                        if (!android.provider.Settings.System.canWrite(this)) {
                            try {
                                startActivity(
                                    Intent(android.provider.Settings.ACTION_MANAGE_WRITE_SETTINGS)
                                        .setData(android.net.Uri.parse("package:$packageName"))
                                )
                            } catch (_: Exception) {}
                            result.success("needs_permission")
                            return@setMethodCallHandler
                        }
                        MediaScannerConnection.scanFile(this, arrayOf(path), arrayOf("audio/mp4")) { _, uri ->
                            val ok = try {
                                if (uri == null) false else {
                                    android.media.RingtoneManager.setActualDefaultRingtoneUri(this, type, uri)
                                    true
                                }
                            } catch (_: Throwable) { false }
                            main.post { result.success(if (ok) "ok" else "error") }
                        }
                    }

                    // Share the audio FILE itself (WhatsApp, Bluetooth, Drive…).
                    "shareSong" -> {
                        val id = call.argument<String>("id")?.toLongOrNull()
                        val path = call.argument<String>("path")
                        val title = call.argument<String>("title") ?: "Song"
                        fun share(uri: android.net.Uri) {
                            val send = Intent(Intent.ACTION_SEND)
                                .setType(contentResolver.getType(uri) ?: "audio/*")
                                .putExtra(Intent.EXTRA_STREAM, uri)
                                .putExtra(Intent.EXTRA_TITLE, title)
                                .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            startActivity(Intent.createChooser(send, "Share \"$title\""))
                        }
                        try {
                            if (id != null) {
                                share(android.content.ContentUris.withAppendedId(
                                    android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id))
                                result.success(true)
                            } else if (path != null) {
                                MediaScannerConnection.scanFile(this, arrayOf(path), null) { _, uri ->
                                    main.post {
                                        if (uri != null) share(uri)
                                        result.success(uri != null)
                                    }
                                }
                            } else {
                                result.success(false)
                            }
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }

                    // Opens the phone's sound-effects panel (Dolby Atmos / DTS /
                    // the maker's own), falling back to the sound settings.
                    "openAudioEffects" -> {
                        val session = call.argument<Int>("session") ?: 0
                        val panel = Intent(android.media.audiofx.AudioEffect.ACTION_DISPLAY_AUDIO_EFFECT_CONTROL_PANEL)
                            .putExtra(android.media.audiofx.AudioEffect.EXTRA_AUDIO_SESSION, session)
                            .putExtra(android.media.audiofx.AudioEffect.EXTRA_PACKAGE_NAME, packageName)
                            .putExtra(android.media.audiofx.AudioEffect.EXTRA_CONTENT_TYPE,
                                android.media.audiofx.AudioEffect.CONTENT_TYPE_MUSIC)
                        val res = try {
                            startActivity(panel); "panel"
                        } catch (_: Exception) {
                            try {
                                startActivity(Intent(android.provider.Settings.ACTION_SOUND_SETTINGS)); "settings"
                            } catch (_: Exception) { "none" }
                        }
                        result.success(res)
                    }

                    // Lets system effect engines attach to LocalWave's playback.
                    "announceAudioSession" -> {
                        val session = call.argument<Int>("session") ?: 0
                        if (session != 0) {
                            sendBroadcast(
                                Intent(android.media.audiofx.AudioEffect.ACTION_OPEN_AUDIO_EFFECT_CONTROL_SESSION)
                                    .putExtra(android.media.audiofx.AudioEffect.EXTRA_AUDIO_SESSION, session)
                                    .putExtra(android.media.audiofx.AudioEffect.EXTRA_PACKAGE_NAME, packageName)
                                    .putExtra(android.media.audiofx.AudioEffect.EXTRA_CONTENT_TYPE,
                                        android.media.audiofx.AudioEffect.CONTENT_TYPE_MUSIC)
                            )
                        }
                        result.success(null)
                    }

                    // Deletes the audio file and its media-library entry.
                    "deleteSong" -> {
                        val id = call.argument<String>("id")?.toLongOrNull()
                        val path = call.argument<String>("path")
                        if (path == null) { result.error("BAD_ARGS", "Missing path", null); return@setMethodCallHandler }
                        if (needsGrant() && id != null && audioUri(id) !in granted && !File(path).canWrite()) {
                            // Android asks the user and deletes it itself.
                            askGrant(listOf(id), true) { ok ->
                                if (!ok) { result.error("DELETE_FAILED", "Not deleted", null); return@askGrant }
                                MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                                result.success(true)
                            }
                            return@setMethodCallHandler
                        }
                        io.execute {
                            try {
                                val file = File(path)
                                if (id != null) {
                                    try {
                                        contentResolver.delete(android.content.ContentUris.withAppendedId(
                                            android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id), null, null)
                                    } catch (_: Throwable) {}
                                }
                                if (file.exists() && !file.delete()) throw SecurityException("Can't delete this file")
                                MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                                main.post { result.success(true) }
                            } catch (e: Throwable) {
                                val msg = e.message ?: e.javaClass.simpleName
                                main.post { result.error("DELETE_FAILED", msg, null) }
                            }
                        }
                    }

                    // Renames the audio file in its folder. Returns the new path
                    // and the media-library id (kept when Android renames it).
                    "renameSong" -> {
                        val id = call.argument<String>("id")?.toLongOrNull()
                        val path = call.argument<String>("path")
                        val newName = call.argument<String>("name")
                        if (path == null || newName.isNullOrBlank()) { result.error("BAD_ARGS", "Missing path or name", null); return@setMethodCallHandler }
                        askGrant(listOfNotNull(id), false) { allowed ->
                        if (!allowed) { result.error("WRITE_FAILED", "Not allowed to change this file", null); return@askGrant }
                        io.execute {
                            try {
                                val file = File(path)
                                val target = File(file.parentFile, newName)
                                if (target.exists() && !target.path.equals(file.path, ignoreCase = true)) {
                                    throw IllegalStateException("A file named \"$newName\" already exists in this folder")
                                }
                                var newId = id
                                var done = false
                                // Android 11+: renaming through the media library keeps the
                                // song's id (favorites, playlists, plays stay linked).
                                if (id != null && Build.VERSION.SDK_INT >= 30) {
                                    try {
                                        val uri = android.content.ContentUris.withAppendedId(
                                            android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
                                        val v = android.content.ContentValues().apply {
                                            put(android.provider.MediaStore.MediaColumns.DISPLAY_NAME, newName)
                                        }
                                        contentResolver.update(uri, v, null, null)
                                        done = target.exists() && !file.exists() ||
                                            (target.exists() && target.path.equals(file.path, ignoreCase = true))
                                    } catch (_: Throwable) {}
                                }
                                if (!done && needsGrant()) throw IllegalStateException("Android didn't allow renaming this file")
                                if (!done) {
                                    if (!file.renameTo(target)) throw SecurityException("Can't rename this file")
                                    val latch = java.util.concurrent.CountDownLatch(1)
                                    MediaScannerConnection.scanFile(this, arrayOf(path, target.path), null) { p, uri ->
                                        if (p == target.path) {
                                            newId = uri?.lastPathSegment?.toLongOrNull() ?: newId
                                            latch.countDown()
                                        }
                                    }
                                    latch.await(5, java.util.concurrent.TimeUnit.SECONDS)
                                }
                                val out = mapOf("path" to target.path, "id" to newId?.toString())
                                main.post { result.success(out) }
                            } catch (e: Throwable) {
                                val msg = e.message ?: e.javaClass.simpleName
                                main.post { result.error("RENAME_FAILED", msg, null) }
                            }
                        }
                        }
                    }

                    // Reads the length of files Android's index has no duration for.
                    "probeDurations" -> {
                        val paths = call.argument<List<String>>("paths") ?: emptyList()
                        io.execute {
                            val out = HashMap<String, Long>()
                            for (p in paths) {
                                val r = android.media.MediaMetadataRetriever()
                                try {
                                    r.setDataSource(p)
                                    out[p] = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)
                                        ?.toLongOrNull() ?: -1L
                                } catch (_: Exception) {
                                    out[p] = -1L
                                } finally {
                                    try { r.release() } catch (_: Exception) {}
                                }
                                // Android's reader failed: read the length from the file's frames.
                                if ((out[p] ?: -1L) <= 0L) {
                                    try {
                                        val len = AudioFileIO.read(File(p)).audioHeader.preciseTrackLength
                                        if (len > 0) out[p] = (len * 1000).toLong()
                                    } catch (_: Exception) {}
                                }
                            }
                            main.post { result.success(out) }
                        }
                    }

                    // Tags read straight from the files (Android's index can't
                    // read WAV tags). Embedded covers are saved into artDir.
                    "readTags" -> {
                        val paths = call.argument<List<String>>("paths") ?: emptyList()
                        val artDir = call.argument<String>("artDir")
                        io.execute {
                            val out = HashMap<String, Map<String, Any?>>()
                            for (p in paths) {
                                try {
                                    val f = File(p)
                                    val tag = AudioFileIO.read(f).tag ?: continue
                                    fun g(k: FieldKey) = try { tag.getFirst(k)?.trim().orEmpty() } catch (_: Exception) { "" }
                                    var art: String? = null
                                    if (artDir != null) {
                                        val data = try { tag.firstArtwork?.binaryData } catch (_: Exception) { null }
                                        if (data != null && data.isNotEmpty()) {
                                            val dest = File(artDir, "wav_${(p + f.length()).hashCode().toUInt()}.jpg")
                                            if (!dest.exists()) { dest.parentFile?.mkdirs(); dest.writeBytes(data) }
                                            art = dest.absolutePath
                                        }
                                    }
                                    out[p] = mapOf(
                                        "title" to g(FieldKey.TITLE), "artist" to g(FieldKey.ARTIST),
                                        "album" to g(FieldKey.ALBUM), "genre" to g(FieldKey.GENRE),
                                        "year" to g(FieldKey.YEAR), "version" to g(FieldKey.SUBTITLE), "art" to art,
                                    )
                                } catch (_: Exception) {}
                            }
                            main.post { result.success(out) }
                        }
                    }

                    "isCharging" -> {
                        val bm = getSystemService(BATTERY_SERVICE) as android.os.BatteryManager
                        result.success(bm.isCharging)
                    }

                    "syncFolders" -> {
                        io.execute {
                            val n = try { syncFolders() } catch (_: Exception) { 0 }
                            main.post { result.success(n) }
                        }
                    }

                    "scanFile" -> {
                        val path = call.argument<String>("path")
                        if (path != null) MediaScannerConnection.scanFile(this, arrayOf(path), null, null)
                        result.success(null)
                    }

                    // Moves the audio file into another folder. Returns the new
                    // path and media-library id (kept when Android moves it).
                    "moveSong" -> {
                        val id = call.argument<String>("id")?.toLongOrNull()
                        val path = call.argument<String>("path")
                        val folder = call.argument<String>("folder")
                        if (path == null || folder.isNullOrBlank()) { result.error("BAD_ARGS", "Missing path or folder", null); return@setMethodCallHandler }
                        askGrant(listOfNotNull(id), false) { allowed ->
                        if (!allowed) { result.error("WRITE_FAILED", "Not allowed to change this file", null); return@askGrant }
                        io.execute {
                            try {
                                val file = File(path)
                                val dir = File(folder)
                                if (!dir.exists() && !dir.mkdirs()) throw SecurityException("Can't create this folder")
                                if (file.parentFile?.canonicalPath == dir.canonicalPath) throw IllegalStateException("The song is already in this folder")
                                // Same name already there: "Song (2).mp3"
                                val dot = file.name.lastIndexOf('.')
                                val base = if (dot > 0) file.name.substring(0, dot) else file.name
                                val ext = if (dot > 0) file.name.substring(dot) else ""
                                var target = File(dir, file.name)
                                var n = 2
                                while (target.exists()) { target = File(dir, "$base ($n)$ext"); n++ }

                                var newId = id
                                var done = false
                                val root = android.os.Environment.getExternalStorageDirectory().canonicalPath
                                val dirPath = dir.canonicalPath
                                // Android 11+: moving through the media library keeps the id.
                                if (id != null && Build.VERSION.SDK_INT >= 30 && target.name == file.name && dirPath.startsWith("$root/")) {
                                    try {
                                        val uri = android.content.ContentUris.withAppendedId(
                                            android.provider.MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, id)
                                        val v = android.content.ContentValues().apply {
                                            put(android.provider.MediaStore.MediaColumns.RELATIVE_PATH, dirPath.removePrefix("$root/") + "/")
                                        }
                                        contentResolver.update(uri, v, null, null)
                                        done = target.exists() && !file.exists()
                                    } catch (_: Throwable) {}
                                }
                                if (!done && needsGrant()) {
                                    throw IllegalStateException("Android only lets apps move songs into folders like Music, Download, Podcasts or Ringtones")
                                }
                                if (!done) {
                                    if (!file.renameTo(target)) {
                                        // Other storage (SD card): copy, then delete the original.
                                        file.copyTo(target, overwrite = false)
                                        if (!file.delete()) { target.delete(); throw SecurityException("Can't move this file") }
                                    }
                                    val latch = java.util.concurrent.CountDownLatch(1)
                                    MediaScannerConnection.scanFile(this, arrayOf(path, target.path), null) { p, uri ->
                                        if (p == target.path) {
                                            newId = uri?.lastPathSegment?.toLongOrNull() ?: newId
                                            latch.countDown()
                                        }
                                    }
                                    latch.await(5, java.util.concurrent.TimeUnit.SECONDS)
                                }
                                val out = mapOf("path" to target.path, "id" to newId?.toString())
                                main.post { result.success(out) }
                            } catch (e: Throwable) {
                                val msg = e.message ?: e.javaClass.simpleName
                                main.post { result.error("MOVE_FAILED", msg, null) }
                            }
                        }
                        }
                    }

                    // Opens the phone's file manager at the song's folder.
                    "openFolder" -> {
                        val path = call.argument<String>("path") ?: ""
                        val root = android.os.Environment.getExternalStorageDirectory().path
                        val folder = File(path).parent ?: root
                        val rel = folder.removePrefix(root).trim('/')
                        val docUri = android.provider.DocumentsContract.buildDocumentUri(
                            "com.android.externalstorage.documents", "primary:$rel")
                        val tries = listOf(
                            Intent(Intent.ACTION_VIEW).setDataAndType(docUri, android.provider.DocumentsContract.Document.MIME_TYPE_DIR),
                            Intent(Intent.ACTION_VIEW).setDataAndType(android.net.Uri.parse(folder), "resource/folder"),
                            Intent(Intent.ACTION_VIEW).setDataAndType(docUri, "*/*"),
                        )
                        var opened = false
                        for (i in tries) {
                            try {
                                startActivity(i.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                                opened = true
                                break
                            } catch (_: Throwable) {}
                        }
                        result.success(opened)
                    }

                    "sdkInt" -> result.success(Build.VERSION.SDK_INT)

                    else -> result.notImplemented()
                }
            }
    }
}