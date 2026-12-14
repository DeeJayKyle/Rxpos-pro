package com.rxpos.rxpos_pro

import android.Manifest
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * The till's window. Two channels reach Android from the Dart code:
 *  - rxpos/printer: the receipt printer (Bluetooth, USB or network) and the cash drawer wired to it, as the C++ part
 *    does on Windows;
 *  - rxpos/device: opening and sharing saved files, the till's beeps, restarting, and the screen that faces the client.
 */
class MainActivity : FlutterActivity() {
    private val bluetoothWaiting = mutableListOf<(Boolean) -> Unit>()
    private var printers: ReceiptPrinters? = null
    private var tools: DeviceTools? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val p = ReceiptPrinters(this)
        val t = DeviceTools(this)
        printers = p
        tools = t
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rxpos/printer").setMethodCallHandler(p::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rxpos/device").setMethodCallHandler(t::handle)
    }

    override fun onDestroy() {
        tools?.closeClientScreen()
        super.onDestroy()
    }

    /** True when the app may already talk to paired Bluetooth devices, without asking. */
    fun mayUseBluetooth(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    /** Runs [then] with true once the app may talk to paired Bluetooth devices (asked once on Android 12 and later). */
    fun withBluetooth(then: (Boolean) -> Unit) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
            ContextCompat.checkSelfPermission(this, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED
        ) {
            then(true)
            return
        }
        bluetoothWaiting.add(then)
        if (bluetoothWaiting.size == 1) {
            ActivityCompat.requestPermissions(this, arrayOf(Manifest.permission.BLUETOOTH_CONNECT), BLUETOOTH_REQUEST)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != BLUETOOTH_REQUEST) return
        val ok = grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED
        val waiting = bluetoothWaiting.toList()
        bluetoothWaiting.clear()
        waiting.forEach { it(ok) }
    }

    /** Runs [then] with true once Android lets the app use [device]; Android asks the person the first time. */
    fun withUsb(device: UsbDevice, then: (Boolean) -> Unit) {
        val usb = getSystemService(Context.USB_SERVICE) as UsbManager
        if (usb.hasPermission(device)) {
            then(true)
            return
        }
        val action = "$packageName.USB_PERMISSION"
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                if (intent.action != action) return
                try {
                    unregisterReceiver(this)
                } catch (_: IllegalArgumentException) {
                }
                then(intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false))
            }
        }
        ContextCompat.registerReceiver(this, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        val ask = PendingIntent.getBroadcast(this, 0, Intent(action).setPackage(packageName), flags)
        usb.requestPermission(device, ask)
    }

    companion object {
        private const val BLUETOOTH_REQUEST = 4101
    }
}
