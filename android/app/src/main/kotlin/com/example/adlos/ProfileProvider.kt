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

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0

    override fun update(uri: Uri, values: ContentValues?, selection: String?, selectionArgs: Array<out String>?): Int = 0
}
