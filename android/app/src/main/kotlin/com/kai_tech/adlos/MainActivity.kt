package com.kai_tech.adlos

import android.content.ContentValues
import android.net.Uri
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    private val CHANNEL = "com.kai_tech.adlos/interlocking"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Globally disable screenshots and screen recording
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE
        )
    }

    private fun getCalendarUris(endpoint: String): List<Uri> = listOf(
        Uri.parse("content://com.kai_tech.adlos.adlos_calendar.provider/$endpoint"),
        Uri.parse("content://com.example.adlos.adlos_calendar.provider/$endpoint")
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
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
                else -> {
                    result.notImplemented()
                }
            }
        }
    }
}
