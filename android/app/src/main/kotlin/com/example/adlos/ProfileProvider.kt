package com.example.adlos

import android.content.ContentProvider
import android.content.ContentValues
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.content.Context

class ProfileProvider : ContentProvider() {

    override fun onCreate(): Boolean {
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
        var contactsJson = prefs.getString("flutter.contacts_list", "[]") ?: "[]"

        val columns = arrayOf("username", "my_contact_id", "server_url", "contacts_json")
        val cursor = MatrixCursor(columns)
        cursor.addRow(arrayOf(username, contactId, serverUrl, contactsJson))
        return cursor
    }

    override fun getType(uri: Uri): String? = "vnd.android.cursor.dir/vnd.com.example.adlos.profile"

    override fun insert(uri: Uri, values: ContentValues?): Uri? {
        if (values == null) return null
        val ctx = context ?: return null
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
                }

                return Uri.withAppendedPath(uri, id)
            }
        } catch (e: Exception) {
            android.util.Log.e("ProfileProvider", "Error inserting message: $e")
        }
        return null
    }

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
}
