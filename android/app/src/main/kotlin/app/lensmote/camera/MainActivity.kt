package app.lensmote.camera

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var usb: UsbPtpChannel? = null
    private var ble: BleRemoteChannel? = null
    private var system: SystemChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        usb = UsbPtpChannel(applicationContext, messenger)
        ble = BleRemoteChannel(this, messenger)
        system = SystemChannel(this, messenger)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        usb?.dispose()
        ble?.dispose()
        system?.dispose()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        // The camera was plugged in while the app was already open.
        usb?.notifyDevicesChanged()
    }

    @Deprecated("Deprecated in the platform, still the callback FlutterActivity receives")
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        @Suppress("DEPRECATION")
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        ble?.onPermissionsResult(requestCode, grantResults)
    }
}
