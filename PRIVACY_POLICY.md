# Datenschutzerklärung & Richtlinie zur Kontolöschung / Privacy Policy & Account Deletion Policy – Adlos

**Zuletzt aktualisiert / Last updated:** 2026-11-11  
**App:** Adlos (`com.kaitech.adlos`)  
**Entwickler / Developer:** KaiTech (Adlos Open Source Project)

---

## 🇩🇪 Deutsch: Datenschutzerklärung & Kontolöschung

### 1. Grundprinzip: Zero-Storage & Ende-zu-Ende-Verschlüsselung (E2EE)
Adlos ist ein privater, Ende-zu-Ende-verschlüsselter (AES-256) Messenger nach dem **Ephemeral Zero-Storage-Prinzip**:
- **Keine zentralen Benutzerkonten:** Es gibt keine Registrierung mit Telefonnummer, E-Mail-Adresse oder Klartext-Passwort auf einem zentralen Server. Dein Profil (Anzeigename, zufällige Kontakt-ID und kryptografische Raumschlüssel) wird ausschließlich lokal auf deinem Endgerät erzeugt und gespeichert.
- **Ende-zu-Ende-Verschlüsselung:** Alle Nachrichten, Bilder, Videos, Sprachnachrichten, Standort-Links und Aufgaben werden vor dem Versand lokal auf deinem Gerät mit AES-256 verschlüsselt.
- **Ephemeres Relay (Zero-Storage):** Der konfigurierte Relay-Server (Standard: `https://your-pocketbase.example.com` oder dein eigener selbstgehosteter PocketBase-Server) dient lediglich als temporärer Briefkasten für verschlüsselte Datenpakete. Sobald das Empfängergerät eine Nachricht abgerufen und lokal in seiner SQLite-Datenbank gespeichert hat, wird der Datensatz automatisch und rückstandslos vom Server gelöscht.

### 2. Verwendete App-Berechtigungen (Android)
Adlos fordert Systemberechtigungen ausschließlich zweckgebunden für aktive Nutzerfunktionen an:
- **Kamera (`android.permission.CAMERA`):** Zum Scannen von Kontakt-/Kopplungs-QR-Codes, zum Aufnehmen von Fotos/Videos für den Chat sowie für Ende-zu-Ende-verschlüsselte WebRTC-Videoanrufe.
- **Mikrofon (`android.permission.RECORD_AUDIO`):** Zum Aufnehmen von verschlüsselten Sprachnachrichten und für WebRTC-Sprach-/Videoanrufe.
- **Standort (`android.permission.ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION`):** Ausschließlich einmalig im Vordergrund, wenn du im Chat aktiv auf **„Standort teilen“** tippst, um deine aktuelle GPS-Position als verschlüsselten OpenStreetMap-Link zu senden. Es findet **keine** Standortverfolgung im Hintergrund (`ACCESS_BACKGROUND_LOCATION`) und keine Speicherung von Standortverläufen auf Servern statt.
- **Benachrichtigungen (`POST_NOTIFICATIONS`):** Zum Anzeigen lokal entschlüsselter Benachrichtigungen für eingehende Nachrichten und Anrufe (aufgeweckt über ein inhaltsloses Zero-Knowledge-Wecksignal via Firebase Cloud Messaging ohne Klartextdaten).
- **Biometrie (`USE_BIOMETRIC`):** Optional für die lokale App-Sperre (Fingerabdruck / Gesichtserkennung). Biometrische Merkmale verlassen niemals das Betriebssystem deines Geräts.

### 3. Richtlinie zur Kontolöschung (Account & Data Deletion Policy)
Da Adlos **keine dauerhaften Nutzerkonten auf einem Server** speichert, befinden sich alle deine Profildaten, Kontakte, Schlüssel und Chatverläufe ausschließlich lokal auf deinen eigenen Geräten.

