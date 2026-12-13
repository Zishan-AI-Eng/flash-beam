package com.flashbeam.flash_beam

import android.content.ContentValues
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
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
}
