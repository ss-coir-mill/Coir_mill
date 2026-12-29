package com.ssms.accountmanager

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    companion object {
        private const val UPDATER_CHANNEL = "com.ssms.accountmanager/app_updater"
        private const val PERM_CHANNEL = "com.ssms.accountmanager/device_permissions"
        private const val REQ_CODE_PERMS = 9101
    }

    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingLogicalKey: String? = null

    private fun androidPermForKey(key: String): String? {
        return when (key) {
            "camera" -> Manifest.permission.CAMERA
            "photos" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.READ_MEDIA_IMAGES
            } else {
                Manifest.permission.READ_EXTERNAL_STORAGE
            }
            "notifications" -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                Manifest.permission.POST_NOTIFICATIONS
            } else {
                null
            }
            else -> null
        }
    }

    private fun statusForKey(key: String): String {
        val perm = androidPermForKey(key) ?: return "granted"
        val granted = ContextCompat.checkSelfPermission(this, perm) == PackageManager.PERMISSION_GRANTED
        if (granted) return "granted"
        val prefs = getSharedPreferences("trakly_perm_state", MODE_PRIVATE)
        val askedBefore = prefs.getBoolean("asked_$key", false)
        if (askedBefore && !ActivityCompat.shouldShowRequestPermissionRationale(this, perm)) {
            return "permanentlyDenied"
        }
        return if (askedBefore) "denied" else "notDetermined"
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_CODE_PERMS) {
            val res = pendingPermResult
            val key = pendingLogicalKey
            pendingPermResult = null
            pendingLogicalKey = null
            if (res != null && key != null) {
                res.success(statusForKey(key))
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PERM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "checkPermissions" -> {
                        result.success(
                            mapOf(
                                "photos" to statusForKey("photos"),
                                "camera" to statusForKey("camera"),
                                "notifications" to statusForKey("notifications"),
                            )
                        )
                    }
                    "requestPermission" -> {
                        val key = call.argument<String>("permission") ?: ""
                        val perm = androidPermForKey(key)
                        if (perm == null) {
                            result.success("granted")
                            return@setMethodCallHandler
                        }
                        if (ContextCompat.checkSelfPermission(this, perm) == PackageManager.PERMISSION_GRANTED) {
                            result.success("granted")
                            return@setMethodCallHandler
                        }
                        val prefs = getSharedPreferences("trakly_perm_state", MODE_PRIVATE)
                        val askedBefore = prefs.getBoolean("asked_$key", false)
                        if (askedBefore && !ActivityCompat.shouldShowRequestPermissionRationale(this, perm)) {
                            result.success("permanentlyDenied")
                            return@setMethodCallHandler
                        }
                        prefs.edit().putBoolean("asked_$key", true).apply()
                        if (pendingPermResult != null) {
                            result.success(statusForKey(key))
                            return@setMethodCallHandler
                        }
                        pendingPermResult = result
                        pendingLogicalKey = key
                        ActivityCompat.requestPermissions(this, arrayOf(perm), REQ_CODE_PERMS)
                    }
                    "openAppSettings" -> {
                        try {
                            val intent = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
                                data = Uri.parse("package:$packageName")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, UPDATER_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getAvailableStorageBytes" -> {
                        try {
                            val stat = StatFs(cacheDir.absolutePath)
                            result.success(stat.availableBytes)
                        } catch (e: Exception) {
                            result.success(null)
                        }
                    }

                    "canInstallPackages" -> {
                        val allowed = Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
                            packageManager.canRequestPackageInstalls()
                        result.success(allowed)
                    }

                    "getInstalledVersion" -> {
                        try {
                            val pInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                packageManager.getPackageInfo(
                                    packageName,
                                    PackageManager.PackageInfoFlags.of(0)
                                )
                            } else {
                                @Suppress("DEPRECATION")
                                packageManager.getPackageInfo(packageName, 0)
                            }
                            val vCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                                pInfo.longVersionCode
                            } else {
                                @Suppress("DEPRECATION")
                                pInfo.versionCode.toLong()
                            }
                            result.success(
                                mapOf(
                                    "versionName" to (pInfo.versionName ?: "1.0.8"),
                                    "versionCode" to vCode.toInt()
                                )
                            )
                        } catch (e: Exception) {
                            result.error("VERSION_ERROR", e.message, null)
                        }
                    }

                    "installApk" -> {
                        val filePath = call.argument<String>("path")
                        if (filePath.isNullOrBlank()) {
                            result.error("INVALID_PATH", "APK path is empty.", null)
                            return@setMethodCallHandler
                        }
                        val apkFile = File(filePath)
                        if (!apkFile.exists() || apkFile.length() == 0L) {
                            result.error("FILE_NOT_FOUND", "Downloaded APK file not found.", null)
                            return@setMethodCallHandler
                        }

                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                            !packageManager.canRequestPackageInstalls()
                        ) {
                            val permIntent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES).apply {
                                data = Uri.parse("package:$packageName")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            startActivity(permIntent)
                            result.success("PERMISSION_REQUIRED")
                            return@setMethodCallHandler
                        }

                        try {
                            val apkUri = FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                apkFile
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(apkUri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(installIntent)
                            result.success("LAUNCHED")
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }
    }
}
