package com.rxpospro.till

import android.Manifest
import android.annotation.SuppressLint
import android.app.Presentation
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.hardware.display.DisplayManager
import android.media.AudioManager
import android.media.ToneGenerator
import android.os.Bundle
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.FlutterInjector
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID
import kotlin.system.exitProcess

/**
 * RxPos Pro on Android. The app itself is the same Dart code as on Windows; this file does the three things Windows
 * does in C++ (windows/runner): send receipt bytes to the printer, open or share a saved file, and start again.
 */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())
    private var presentation: Presentation? = null
    private var displayEngine: FlutterEngine? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        // Receipt printers: Bluetooth printers paired in Android's settings, or a network printer (port 9100).
        MethodChannel(messenger, "rxpos/printer").setMethodCallHandler { call, result ->
            when (call.method) {
                "list" -> {
                    if (!mayUseBluetooth()) {
                        askBluetooth()
                        result.error("permission", "Allow RxPos Pro to find nearby devices, then look again", null)
                    } else {
                        try {
                            result.success(pairedPrinters())
                        } catch (e: Exception) {
                            result.error("bluetooth", e.message ?: "Bluetooth is not available", null)
                        }
                    }
                }
                "print" -> {
                    val mode = call.argument<String>("mode") ?: ""
                    val data = call.argument<ByteArray>("data") ?: ByteArray(0)
                    val printer = call.argument<String>("printer") ?: ""
                    val host = call.argument<String>("host") ?: ""
                    val port = call.argument<Int>("port") ?: 9100
                    Thread {
                        try {
                            when (mode) {
                                "network" -> sendNetwork(host, port, data)
                                "bluetooth" -> sendBluetooth(printer, data)
                                else -> throw IllegalStateException("This kind of printer is not used on Android")
                            }
                            main.post { result.success(null) }
                        } catch (e: Exception) {
                            main.post { result.error("print", e.message ?: "The printer did not answer", null) }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }

        // A saved PDF or CSV: open it in a viewer (which can print it) or offer it to another app.
        MethodChannel(messenger, "rxpos/files").setMethodCallHandler { call, result ->
            if (call.method == "shareMany") {
                try {
                    val uris = ArrayList((call.argument<List<String>>("paths") ?: emptyList()).map {
                        FileProvider.getUriForFile(this, "$packageName.files", File(it))
                    })
                    val intent = Intent(Intent.ACTION_SEND_MULTIPLE).setType(call.argument<String>("mime") ?: "*/*")
                        .putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                    startActivity(Intent.createChooser(intent, "RxPos Pro"))
                    result.success(true)
                } catch (e: Exception) {
                    result.error("file", e.message ?: "No app here can take them", null)
                }
                return@setMethodCallHandler
            }
            val path = call.argument<String>("path")
            if (path == null) {
                result.error("file", "No file", null); return@setMethodCallHandler
            }
            try {
                val file = File(path)
                val uri = FileProvider.getUriForFile(this, "$packageName.files", file)
                val mime = call.argument<String>("mime") ?: "application/octet-stream"
                val intent = if (call.method == "share") {
                    Intent(Intent.ACTION_SEND).setType(mime).putExtra(Intent.EXTRA_STREAM, uri)
                } else {
                    Intent(Intent.ACTION_VIEW).setDataAndType(uri, mime)
                }
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                startActivity(Intent.createChooser(intent, file.name))
                result.success(true)
            } catch (e: Exception) {
                result.error("file", e.message ?: "No app here can open it", null)
            }
        }

        // The client's screen: on a tablet with a second, customer-facing display (a dual-screen POS), the same
        // client screen the Windows app opens as a second window, fed by the till over this device's own link.
        MethodChannel(messenger, "rxpos/display").setMethodCallHandler { call, result ->
            when (call.method) {
                "open" -> {
                    val dm = getSystemService(Context.DISPLAY_SERVICE) as DisplayManager
                    val display = dm.getDisplays(DisplayManager.DISPLAY_CATEGORY_PRESENTATION).firstOrNull()
                    if (display == null) {
                        result.error("display", "No second screen is connected to this tablet", null)
                    } else {
                        try {
                            closeDisplay()
                            val port = call.argument<Int>("port") ?: 0
                            val engine = FlutterEngine(this)
                            val bundle = FlutterInjector.instance().flutterLoader().findAppBundlePath()
                            engine.dartExecutor.executeDartEntrypoint(
                                DartExecutor.DartEntrypoint(bundle, "customerDisplayMain"),
                                listOf("--customer-display", "--port=$port"),
                            )
                            val screen = object : Presentation(this, display) {
                                override fun onCreate(savedInstanceState: Bundle?) {
                                    super.onCreate(savedInstanceState)
                                    val view = FlutterView(context)
                                    setContentView(view)
                                    view.attachToFlutterEngine(engine)
                                }
                            }
                            screen.show()
                            engine.lifecycleChannel.appIsResumed()
                            presentation = screen
                            displayEngine = engine
                            result.success(null)
                        } catch (e: Exception) {
                            closeDisplay()
                            result.error("display", e.message ?: "The client screen did not open", null)
                        }
                    }
                }
                "close" -> {
                    closeDisplay()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Start again (after signing in, the pharmacy's data opens fresh), as the Windows app does.
        MethodChannel(messenger, "rxpos/app").setMethodCallHandler { call, result ->
            if (call.method == "restart") {
                val intent = packageManager.getLaunchIntentForPackage(packageName)!!
                intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK)
                startActivity(intent)
                result.success(null)
                main.postDelayed({ exitProcess(0) }, 200)
            } else if (call.method == "tone") {
                // The till's scan sounds: a short high beep when a line is added, a low tone when nothing matches.
                val found = call.argument<Boolean>("found") ?: true
                try {
                    val tones = toneGen ?: ToneGenerator(AudioManager.STREAM_MUSIC, 70).also { toneGen = it }
                    if (found) tones.startTone(ToneGenerator.TONE_PROP_BEEP, 45)
                    else tones.startTone(ToneGenerator.TONE_SUP_ERROR, 220)
                } catch (e: Exception) {
                    // No sound on this tablet: the till carries on.
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    private var toneGen: ToneGenerator? = null

    private fun closeDisplay() {
        presentation?.dismiss()
        presentation = null
        displayEngine?.destroy()
        displayEngine = null
    }

    override fun onDestroy() {
        closeDisplay()
        super.onDestroy()
    }

    private fun mayUseBluetooth(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun askBluetooth() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.BLUETOOTH_CONNECT), 7)
        }
    }

    /** Paired devices, each as "Name · AA:BB:CC:DD:EE:FF"; printers are marked as likely. */
    @SuppressLint("MissingPermission")
    private fun pairedPrinters(): List<Map<String, Any>> {
        val adapter = (getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            ?: throw IllegalStateException("This device has no Bluetooth")
        if (!adapter.isEnabled) throw IllegalStateException("Turn Bluetooth on, then look again")
        return adapter.bondedDevices.map { d ->
            val name = d.name ?: "Printer"
            val printerClass = d.bluetoothClass?.majorDeviceClass == 0x0600 // imaging: printers
            val likely = printerClass || Regex("(?i)print|pos|rpp|mtp|thermal|receipt|xp-|pt-").containsMatchIn(name)
            mapOf("name" to "$name · ${d.address}", "likely" to likely, "isDefault" to false)
        }.sortedBy { if (it["likely"] == true) 0 else 1 }
    }

    @SuppressLint("MissingPermission")
    private fun sendBluetooth(printer: String, data: ByteArray) {
        if (!mayUseBluetooth()) throw IllegalStateException("Allow RxPos Pro to use nearby devices in Android's settings")
        val address = Regex("([0-9A-Fa-f]{2}:){5}[0-9A-Fa-f]{2}").find(printer)?.value
            ?: throw IllegalStateException("Choose the printer again in This Device & Updates")
        val adapter = (getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
            ?: throw IllegalStateException("This device has no Bluetooth")
        if (!adapter.isEnabled) throw IllegalStateException("Bluetooth is off")
        adapter.cancelDiscovery()
        val serial = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB") // the serial port profile printers use
        adapter.getRemoteDevice(address).createRfcommSocketToServiceRecord(serial).use { socket ->
            try {
                socket.connect()
            } catch (e: Exception) {
                throw IllegalStateException("The Bluetooth printer did not answer. Is it on and near?")
            }
            socket.outputStream.write(data)
            socket.outputStream.flush()
            Thread.sleep(300) // let the last bytes leave before closing
        }
    }

    private fun sendNetwork(host: String, port: Int, data: ByteArray) {
        if (host.isBlank()) throw IllegalStateException("No printer address set")
        Socket().use { s ->
            try {
                s.connect(InetSocketAddress(host, port), 5000)
            } catch (e: Exception) {
                throw IllegalStateException("The printer at $host did not answer")
            }
            s.soTimeout = 10000
            s.getOutputStream().write(data)
            s.getOutputStream().flush()
        }
    }
}
