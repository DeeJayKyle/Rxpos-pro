package io.github.rxpos.rxpos

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID

/**
 * RxPOS receipt printer (lib/core/printer/receipt_printer.dart): ESC/POS bytes to a thermal printer, no print dialog.
 *   bluetooth: a printer paired in Android settings, over the serial port profile (SPP)
 *   usb:       a printer on the USB (OTG) port, through its bulk OUT endpoint
 *   network:   a network printer on its raw port (9100), over TCP
 * The cash drawer opens through the printer's drawer port: its kick command is part of the bytes.
 * Ported from the React app's Capacitor plugin (plugins/rxpos-printer, RxPOS 1.43.0), same behaviour and messages.
 */
class ReceiptPrinter(private val activity: Activity) : MethodChannel.MethodCallHandler {

    companion object {
        const val CHANNEL = "rxpos/printer"
        const val BLUETOOTH_REQUEST = 4711
        private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
        private const val USB_PERMISSION = "io.github.rxpos.rxpos.USB_PERMISSION"
        private const val MAX_BYTES = 512 * 1024
    }

    private val main = Handler(Looper.getMainLooper())
    private val context: Context get() = activity.applicationContext

    /** A call waiting for Android's "Nearby devices" answer, and what to do once it is allowed */
    private var bluetoothWaiting: Pair<MethodChannel.Result, () -> Unit>? = null
    private var usbWaiting: Pair<MethodChannel.Result, () -> Unit>? = null
    private var usbReceiver: BroadcastReceiver? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> list(call, result)
            "print" -> print(call, result)
            else -> result.notImplemented()
        }
    }

    private fun list(call: MethodCall, result: MethodChannel.Result) {
        val kind = call.argument<String>("kind") ?: "bluetooth"
        if (kind == "usb") {
            result.success(usbPrinters())
            return
        }
        withBluetooth(result) { result.success(bluetoothPrinters()) }
    }

    private fun print(call: MethodCall, result: MethodChannel.Result) {
        val mode = call.argument<String>("mode") ?: ""
        val data = call.argument<ByteArray>("data")
        if (data == null || data.isEmpty() || data.size > MAX_BYTES) {
            result.error("print", "Nothing to print", null)
            return
        }
        val job = Job(
            mode,
            call.argument<String>("host") ?: "",
            call.argument<Int>("port") ?: 9100,
            call.argument<String>("address") ?: "",
            call.argument<String>("usb") ?: "",
            data,
        )
        when (mode) {
            "bluetooth" -> withBluetooth(result) { send(job, result) }
            "usb" -> {
                val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager?
                val dev = findUsb(job.usb)
                if (usb == null || dev == null) {
                    result.error("print", "No USB printer found: plug it in and switch it on", null)
                } else if (!usb.hasPermission(dev)) {
                    askUsb(result, usb, dev) { send(job, result) }
                } else {
                    send(job, result)
                }
            }
            else -> send(job, result)
        }
    }

    private class Job(val mode: String, val host: String, val port: Int, val address: String, val usb: String, val data: ByteArray)

    // ---- permissions ----

    private fun needsBluetoothPermission() =
        Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
            activity.checkSelfPermission(Manifest.permission.BLUETOOTH_CONNECT) != PackageManager.PERMISSION_GRANTED

    private fun withBluetooth(result: MethodChannel.Result, then: () -> Unit) {
        if (!needsBluetoothPermission()) {
            then()
            return
        }
        bluetoothWaiting?.first?.error("print", "Another print is waiting for Bluetooth permission", null)
        bluetoothWaiting = Pair(result, then)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            activity.requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), BLUETOOTH_REQUEST)
        }
    }

    /** From MainActivity.onRequestPermissionsResult */
    fun onPermissionResult(requestCode: Int, grantResults: IntArray): Boolean {
        if (requestCode != BLUETOOTH_REQUEST) return false
        val waiting = bluetoothWaiting ?: return true
        bluetoothWaiting = null
        if (grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED) {
            waiting.second()
        } else {
            waiting.first.error("print", "Allow RxPOS to use Nearby devices (Bluetooth) to print receipts", null)
        }
        return true
    }

    private fun askUsb(result: MethodChannel.Result, usb: UsbManager, dev: UsbDevice, then: () -> Unit) {
        usbWaiting?.first?.error("print", "Another print is waiting for USB permission", null)
        usbWaiting = Pair(result, then)
        if (usbReceiver == null) {
            val receiver = object : BroadcastReceiver() {
                override fun onReceive(c: Context, intent: Intent) {
                    val waiting = usbWaiting ?: return
                    usbWaiting = null
                    if (intent.getBooleanExtra(UsbManager.EXTRA_PERMISSION_GRANTED, false)) {
                        waiting.second()
                    } else {
                        waiting.first.error("print", "Allow RxPOS to use the USB printer to print receipts", null)
                    }
                }
            }
            val filter = IntentFilter(USB_PERMISSION)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
            } else {
                @Suppress("UnspecifiedRegisterReceiverFlag")
                context.registerReceiver(receiver, filter)
            }
            usbReceiver = receiver
        }
        val intent = Intent(USB_PERMISSION).setPackage(context.packageName)
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0
        usb.requestPermission(dev, PendingIntent.getBroadcast(context, 0, intent, flags))
    }

    fun dispose() {
        usbReceiver?.let { runCatching { context.unregisterReceiver(it) } }
        usbReceiver = null
    }

    // ---- finding printers ----

    @Suppress("MissingPermission")
    private fun bluetoothPrinters(): List<Map<String, Any>> {
        val bt = adapter() ?: return emptyList()
        if (!bt.isEnabled) return emptyList()
        val paired: Set<BluetoothDevice> = try {
            bt.bondedDevices ?: emptySet()
        } catch (e: SecurityException) {
            emptySet()
        }
        val printerName = Regex(".*(print|pos|pt-|mpt|rpp|xp-|tm-).*")
        return paired.map { d ->
            val name: String? = try { d.name } catch (e: SecurityException) { null }
            val major = d.bluetoothClass?.majorDeviceClass
            mapOf(
                "id" to d.address,
                "name" to (name ?: d.address),
                // printers first in the app's list: an imaging device, or a name that says so
                "likely" to (major == BluetoothClass.Device.Major.IMAGING || (name != null && printerName.matches(name.lowercase()))),
            )
        }
    }

    private fun adapter(): BluetoothAdapter? = (context.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager?)?.adapter

    private fun usbPrinters(): List<Map<String, Any>> {
        val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager? ?: return emptyList()
        return usb.deviceList.values.filter { bulkOut(it) != null }.map { d ->
            val id = "${d.vendorId}:${d.productId}"
            mapOf("id" to id, "name" to (d.productName ?: "USB printer $id"), "likely" to true)
        }
    }

    /** The printer named vendor:product, or the first USB device that looks like a printer */
    private fun findUsb(id: String): UsbDevice? {
        val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager? ?: return null
        var first: UsbDevice? = null
        for (d in usb.deviceList.values) {
            if (bulkOut(d) == null) continue
            if ("${d.vendorId}:${d.productId}" == id) return d
            if (first == null) first = d
        }
        return first
    }

    /** The interface and endpoint for printing: the printer-class interface if there is one, else any bulk OUT one */
    private fun bulkOut(d: UsbDevice): Pair<UsbInterface, UsbEndpoint>? {
        var any: Pair<UsbInterface, UsbEndpoint>? = null
        for (i in 0 until d.interfaceCount) {
            val itf = d.getInterface(i)
            for (e in 0 until itf.endpointCount) {
                val ep = itf.getEndpoint(e)
                if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK && ep.direction == UsbConstants.USB_DIR_OUT) {
                    if (itf.interfaceClass == UsbConstants.USB_CLASS_PRINTER) return Pair(itf, ep)
                    if (any == null) any = Pair(itf, ep)
                }
            }
        }
        return any
    }

    // ---- sending ----

    /** Printing waits on the printer: never on the app's main thread. The answer goes back on the main thread. */
    private fun send(job: Job, result: MethodChannel.Result) {
        Thread {
            val error: String? = try {
                when (job.mode) {
                    "network" -> sendNetwork(job.host, job.port, job.data)
                    "bluetooth" -> sendBluetooth(job.address, job.data)
                    "usb" -> sendUsb(job.usb, job.data)
                    else -> throw PrintError("Choose how this device reaches the printer")
                }
                null
            } catch (e: PrintError) {
                e.message
            } catch (e: Exception) {
                "The printer did not answer"
            }
            main.post {
                if (error == null) result.success(null) else result.error("print", error, null)
            }
        }.start()
    }

    private class PrintError(message: String) : Exception(message)

    private fun sendNetwork(host: String, port: Int, data: ByteArray) {
        if (!Regex("[A-Za-z0-9.-]{1,253}").matches(host)) throw PrintError("The printer's address is not valid")
        try {
            Socket().use { s ->
                s.connect(InetSocketAddress(host, port), 6000)
                s.soTimeout = 6000
                val out = s.getOutputStream()
                out.write(data)
                out.flush()
                Thread.sleep(200)
            }
        } catch (e: IOException) {
            throw PrintError("Can't reach the printer at $host")
        }
    }

    @Suppress("MissingPermission")
    private fun sendBluetooth(address: String, data: ByteArray) {
        val bt = adapter() ?: throw PrintError("This device has no Bluetooth")
        if (!bt.isEnabled) throw PrintError("Turn Bluetooth on to print")
        if (!BluetoothAdapter.checkBluetoothAddress(address)) throw PrintError("Choose the Bluetooth printer again")
        val dev = bt.getRemoteDevice(address)
        try {
            bt.cancelDiscovery()
        } catch (ignored: SecurityException) {
        }
        var sock: BluetoothSocket? = null
        try {
            val secure: BluetoothSocket = dev.createRfcommSocketToServiceRecord(SPP)
            sock = secure
            val open: BluetoothSocket = try {
                secure.connect()
                secure
            } catch (first: IOException) {
                // some cheap printers only answer the insecure channel
                runCatching { secure.close() }
                val insecure: BluetoothSocket = dev.createInsecureRfcommSocketToServiceRecord(SPP)
                sock = insecure
                insecure.connect()
                insecure
            }
            val out = open.outputStream
            out.write(data)
            out.flush()
            Thread.sleep(minOf(3000L, 300L + data.size / 10)) // let the printer take it all before the link closes
        } catch (e: IOException) {
            throw PrintError("Can't reach the Bluetooth printer: is it on and paired?")
        } catch (e: SecurityException) {
            throw PrintError("Allow RxPOS to use Nearby devices (Bluetooth) to print receipts")
        } finally {
            runCatching { sock?.close() }
        }
    }

    private fun sendUsb(id: String, data: ByteArray) {
        val usb = context.getSystemService(Context.USB_SERVICE) as UsbManager?
        val dev = findUsb(id)
        if (usb == null || dev == null) throw PrintError("No USB printer found: plug it in and switch it on")
        val (itf, ep) = bulkOut(dev) ?: throw PrintError("No USB printer found: plug it in and switch it on")
        val c = usb.openDevice(dev) ?: throw PrintError("Allow RxPOS to use the USB printer, then print again")
        try {
            if (!c.claimInterface(itf, true)) throw PrintError("The USB printer is busy")
            val chunk = maxOf(64, ep.maxPacketSize * 64)
            var off = 0
            while (off < data.size) {
                val n = minOf(chunk, data.size - off)
                val part = data.copyOfRange(off, off + n)
                if (c.bulkTransfer(ep, part, n, 5000) < 0) throw PrintError("The USB printer did not take the receipt")
                off += n
            }
            c.releaseInterface(itf)
        } finally {
            c.close()
        }
    }
}
