package org.yasomi.yasomi_mobile

import android.content.ClipData
import android.content.ContentValues
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.OutputStream
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

/** Publishes only already-downloaded app-owned image files; never fetches URLs. */
class DownloadExports(private val activity: FlutterActivity) {
    private val worker = ThreadPoolExecutor(1, 1, 0, TimeUnit.SECONDS, ArrayBlockingQueue<Runnable>(8))
    private val resolver get() = activity.contentResolver
    private val shareRoot get() = File(activity.cacheDir, "yasomi-shares")
    private val authority get() = "${activity.packageName}.downloads"

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method !in setOf("saveGallery", "share", "prepareShare", "inspectTestExport", "deleteTestExport")) {
            result.notImplemented()
            return
        }
        try {
            worker.execute {
                try {
                    val response = when (call.method) {
                        "inspectTestExport", "deleteTestExport" -> testExport(call)
                        else -> {
                            val provider = call.argument<String>("provider") ?: error("Missing provider")
                            require(provider in setOf("openverse", "wikimedia", "artic", "met"))
                            val source = source(call, provider)
                            val expected = call.argument<String>("sha256") ?: error("Missing download receipt")
                            require(expected.matches(Regex("[a-f0-9]{64}"))) { "Invalid download receipt" }
                            val mime = imageMime(source)
                            val caption = call.argument<String>("caption") ?: ""
                            require(caption.length <= 8192)
                            when (call.method) {
                                "saveGallery" -> saveGallery(source, expected, mime, caption, provider)
                                "prepareShare" -> {
                                    requireDebug()
                                    share(source, expected, mime, caption)
                                }
                                else -> share(source, expected, mime, caption)
                            }
                        }
                    }
                    activity.runOnUiThread {
                        try {
                            if (call.method == "share") {
                                val uri = Uri.parse(response["uri"] as String)
                                val intent = Intent(Intent.ACTION_SEND).apply {
                                    type = response["mime"] as String
                                    putExtra(Intent.EXTRA_STREAM, uri)
                                    putExtra(Intent.EXTRA_TEXT, response["caption"] as String)
                                    clipData = ClipData.newUri(resolver, "Yasomi image", uri)
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                }
                                activity.startActivity(Intent.createChooser(intent, "Share image with attribution"))
                                result.success(response + mapOf("status" to "chooser_launched", "read_grant" to true))
                            } else result.success(response)
                        } catch (_: Exception) {
                            result.error("share_unavailable", "No Android share destination is available. The private download is retained.", null)
                        }
                    }
                } catch (_: Exception) {
                    activity.runOnUiThread { result.error("export_failed", "The verified image could not be exported. The private download is retained.", null) }
                }
            }
        } catch (_: RejectedExecutionException) {
            result.error("export_busy", "Export workers are busy. Try again shortly.", null)
        }
    }

    private fun source(call: MethodCall, provider: String): File {
        val root = File(activity.applicationInfo.dataDir, "app_flutter/Yasomi").canonicalFile
        val path = call.argument<String>("path") ?: error("Missing download path")
        require(path.length <= 4096 && !path.startsWith("content:"))
        val file = File(path).canonicalFile
        val folder = File(root, provider).canonicalFile
        require(folder.parentFile == root)
        require((file.parentFile == root || file.parentFile == folder) && file.isFile && file.length() in 1..MAX_BYTES)
        return file
    }

    private fun imageMime(file: File): String {
        val header = ByteArray(16)
        val size = file.inputStream().use { it.read(header) }
        fun starts(bytes: ByteArray) = size >= bytes.size && header.copyOfRange(0, bytes.size).contentEquals(bytes)
        return when {
            starts(byteArrayOf(0x89.toByte(), 0x50, 0x4e, 0x47, 13, 10, 26, 10)) -> "image/png"
            starts(byteArrayOf(0xff.toByte(), 0xd8.toByte(), 0xff.toByte())) -> "image/jpeg"
            starts("GIF87a".toByteArray()) || starts("GIF89a".toByteArray()) -> "image/gif"
            size >= 12 && String(header, 0, 4, Charsets.US_ASCII) == "RIFF" && String(header, 8, 4, Charsets.US_ASCII) == "WEBP" -> "image/webp"
            else -> error("Unsupported image bytes")
        }
    }

    private fun copyVerified(source: File, output: OutputStream, expected: String): Long {
        val digest = MessageDigest.getInstance("SHA-256")
        var total = 0L
        source.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                total += count
                require(total <= MAX_BYTES)
                digest.update(buffer, 0, count)
                output.write(buffer, 0, count)
            }
        }
        val actual = digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) }
        require(total > 0 && actual == expected) { "Download changed after validation" }
        return total
    }

    private fun saveGallery(source: File, hash: String, mime: String, caption: String, provider: String): Map<String, Any> {
        if (Build.VERSION.SDK_INT < 29) return mapOf("status" to "share_required", "message" to "Gallery export requires Android10; use Share to choose a destination.")
        val extension = when (mime) { "image/png" -> "png"; "image/gif" -> "gif"; "image/webp" -> "webp"; else -> "jpg" }
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, "${source.nameWithoutExtension}.$extension")
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            put(MediaStore.Images.Media.DESCRIPTION, caption)
            put(MediaStore.Images.Media.RELATIVE_PATH, "${Environment.DIRECTORY_PICTURES}/Yasomi/$provider")
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values) ?: error("Gallery unavailable")
        try {
            val bytes = resolver.openOutputStream(uri, "w")!!.use { copyVerified(source, it, hash) }
            val completed = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
            require(resolver.update(uri, completed, null, null) == 1)
            return mapOf("status" to "saved", "uri" to uri.toString(), "bytes" to bytes, "sha256" to hash)
        } catch (error: Exception) {
            resolver.delete(uri, null, null)
            throw error
        }
    }

    private fun share(source: File, hash: String, mime: String, caption: String): Map<String, Any> {
        require(shareRoot.isDirectory || shareRoot.mkdirs())
        // Bounded cache: at most four100MiB images, with one day retention.
        val files = shareRoot.listFiles()?.filter { it.isFile }?.sortedBy { it.lastModified() } ?: emptyList()
        for (file in files.filter { System.currentTimeMillis() - it.lastModified() > 86_400_000 } + files.take((files.size - 3).coerceAtLeast(0))) file.delete()
        val target = File(shareRoot, "${UUID.randomUUID()}-${source.name}")
        try {
            val bytes = target.outputStream().use { copyVerified(source, it, hash) }
            val uri = FileProvider.getUriForFile(activity, authority, target)
            return mapOf("status" to "prepared", "uri" to uri.toString(), "bytes" to bytes, "sha256" to hash, "read_grant" to false, "mime" to mime, "caption" to caption)
        } catch (error: Exception) {
            target.delete()
            throw error
        }
    }

    private fun requireDebug() = require(activity.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0)

    private fun testExport(call: MethodCall): Map<String, Any> {
        requireDebug()
        val uri = Uri.parse(call.argument<String>("uri") ?: error("Missing URI"))
        require(uri.scheme == "content")
        var relativePath: String? = null
        if (uri.authority == authority) {
            require(call.method == "inspectTestExport")
        } else {
            require(uri.authority == MediaStore.AUTHORITY && Build.VERSION.SDK_INT >= 29)
            resolver.query(uri, arrayOf(MediaStore.MediaColumns.OWNER_PACKAGE_NAME, MediaStore.MediaColumns.RELATIVE_PATH), null, null, null)!!.use {
                require(it.moveToFirst() && it.getString(0) == activity.packageName)
                relativePath = it.getString(1)
            }
        }
        if (call.method == "deleteTestExport") {
            require(resolver.delete(uri, null, null) == 1)
            return mapOf("deleted" to true)
        }
        val digest = MessageDigest.getInstance("SHA-256")
        var count = 0L
        resolver.openInputStream(uri)!!.use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val size = input.read(buffer)
                if (size < 0) break
                count += size
                require(count <= MAX_BYTES)
                digest.update(buffer, 0, size)
            }
        }
        return mapOf("bytes" to count, "sha256" to digest.digest().joinToString("") { "%02x".format(it.toInt() and 0xff) }) + (relativePath?.let { mapOf("relative_path" to it) } ?: emptyMap())
    }

    fun close() { worker.shutdown() }
    companion object { private const val MAX_BYTES = 100L * 1024 * 1024 }
}