#### So löschst du dein Konto und alle Daten in der App:
1. Öffne **Adlos** und tippe oben rechts auf das **Zahnrad-Symbol (App Einstellungen)**.
2. Scrolle nach unten zum Abschnitt **„Datensynchronisation“**.
3. Tippe auf **„Konto abmelden / Gerät entkoppeln“**.
4. Wähle eine der beiden Optionen:
   - **„Nur dieses Gerät“:** Löscht sofort dein lokales Profil, alle E2EE-Schlüssel, Kontakte und die lokale SQLite-Chatdatenbank auf diesem Gerät.
   - **„Auf allen Geräten“:** Sendet zusätzlich ein verschlüsseltes Widerrufssignal (`vault_revoke`) an alle über QR-Sync gekoppelten Zweitgeräte und löscht anschließend sämtliche lokalen Kontodaten, Schlüssel und Nachrichten rückstandslos.
5. Alternativ löscht auch die Deinstallation der App oder das Löschen des App-Speichers in den Android-Systemeinstellungen sämtliche Daten vollständig, da keine Server-Kopien deiner Kontodaten existieren.

---

## 🇬🇧 English: Privacy Policy & Account Deletion Policy

### 1. Core Principle: Zero-Storage & End-to-End Encryption (E2EE)
Adlos is a private, end-to-end encrypted (AES-256) messenger built on an **Ephemeral Zero-Storage architecture**:
- **No Central User Accounts:** There is no registration requiring a phone number, email address, or password on any central server. Your profile (display name, random contact ID, and cryptographic room keys) is generated and stored exclusively on your local device.
- **End-to-End Encryption:** All text messages, photos, videos, voice notes, location links, and tasks are encrypted locally on your device using AES-256 before transmission.
- **Ephemeral Relay (Zero-Storage):** The configured relay server (default: `https://your-pocketbase.example.com` or your own self-hosted PocketBase instance) acts solely as a temporary transit queue for encrypted payloads. As soon as the recipient device fetches a message and stores it in its local SQLite database, the record is automatically and permanently deleted from the server.

### 2. App Permissions Used (Android)
Adlos requests system permissions strictly on demand for user-initiated features:
- **Camera (`android.permission.CAMERA`):** Used to scan contact/pairing QR codes, capture photos/videos to share in chats, and conduct end-to-end encrypted WebRTC video calls.
- **Microphone (`android.permission.RECORD_AUDIO`):** Used to record encrypted voice messages and conduct WebRTC voice/video calls.
- **Location (`android.permission.ACCESS_FINE_LOCATION` / `ACCESS_COARSE_LOCATION`):** Accessed once in the foreground strictly when you actively tap **"Share Location"** inside a chat to send your current GPS coordinates as an encrypted OpenStreetMap link. Adlos **never** tracks your location in the background (`ACCESS_BACKGROUND_LOCATION`) and never stores location history on any server.
- **Notifications (`POST_NOTIFICATIONS`):** Used to display locally decrypted notifications for incoming messages and calls (triggered via a contentless zero-knowledge wake-up signal through Firebase Cloud Messaging containing no plaintext message content).
- **Biometrics (`USE_BIOMETRIC`):** Optionally used for local App Lock (fingerprint / face unlock). Biometric data never leaves your device's operating system.

### 3. Account & Data Deletion Policy
Because Adlos **does not store persistent user accounts on any server**, all of your profile data, contacts, cryptographic keys, and chat histories reside exclusively on your own devices.

#### How to delete your account and all data in the app:
1. Open **Adlos** and tap the **Gear icon (App Settings)** in the top right corner.
2. Scroll down to the **"Data Synchronization"** section.
3. Tap **"Log out / Unlink device"** (*Konto abmelden / Gerät entkoppeln*).
4. Choose one of the two options:
   - **"This device only" (*Nur dieses Gerät*):** Immediately wipes your local profile, all E2EE keys, contacts, and the local SQLite chat database on this device.
   - **"On all devices" (*Auf allen Geräten*):** Broadcasts an encrypted revocation signal (`vault_revoke`) to all linked companion devices and permanently wipes all local account data, keys, and messages across your devices.
5. Alternatively, uninstalling the app or clearing app storage in Android system settings completely removes all data, as no server-side copies of your account exist.
