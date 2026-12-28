package app.lensmote.camera

import android.app.Activity
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.view.WindowManager
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.net.Inet4Address
import java.util.concurrent.Executors

/** Small platform services: preferences, gallery, screen wake lock and Wi-Fi routing. */
class SystemChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val methods = MethodChannel(messenger, "lensmote/system")
    private val preferences = activity.getSharedPreferences("lensmote", Context.MODE_PRIVATE)
    private val connectivity =
        activity.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
    private val gallery = MediaGallery(activity)
    private val io = Executors.newFixedThreadPool(3)

    /**
     * Without these the phone's radio naps between packets and every video frame waits for it to
     * wake up. Phones without the low-latency mode still honour the older one.
     */
    @Suppress("DEPRECATION")
    private val wifiLocks = (activity.applicationContext.getSystemService(Context.WIFI_SERVICE)
        as WifiManager).let { wifi ->
        listOf(WifiManager.WIFI_MODE_FULL_LOW_LATENCY, WifiManager.WIFI_MODE_FULL_HIGH_PERF).map {
            wifi.createWifiLock(it, "lensmote:live-view").apply { setReferenceCounted(false) }
        }
    }
    private var wifiCallback: ConnectivityManager.NetworkCallback? = null

    init {
        methods.setMethodCallHandler(this)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "readPreferences" -> result.success(preferences.getString(KEY, null))
            "writePreferences" -> {
                preferences.edit().putString(KEY, call.arguments as String).apply()
                result.success(null)
            }
            "keepAwake" -> {
                val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                if (call.arguments == true) {
                    activity.window.addFlags(flag)
                } else {
                    activity.window.clearFlags(flag)
                }
                result.success(null)
            }
            "saveMedia" -> work(result) {
                gallery.save(
                    call.argument<String>("name")!!,
                    call.argument<String>("mime")!!,
                    call.argument<ByteArray>("data")!!,
                )
            }
            "listMedia" -> work(result) { gallery.list() }
            "loadMedia" -> work(result) {
                gallery.load(call.argument<String>("id")!!, call.argument<Int>("edge")!!)
            }
            "deleteMedia" -> work(result) { gallery.delete(call.arguments as String) }
            "shareMedia" -> {
                gallery.share(call.arguments as String)
                result.success(null)
            }
            "useWifi" -> useWifi(result)
            "releaseWifi" -> {
                releaseWifi()
                result.success(null)
            }
            else -> result.notImplemented()
        }
    }

    /** Runs slow file work off the UI thread and answers back on it. */
    private fun work(result: MethodChannel.Result, action: () -> Any?) = io.execute {
        val reply = runCatching(action)
        activity.runOnUiThread {
            reply.fold(
                { result.success(if (it is Unit) null else it) },
                { result.error("media", it.message, null) },
            )
        }
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
        releaseWifi()
        io.shutdown()
    }

    /**
     * Routes the app through Wi-Fi even though the camera's network has no internet; Android
     * would otherwise keep using mobile data. Returns the gateway, which is the camera itself.
     */
    private fun useWifi(result: MethodChannel.Result) {
        releaseWifi()
        var answered = false
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .build()
        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                connectivity.bindProcessToNetwork(network)
                val gateway = connectivity.getLinkProperties(network)?.routes
                    ?.mapNotNull { it.gateway as? Inet4Address }
                    ?.firstOrNull { !it.isAnyLocalAddress }
                    ?.hostAddress
                activity.runOnUiThread {
                    if (!answered) {
                        answered = true
                        result.success(gateway)
                    }
                }
            }

            override fun onUnavailable() {
                activity.runOnUiThread {
                    if (!answered) {
                        answered = true
                        result.error("wifi", "The phone is not connected to a Wi-Fi network", null)
                    }
                }
            }
        }
        wifiCallback = callback
        wifiLocks.forEach { it.acquire() }
        connectivity.requestNetwork(request, callback, 5000)
    }

    private fun releaseWifi() {
        wifiCallback?.let { runCatching { connectivity.unregisterNetworkCallback(it) } }
        wifiCallback = null
        wifiLocks.forEach { if (it.isHeld) it.release() }
        connectivity.bindProcessToNetwork(null)
    }

    private companion object {
        const val KEY = "settings"
    }
}
