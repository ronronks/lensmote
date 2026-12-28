package app.lensmote.camera

import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbDeviceConnection
import android.hardware.usb.UsbEndpoint
import android.hardware.usb.UsbInterface
import android.hardware.usb.UsbManager
import android.os.Build
import app.lensmote.camera.PtpLink.Companion.toIntParams
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** The Android side of the cable: owns the device and feeds [PtpLink] and the event thread. */
class PtpUsbConnection private constructor(
    private val connection: UsbDeviceConnection,
    private val usbInterface: UsbInterface,
    bulkIn: UsbEndpoint,
    bulkOut: UsbEndpoint,
    interruptIn: UsbEndpoint?,
    trace: UsbTrace,
    private val onEvent: (code: Int, params: IntArray) -> Unit,
) {
    @Volatile
    private var open = true

    private val link = PtpLink(
        object : UsbPort {
            override val maxPacketSize = bulkOut.maxPacketSize

            override fun write(bytes: ByteArray, offset: Int, length: Int, timeoutMs: Int) =
                connection.bulkTransfer(bulkOut, bytes, offset, length, timeoutMs)

            override fun read(buffer: ByteArray, offset: Int, length: Int, timeoutMs: Int) =
                connection.bulkTransfer(bulkIn, buffer, offset, length, timeoutMs)

            // Selecting the interface again is the only public call that also resets the phone's
            // side. A plain CLEAR_FEATURE resets the camera alone, and packets then get lost.
            override fun resync() = connection.setInterface(usbInterface)

            override fun resetCamera() =
                connection.controlTransfer(0x21, 0x66, 0, usbInterface.id, null, 0, 1000) >= 0
        },
        trace,
    )

    private val eventThread = interruptIn?.let { endpoint ->
        Thread({ readEvents(endpoint) }, "ptp-events").apply {
            isDaemon = true
            start()
        }
    }

    @Synchronized
    fun transact(opcode: Int, params: IntArray, dataOut: ByteArray?, timeoutMs: Int): PtpResult {
        if (!open) throw IOException("USB connection is closed")
        return link.transact(opcode, params, dataOut, timeoutMs)
    }

    /**
     * Waits for both readers to let go first: closing the connection frees native memory that a
     * running transfer still uses. After an unplug, transfers fail at once and this is instant.
     */
    fun close() {
        if (!open) return
        open = false
        eventThread?.interrupt()
        eventThread?.join(2 * EVENT_TIMEOUT_MS.toLong())
        synchronized(this) {
            connection.releaseInterface(usbInterface)
            connection.close()
        }
    }

    private fun readEvents(endpoint: UsbEndpoint) {
        val buffer = ByteArray(maxOf(64, endpoint.maxPacketSize))
        while (open) {
            val count = connection.bulkTransfer(endpoint, buffer, buffer.size, EVENT_TIMEOUT_MS)
            if (!open) return
            if (count < 0) {
                // Timeout and error look the same here; the pause avoids spinning on an error.
                try {
                    Thread.sleep(10)
                } catch (_: InterruptedException) {
                    return
                }
                continue
            }
            if (count < PtpLink.HEADER) continue
            val header = ByteBuffer.wrap(buffer, 0, count).order(ByteOrder.LITTLE_ENDIAN)
            val length = header.int
            val type = header.short.toInt() and 0xFFFF
            val code = header.short.toInt() and 0xFFFF
            if (type != PtpLink.TYPE_EVENT || length < PtpLink.HEADER) continue
            onEvent(code, buffer.copyOfRange(PtpLink.HEADER, minOf(count, length)).toIntParams())
        }
    }

    companion object {
        private const val EVENT_TIMEOUT_MS = 500
        private const val PROTOCOL_PTP = 1

        fun findInterface(device: UsbDevice): UsbInterface? =
            (0 until device.interfaceCount).map(device::getInterface).firstOrNull {
                it.interfaceClass == UsbConstants.USB_CLASS_STILL_IMAGE &&
                    it.interfaceProtocol == PROTOCOL_PTP
            }

        fun open(
            manager: UsbManager,
            device: UsbDevice,
            trace: UsbTrace,
            onEvent: (Int, IntArray) -> Unit,
        ): PtpUsbConnection {
            trace.restart("--- ${describe(device)}")
            val usbInterface = findInterface(device) ?: throw IOException("No PTP interface")
            var bulkIn: UsbEndpoint? = null
            var bulkOut: UsbEndpoint? = null
            var interruptIn: UsbEndpoint? = null
            for (i in 0 until usbInterface.endpointCount) {
                val endpoint = usbInterface.getEndpoint(i)
                val isIn = endpoint.direction == UsbConstants.USB_DIR_IN
                when (endpoint.type) {
                    UsbConstants.USB_ENDPOINT_XFER_BULK ->
                        if (isIn) bulkIn = endpoint else bulkOut = endpoint
                    UsbConstants.USB_ENDPOINT_XFER_INT -> if (isIn) interruptIn = endpoint
                }
            }
            if (bulkIn == null || bulkOut == null) throw IOException("Missing bulk endpoints")
            val connection = manager.openDevice(device) ?: throw IOException("Cannot open USB device")
            // force = true takes the camera back from a driver in the phone's kernel.
            if (!connection.claimInterface(usbInterface, true)) {
                connection.close()
                trace.add("claim refused")
                throw IOException("Another app is using the camera")
            }
            return PtpUsbConnection(
                connection, usbInterface, bulkIn, bulkOut, interruptIn, trace, onEvent,
            )
        }

        private fun describe(device: UsbDevice): String {
            val interfaces = (0 until device.interfaceCount).map(device::getInterface).map {
                val endpoints = (0 until it.endpointCount).map(it::getEndpoint).joinToString(" ") { e ->
                    "%02x/%d/%d".format(e.address, e.type, e.maxPacketSize)
                }
                "if${it.id}.${it.alternateSetting} class ${it.interfaceClass}" +
                    ".${it.interfaceSubclass}.${it.interfaceProtocol} [$endpoints]"
            }
            return "${device.productName} %04x:%04x, ".format(device.vendorId, device.productId) +
                "Android ${Build.VERSION.SDK_INT} ${Build.MODEL}\n${interfaces.joinToString("\n")}"
        }
    }
}
