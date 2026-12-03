package com.healthmate.healthmate

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.Locale

object ExternalShareHelper {
    private const val CHANNEL = "healthmate/external_share"

    fun register(appContext: Context, flutterEngine: FlutterEngine) {
        val ctx = appContext.applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "shareFiles") {
                    try {
                        val paths = call.argument<List<String>>("paths") ?: emptyList()
                        val text = call.argument<String>("text")
                        val subject = call.argument<String>("subject")
                        val title = call.argument<String>("title")
                        shareInNewTask(ctx, paths, text, subject, title)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("SHARE_ERROR", e.message, null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun shareInNewTask(
        ctx: Context,
        paths: List<String>,
        text: String?,
        subject: String?,
        title: String?
    ) {
        val authority = ctx.packageName + ".healthmate.fileprovider"
        val uris = ArrayList<Uri>()
        var allImages = true
        for (path in paths) {
            val file = File(path)
            if (!file.exists()) continue
            val lower = file.name.lowercase(Locale.ROOT)
            if (!lower.endsWith(".jpg") &&
                !lower.endsWith(".jpeg") &&
                !lower.endsWith(".png") &&
                !lower.endsWith(".webp") &&
                !lower.endsWith(".gif")
            ) {
                allImages = false
            }
            uris.add(FileProvider.getUriForFile(ctx, authority, file))
        }

        val shareIntent = Intent().apply {
            if (uris.isEmpty()) {
                action = Intent.ACTION_SEND
                type = "text/plain"
            } else if (uris.size == 1) {
                action = Intent.ACTION_SEND
                type = if (allImages) "image/*" else "*/*"
                putExtra(Intent.EXTRA_STREAM, uris[0])
            } else {
                action = Intent.ACTION_SEND_MULTIPLE
                type = if (allImages) "image/*" else "*/*"
                putParcelableArrayListExtra(Intent.EXTRA_STREAM, uris)
            }
            if (!text.isNullOrEmpty()) {
                putExtra(Intent.EXTRA_TEXT, text)
            }
            if (!subject.isNullOrEmpty()) {
                putExtra(Intent.EXTRA_SUBJECT, subject)
            }
            if (uris.isNotEmpty()) {
                val clip = ClipData.newUri(ctx.contentResolver, "shared_files", uris[0])
                for (i in 1 until uris.size) {
                    clip.addItem(ClipData.Item(uris[i]))
                }
                clipData = clip
            }
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT)
            addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
        }

        val chooser = Intent.createChooser(shareIntent, title ?: "Share").apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_ACTIVITY_NEW_DOCUMENT)
            addFlags(Intent.FLAG_ACTIVITY_MULTIPLE_TASK)
        }
        ctx.startActivity(chooser)
    }
}