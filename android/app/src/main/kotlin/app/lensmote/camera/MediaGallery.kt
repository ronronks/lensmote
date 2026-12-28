package app.lensmote.camera

import android.app.Activity
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.ImageDecoder
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.util.Size
import java.io.ByteArrayOutputStream
import java.io.IOException
import kotlin.math.max

/**
 * The photos Lensmote received, kept in the phone's own gallery under Pictures/Lensmote. An app may
 * read and delete what it saved itself, so this needs no permission.
 */
class MediaGallery(private val activity: Activity) {
    private val resolver = activity.contentResolver

    fun save(name: String, mime: String, data: ByteArray): String {
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, name)
            put(MediaStore.MediaColumns.MIME_TYPE, mime)
            put(MediaStore.MediaColumns.RELATIVE_PATH, FOLDER)
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(COLLECTION, values)
            ?: throw IOException("The gallery refused the file")
        try {
            resolver.openOutputStream(uri).use { stream ->
                (stream ?: throw IOException("Cannot write to the gallery")).write(data)
            }
        } catch (e: IOException) {
            resolver.delete(uri, null, null)
            throw e
        }
        values.clear()
        values.put(MediaStore.MediaColumns.IS_PENDING, 0)
        resolver.update(uri, values, null, null)
        return uri.toString()
    }

    /** Newest first. */
    fun list(): List<Map<String, Any?>> {
        val columns = arrayOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.DATE_ADDED,
            MediaStore.MediaColumns.SIZE,
        )
        val cursor = resolver.query(
            COLLECTION,
            columns,
            "${MediaStore.MediaColumns.RELATIVE_PATH} = ?",
            arrayOf("$FOLDER/"),
            "${MediaStore.MediaColumns.DATE_ADDED} DESC, ${MediaStore.MediaColumns._ID} DESC",
        ) ?: return emptyList()
        return cursor.use {
            buildList {
                while (it.moveToNext()) {
                    add(
                        mapOf(
                            "id" to ContentUris.withAppendedId(COLLECTION, it.getLong(0)).toString(),
                            "name" to it.getString(1),
                            "time" to it.getLong(2) * 1000,
                            "size" to it.getLong(3),
                        ),
                    )
                }
            }
        }
    }

    /** The photo as a JPEG that fits in [edge] pixels, turned upright. Reads RAW and HEIF too. */
    fun load(id: String, edge: Int): ByteArray {
        val uri = Uri.parse(id)
        val bitmap = if (edge <= THUMBNAIL) {
            resolver.loadThumbnail(uri, Size(edge, edge), null)
        } else {
            try {
                ImageDecoder.decodeBitmap(ImageDecoder.createSource(resolver, uri)) { decoder, info, _ ->
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val longest = max(info.size.width, info.size.height)
                    if (longest > edge) {
                        val scale = edge.toFloat() / longest
                        decoder.setTargetSize(
                            max(1, (info.size.width * scale).toInt()),
                            max(1, (info.size.height * scale).toInt()),
                        )
                    }
                }
            } catch (_: IOException) {
                // Some phones cannot decode this RAW, but still have the preview inside it.
                resolver.loadThumbnail(uri, Size(edge, edge), null)
            }
        }
        val output = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.JPEG, 92, output)
        bitmap.recycle()
        return output.toByteArray()
    }

    fun delete(id: String) {
        resolver.delete(Uri.parse(id), null, null)
    }

    fun share(id: String) {
        val uri = Uri.parse(id)
        val intent = Intent(Intent.ACTION_SEND)
            .setType(resolver.getType(uri) ?: "image/*")
            .putExtra(Intent.EXTRA_STREAM, uri)
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        activity.startActivity(Intent.createChooser(intent, null))
    }

    private companion object {
        const val THUMBNAIL = 512
        val FOLDER = "${Environment.DIRECTORY_PICTURES}/Lensmote"
        val COLLECTION: Uri = MediaStore.Images.Media.EXTERNAL_CONTENT_URI
    }
}
