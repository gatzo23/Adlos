package com.kaitech.adlos

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Process

class ProfileProvider : ContentProvider() {

    /**
     * Verifies that the calling process is either this application itself
     * or another application signed with the exact same signing certificate (e.g. AdlosCal).
     */
    private fun isCallerAuthorized(ctx: Context): Boolean {
        val callingUid = Binder.getCallingUid()
        val myUid = Process.myUid()
        if (callingUid == myUid) return true
        return ctx.packageManager.checkSignatures(myUid, callingUid) ==
            PackageManager.SIGNATURE_MATCH
    }

    override fun onCreate(): Boolean {
        try {
            val ctx = context ?: return true
            val prefs = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val raw = prefs.getString("flutter.scheduled_tasks", null)
            val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"
            if (raw != null && raw.startsWith(prefix)) {
                val cleaned = raw.removePrefix(prefix)
                prefs.edit().putString("flutter.scheduled_tasks", cleaned).apply()
            }
        } catch (_: Exception) {}
        return true
    }

    override fun query(
        uri: Uri,
        projection: Array<out String>?,
        selection: String?,
        selectionArgs: Array<out String>?,
        sortOrder: String?
    ): Cursor? {
        val ctx = context ?: return null
        if (!isCallerAuthorized(ctx)) {
            throw SecurityException("Unauthorized access to ProfileProvider")
        }
        val prefs = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)

        var username = prefs.getString("flutter.username", "") ?: ""
        if (username.isEmpty()) {
            username = prefs.getString("flutter.my_username", "") ?: ""
        }

        var contactId = prefs.getString("flutter.my_contact_id", "") ?: ""
        if (contactId.isEmpty()) {
            contactId = prefs.getString("flutter.user_id", "") ?: ""
        }

        var serverUrl = prefs.getString("flutter.server_url", "") ?: ""
        if (serverUrl.isEmpty()) {
            serverUrl = "https://pb.adlos.de"
        }
        var contactsJson = prefs.getString("flutter.contacts_list", "[]") ?: "[]"

        try {
            val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"
            val cleanStr = if (contactsJson.startsWith(prefix)) {
                contactsJson.removePrefix(prefix)
            } else if (contactsJson.startsWith("[")) {
                contactsJson
            } else {
                "[]"
            }
            val arr = org.json.JSONArray(cleanStr)
            for (i in 0 until arr.length()) {
                val obj = arr.optJSONObject(i) ?: continue
                val cId = obj.optString("id", "")
                if (cId.isNotEmpty()) {
                    var key = prefs.getString("flutter.room_key_$cId", "") ?: ""
                    if (key.isEmpty() && contactId.isNotEmpty()) {
                        val sorted = listOf(contactId, cId).sorted()
                        val combined = sorted.joinToString("_")
                        val md = java.security.MessageDigest.getInstance("SHA-256")
                        val hash = md.digest(combined.toByteArray(Charsets.UTF_8)).joinToString("") { "%02x".format(it) }
                        val derived = hash.replace(Regex("[^a-zA-Z0-9]"), "").lowercase().take(15)
                        key = prefs.getString("flutter.room_key_$derived", "") ?: ""
                    }
                    if (key.isNotEmpty()) {
                        obj.put("room_key", key)
                        obj.put("roomKey", key)
                    }
                }
            }
            contactsJson = arr.toString()
        } catch (_: Exception) {}

        var scheduledTasksJson = prefs.getString("flutter.scheduled_tasks", "[]") ?: "[]"
        try {
            val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"
            val cleanTasks = if (scheduledTasksJson.startsWith(prefix)) {
                scheduledTasksJson.removePrefix(prefix)
            } else if (scheduledTasksJson.startsWith("[")) {
                scheduledTasksJson
            } else {
                "[]"
            }
            scheduledTasksJson = cleanTasks
        } catch (_: Exception) {}

