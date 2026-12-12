package io.github.rxpos.rxpos

import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// A FragmentActivity so Android's own fingerprint / face prompt (BiometricPrompt, used by local_auth) can show.
class MainActivity : FlutterFragmentActivity() {
    private var printer: ReceiptPrinter? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // direct receipt printing and the cash drawer (ReceiptPrinter.kt, lib/core/printer/receipt_printer.dart)
        val p = ReceiptPrinter(this)
        printer = p
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ReceiptPrinter.CHANNEL).setMethodCallHandler(p)
    }

    @Deprecated("Deprecated in Java")
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        printer?.onPermissionResult(requestCode, grantResults)
    }

    override fun onDestroy() {
        printer?.dispose()
        printer = null
        super.onDestroy()
    }
}
