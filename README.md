# Adlos 💬🤖🏠

Adlos ist ein moderner, performanter und privatsphäre-fokussierter Messenger, der vollständig ohne Drittanbieter-Dienste auskommt. Die Datenhaltung läuft selbstgehostet auf deiner eigenen **PocketBase**-Instanz. 

Zusätzlich bietet Adlos eine native Steuerung deines lokalen **Home Assistant**-Servers inklusive intelligentem Gemini-Kontext, lokalem Sprachassistenten und gerätebasierter **Ende-zu-Ende-Verschlüsselung (E2EE)**.

---

## 📸 Screenshots

Hier kannst du Screenshots deiner App platzieren (erstelle dazu einen Ordner `docs/screenshots/` in deinem Repository):

| Startbildschirm | Chatverlauf & Audio | PIN-Sperre | Einstellungen & QR |
| :---: | :---: | :---: | :---: |
| ![Startbildschirm](./docs/screenshots/home_screen.png) | ![Chat-Ansicht](./docs/screenshots/chat_screen.png) | ![PIN-Sperre](./docs/screenshots/pin_lock.png) | ![Einstellungen](./docs/screenshots/settings.png) |

*(Ersetze die Bilder einfach mit Screenshots deines Handys unter den angegebenen Pfaden!)*

---

## 🚀 Hauptfeatures

### 1. Ende-zu-Ende-Verschlüsselung (E2EE) 🔒🔑
* **AES-256 Verschlüsselung:** Nachrichten werden lokal auf dem Gerät ver- und entschlüsselt. Auf deinem PocketBase-Server liegt nur unleserlicher Zeichensalat.
* **Sicherer QR-Schlüsselaustausch:** Neue Räume erzeugen einen lokalen Schlüssel. Andere Teilnehmer scannen einfach den Einladungs-QR-Code (`adlos://join?room=...&key=...`), um dem verschlüsselten Chat beizutreten. Der Schlüssel verlässt die Geräte nie über das Internet.

### 2. PIN-Schutz & Diskrete Notfall-Löschung (Duress PIN) 🛡️🤫
* **Individueller Raumschutz:** Sichere sensible Chats mit einer gerätelokalen 4-stelligen PIN ab.
* **Heimlicher Lösch-PIN (Duress):** Falls du gezwungen wirst, einen Chat zu öffnen, gibst du deine geheime Lösch-PIN ein. Die App zeigt unauffällig "PIN ungültig!" an, löscht aber im Hintergrund sofort den Raum und alle lokalen Schlüssel restlos von deinem Telefon. Der Raum verschwindet sofort spurlos aus der Übersicht.

### 3. Native Home Assistant Sprachsteuerung 🎤🏠
* **WAV-Sprachnachrichten:** Nimm Sprachnachrichten direkt im Home Assistant Chatraum auf.
* **Lokales Speech-to-Text:** Die Audiodateien werden direkt an deine lokale Home Assistant Instanz gesendet, transkribiert und durch Gemini ausgewertet.
* **Stabiler Hintergrunddienst:** Durch Ignorieren der Android-Akkusparoptionen läuft der Service nachts absolut stabil weiter, damit du keine Nachrichten oder Smart-Home-Events verpasst.

### 4. Intelligenter Live-Systemkontext 🗓️ Garmin 🔋
* Jede Frage an den Home Assistant Sprachassistenten wird automatisch im Hintergrund mit Live-Daten angereichert:
  * **Gesundheit & Fitness:** Garmin Body Battery, Schlaf-Score, HRV-Status und letzte Aktivitäten.
  * **Kalender-Integration:** Parallele Abfrage aller 8 konfigurierten Google-/Lokalkalender für heute und morgen.
  * **Smart Home Zustand:** Status von Alarmanlage, offenen Fenstern/Türen, Lichtern und Temperaturen.
  * Gemini kann dir dadurch sofort Fragen beantworten wie: *„Welche Termine habe ich heute?“* oder *„Wie war mein Schlaf und brennt im Haus noch Licht?“*.

### 5. Echtzeit-Nachrichten & Medien 🔗📸
* **Optimistic UI:** Eigene Nachrichten werden sofort ohne Serververzögerung gerendert.
* **Kamera-Snapshot-Viewer:** Lokale Kamera-Snapshots aus Home Assistant (z.B. bei Klingeln) werden direkt formatiert als klickbare Bilderbubbles im Chat gerendert.
* **Notification Badges:** Rote Live-Zähler auf dem Startbildschirm informieren dich in Echtzeit über ungelesene Nachrichten pro Raum.

---

## 🛠️ Technologie-Stack

* **Frontend:** Flutter (Dart)
* **Datenbank & Backend:** PocketBase (Self-hosted Go/SQLite Backend)
* **Smart Home Integration:** Home Assistant REST & WebSocket API
* **Kryptographie:** `encrypt` Paket (AES-CBC 256-Bit mit zufälligen IVs)
* **Lokaler Speicher:** SharedPreferences

---

## ⚙️ Einrichtung & Installation

### Voraussetzungen
1. Eine laufende **PocketBase**-Instanz (z. B. auf einem Server oder Raspberry Pi).
2. Eine **Home Assistant**-Instanz mit eingerichtetem Long-Lived Access Token (LLAT) und Sprachassistenten (z. B. Gemini/Google AI).

### Installation der App
1. Lade dir das Repository herunter:
   ```bash
   git clone https://github.com/gatzo23/chad.git adlos
   cd adlos
   ```
2. Baue die APK für dein Android-Gerät:
   ```bash
   flutter build apk --release
   ```
3. Installiere die APK auf deinem Smartphone.
4. Trage beim ersten Start deine PocketBase-URL, deine Home Assistant IP und deinen Access-Token in den App-Einstellungen (Zahnrad-Symbol oben rechts) ein.