        val columns = arrayOf("username", "my_contact_id", "server_url", "contacts_json", "scheduled_tasks_json")
        val cursor = MatrixCursor(columns)
        cursor.addRow(arrayOf(username, contactId, serverUrl, contactsJson, scheduledTasksJson))
        return cursor
    }

    override fun getType(uri: Uri): String? = "vnd.android.cursor.dir/vnd.com.kaitech.adlos.profile"

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        if (values == null) return null
        val ctx = context ?: return null
        if (!isCallerAuthorized(ctx)) {
            throw SecurityException("Unauthorized access to ProfileProvider")
        }
        try {
            val dbFile = ctx.getDatabasePath("adlos_chat.db")
            if (dbFile.exists()) {
                val db = android.database.sqlite.SQLiteDatabase.openDatabase(
                    dbFile.absolutePath,
                    null,
                    android.database.sqlite.SQLiteDatabase.OPEN_READWRITE
                )
                val id = values.getAsString("id") ?: "msg_${System.currentTimeMillis()}"
                val roomId = values.getAsString("room_id") ?: ""
                val sender = values.getAsString("sender") ?: ""
                val type = values.getAsString("type") ?: "task"
                val text = values.getAsString("text") ?: ""
                val fileLocalPath = values.getAsString("file_local_path") ?: ""
                val now = java.text.SimpleDateFormat("yyyy-MM-dd HH:mm:ss.SSS'Z'", java.util.Locale.US).apply {
                    timeZone = java.util.TimeZone.getTimeZone("UTC")
                }.format(java.util.Date())
                val created = values.getAsString("created") ?: now
                val updated = values.getAsString("updated") ?: now
                val isMe = values.getAsInteger("is_me") ?: 1
                val isRead = values.getAsInteger("is_read") ?: 1
                val extraJson = values.getAsString("extra_json") ?: ""

                val cv = ContentValues().apply {
                    put("id", id)
                    put("room_id", roomId)
                    put("sender", sender)
                    put("type", type)
                    put("text", text)
                    put("file_local_path", fileLocalPath)
                    put("created", created)
                    put("updated", updated)
                    put("is_me", isMe)
                    put("is_read", isRead)
                    put("extra_json", extraJson)
                }

                db.insertWithOnConflict("local_messages", null, cv, android.database.sqlite.SQLiteDatabase.CONFLICT_REPLACE)
                db.close()

                if (roomId.isNotEmpty()) {
                    val prefs = ctx.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                    val prefix = "VGhpcyBpcyB0aGUgcHJlZml4IGZvciBhIGxpc3Qu!"
                    val rawStr = prefs.getString("flutter.active_chats", "") ?: ""
                    try {
                        val cleanStr = if (rawStr.startsWith(prefix)) {
                            rawStr.removePrefix(prefix)
                        } else if (rawStr.startsWith("[")) {
                            rawStr
                        } else {
                            "[]"
                        }
                        val activeList = org.json.JSONArray(cleanStr)
                        var found = false
                        for (i in 0 until activeList.length()) {
                            if (activeList.getString(i) == roomId) {
                                found = true
                                break
                            }
                        }
                        if (!found) {
                            activeList.put(roomId)
                            prefs.edit().putString("flutter.active_chats", prefix + activeList.toString()).apply()
                        }
                    } catch (_: Exception) {}

                    if (extraJson.isNotEmpty()) {
                        try {
                            val taskObj = org.json.JSONObject(extraJson)
                            val existingTasksJson = prefs.getString("flutter.scheduled_tasks", "[]") ?: "[]"
                            val cleanTasks = if (existingTasksJson.startsWith(prefix)) {
                                existingTasksJson.removePrefix(prefix)
                            } else if (existingTasksJson.startsWith("[")) {
                                existingTasksJson
                            } else {
                                "[]"
                            }
                            val arr = org.json.JSONArray(cleanTasks)
                            val taskId = taskObj.optString("id", "")
                            var taskFound = false
                            for (i in 0 until arr.length()) {
                                val item = arr.optJSONObject(i)
                                if (item != null && taskId.isNotEmpty() && item.optString("id") == taskId) {
                                    arr.put(i, taskObj)
                                    taskFound = true
                                    break
                                }
                            }
                            if (!taskFound) {
                                arr.put(taskObj)
                            }
                            prefs.edit().putString("flutter.scheduled_tasks", arr.toString()).apply()
                        } catch (_: Exception) {}
                    }
                }

                return Uri.withAppendedPath(uri, id)
            }
        } catch (e: Exception) {
            android.util.Log.e("ProfileProvider", "Error inserting message: $e")
        }
        return null
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int {
        val ctx = context ?: return 0
        if (!isCallerAuthorized(ctx)) {
            throw SecurityException("Unauthorized access to ProfileProvider")
        }
        return 0
    }

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int {
        val ctx = context ?: return 0
        if (!isCallerAuthorized(ctx)) {
            throw SecurityException("Unauthorized access to ProfileProvider")
        }
        return 0
    }
}
