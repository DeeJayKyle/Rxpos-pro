package com.rxpos.rxpos_pro

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import java.util.Locale
import java.util.UUID
import java.util.concurrent.Executors

/** A problem the person can act on; its message is shown as it is. */
class PrintProblem(message: String) : Exception(message)

/**
 * Sends ESC/POS bytes (already made in Dart) to the receipt printer. The cash drawer is wired to the printer, so its
 * "open" pulse is one more print job. One job at a time, off the main thread.
 *
 *  - list {kind: bluetooth | usb}: printers this device can reach, as [{id, name, likely, isDefault}]
 *  - print {mode: bluetooth | usb | network, printer (id), host, port, data}
 */
class ReceiptPrinters(private val activity: MainActivity) {
    private val jobs = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "list" -> when (call.argument<String>("kind")) {
                "bluetooth" -> if (call.argument<Boolean>("ask") == false && !activity.mayUseBluetooth()) {
                    // A quiet look (a page opening) does not ask Android for Bluetooth; the person's own tap does.
                    result.success(emptyList<Any>())
                } else activity.withBluetooth { ok ->
                    if (!ok) {
                        result.error("print", BLUETOOTH_REFUSED, null)
                    } else {
                        jobs.execute { reply(result) { bluetoothList() } }
                    }
                }
                "usb" -> jobs.execute { reply(result) { usbList() } }
                else -> result.success(emptyList<Any>())
            }
            "print" -> {
                val mode = call.argument<String>("mode") ?: ""
                val id = call.argument<String>("printer") ?: ""
                val host = call.argument<String>("host") ?: ""
                val port = call.argument<Int>("port") ?: 9100
                val data = call.argument<ByteArray>("data") ?: ByteArray(0)
                when (mode) {
                    "bluetooth" -> activity.withBluetooth { ok ->
                        if (!ok) {
                            result.error("print", BLUETOOTH_REFUSED, null)
                        } else {
                            jobs.execute { reply(result) { printBluetooth(id, data); null } }
                        }
                    }
                    "usb" -> {
                        val device = findUsb(id)
                        if (device == null) {
                            result.error("print", "The USB printer is not plugged in, or it is switched off.", null)
                        } else {
                            activity.withUsb(device) { ok ->
                                if (!ok) {
                                    result.error("print", "Android was not allowed to use the USB printer. Print again and press OK.", null)
                                } else {
                                    jobs.execute { reply(result) { printUsb(device, data); null } }
                                }
                            }
                        }
                    }
                    "network" -> jobs.execute { reply(result) { printNetwork(host, port, data); null } }
                    else -> result.error("print", "No receipt printer set up yet", null)
                }
            }
            else -> result.notImplemented()
        }
    }

    private fun <T> reply(result: MethodChannel.Result, block: () -> T) {
        try {
            val value = block()
            main.post { result.success(value) }
        } catch (e: PrintProblem) {
            main.post { result.error("print", e.message, null) }
        } catch (e: SecurityException) {
            main.post { result.error("print", BLUETOOTH_REFUSED, null) }
        } catch (e: Exception) {
            main.post { result.error("print", e.message ?: e.toString(), null) }
        }
    }

    // ---- Bluetooth (classic, serial port profile): most Android tills' built-in printer and portable printers

    private fun adapter(): BluetoothAdapter? =
        (activity.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter

    @SuppressLint("MissingPermission")
    private fun bluetoothList(): List<Map<String, Any>> {
        val adapter = adapter() ?: throw PrintProblem("This device has no Bluetooth.")
        if (!adapter.isEnabled) throw PrintProblem("Bluetooth is off. Turn it on, then look again.")
        return adapter.bondedDevices.map { d ->
            val name = d.name ?: d.address
            val imaging = d.bluetoothClass?.majorDeviceClass == BluetoothClass.Device.Major.IMAGING
            mapOf<String, Any>("id" to d.address, "name" to name, "likely" to (imaging || looksLikeReceiptPrinter(name)), "isDefault" to false)
        }.sortedByDescending { it["likely"] as Boolean }
    }

    @SuppressLint("MissingPermission")
    private fun printBluetooth(address: String, data: ByteArray) {
        val adapter = adapter() ?: throw PrintProblem("This device has no Bluetooth.")
        if (!adapter.isEnabled) throw PrintProblem("Bluetooth is off. Turn it on and try again.")
        if (!BluetoothAdapter.checkBluetoothAddress(address)) throw PrintProblem("Choose the Bluetooth printer again in Settings.")
        val device = adapter.getRemoteDevice(address)
        try {
            adapter.cancelDiscovery()
        } catch (_: Exception) {
        }
        var socket: BluetoothSocket? = null
        try {
            socket = connect { device.createRfcommSocketToServiceRecord(SPP) }
                ?: connect { device.createInsecureRfcommSocketToServiceRecord(SPP) }
                ?: throw PrintProblem("The Bluetooth printer did not answer. Is it switched on and close by?")
            val out = socket.outputStream
            var i = 0
            while (i < data.size) {
                val n = minOf(1024, data.size - i)
                out.write(data, i, n)
                out.flush()
                i += n
            }
            // The printer reads from its own buffer: closing the link at once can cut the end of the receipt off.
            Thread.sleep(minOf(4000L, 400L + data.size / 16))
        } catch (e: IOException) {
            throw PrintProblem("The Bluetooth printer stopped answering. Check that it is on and has paper.")
        } finally {
            try {
                socket?.close()
            } catch (_: IOException) {
            }
        }
    }

    private fun connect(make: () -> BluetoothSocket): BluetoothSocket? {
        var s: BluetoothSocket? = null
        return try {
            s = make()
            s.connect()
            s
        } catch (e: IOException) {
            try {
                s?.close()
            } catch (_: IOException) {
            }
            null
        }
    }

    // ---- USB

    private fun usbManager() = activity.getSystemService(Context.USB_SERVICE) as UsbManager

    private fun usbId(d: UsbDevice) = String.format(Locale.ROOT, "%04X:%04X", d.vendorId, d.productId)

    private fun findUsb(id: String): UsbDevice? = usbManager().deviceList.values.firstOrNull { usbId(it) == id }

    /** The interface and bulk-out endpoint print jobs go to: a printer-class interface first. */
    private fun outEndpoint(d: UsbDevice): Pair<UsbInterface, UsbEndpoint>? {
        val interfaces = (0 until d.interfaceCount).map { d.getInterface(it) }
            .sortedByDescending { it.interfaceClass == UsbConstants.USB_CLASS_PRINTER }
        for (intf in interfaces) {
            for (e in 0 until intf.endpointCount) {
                val ep = intf.getEndpoint(e)
                if (ep.type == UsbConstants.USB_ENDPOINT_XFER_BULK && ep.direction == UsbConstants.USB_DIR_OUT) return intf to ep
            }
        }
        return null
    }

    private fun usbList(): List<Map<String, Any>> =
        usbManager().deviceList.values.filter { outEndpoint(it) != null }.map { d ->
            val printerClass = (0 until d.interfaceCount).any { d.getInterface(it).interfaceClass == UsbConstants.USB_CLASS_PRINTER }
            val named = try {
                listOfNotNull(d.manufacturerName, d.productName).joinToString(" ").trim()
            } catch (_: SecurityException) {
                ""
            }
            val name = named.ifEmpty { "USB device ${usbId(d)}" }
            mapOf<String, Any>("id" to usbId(d), "name" to name, "likely" to (printerClass || looksLikeReceiptPrinter(name)), "isDefault" to false)
        }.sortedByDescending { it["likely"] as Boolean }

    private fun printUsb(device: UsbDevice, data: ByteArray) {
        val (intf, ep) = outEndpoint(device) ?: throw PrintProblem("This USB device does not take print jobs.")
        val conn = usbManager().openDevice(device)
            ?: throw PrintProblem("Android would not open the USB printer. Unplug it, plug it in again and allow RxPos Pro.")
        try {
            if (!conn.claimInterface(intf, true)) throw PrintProblem("The USB printer is busy with another app.")
            var i = 0
            while (i < data.size) {
                val n = minOf(16384, data.size - i)
                val sent = conn.bulkTransfer(ep, data.copyOfRange(i, i + n), n, 5000)
                if (sent <= 0) throw PrintProblem("The USB printer stopped taking the receipt. Check its paper and cable.")
                i += sent
            }
            conn.releaseInterface(intf)
        } finally {
            conn.close()
        }
    }

    // ---- Network (port 9100)

    private fun printNetwork(host: String, port: Int, data: ByteArray) {
        if (host.isBlank()) throw PrintProblem("Type the printer's IP address in Settings.")
        try {
            Socket().use { s ->
                s.connect(InetSocketAddress(host, port), 5000)
                s.soTimeout = 10000
                val out = s.getOutputStream()
                out.write(data)
                out.flush()
            }
        } catch (e: IOException) {
            throw PrintProblem("The printer at $host:$port did not answer. Is it on and on the same network?")
        }
    }

    companion object {
        private val SPP: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
        private const val BLUETOOTH_REFUSED =
            "RxPos Pro may not use Bluetooth yet. Allow Nearby devices for RxPos Pro in Android's settings."
        private val receiptWords = listOf(
            "pos", "receipt", "thermal", "print", "tm-", "rpp", "mtp", "xp-", "innerprinter", "epson", "bixolon",
            "star", "citizen", "sunmi", "imin", "goojprt", "zjiang", "mpt", "pt-2", "58mm", "80mm",
        )

        fun looksLikeReceiptPrinter(name: String): Boolean {
            val n = name.lowercase(Locale.ROOT)
            return receiptWords.any { n.contains(it) }
        }
    }
}
