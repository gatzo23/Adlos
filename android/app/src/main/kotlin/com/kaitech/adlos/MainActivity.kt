package com.kaitech.adlos

import android.app.Activity
import android.app.NotificationManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.PowerManager
import android.provider.Settings
import android.view.WindowManager
import android.webkit.MimeTypeMap
import androidx.activity.result.ActivityResultLauncher
import androidx.activity.result.IntentSenderRequest
import androidx.activity.result.contract.ActivityResultContracts
import com.google.mlkit.vision.documentscanner.GmsDocumentScannerOptions
import com.google.mlkit.vision.documentscanner.GmsDocumentScanning
import com.google.mlkit.vision.documentscanner.GmsDocumentScanningResult
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.kaitech.adlos/interlocking"
    private var methodChannel: MethodChannel? = null
    private var pendingSharedMedia: List<Map<String, Any?>>? = null
    private var pendingScanResult: MethodChannel.Result? = null
    private lateinit var documentScannerLauncher: ActivityResultLauncher<IntentSenderRequest>

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Globally disable screenshots and screen recording
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
        documentScannerLauncher = registerForActivityResult(
            ActivityResultContracts.StartIntentSenderForResult()
        ) { activityResult ->
            val callback = pendingScanResult
            pendingScanResult = null
            if (callback == null) return@registerForActivityResult

            if (activityResult.resultCode != Activity.RESULT_OK || activityResult.data == null) {
                callback.success(null)
                return@registerForActivityResult
            }

            try {
                val scanResult = GmsDocumentScanningResult.fromActivityResultIntent(activityResult.data)
                val pdf = scanResult?.pdf
                if (pdf == null) {
                    callback.error("NO_PDF", "Kein PDF vom Dokumentenscanner erhalten.", null)
                    return@registerForActivityResult
                }
                val outFile = File(cacheDir, "scan_${System.currentTimeMillis()}.pdf")
                contentResolver.openInputStream(pdf.uri)?.use { input ->
                    FileOutputStream(outFile).use { output ->
                        input.copyTo(output)
                    }
                }
                if (outFile.exists() && outFile.length() > 0) {
                    callback.success(
                        mapOf(
                            "path" to outFile.absolutePath,
                            "pageCount" to pdf.pageCount
                        )
                    )
                } else {
                    callback.error("EMPTY_PDF", "Gescanntes PDF konnte nicht gespeichert werden.", null)
                }
            } catch (e: Exception) {
                callback.error("SCAN_ERROR", e.message ?: "Unbekannter Scan-Fehler", null)
            }
        }
        handleShareIntent(intent)
        maybeWakeForCallIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleShareIntent(intent)
        maybeWakeForCallIntent(intent)
    }

    private fun maybeWakeForCallIntent(intent: Intent?) {
        val action = intent?.action ?: ""
        val payload = intent?.getStringExtra("payload") ?: ""
        val isCallIntent = action == "SELECT_NOTIFICATION" ||
            action == "action_call_accept" ||
            payload.contains("\"incoming_call\"") ||
            payload.contains("\"callId\"")
        if (isCallIntent) {
            applyCallLockScreenMode(true)
        }
    }

    @Suppress("DEPRECATION")
    private fun applyCallLockScreenMode(enabled: Boolean) {
        runOnUiThread {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(enabled)
                setTurnScreenOn(enabled)
            } else {
                if (enabled) {
                    window.addFlags(
                        WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                    )
                } else {
                    window.clearFlags(
                        WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
                    )
                }
            }
            if (enabled) {
                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                try {
                    val pm = getSystemService(Context.POWER_SERVICE) as? PowerManager
                    val wl = pm?.newWakeLock(
                        PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                            PowerManager.ACQUIRE_CAUSES_WAKEUP or
                            PowerManager.ON_AFTER_RELEASE,
                        "adlos:incoming_call_wake"
                    )
                    wl?.acquire(10_000L)
                } catch (_: Exception) {}
            } else {
                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun extractParcelableUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri
        }
    }

    @Suppress("DEPRECATION")
    private fun extractParcelableUriList(intent: Intent): List<Uri> {
        val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }
        return list ?: emptyList()
    }

    private fun copyUriToCache(uri: Uri, index: Int, fallbackType: String?): Map<String, Any?>? {
        return try {
            val mimeType = contentResolver.getType(uri) ?: fallbackType ?: "image/jpeg"
            val extFromMime = MimeTypeMap.getSingleton().getExtensionFromMimeType(mimeType)
            val ext = when {
                !extFromMime.isNullOrBlank() -> extFromMime
                mimeType.startsWith("video/") -> "mp4"
                mimeType.contains("png") -> "png"
                mimeType.contains("webp") -> "webp"
                mimeType.contains("gif") -> "gif"
                else -> "jpg"
            }
            val outFile = File(cacheDir, "shared_${System.currentTimeMillis()}_${index}.$ext")
            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            }
            if (outFile.exists() && outFile.length() > 0) {
                mapOf(
                    "path" to outFile.absolutePath,
                    "mimeType" to mimeType
                )
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun handleShareIntent(intent: Intent?) {
        if (intent == null) return
        if (intent.getBooleanExtra("adlos_share_handled", false)) return

        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return

        intent.putExtra("adlos_share_handled", true)
        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
        val uris = mutableListOf<Uri>()

        if (action == Intent.ACTION_SEND) {
            val singleUri = extractParcelableUri(intent)
                ?: intent.clipData?.takeIf { it.itemCount > 0 }?.getItemAt(0)?.uri
            if (singleUri != null) {
                uris.add(singleUri)
            }
        } else if (action == Intent.ACTION_SEND_MULTIPLE) {
            val multiUris = extractParcelableUriList(intent)
            if (multiUris.isNotEmpty()) {
                uris.addAll(multiUris)
            } else {
                val clip = intent.clipData
                if (clip != null) {
                    for (i in 0 until clip.itemCount) {
                        clip.getItemAt(i)?.uri?.let { uris.add(it) }
                    }
                }
            }
        }

        val items = mutableListOf<Map<String, Any?>>()
        for ((index, uri) in uris.withIndex()) {
            val copied = copyUriToCache(uri, index, intent.type)
            if (copied != null) {
                val itemWithText = copied.toMutableMap()
                if (!sharedText.isNullOrBlank()) {
                    itemWithText["text"] = sharedText
                }
                items.add(itemWithText)
            }
        }

        if (items.isEmpty() && !sharedText.isNullOrBlank()) {
            items.add(
                mapOf(
                    "path" to "",
                    "mimeType" to "text/plain",
                    "text" to sharedText
                )
            )
        }

        if (items.isNotEmpty()) {
            pendingSharedMedia = items
            runOnUiThread {
                try {
                    methodChannel?.invokeMethod("onSharedMediaAvailable", null)
                } catch (_: Exception) {}
            }
        }
    }

    private fun getCalendarUris(endpoint: String): List<Uri> = listOf(
        Uri.parse("content://com.kaitech.adlos.adlos_calendar.provider/$endpoint")
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
        methodChannel = channel
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "scanDocumentPdf" -> {
                    if (pendingScanResult != null) {
                        result.error("SCAN_IN_PROGRESS", "Dokumentenscan läuft bereits.", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val pageLimit = (call.argument<Number>("pageLimit")?.toInt() ?: 20).coerceIn(1, 50)
                        val allowGallery = call.argument<Boolean>("allowGallery") ?: true
                        val options = GmsDocumentScannerOptions.Builder()
                            .setGalleryImportAllowed(allowGallery)
                            .setPageLimit(pageLimit)
                            .setResultFormats(GmsDocumentScannerOptions.RESULT_FORMAT_PDF)
                            .setScannerMode(GmsDocumentScannerOptions.SCANNER_MODE_FULL)
                            .build()

                        val scanner = GmsDocumentScanning.getClient(options)
                        pendingScanResult = result
                        scanner.getStartScanIntent(this)
                            .addOnSuccessListener { intentSender ->
                                try {
                                    documentScannerLauncher.launch(
                                        IntentSenderRequest.Builder(intentSender).build()
                                    )
                                } catch (e: Exception) {
                                    val cb = pendingScanResult
                                    pendingScanResult = null
                                    cb?.error("LAUNCH_FAILED", e.message, null)
                                }
                            }
                            .addOnFailureListener { e ->
                                val cb = pendingScanResult
                                pendingScanResult = null
                                cb?.error("SCANNER_UNAVAILABLE", e.message, null)
                            }
                    } catch (e: Exception) {
                        pendingScanResult = null
                        result.error("SCANNER_INIT_ERROR", e.message, null)
                    }
                }
                "consumeSharedMedia" -> {
                    val media = pendingSharedMedia
                    pendingSharedMedia = null
                    result.success(media)
                }
                "getSiblingProfile" -> {
                    var found = false
                    for (uri in getCalendarUris("profile")) {
                        try {
                            val cursor = contentResolver.query(uri, null, null, null, null)
                            if (cursor != null && cursor.moveToFirst()) {
                                val nameIdx = cursor.getColumnIndex("username")
                                val idIdx = cursor.getColumnIndex("my_contact_id")
                                val username = if (nameIdx >= 0) cursor.getString(nameIdx) else ""
                                val contactId = if (idIdx >= 0) cursor.getString(idIdx) else ""
                                cursor.close()
                                result.success(mapOf("username" to username, "my_contact_id" to contactId))
                                found = true
                                break
                            } else {
                                cursor?.close()
                            }
                        } catch (_: Exception) {}
                    }
                    if (!found) {
                        result.success(null)
                    }
                }
                "updateSiblingProfile" -> {
                    try {
                        val profileMap = call.arguments as? Map<String, Any?>
                        if (profileMap != null) {
                            val values = ContentValues().apply {
                                profileMap["username"]?.toString()?.let { put("username", it) }
                                profileMap["my_contact_id"]?.toString()?.let { put("my_contact_id", it) }
                            }
                            var updated = false
                            for (uri in getCalendarUris("profile")) {
                                try {
                                    val count = contentResolver.update(uri, values, null, null)
                                    if (count <= 0) {
                                        contentResolver.insert(uri, values)
                                    }
                                    updated = true
                                } catch (_: Exception) {}
                            }
                            result.success(updated)
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                "insertTaskToCalendar" -> {
                    try {
                        val taskMap = call.arguments as? Map<String, Any?>
                        if (taskMap != null) {
                            val values = ContentValues().apply {
                                taskMap["id"]?.toString()?.let { put("id", it) }
                                taskMap["title"]?.toString()?.let { put("title", it) }
                                taskMap["date"]?.toString()?.let { put("date", it) }
                                taskMap["time"]?.toString()?.let { put("time", it) }
                                taskMap["description"]?.toString()?.let { put("description", it) }

                                val assignedTo = taskMap["assignedTo"]
                                if (assignedTo is List<*>) {
                                    val personsStr = assignedTo.filterNotNull().joinToString(",")
                                    put("assignedTo", personsStr)
                                    put("persons", personsStr)
                                } else if (assignedTo != null) {
                                    put("assignedTo", assignedTo.toString())
                                    put("persons", assignedTo.toString())
                                }

                                taskMap["durationMode"]?.toString()?.let { put("durationMode", it) }
                                if (taskMap["durationMinutes"] is Number) {
                                    put("durationMinutes", (taskMap["durationMinutes"] as Number).toInt())
                                } else if (taskMap["durationMinutes"] != null) {
                                    put("durationMinutes", taskMap["durationMinutes"].toString().toIntOrNull() ?: 60)
                                }
                                taskMap["endTime"]?.toString()?.let { put("endTime", it) }

                                val isAllDay = taskMap["isAllDay"]
                                if (isAllDay is Boolean) {
                                    put("isAllDay", if (isAllDay) 1 else 0)
                                } else if (isAllDay != null) {
                                    put("isAllDay", if (isAllDay.toString() == "true" || isAllDay.toString() == "1") 1 else 0)
                                }

                                taskMap["recurrence"]?.toString()?.let { put("recurrence", it) }
                                taskMap["recurrenceEndDate"]?.toString()?.let { put("recurrenceEndDate", it) }
                                taskMap["photoBase64"]?.toString()?.let { put("photoBase64", it) }
                                taskMap["fileUrl"]?.toString()?.let { put("fileUrl", it) }
                                taskMap["roomId"]?.toString()?.let { put("roomId", it) }
                                taskMap["roomKey"]?.toString()?.let { put("roomKey", it) }
                                taskMap["creator"]?.toString()?.let { put("creator", it) }
                                taskMap["due"]?.toString()?.let { put("due", it) }
                            }
                            var insertedUri: Uri? = null
                            for (uri in getCalendarUris("tasks")) {
                                try {
                                    insertedUri = contentResolver.insert(uri, values)
                                    if (insertedUri != null) break
                                } catch (_: Exception) {}
                            }
                            result.success(insertedUri != null)
                        } else {
                            result.error("INVALID_ARGS", "Task map was null", null)
                        }
                    } catch (e: Exception) {
                        result.error("INSERT_FAILED", e.message, null)
                    }
                }
                "setCallLockScreenMode" -> {
                    val enabled = call.argument<Boolean>("enabled") ?: false
                    applyCallLockScreenMode(enabled)
                    result.success(true)
                }
                "canUseFullScreenIntent" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
                        result.success(nm?.canUseFullScreenIntent() ?: true)
                    } else {
                        result.success(true)
                    }
                }
                "openFullScreenIntentSettings" -> {
                    try {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
                            val settingsIntent = Intent(
                                Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT,
                                Uri.parse("package:$packageName")
                            )
                            startActivity(settingsIntent)
                            result.success(true)
                        } else {
                            result.success(false)
                        }
                    } catch (e: Exception) {
                        result.success(false)
                    }
                }
                else -> {
                    result.notImplemented()
                }
            }
        }
    }
}
