package app.lensmote.camera

import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

/** A camera on a cable, with the habits of real ones: it takes no command while it still has
 *  something to say, and it stops talking when packet numbering is off. */
private class FakeCamera(private val largestRead: Int = 16 * 1024) : UsbPort {
    override val maxPacketSize = 512
    val pending = ArrayDeque<ByteArray>()
    val answers = mutableMapOf<Int, ByteArray>()
    var isStuck = false
    var needsResync = false
    var resyncs = 0
    var resets = 0
    var readPauseMs = 0L

    override fun write(bytes: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int {
        if (isStuck || needsResync || pending.isNotEmpty()) return -1
        val command = ByteBuffer.wrap(bytes, offset, length).order(ByteOrder.LITTLE_ENDIAN)
        command.int
        if (command.short.toInt() != 1) return length
        val code = command.short.toInt() and 0xFFFF
        val id = command.int
        answers[code]?.let { pending.addLast(container(2, code, id, it)) }
        pending.addLast(container(3, 0x2001, id, ByteArray(0)))
        return length
    }

    override fun read(buffer: ByteArray, offset: Int, length: Int, timeoutMs: Int): Int {
        if (readPauseMs > 0) Thread.sleep(readPauseMs)
        if (length > largestRead || isStuck || needsResync) return -1
        val next = pending.removeFirstOrNull() ?: return -1
        val count = minOf(length, next.size)
        next.copyInto(buffer, offset, 0, count)
        if (count < next.size) pending.addFirst(next.copyOfRange(count, next.size))
        return count
    }

    override fun resync(): Boolean {
        resyncs++
        needsResync = false
        return true
    }

    override fun resetCamera(): Boolean {
        resets++
        isStuck = false
        pending.clear()
        return true
    }

    private fun container(type: Int, code: Int, id: Int, payload: ByteArray): ByteArray =
        ByteBuffer.allocate(12 + payload.size).order(ByteOrder.LITTLE_ENDIAN)
            .putInt(12 + payload.size).putShort(type.toShort()).putShort(code.toShort()).putInt(id)
            .put(payload).array()
}

class PtpLinkTest {
    private val trace = UsbTrace()

    private fun PtpLink.call(code: Int) = transact(code, intArrayOf(1), null, 100)

    @Test
    fun `connects when the phone refuses large transfers`() {
        val camera = FakeCamera()
        val picture = ByteArray(100_000) { it.toByte() }
        camera.answers[0x1009] = picture
        val link = PtpLink(camera, trace)

        assertEquals(0x2001, link.call(0x1002).code)
        assertArrayEquals(picture, link.call(0x1009).data)
        assertEquals(0x2001, link.call(0x1001).code)
    }

    @Test
    fun `tells waiting, transfer and closing apart`() {
        val camera = FakeCamera()
        camera.answers[0x1009] = ByteArray(100_000)
        val link = PtpLink(camera, trace)
        link.call(0x1002)

        camera.readPauseMs = 3
        val (wait, transfer, tail) = link.call(0x1009).micros
        assertTrue("wait $wait", wait in 3_000..60_000)
        // 100 kB take seven reads. The first one counts as waiting.
        assertTrue("transfer $transfer", transfer >= 18_000)
        assertTrue("tail $tail", tail in 3_000 until transfer)
    }

    @Test
    fun `connects to a camera left in the middle of an answer`() {
        val camera = FakeCamera()
        repeat(40) { camera.pending.addLast(ByteArray(16 * 1024)) }

        assertEquals(0x2001, PtpLink(camera, trace).call(0x1002).code)
        assertTrue(trace.text(), "discarded" in trace.text())
    }

    @Test
    fun `restarts packet numbering when the camera ignores the first command`() {
        val camera = FakeCamera().apply { needsResync = true }

        assertEquals(0x2001, PtpLink(camera, trace).call(0x1002).code)
        assertEquals(0, camera.resets)
    }

    @Test
    fun `resets a stuck camera as the last resort`() {
        val camera = FakeCamera().apply { isStuck = true }

        assertEquals(0x2001, PtpLink(camera, trace).call(0x1002).code)
        assertEquals(1, camera.resets)
    }

    @Test
    fun `says which operation failed and never resets an open session`() {
        val camera = FakeCamera()
        val link = PtpLink(camera, trace)
        link.call(0x1002)
        camera.isStuck = true

        val error = assertThrows(IOException::class.java) { link.call(0x9201) }
        assertTrue(error.message, error.message!!.startsWith("USB write failed (0x9201, "))
        assertEquals(0, camera.resets)
        assertTrue("0x9201 failed" in trace.text())
    }
}
