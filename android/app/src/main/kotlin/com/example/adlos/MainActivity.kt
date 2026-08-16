package com.example.adlos

import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "com.example.adlos/interlocking"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Globally disable screenshots and screen recording
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            if (call.method == "getSiblingProfile") {
                try {
                    val uri = Uri.parse("content://com.example.adlos.adlos_calendar.provider/profile")
                    val cursor = contentResolver.query(uri, null, null, null, null)
                    if (cursor != null && cursor.moveToFirst()) {
                        val nameIdx = cursor.getColumnIndex("username")
                        val idIdx = cursor.getColumnIndex("my_contact_id")
                        val username = if (nameIdx >= 0) cursor.getString(nameIdx) else ""
                        val contactId = if (idIdx >= 0) cursor.getString(idIdx) else ""
                        cursor.close()
                        result.success(mapOf("username" to username, "my_contact_id" to contactId))
                    } else {
                        cursor?.close()
                        result.success(null)
                    }
                } catch (e: Exception) {
                    result.success(null)
                }
            } else {
                result.notImplemented()
            }
        }
    }
}
