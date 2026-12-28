package app.lensmote.camera

import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder

/**
 * Response code, response parameters and the optional data phase of one PTP operation.
 *
 * [micros] tells where the time went: until the answer began, until its data was complete, and until
 * the response closed the operation.
 */
class PtpResult(val code: Int, val params: IntArray, val data: ByteArray?, val micros: IntArray)

/** The USB transfers [PtpLink] needs. Transfers return the byte count, or -1 like Android does. */
interface UsbPort {
    val maxPacketSize: Int

    fun write(bytes: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int

    fun read(buffer: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int

    /** Clears stalls and restarts packet numbering on both sides of the cable. */
    fun resync(): Boolean

    /** The Still Image class "Device Reset" request: drops the session and any half-done work. */
    fun resetCamera(): Boolean
}

/**
 * PTP containers over USB bulk endpoints (PIMA 15740 / USB Still Image class).
 *
 * This class only moves bytes and has no Android types, so it is tested without a phone.
 * Everything that knows about Sony lives in Dart.
 */
class PtpLink(private val port: UsbPort, private val trace: UsbTrace) {
    private var transactionId = 0

    // A read always asks for a whole CHUNK, even with bytes already waiting at the start.
    private val scratch = ByteArray(2 * CHUNK)

    /** Bytes read past the end of a container, which belong to the next one. */
    private var leftover = ByteArray(0)

    /** When the header of the latest container arrived. */
    private var headerAt = 0L

    fun transact(opcode: Int, params: IntArray, dataOut: ByteArray?, timeoutMs: Int): PtpResult =
        if (opcode == OPEN_SESSION) openSession(params) else run(opcode, params, dataOut, timeoutMs)

    /**
     * Another app, or an earlier crash, can leave the camera in the middle of an operation. It then
     * ignores every command, so each attempt clears more state than the one before.
     */
    private fun openSession(params: IntArray): PtpResult {
        for (attempt in 1..OPEN_ATTEMPTS) {
            if (attempt > 1) trace.add("resync: ${port.resync()}")
            if (attempt > 2) {
                trace.add("camera reset: ${port.resetCamera()}")
                Thread.sleep(RESET_PAUSE_MS)
            }
            drain()
            try {
                return run(OPEN_SESSION, params, null, OPEN_TIMEOUT_MS)
            } catch (e: IOException) {
                if (attempt == OPEN_ATTEMPTS) throw e
            }
        }
        error("unreachable")
    }

    private fun run(opcode: Int, params: IntArray, dataOut: ByteArray?, timeoutMs: Int): PtpResult {
        // OpenSession is defined to use transaction id 0; ids restart from 1 after it.
        if (opcode == OPEN_SESSION) transactionId = 0
        val id = if (opcode == OPEN_SESSION) 0 else ++transactionId
        val name = "0x%04X".format(opcode)
        val start = System.nanoTime()
        fun elapsed() = (System.nanoTime() - start) / 1_000_000

        try {
            sendCommand(opcode, id, params, minOf(timeoutMs, COMMAND_TIMEOUT_MS))
            if (dataOut != null) sendData(opcode, id, dataOut, timeoutMs)
            var data: ByteArray? = null
            var answeredAt = 0L
            var completeAt = 0L
            while (true) {
                val container = readContainer(timeoutMs)
                if (answeredAt == 0L) {
                    answeredAt = headerAt
                    completeAt = headerAt
                }
                when (container.type) {
                    TYPE_DATA -> {
                        data = container.payload
                        completeAt = System.nanoTime()
                    }
                    TYPE_RESPONSE -> {
                        // A response to an earlier, timed-out operation: skip it.
                        if (container.transactionId != id && opcode != OPEN_SESSION) {
                            data = null
                            answeredAt = 0L
                            continue
                        }
                        trace.addIfEarly(
                            "$name -> 0x%04X, ${data?.size ?: 0} B, ${elapsed()} ms".format(container.code),
                        )
                        val micros = intArrayOf(
                            ((answeredAt - start) / 1000).toInt(),
                            ((completeAt - answeredAt) / 1000).toInt(),
                            ((System.nanoTime() - completeAt) / 1000).toInt(),
                        )
                        return PtpResult(container.code, container.payload.toIntParams(), data, micros)
                    }
                    else -> throw IOException("Unexpected PTP container type ${container.type}")
                }
            }
        } catch (e: IOException) {
            val ms = elapsed()
            trace.add("$name failed: ${e.message}, $ms ms")
            recover(failedAtOnce = ms < timeoutMs / 2)
            throw IOException("${e.message} ($name, $ms ms)")
        }
    }

    private fun sendCommand(opcode: Int, id: Int, params: IntArray, timeoutMs: Int) {
        val length = HEADER + params.size * 4
        val buffer = ByteBuffer.allocate(length).order(ByteOrder.LITTLE_ENDIAN)
        buffer.putInt(length).putShort(TYPE_COMMAND.toShort()).putShort(opcode.toShort()).putInt(id)
        params.forEach(buffer::putInt)
        write(buffer.array(), timeoutMs)
    }

    private fun sendData(opcode: Int, id: Int, data: ByteArray, timeoutMs: Int) {
        val length = HEADER + data.size
        val buffer = ByteBuffer.allocate(length).order(ByteOrder.LITTLE_ENDIAN)
        buffer.putInt(length).putShort(TYPE_DATA.toShort()).putShort(opcode.toShort()).putInt(id)
        buffer.put(data)
        write(buffer.array(), timeoutMs)
    }

    private fun write(bytes: ByteArray, timeoutMs: Int) {
        var offset = 0
        while (offset < bytes.size) {
            val count = port.write(bytes, offset, minOf(CHUNK, bytes.size - offset), timeoutMs)
            if (count <= 0) throw IOException("USB write failed")
            offset += count
        }
        // A transfer that ends on a packet boundary needs a zero-length packet to terminate it.
        if (bytes.size % port.maxPacketSize == 0) port.write(ByteArray(0), 0, 0, timeoutMs)
    }

    private class Container(
        val type: Int,
        val code: Int,
        val transactionId: Int,
        val payload: ByteArray,
    )

    private fun readContainer(timeoutMs: Int): Container {
        var available = leftover.size
        if (available > 0) {
            leftover.copyInto(scratch)
            leftover = ByteArray(0)
        }
        var emptyReads = 0
        while (available < HEADER) {
            val count = port.read(scratch, available, CHUNK, timeoutMs)
            if (count < 0) throw IOException("USB read failed")
            // Zero-length packets close the previous transfer; a stream of them is a fault.
            if (count == 0 && ++emptyReads > 3) throw IOException("USB returned no data")
            available += count
        }

        headerAt = System.nanoTime()
        val header = ByteBuffer.wrap(scratch, 0, HEADER).order(ByteOrder.LITTLE_ENDIAN)
        val length = header.int
        val type = header.short.toInt() and 0xFFFF
        val code = header.short.toInt() and 0xFFFF
        val id = header.int
        if (length < HEADER || length > MAX_CONTAINER) {
            throw IOException("Invalid PTP container length $length")
        }

        val payload = ByteArray(length - HEADER)
        val inFirstRead = minOf(available, length)
        scratch.copyInto(payload, 0, HEADER, inFirstRead)
        if (available > length) leftover = scratch.copyOfRange(length, available)

        var filled = inFirstRead - HEADER
        while (filled < payload.size) {
            val count = port.read(payload, filled, minOf(CHUNK, payload.size - filled), timeoutMs)
            if (count <= 0) throw IOException("USB read stopped at $filled of ${payload.size} bytes")
            filled += count
        }
        return Container(type, code, id, payload)
    }

    /**
     * Makes the link usable for the next operation. The camera refuses commands until its previous
     * answer is read to the end. An immediate failure means a stall, which needs a [UsbPort.resync].
     */
    private fun recover(failedAtOnce: Boolean) {
        leftover = ByteArray(0)
        if (failedAtOnce) trace.add("resync: ${port.resync()}")
        drain()
    }

    private fun drain() {
        leftover = ByteArray(0)
        var total = 0
        for (i in 0 until MAX_DRAIN) {
            val count = port.read(scratch, 0, CHUNK, DRAIN_TIMEOUT_MS)
            if (count <= 0) break
            total += count
        }
        if (total > 0) trace.add("discarded $total B left over from an earlier operation")
    }

    companion object {
        const val HEADER = 12
        private const val OPEN_SESSION = 0x1002
        private const val OPEN_ATTEMPTS = 4
        private const val OPEN_TIMEOUT_MS = 1500
        private const val RESET_PAUSE_MS = 300L

        /**
         * The limit of Android's USB layer. The kernel copies each transfer through one contiguous
         * block of memory, so a phone can refuse larger ones halfway through an answer.
         */
        private const val CHUNK = 16 * 1024
        private const val MAX_CONTAINER = 256 * 1024 * 1024
        private const val MAX_DRAIN = 4096
        private const val DRAIN_TIMEOUT_MS = 30
        private const val COMMAND_TIMEOUT_MS = 2000
        private const val TYPE_COMMAND = 1
        private const val TYPE_DATA = 2
        private const val TYPE_RESPONSE = 3
        const val TYPE_EVENT = 4

        fun ByteArray.toIntParams(): IntArray {
            val buffer = ByteBuffer.wrap(this).order(ByteOrder.LITTLE_ENDIAN)
            return IntArray(size / 4) { buffer.int }
        }
    }
}

/** What happened on the cable, short enough to fit in a screenshot. Holds no serial numbers. */
class UsbTrace {
    private val lines = ArrayDeque<String>()
    private var early = 0

    @Synchronized
    fun restart(title: String) {
        early = 0
        add(title)
    }

    @Synchronized
    fun add(line: String) {
        if (lines.size == MAX_LINES) lines.removeFirst()
        lines.addLast(line)
    }

    /** For successful operations: the handshake matters, thousands of video frames do not. */
    @Synchronized
    fun addIfEarly(line: String) {
        if (early++ < MAX_EARLY) add(line)
    }

    @Synchronized
    fun text() = lines.joinToString("\n")

    private companion object {
        const val MAX_LINES = 60
        const val MAX_EARLY = 12
    }
}
