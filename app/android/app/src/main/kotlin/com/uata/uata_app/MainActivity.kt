package com.uata.uata_app

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.ToneGenerator
import android.media.MediaMetadataRetriever
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream
import java.util.concurrent.Executors

/**
 * The trading assistant's Android shell. Besides Flutter it only provides screen capture after the user
 * accepted Android's screen-sharing prompt (see [ScreenCaptureService]) and still frames of a video the user picked
 * (to read its on-screen text on the device). No trading capability.
 */
class MainActivity : FlutterActivity() {
    private val requestCode = 7103
    private var pending: MethodChannel.Result? = null
    private val worker = Executors.newSingleThreadExecutor()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uata/video").setMethodCallHandler { call, result ->
            when (call.method) {
                "frames" -> {
                    val path = call.argument<String>("path")
                    val everyMs = (call.argument<Int>("everyMs") ?: 2000).toLong()
                    val max = call.argument<Int>("max") ?: 90
                    if (path == null) {
                        result.success(null)
                    } else {
                        worker.execute {
                            val out = try { videoFrames(path, everyMs, max) } catch (e: Exception) { null }
                            runOnUiThread { result.success(out) }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        // UATA Lite: vibration / sound when the strip shows a new signal (the full app never calls it)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uata/alert").setMethodCallHandler { call, result ->
            when (call.method) {
                "signal" -> {
                    alertSignal(call.argument<String>("side") ?: "", call.argument<Boolean>("vibrate") ?: false,
                        call.argument<Boolean>("sound") ?: false)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "uata/screen").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> {
                    if (ScreenCaptureService.running) {
                        result.success(true)
                    } else {
                        pending?.success(false)
                        pending = result
                        val mpm = getSystemService(Context.MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
                        @Suppress("DEPRECATION")
                        startActivityForResult(mpm.createScreenCaptureIntent(), requestCode)
                    }
                }
                "capture" -> worker.execute {
                    val png = try { ScreenCaptureService.capture() } catch (e: Exception) { null }
                    runOnUiThread { result.success(png) }
                }
                "running" -> result.success(ScreenCaptureService.running)
                // open (only open) the trading app: the launcher entry whose package or name contains the hint
                "openApp" -> {
                    val hint = (call.argument<String>("hint") ?: "pocket").lowercase()
                    val main = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                    @Suppress("DEPRECATION")
                    val match = packageManager.queryIntentActivities(main, 0).firstOrNull {
                        it.activityInfo.packageName.lowercase().contains(hint) ||
                            it.loadLabel(packageManager).toString().lowercase().contains(hint)
                    }
                    val launch = match?.let { packageManager.getLaunchIntentForPackage(it.activityInfo.packageName) }
                    if (launch == null) {
                        result.success(false)
                    } else {
                        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        startActivity(launch)
                        result.success(true)
                    }
                }
                "stop" -> {
                    ScreenCaptureService.stop(this)
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * One frame every [everyMs] (at most [max]), scaled to at most 1280 px wide and saved as JPEG in the app's cache;
     * a frame that looks like the previous kept one (same slide) is skipped. Returns [{ms, path}].
     */
    private fun videoFrames(path: String, everyMs: Long, max: Int): List<Map<String, Any>> {
        val dir = File(cacheDir, "uata_frames").apply { deleteRecursively(); mkdirs() }
        val r = MediaMetadataRetriever()
        val out = ArrayList<Map<String, Any>>()
        try {
            r.setDataSource(path)
            val duration = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull() ?: return out
            val step = maxOf(everyMs, duration / maxOf(max * 3, 1)) // long videos: fewer, evenly spread frames
            var prev: IntArray? = null
            var t = 0L
            while (t <= duration && out.size < max) {
                val raw = r.getFrameAtTime(t * 1000, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
                if (raw != null) {
                    val frame = if (raw.width > 1280) {
                        Bitmap.createScaledBitmap(raw, 1280, raw.height * 1280 / raw.width, true).also { raw.recycle() }
                    } else raw
                    val sig = signature(frame)
                    if (prev == null || difference(prev, sig) > 6) {
                        val f = File(dir, "f_$t.jpg")
                        FileOutputStream(f).use { frame.compress(Bitmap.CompressFormat.JPEG, 90, it) }
                        out.add(mapOf("ms" to t, "path" to f.absolutePath))
                        prev = sig
                    }
                    frame.recycle()
                }
                t += step
            }
        } finally {
            r.release()
        }
        return out
    }

    /** A 32x18 grey thumbnail: enough to tell one slide from the next. */
    private fun signature(b: Bitmap): IntArray {
        val s = Bitmap.createScaledBitmap(b, 32, 18, true)
        val px = IntArray(32 * 18)
        s.getPixels(px, 0, 32, 0, 0, 32, 18)
        s.recycle()
        return IntArray(px.size) { val c = px[it]; ((c shr 16 and 255) + (c shr 8 and 255) + (c and 255)) / 3 }
    }

    private fun difference(a: IntArray, b: IntArray): Int {
        var d = 0
        for (i in a.indices) d += kotlin.math.abs(a[i] - b[i])
        return d / a.size
    }

    @Deprecated("startActivityForResult is the API MediaProjection uses")
    override fun onActivityResult(code: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(code, resultCode, data)
        if (code != requestCode) return
        val r = pending
        pending = null
        if (resultCode != Activity.RESULT_OK || data == null) {
            r?.success(false)
            return
        }
        val svc = Intent(this, ScreenCaptureService::class.java)
            .putExtra(ScreenCaptureService.EXTRA_CODE, resultCode)
            .putExtra(ScreenCaptureService.EXTRA_DATA, data)
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(svc) else startService(svc)
        // the projection is created by the service a moment later
        window.decorView.postDelayed({ r?.success(ScreenCaptureService.running) }, 700)
    }

    /** Buy: one long buzz + rising beeps; sell: two short buzzes + a low tone. Silent mode keeps it quiet. */
    private fun alertSignal(side: String, vibrate: Boolean, sound: Boolean) {
        val buy = side == "BUY"
        if (vibrate) {
            try {
                val pattern = if (buy) longArrayOf(0, 600) else longArrayOf(0, 180, 140, 180)
                val v: Vibrator = if (Build.VERSION.SDK_INT >= 31) {
                    (getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as VibratorManager).defaultVibrator
                } else {
                    @Suppress("DEPRECATION")
                    getSystemService(Context.VIBRATOR_SERVICE) as Vibrator
                }
                if (v.hasVibrator()) {
                    if (Build.VERSION.SDK_INT >= 26) {
                        v.vibrate(VibrationEffect.createWaveform(pattern, -1))
                    } else {
                        @Suppress("DEPRECATION")
                        v.vibrate(pattern, -1)
                    }
                }
            } catch (e: Exception) {
                // no vibrator or no permission: the strip still shows the signal
            }
        }
        if (sound) {
            try {
                val tone = ToneGenerator(AudioManager.STREAM_NOTIFICATION, 90)
                tone.startTone(if (buy) ToneGenerator.TONE_PROP_ACK else ToneGenerator.TONE_PROP_NACK, 500)
                Handler(Looper.getMainLooper()).postDelayed({ tone.release() }, 800)
            } catch (e: Exception) {
                // no sound available
            }
        }
    }
}
