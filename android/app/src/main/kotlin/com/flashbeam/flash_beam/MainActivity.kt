package com.flashbeam.flash_beam

import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.graphics.Bitmap
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.util.Base64
import android.util.Size
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.UUID

class MainActivity : FlutterActivity() {
    private var shareChannel: MethodChannel? = null
    private var pendingSharePayload: Map<String, Any?>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent, pushLive = false)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, pushLive = true)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        shareChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flashbeam/share_intent"
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                if (call.method == "getPendingSharedData") {
                    val data = pendingSharePayload
                    pendingSharePayload = null
                    result.success(data)
                } else {
                    result.notImplemented()
                }
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flashbeam/keepalive"
        ).setMethodCallHandler { call, result ->
            val serviceIntent = Intent(this, TransferForegroundService::class.java)
            when (call.method) {
                "startService" -> {
                    ContextCompat.startForegroundService(this, serviceIntent)
                    result.success(null)
                }
                "stopService" -> {
                    stopService(serviceIntent)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flashbeam/storage"
        ).setMethodCallHandler { call, result ->
            if (call.method == "saveToPublicDownloads") {
                val sourcePath = call.argument<String>("sourcePath") ?: ""
                val fileName = call.argument<String>("fileName") ?: "file.bin"
                val relativeSubdir = call.argument<String>("relativeSubdir") ?: ""
                Thread {
                    try {
                        val saved = saveToPublicDownloads(sourcePath, fileName, relativeSubdir)
                        runOnUiThread { result.success(saved) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("STORAGE_ERR", e.message, null) }
                    }
                }.start()
            } else {
                result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.flashbeam/media"
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getRecentMedia" -> {
                    val limit = call.argument<Int>("limit") ?: 15
                    Thread {
                        try {
                            val items = queryRecentMedia(limit)
                            runOnUiThread { result.success(items) }
                        } catch (e: Exception) {
                            runOnUiThread { result.success(emptyList<Map<String, Any?>>()) }
                        }
                    }.start()
                }
                "resolveMediaUris" -> {
                    val uris = call.argument<List<String>>("uris") ?: emptyList()
                    Thread {
                        val paths = uris.mapNotNull { raw ->
                            try {
                                copyUriStreaming(Uri.parse(raw))
                            } catch (_: Exception) {
                                null
                            }
                        }
                        runOnUiThread { result.success(paths) }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun handleIncomingIntent(intent: Intent?, pushLive: Boolean) {
        if (intent == null) return
        val action = intent.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        Thread {
            val resolvedPaths = mutableListOf<String>()
            val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)

            if (action == Intent.ACTION_SEND) {
                @Suppress("DEPRECATION")
                val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableExtra(Intent.EXTRA_STREAM)
                }
                if (uri != null) {
                    copyUriStreaming(uri)?.let { resolvedPaths.add(it) }
                }
            } else if (action == Intent.ACTION_SEND_MULTIPLE) {
                @Suppress("DEPRECATION")
                val uris = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
                } else {
                    intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
                }
                uris?.forEach { uri ->
                    copyUriStreaming(uri)?.let { resolvedPaths.add(it) }
                }
            }

            if (resolvedPaths.isEmpty() && sharedText.isNullOrBlank()) return@Thread

            val payload = mapOf<String, Any?>(
                "files" to resolvedPaths,
                "text" to sharedText
            )
            runOnUiThread {
                if (pushLive && shareChannel != null) {
                    shareChannel?.invokeMethod("onSharedData", payload)
                } else {
                    pendingSharePayload = payload
                }
            }
        }.start()
    }

    private fun copyUriStreaming(uri: Uri): String? {
        return try {
            val sharedDir = File(cacheDir, "shared").apply { mkdirs() }
            val name = resolveDisplayName(uri)
            val safeName = name.replace(Regex("[\\\\/:*?\"<>|]"), "_")
            val target = File(sharedDir, "${UUID.randomUUID().toString().take(8)}_$safeName")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(target).use { output ->
                    input.copyTo(output, 65536)
                }
            } ?: return null
            target.absolutePath
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveDisplayName(uri: Uri): String {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val candidate = cursor.getString(idx)
                        if (!candidate.isNullOrBlank()) return candidate
                    }
                }
            }
        return uri.lastPathSegment?.substringAfterLast('/') ?: "shared_file.bin"
    }

    private fun saveToPublicDownloads(
        sourcePath: String,
        fileName: String,
        relativeSubdir: String
    ): String {
        val sourceFile = File(sourcePath)
        if (!sourceFile.exists()) return sourcePath

        val cleanSub = relativeSubdir.trim().trim('/').replace("..", "")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relPath = if (cleanSub.isEmpty()) {
                "${Environment.DIRECTORY_DOWNLOADS}/FlashBeam"
            } else {
                "${Environment.DIRECTORY_DOWNLOADS}/FlashBeam/$cleanSub"
            }
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, fileName)
                put(MediaStore.Downloads.RELATIVE_PATH, relPath)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
                ?: return sourcePath
            contentResolver.openOutputStream(uri)?.use { out ->
                FileInputStream(sourceFile).use { input ->
                    input.copyTo(out, 65536)
                }
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            contentResolver.update(uri, values, null, null)
            sourceFile.delete()
            return "$relPath/$fileName"
        }

        @Suppress("DEPRECATION")
        val downloadsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val destDir = if (cleanSub.isEmpty()) {
            File(downloadsDir, "FlashBeam")
        } else {
            File(downloadsDir, "FlashBeam/$cleanSub")
        }
        destDir.mkdirs()
        val destFile = File(destDir, fileName)
        FileInputStream(sourceFile).use { input ->
            FileOutputStream(destFile).use { out ->
                input.copyTo(out, 65536)
            }
        }
        sourceFile.delete()
        return destFile.absolutePath
    }

    private fun queryRecentMedia(limit: Int): List<Map<String, Any?>> {
        val results = mutableListOf<Map<String, Any?>>()
        val collection = MediaStore.Files.getContentUri("external")
        val projection = arrayOf(
            MediaStore.Files.FileColumns._ID,
            MediaStore.Files.FileColumns.DISPLAY_NAME,
            MediaStore.Files.FileColumns.SIZE,
            MediaStore.Files.FileColumns.MEDIA_TYPE,
            MediaStore.Files.FileColumns.DATE_ADDED
        )
        val selection = "${MediaStore.Files.FileColumns.MEDIA_TYPE}=? OR ${MediaStore.Files.FileColumns.MEDIA_TYPE}=?"
        val selectionArgs = arrayOf(
            MediaStore.Files.FileColumns.MEDIA_TYPE_IMAGE.toString(),
            MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO.toString()
        )
        val sortOrder = "${MediaStore.Files.FileColumns.DATE_ADDED} DESC"

        contentResolver.query(collection, projection, selection, selectionArgs, sortOrder)?.use { cursor ->
            val idCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns._ID)
            val nameCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.DISPLAY_NAME)
            val sizeCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.SIZE)
            val typeCol = cursor.getColumnIndexOrThrow(MediaStore.Files.FileColumns.MEDIA_TYPE)

            while (cursor.moveToNext() && results.size < limit) {
                val id = cursor.getLong(idCol)
                val name = cursor.getString(nameCol) ?: "media_$id"
                val size = cursor.getLong(sizeCol)
                val mediaType = cursor.getInt(typeCol)
                val isVideo = mediaType == MediaStore.Files.FileColumns.MEDIA_TYPE_VIDEO

                val baseUri = if (isVideo) {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
                val contentUri = ContentUris.withAppendedId(baseUri, id)
                val thumbB64 = loadThumbnailBase64(contentUri, id, isVideo)

                results.add(
                    mapOf(
                        "uri" to contentUri.toString(),
                        "name" to name,
                        "size" to size,
                        "isVideo" to isVideo,
                        "thumbnailBase64" to thumbB64
                    )
                )
            }
        }
        return results
    }

    private fun loadThumbnailBase64(uri: Uri, id: Long, isVideo: Boolean): String {
        return try {
            val bmp: Bitmap? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                contentResolver.loadThumbnail(uri, Size(160, 160), null)
            } else {
                @Suppress("DEPRECATION")
                if (isVideo) {
                    MediaStore.Video.Thumbnails.getThumbnail(
                        contentResolver, id, MediaStore.Video.Thumbnails.MICRO_KIND, null
                    )
                } else {
                    MediaStore.Images.Thumbnails.getThumbnail(
                        contentResolver, id, MediaStore.Images.Thumbnails.MICRO_KIND, null
                    )
                }
            }
            if (bmp == null) return ""
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.JPEG, 72, out)
            bmp.recycle()
            Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        } catch (_: Exception) {
            ""
        }
    }
}
