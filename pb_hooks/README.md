# PocketBase FCM Push Hooks (Signal-Style Zero-Knowledge)

Diese Dateien ermöglichen es deinem PocketBase-Server, Android-Geräte über Google FCM aufzuwecken, sobald eine neue Nachricht eintrifft – ohne dass Google den Inhalt, Namen oder Fotos sieht.

## Einrichtung auf dem PocketBase-Server

1. Kopiere den Ordner `pb_hooks/` direkt neben deine `pocketbase` Datei auf deinem Server.
2. Lade deinen **Firebase Service Account Key** herunter:
   - Gehe in die [Firebase Console](https://console.firebase.google.com) zu deinem Projekt `adlos-db1c3`.
   - Klicke auf das Zahnrad (Projekteinstellungen) -> **Dienstkonten** (Service accounts).
   - Klicke auf **Neuen privaten Schlüssel generieren** (Generate new private key).
   - Benenne die heruntergeladene `.json`-Datei in **`service-account.json`** um und lege sie in diesen `pb_hooks/`-Ordner.
3. Installiere die Python- bzw. Node-Abhängigkeit auf dem Server:
   - Bei Python: `pip install firebase-admin`
   - Oder bei Node: `npm install firebase-admin` (im Ordner `pb_hooks/`)

Sobald PocketBase läuft, wird bei jedem neuen Eintrag in `messages` automatisch das stumme Wecksignal an die Adlos-App gesendet.
