package com.rxpos.rxpos_pro

import android.app.Presentation
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.hardware.display.DisplayManager
import android.media.AudioAttributes
import android.media.AudioFormat
import android.media.AudioTrack
import android.net.Uri
import android.os.Bundle
import androidx.core.content.FileProvider
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors
import kotlin.math.PI
import kotlin.math.min
import kotlin.math.sin
import kotlin.system.exitProcess

/**
 * rxpos/device:
 *  - open {path, mime}: shows a saved file in the app that reads it (a PDF reader, a spreadsheet app); with none, the
 *    share sheet. Answers true when an app opened it.
 *  - share {paths, mime, title}: the share sheet for one or more saved files (WhatsApp, email, Drive).
 *  - beep {hz, ms}: the till's scan sounds.
 *  - restart: closes the app and opens it again (going live after trying the samples, a backup brought back).
 *  - clientScreen {port} / closeClientScreen: the screen that faces the client, on a second display.
 */
class DeviceTools(private val activity: MainActivity) {
    private val sounds = Executors.newSingleThreadExecutor()
    private var clientScreen: Presentation? = null
    private var clientEngine: FlutterEngine? = null

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "open" -> result.success(open(File(call.argument<String>("path")!!), call.argument<String>("mime") ?: "*/*"))
                "share" -> {
                    share(call.argument<List<String>>("paths")!!.map { File(it) }, call.argument<String>("mime") ?: "*/*",
                        call.argument<String>("title") ?: "Send")
                    result.success(true)
                }
                "beep" -> {
                    val hz = call.argument<Int>("hz") ?: 1000
                    val ms = call.argument<Int>("ms") ?: 60
                    sounds.execute { beep(hz, ms) }
                    result.success(null)
                }
                "restart" -> {
                    result.success(null)
                    restart()
                }
                "clientScreen" -> result.success(showClientScreen(call.argument<Int>("port") ?: 0))
                "closeClientScreen" -> {
                    closeClientScreen()
                    result.success(null)
                }
                "hasClientScreen" -> result.success(presentationDisplay() != null)
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("device", e.message ?: e.toString(), null)
        }
    }

    private fun uriOf(file: File): Uri = FileProvider.getUriForFile(activity, "${activity.packageName}.files", file)

    private fun open(file: File, mime: String): Boolean {
        val view = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uriOf(file), mime)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            activity.startActivity(view)
            true
        } catch (e: ActivityNotFoundException) {
            share(listOf(file), mime, file.name)
            false
        }
    }

    private fun share(files: List<File>, mime: String, title: String) {
        val uris = ArrayList(files.map { uriOf(it) })
        val send = if (uris.size == 1) {
            Intent(Intent.ACTION_SEND).putExtra(Intent.EXTRA_STREAM, uris[0])
        } else {
            Intent(Intent.ACTION_SEND_MULTIPLE).putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
        }
        send.type = mime
        send.putExtra(Intent.EXTRA_SUBJECT, title)
        // Read access for whichever app is picked.
        val clip = ClipData.newRawUri(title, uris[0])
        uris.drop(1).forEach { clip.addItem(ClipData.Item(it)) }
        send.clipData = clip
        send.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        activity.startActivity(Intent.createChooser(send, title).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
    }

    /** A short sine tone with soft edges, so it clicks less than a square beep. */
    private fun beep(hz: Int, ms: Int) {
        val rate = 22050
        val n = rate * ms / 1000
        if (n <= 0) return
        val edge = rate * 0.005
        val samples = ShortArray(n) { i ->
            val fade = min(1.0, min(i, n - i) / edge)
            (sin(2.0 * PI * i * hz / rate) * 0.35 * fade * Short.MAX_VALUE).toInt().toShort()
        }
        val track = AudioTrack.Builder()
            .setAudioAttributes(
                AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_ASSISTANCE_SONIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
            )
            .setAudioFormat(
                AudioFormat.Builder()
                    .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                    .setSampleRate(rate)
                    .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                    .build()
            )
            .setBufferSizeInBytes(n * 2)
            .setTransferMode(AudioTrack.MODE_STATIC)
            .build()
        try {
            track.write(samples, 0, n)
            track.play()
            Thread.sleep(ms + 60L)
        } finally {
            track.release()
        }
    }

    private fun restart() {
        val launch = activity.packageManager.getLaunchIntentForPackage(activity.packageName) ?: return
        val again = Intent.makeRestartActivityTask(launch.component)
        activity.startActivity(again)
        exitProcess(0)
    }

    // ---- The client's screen: Android's Presentation on a second display (built into some tills), showing the same
    // Dart code the Windows app opens in a second window (main.dart, customerDisplayMain).

    private fun presentationDisplay() =
        (activity.getSystemService(Context.DISPLAY_SERVICE) as DisplayManager)
            .getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()

    /** Null when it is showing; otherwise what went wrong, in words for the person. */
    private fun showClientScreen(port: Int): String? {
        if (clientScreen != null) return null
        val display = presentationDisplay()
            ?: return "No second screen found. Turn on or plug in the screen that faces the client, then try again."
        val engine = FlutterEngine(activity)
        val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(bundle, "customerDisplayMain"), listOf("--port=$port"))
        val screen = object : Presentation(activity, display) {
            private var view: FlutterView? = null
            override fun onCreate(savedInstanceState: Bundle?) {
                super.onCreate(savedInstanceState)
                val v = FlutterView(context)
                setContentView(v)
                v.attachToFlutterEngine(engine)
                view = v
                engine.lifecycleChannel.appIsResumed()
            }

            override fun onStop() {
                view?.detachFromFlutterEngine()
                view = null
                super.onStop()
            }
        }
        screen.setOnDismissListener {
            if (clientScreen === screen) {
                clientScreen = null
                clientEngine?.destroy()
                clientEngine = null
            }
        }
        clientScreen = screen
        clientEngine = engine
        screen.show()
        return null
    }

    fun closeClientScreen() {
        val screen = clientScreen
        clientScreen = null
        screen?.dismiss()
        clientEngine?.destroy()
        clientEngine = null
    }
}
