package app.lensmote.camera

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * Bluetooth LE link that behaves like Sony's RMT-P1BT remote commander.
 *
 * All state is confined to the main thread: GATT callbacks arrive on a binder thread and are
 * posted over before they touch anything.
 */
@SuppressLint("MissingPermission") // Every entry point goes through hasPermissions().
class BleRemoteChannel(
    private val activity: Activity,
    messenger: BinaryMessenger,
) : MethodChannel.MethodCallHandler {
    private val main = Handler(Looper.getMainLooper())
    private val adapter =
        (activity.getSystemService(Context.BLUETOOTH_SERVICE) as BluetoothManager).adapter
    private val methods = MethodChannel(messenger, "lensmote/ble")
    private val events = EventChannel(messenger, "lensmote/ble/events")
    private var sink: EventChannel.EventSink? = null
    private var permissionResult: MethodChannel.Result? = null

    private var gatt: BluetoothGatt? = null
    private var command: BluetoothGattCharacteristic? = null
    private val writes = ArrayDeque<ByteArray>()
    private var writing = false
    private var scanning = false

    private val permissions: Array<String> =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        } else {
            arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)
        }

    private val bondReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val device = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE, BluetoothDevice::class.java)
            } else {
                @Suppress("DEPRECATION")
                intent.getParcelableExtra(BluetoothDevice.EXTRA_DEVICE)
            }
            val active = gatt ?: return
            if (device?.address != active.device.address) return
            val previous = intent.getIntExtra(BluetoothDevice.EXTRA_PREVIOUS_BOND_STATE, -1)
            when (intent.getIntExtra(BluetoothDevice.EXTRA_BOND_STATE, -1)) {
                BluetoothDevice.BOND_BONDED -> discover(active)
                BluetoothDevice.BOND_NONE ->
                    if (previous == BluetoothDevice.BOND_BONDING) fail("pairing")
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
        val filter = IntentFilter(BluetoothDevice.ACTION_BOND_STATE_CHANGED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            // Sent by the Bluetooth stack, which is a different process on some builds.
            activity.registerReceiver(bondReceiver, filter, Context.RECEIVER_EXPORTED)
        } else {
            activity.registerReceiver(bondReceiver, filter)
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "requestPermissions" -> requestPermissions(result)
            "isEnabled" -> result.success(adapter?.isEnabled == true)
            "startScan" -> guarded(result) { startScan() }
            "stopScan" -> guarded(result) { stopScan() }
            "connect" -> guarded(result) { connect(call.argument<String>("address")!!) }
            "send" -> guarded(result) {
                writes.addLast(call.argument<ByteArray>("data")!!)
                pumpWrites()
            }
            "disconnect" -> guarded(result) { disconnect() }
            else -> result.notImplemented()
        }
    }

    fun onPermissionsResult(requestCode: Int, grantResults: IntArray) {
        if (requestCode != PERMISSION_REQUEST) return
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        permissionResult?.success(granted)
        permissionResult = null
    }

    fun dispose() {
        methods.setMethodCallHandler(null)
        events.setStreamHandler(null)
        activity.unregisterReceiver(bondReceiver)
        if (hasPermissions()) {
            stopScan()
            disconnect()
        }
    }

    private fun guarded(result: MethodChannel.Result, action: () -> Unit) {
        when {
            adapter == null -> result.error("unsupported", "This phone has no Bluetooth", null)
            !hasPermissions() -> result.error("permission", "Bluetooth permission is missing", null)
            !adapter.isEnabled -> result.error("disabled", "Bluetooth is off", null)
            else -> try {
                action()
                result.success(null)
            } catch (e: Exception) {
                result.error("ble", e.message, null)
            }
        }
    }

    private fun hasPermissions() = permissions.all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (hasPermissions()) return result.success(true)
        permissionResult?.success(false)
        permissionResult = result
        activity.requestPermissions(permissions, PERMISSION_REQUEST)
    }

    // Scanning

    private val scanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) {
            val data = result.scanRecord?.getManufacturerSpecificData(SONY_COMPANY_ID) ?: return
            emit(
                mapOf(
                    "type" to "found",
                    "name" to (result.scanRecord?.deviceName ?: result.device.name ?: "Sony camera"),
                    "address" to result.device.address,
                    "bonded" to (result.device.bondState == BluetoothDevice.BOND_BONDED),
                    "rssi" to result.rssi,
                    "data" to data,
                ),
            )
        }

        override fun onScanFailed(errorCode: Int) {
            scanning = false
            emit(mapOf("type" to "error", "reason" to "scan"))
        }
    }

    private fun startScan() {
        if (scanning) return
        val filter = ScanFilter.Builder()
            .setManufacturerData(SONY_COMPANY_ID, byteArrayOf(0x03, 0x00))
            .build()
        val settings = ScanSettings.Builder()
            .setScanMode(ScanSettings.SCAN_MODE_LOW_LATENCY)
            .build()
        adapter.bluetoothLeScanner.startScan(listOf(filter), settings, scanCallback)
        scanning = true
    }

    private fun stopScan() {
        if (!scanning) return
        scanning = false
        adapter.bluetoothLeScanner?.stopScan(scanCallback)
    }

    // Connection

    private fun connect(address: String) {
        stopScan()
        disconnect()
        emitState("connecting")
        gatt = adapter.getRemoteDevice(address)
            .connectGatt(activity, false, gattCallback, BluetoothDevice.TRANSPORT_LE)
    }

    private fun disconnect() {
        val active = gatt ?: return
        clearLink()
        active.disconnect()
        active.close()
        emitState("disconnected")
    }

    private fun clearLink() {
        gatt = null
        command = null
        writes.clear()
        writing = false
    }

    private fun fail(reason: String) {
        emit(mapOf("type" to "error", "reason" to reason))
        disconnect()
    }

    private fun discover(active: BluetoothGatt) {
        emitState("discovering")
        if (!active.discoverServices()) fail("services")
    }

    private val gattCallback = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            main.post {
                if (g !== gatt) return@post
                if (newState == BluetoothProfile.STATE_CONNECTED) {
                    g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
                    // The camera only accepts commands over an encrypted, bonded link.
                    if (g.device.bondState == BluetoothDevice.BOND_BONDED) {
                        discover(g)
                    } else {
                        emitState("pairing")
                        if (!g.device.createBond()) fail("pairing")
                    }
                } else if (newState == BluetoothProfile.STATE_DISCONNECTED) {
                    clearLink()
                    g.close()
                    emitState("disconnected")
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                if (g !== gatt) return@post
                val service = g.getService(REMOTE_SERVICE)
                val write = service?.getCharacteristic(COMMAND_CHARACTERISTIC)
                if (write == null) return@post fail("remoteOff")
                command = write
                val notify = service.getCharacteristic(NOTIFY_CHARACTERISTIC)
                if (notify == null || !subscribe(g, notify)) emitState("ready")
            }
        }

        override fun onDescriptorWrite(
            g: BluetoothGatt,
            descriptor: BluetoothGattDescriptor,
            status: Int,
        ) {
            main.post {
                if (g === gatt) emitState("ready")
            }
        }

        override fun onCharacteristicWrite(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            status: Int,
        ) {
            main.post {
                if (g !== gatt) return@post
                writing = false
                if (status != BluetoothGatt.GATT_SUCCESS) {
                    emit(mapOf("type" to "error", "reason" to "rejected"))
                }
                pumpWrites()
            }
        }

        @Deprecated("Called on Android 12 and older")
        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
        ) {
            @Suppress("DEPRECATION")
            val value = characteristic.value ?: return
            emit(mapOf("type" to "notify", "data" to value.copyOf()))
        }

        override fun onCharacteristicChanged(
            g: BluetoothGatt,
            characteristic: BluetoothGattCharacteristic,
            value: ByteArray,
        ) {
            emit(mapOf("type" to "notify", "data" to value))
        }
    }

    private fun subscribe(g: BluetoothGatt, notify: BluetoothGattCharacteristic): Boolean {
        g.setCharacteristicNotification(notify, true)
        val descriptor = notify.getDescriptor(CLIENT_CONFIG) ?: return false
        val value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            g.writeDescriptor(descriptor, value) == BluetoothStatusCodes.SUCCESS
        } else {
            @Suppress("DEPRECATION")
            descriptor.value = value
            @Suppress("DEPRECATION")
            g.writeDescriptor(descriptor)
        }
    }

    /** Android allows one outstanding GATT write, so commands wait here for their turn. */
    private fun pumpWrites() {
        val active = gatt
        val target = command
        if (writing || active == null || target == null) return
        val value = writes.removeFirstOrNull() ?: return
        writing = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            active.writeCharacteristic(
                target, value, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT,
            ) == BluetoothStatusCodes.SUCCESS
        } else {
            target.writeType = BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
            @Suppress("DEPRECATION")
            target.value = value
            @Suppress("DEPRECATION")
            active.writeCharacteristic(target)
        }
        if (!writing) emit(mapOf("type" to "error", "reason" to "rejected"))
    }

    private fun emitState(state: String) = emit(mapOf("type" to "state", "state" to state))

    private fun emit(event: Map<String, Any?>) {
        main.post { sink?.success(event) }
    }

    private companion object {
        const val PERMISSION_REQUEST = 4101
        const val SONY_COMPANY_ID = 0x012D
        val REMOTE_SERVICE: UUID = UUID.fromString("8000ff00-ff00-ffff-ffff-ffffffffffff")
        val COMMAND_CHARACTERISTIC: UUID = UUID.fromString("0000ff01-0000-1000-8000-00805f9b34fb")
        val NOTIFY_CHARACTERISTIC: UUID = UUID.fromString("0000ff02-0000-1000-8000-00805f9b34fb")
        val CLIENT_CONFIG: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    }
}
