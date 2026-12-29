package com.healthmate.healthmate

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

object AppUpdaterHelper {
    private const val CHANNEL = "com.healthmate.healthmate/app_updater"

    fun register(appContext: Context, flutterEngine: FlutterEngine) {
        val ctx = appContext.applicationContext
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "installApk") {
                    val filePath = call.argument<String>("filePath")
                    if (filePath.isNullOrBlank()) {
                        result.error("FILE_NOT_FOUND", "安装包路径为空", null)
                        return@setMethodCallHandler
                    }
                    val file = File(filePath)
                    if (!file.exists()) {
                        result.error("FILE_NOT_FOUND", "安装包不存在，请重新下载", null)
                        return@setMethodCallHandler
                    }

                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !ctx.packageManager.canRequestPackageInstalls()
                        ) {
                            val permIntent = Intent(
                                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${ctx.packageName}")
                            ).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            ctx.startActivity(permIntent)
                            result.error(
                                "PERMISSION_REQUIRED",
                                "请先允许安装未知来源应用",
                                null
                            )
                            return@setMethodCallHandler
                        }

                        val authority = "${ctx.packageName}.healthmate.fileprovider"
                        val apkUri = FileProvider.getUriForFile(ctx, authority, file)
                        val installIntent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(apkUri, "application/vnd.android.package-archive")
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        ctx.startActivity(installIntent)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("INSTALL_ERROR", e.message ?: "拉起安装器失败", null)
                    }
                } else {
                    result.notImplemented()
                }
            }
    }
}
