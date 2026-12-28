package app.lensmote.camera

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec

/** Exposes [PtpUsbConnection] to Dart. Transfers run off the UI thread, one at a time. */
class UsbPtpChannel(
    private val context: Context,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val manager = context.getSystemService(Context.USB_SERVICE) as UsbManager
    private val main = Handler(Looper.getMainLooper())
    private val methods = MethodChannel(
        messenger, "lensmote/usb", StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue(),
    )
    private val events = EventChannel(messenger, "lensmote/usb/events")
    private val trace = UsbTrace()
    private var sink: EventChannel.EventSink? = null

    @Volatile
    private var connection: PtpUsbConnection? = null

    @Volatile
    private var openDeviceName: String? = null

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val device = intent.usbDevice()
            when (intent.action) {
                ACTION_PERMISSION -> emit(
                    mapOf(
                        "type" to "permission",
                        "granted" to (device != null && manager.hasPermission(device)),
                    ),
                )
                UsbManager.ACTION_USB_DEVICE_DETACHED -> {
                    trace.add("${device?.productName} unplugged or changed mode")
                    if (device?.deviceName == openDeviceName) {
                        closeConnection()
                        emit(mapOf("type" to "detached"))
                    }
                    notifyDevicesChanged()
                }
                UsbManager.ACTION_USB_DEVICE_ATTACHED -> notifyDevicesChanged()
            }
        }
    }

    init {
        methods.setMethodCallHandler(this)
        events.setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, eventSink: EventChannel.EventSink) {
                sink = eventSink
            }

            override fun onCancel(arguments: Any?) {
                sink = null
            }
        })
        val filter = IntentFilter().apply {
            addAction(ACTION_PERMISSION)
            addAction(UsbManager.ACTION_USB_DEVICE_ATTACHED)
            addAction(UsbManager.ACTION_USB_DEVICE_DETACHED)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            context.registerReceiver(receiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            context.registerReceiver(receiver, filter)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "list" -> result.success(listDevices())
                "requestPermission" -> {
                    requestPermission(call.argument<String>("name")!!)
                    result.success(null)
                }
                "open" -> {
                    open(call.argument<String>("name")!!)
                    result.success(null)
                }
                "transact" -> {
                    val active = connection
                        ?: return result.error("closed", "The camera is not connected", null)
                    val params = call.argument<List<Number>>("params").orEmpty()
                    val reply = active.transact(
                        opcode = call.argument<Int>("code")!!,
                        params = IntArray(params.size) { params[it].toInt() },
                        dataOut = call.argument<ByteArray>("data"),
                        timeoutMs = call.argument<Int>("timeout") ?: 5000,
                    )
                    result.success(listOf(reply.code, reply.params, reply.data, reply.micros))
                }
                "trace" -> result.success(trace.text())
                "close" -> {
                    closeConnection()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("usb", e.message ?: e.javaClass.simpleName, null)
        }
    }

    fun notifyDevicesChanged() = emit(mapOf("type" to "devices"))

    fun dispose() {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        context.unregisterReceiver(receiver)
        closeConnection()
    }

    /** Sony devices only. "ptp" is false when the camera is charging or in another USB mode. */
    private fun listDevices() = manager.deviceList.values
        .filter { it.vendorId == SONY_VENDOR_ID }
        .map {
            mapOf(
                "name" to it.deviceName,
                "product" to (it.productName ?: "Sony camera"),
                "productId" to it.productId,
                "ptp" to (PtpUsbConnection.findInterface(it) != null),
                "permission" to manager.hasPermission(it),
            )
        }

    private fun device(name: String): UsbDevice =
        manager.deviceList[name] ?: throw IllegalStateException("The camera was unplugged")

    private fun requestPermission(name: String) {
        val intent = Intent(ACTION_PERMISSION).setPackage(context.packageName)
        // Mutable because the system adds the device and the answer to this intent.
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            PendingIntent.FLAG_MUTABLE
        } else {
            0
        }
        manager.requestPermission(device(name), PendingIntent.getBroadcast(context, 0, intent, flags))
    }

    private fun open(name: String) {
        closeConnection()
        connection = PtpUsbConnection.open(manager, device(name), trace) { code, params ->
            emit(mapOf("type" to "ptp", "code" to code, "params" to params))
        }
        openDeviceName = name
    }

    private fun closeConnection() {
        connection?.close()
        connection = null
        openDeviceName = null
    }

    private fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }

    private fun Intent.usbDevice(): UsbDevice? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            getParcelableExtra(UsbManager.EXTRA_DEVICE, UsbDevice::class.java)
        } else {
            @Suppress("DEPRECATION")
            getParcelableExtra(UsbManager.EXTRA_DEVICE)
        }

    private companion object {
        const val SONY_VENDOR_ID = 0x054C
        const val ACTION_PERMISSION = "app.lensmote.camera.USB_PERMISSION"
    }
}
