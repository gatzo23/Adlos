# Adlos 💬🔒🌐

**Deine verschlüsselte Kommandozentrale für Smart Home, lokale KI & Homelab – per 3-Sekunden-QR-Code, komplett ohne Port-Forwarding und ohne VPN. Inklusive privater Chats & HD-Calls für Familie und Team.**

**Adlos** ist ein moderner, hochperformanter und kompromisslos privatsphäre-fokussierter **Ende-zu-Ende-verschlüsselter (E2EE) Messenger** für Android, iOS, Desktop (Linux, Windows, macOS) und Web.

Die Kommunikation läuft über eine leichtgewichtige **PocketBase**-Instanz als ephemeres Relay (Zero-Knowledge) – kombiniert mit einer offenen **Standard-Schnittstelle**, über die sich dein Smart Home, lokale KI-Modelle, Server, Automatisierungen und dein Dokumenten-Archiv wie ganz normale Chat-Kontakte anbinden lassen.

> 🚀 **Sofort startklar (Out-of-the-Box):** Adlos ist standardmäßig bereits mit dem integrierten Zero-Knowledge-Relay vorkonfiguriert. Du kannst die App direkt installieren, einen Benutzernamen wählen und **sofort loslegen** – ganz ohne eigene Server-Einrichtung! Wer möchte, kann jederzeit einen eigenen PocketBase-Server eintragen oder nahtlos umziehen.
>
> 📘 **Ausführliche Anleitung (PDF mit Screenshots):** [**`docs/Adlos_Anleitung.pdf`**](./docs/Adlos_Anleitung.pdf)
>
> 🌐 **Webseite & vollständige Dokumentation:** [adlos.de](https://adlos.de)

---

## ✨ Hauptfeatures der aktuellen Version

### 1. Ende-zu-Ende-Verschlüsselung (E2EE) & Ephemeral Relay 🔒🧹
* **AES-256-CBC Verschlüsselung:** Alle Nachrichten, Fotos, Videos, Sprachnachrichten, Dokumente, Profilbilder und Aufgaben werden lokal auf dem Endgerät ver- und entschlüsselt.
* **Ephemeral Zero-Storage Relay:** Der PocketBase-Server dient lediglich als flüchtiger Briefkasten. Direkt-Nachrichten werden nach Empfang automatisch vom Server gelöscht (Gruppen-Nachrichten nach 24h TTL). Die Datenhaltung erfolgt lokal in einer schnellen **SQLite-Datenbank** auf deinem Gerät.
* **Sicherer QR-Schlüsselaustausch & Handshake:** Kontakte und Gruppen werden per QR-Code gekoppelt. Der symmetrische Raumschlüssel wird direkt ausgehandelt und verlässt die Geräte niemals unverschlüsselt.

### 2. Sofort loslegen, Self-Hosting & Föderation 🌐🔄
* **Vorkonfigurierte Datenbank:** Dank des integrierten Standard-Relays funktioniert Adlos direkt nach der Installation ohne Konfigurationsaufwand.
* **100 % Self-Hosting & Server-übergreifend:** Jeder Nutzer kann in den Einstellungen seinen eigenen PocketBase-Server hinterlegen. Kontakte auf unterschiedlichen PocketBase-Instanzen können problemlos miteinander chatten.
* **Zero-Disruption Server-Migration:** Wechselst du deinen PocketBase-Server, informiert Adlos automatisch und verschlüsselt deine bestehenden Kontakte über deine neue Server-Adresse.

### 3. HD Sprach- & Videoanrufe (WebRTC) 📞🎥
* **Verschlüsselte P2P-Calls:** Integrierte Audio- und Videoanrufe direkt aus dem Chat heraus.
* **Mobilfunk- & 5G-optimiert:** Opus HD-Audioprofil (64 kbps, In-Band FEC gegen Paketverlust), gebündeltes ICE-Candidate-Signaling und automatische Glare-Auflösung.
* **Integrierter TURN/STUN-Support:** Zuverlässiger Verbindungsaufbau auch hinter strikten NATs/Firewalls (inkl. Option für eigene TURN-Server in den Einstellungen).

### 4. Multi-Device, Web-App & Adaptives Desktop-Layout 💻📱
* **Adaptive Clean Architecture:** Auf Smartphones nutzt Adlos eine fokussierte mobile Navigation, auf Tablets, Desktops und im Web ($\ge 768\,\text{px}$) automatisch ein modernes **Master-Detail-Split-View-Layout**.
* **QR-Code Web-Pairing mit PIN:** Starte die Web- oder Desktop-App, scanne den angezeigten QR-Code mit deinem Smartphone und vergib eine temporäre PIN – dein Konto inkl. Kontakten und Schlüsseln wird Ende-zu-Ende-verschlüsselt übertragen.
* **Ephemeral Desktop/Web-Session:** Aus Sicherheitsgründen wird die Sitzung im Web/Desktop beim Schließen des Fensters automatisch zurückgesetzt.
* **Echtzeit Gerätesynchronisation:** Mehrere gekoppelte Geräte synchronisieren Kontakte, Schlüssel und ausgehende Nachrichten über einen verschlüsselten Sync-Kanal.

### 5. Reiche Medien, Gruppen, Aufgaben & Standort 📸📍✅
* **Vielseitige Nachrichtenformate:** Text, Sprachnachrichten, Fotos, komprimierte Videos (mit Vorschau-Thumbnails), beliebige Dateien, **OpenStreetMap-Standortfreigabe** sowie Empfang von Inhalten direkt über das **Android Share Sheet**.
* **Interaktive Aufgaben & Kalender (`AdlosCal`):** Erstelle und teile Aufgaben-Karten (mit Fälligkeitsdatum, Notizen und Fotoanhängen) direkt im Chat oder synchronisiere sie per Deep-Link/ContentProvider mit `AdlosCal`.
* **PIN-Sperre & Diskrete Notfall-Löschung (Duress-PIN):** Schütze die App oder einzelne Räume per PIN. Bei Eingabe einer geheimen Notfall-PIN (Duress) täuscht die App einen Fehlschlag vor, löscht im Hintergrund jedoch sofort den Raum samt Schlüsseln restlos vom Gerät.
* **Signal-Style Zero-Knowledge Push (`pb_hooks`):** Weckt Android-Geräte über FCM-Topics in Sekundenbruchteilen auf, **ohne** dass Nachrichteninhalte, Absendernamen oder Bilder an Google übertragen werden.
* **Mehrsprachig:** Vollständige Lokalisierung in **Deutsch (DE)**, **Englisch (EN)**, **Türkisch (TR)**, **Albanisch (SQ)** und **Arabisch (AR)**.

---

## 🔌 Offene Adlos Standard-Schnittstelle (Bot- & Service-Protokoll)

Adlos ist nicht auf menschliche Kontakte beschränkt: Über die **integrierte Standard-Schnittstelle** kann sich **jedes externe Projekt, Skript, Server-Monitoring, KI-System oder Smart-Home** nahtlos an Adlos anschließen. Externe Dienste verhalten sich im Messenger exakt wie ein normaler Kontakt.

### Das komplette Adlos-Ökosystem (5er-Paket)
Alle 5 offiziellen Kern-Integrationen koppeln sich per 3-Sekunden-QR-Code – 100 % E2EE, kein offener Router-Port, kein VPN:

1. 🏠 **[adloshacs](https://github.com/gatzo23/adloshacs) – Smart Home (Home Assistant):** Native HACS-Integration für bidirektionalen Home Assistant Assist-Chat, automatische Kamera-Snapshots bei Bewegung/Türklingel und sofortigen Zero-Knowledge-Push.
2. 🖥️ **[adlosmcp](https://github.com/gatzo23/adlosmcp) – Remote PC & Server-Steuerung (Linux / Win / Mac):** Steuert Server, Desktop-PCs und Workstations (VirtualBox VMs, Docker/Portainer-Container, System- & Security-Updates, Live-Screenshots) per KI/MCP Ende-zu-Ende-verschlüsselt von unterwegs.
3. 🤖 **[adlos-ai](https://github.com/gatzo23/adlos-ai) – Lokale KI unterwegs (Ollama / LM Studio):** E2EE-Bridge zu deinen lokalen LLMs (Llama, Gemma, Qwen, vLLM, OpenWebUI) – inkl. Foto-Vision und optionalen Sprachnachrichten (Whisper) ohne Cloud-Abo.
4. ⚡ **[adlos-automation](https://github.com/gatzo23/adlos-automation) – 400+ Dienste & Alerts (n8n + CLI):** Verbindet n8n, Node-RED, Monitoring (Uptime Kuma, Proxmox, Alertmanager), Pi-hole und Cronjobs/CI-CD (`adlos-notify`) bidirektional und verschlüsselt mit deinem Smartphone.
5. 📥 **[adlos-drop](https://github.com/gatzo23/adlos-drop) – Belege, Dateien & Notizen sicher nach Hause (Paperless-ngx / NAS / Obsidian):** Fotografiere Belege unterwegs für Paperless-ngx (inkl. `#tags`), schicke Dateien sortiert auf dein NAS oder lege Notizen direkt in deinem Obsidian-Vault ab.

*Weitere Apps der ADLOS Suite:* **[AdlosCal](https://github.com/gatzo23/adloscal)** (Minimalistischer Kalender mit Aufgaben-Sync) & **[Adlos Health](https://github.com/gatzo23/adloshealth)** (Lokaler Nährstoff- & Medikamenten-Tracker).

### Wie eigene Projekte angebunden werden können
Externe Dienste können auf zwei Wegen mit Adlos kommunizieren:

#### Variante A: Über das PocketBase-Relay (Kein Port-Forwarding nötig, 100 % E2EE)
Dein Dienst generiert eine eigene `contact_id` und zeigt einen QR-Code im Standard-JSON-Format an:
```json
{
  "action": "adlos_contact",
  "id": "mein_server_bot_123",
  "name": "Mein Server Bot",
  "server": "https://your-pocketbase.example.com"
}
```
1. **QR-Scan & Automatischer Handshake:** Scannt der Nutzer den QR-Code in Adlos, sendet die App automatisch eine Nachricht vom Typ `"handshake"` in den gemeinsamen Raum (`deriveRoomId(userId, botId)`), die den frisch generierten AES-256 `room_key` enthält.
2. **Bidirektionaler E2EE-Chat:** Dein Dienst abonniert über die PocketBase Realtime-API (SSE) oder per Polling die Collection `messages` für diesen Raum, entschlüsselt eingehende Befehle mit dem `room_key` und sendet Antworten oder Bilder/Videos ebenfalls AES-256-verschlüsselt zurück.

#### Variante B: Direkt per HTTP-Webhook / REST-Service (`adlos_bot`)
Alternativ kann ein Dienst per QR-Code (`action: "adlos_bot"` oder URI `adlos://bot?name=...&url=...&token=...&key=...`) als direkter Webhook-Bot eingebunden werden:
```json
{
  "action": "adlos_bot",
  "id": "custom_service",
  "name": "Mein Webhook-Dienst",
  "url": "https://mein-dienst.lokal/api/webhook/xyz",
  "token": "optionaler_bearer_token",
  "encryption_key": "optionaler_aes_key"
}
```
* **Ausgehend (App ➔ Dienst):** Adlos sendet Nachrichten als HTTP `POST` (JSON mit `action: "message"`, `text`, `sender_id`, `room_id`, `timestamp` und optionalem `Authorization: Bearer <token>` Header) an die angegebene URL.
* **Eingehend (Dienst ➔ App):** Die Antwort kann direkt im HTTP-Response-Body (`{"text": "Antwort...", "image": "..."}`) oder asynchron über einen SSE-Stream (`?mode=stream`) bzw. Backlog-Polling (`?mode=poll`) geliefert werden.

---

## 🛠️ Technologie-Stack & Architektur

* **Framework:** Flutter / Dart (Android, iOS, Linux, Windows, macOS, Web)
* **Architektur:** Clean / Layered Architecture (`domain/`, `data/`, `core/`, `presentation/`)
* **Backend / Relay:** [PocketBase](https://pocketbase.io/) (vorkonfiguriert auf das Standard-Relay oder Self-Hosted)
* **Lokale Persistenz:** SQLite (`sqflite` / `sqflite_common_ffi`) & `SharedPreferences`
* **Kryptographie:** `encrypt` (AES-256-CBC mit zufälligen 16-Byte IVs, SHA-256 Key-Derivation)
* **Echtzeit-Telefonie:** `flutter_webrtc` (P2P Audio/Video, Opus HD, STUN/TURN)
* **Push-Benachrichtigungen:** Signal-Style Zero-Knowledge FCM Wakeup (`pb_hooks/`) + lokaler Hintergrunddienst

---

## ⚙️ Installation & Start

### 1. Mobile & Desktop (Flutter Build)
```bash
git clone https://github.com/gatzo23/Adlos.git
cd Adlos
flutter pub get

# Android APK bauen
flutter build apk --release

# Linux Desktop bauen
flutter build linux --release
```
Nach der Installation kannst du direkt starten – das Standard-Relay ist bereits vorkonfiguriert.

### 2. Web-App via Docker starten
Das Projekt enthält ein fertiges Docker-Setup (`Dockerfile`, `docker-compose.yml`, `nginx.conf`), um die Adlos Web-App im eigenen Netzwerk oder auf einem Server bereitzustellen:
```bash
docker compose up -d --build
```
Die Web-App ist anschließend unter **`http://localhost:8190`** erreichbar und zeigt direkt den QR-Code zum Koppeln mit deinem Smartphone an.

### 3. Eigene PocketBase-Instanz aufsetzen (Optional – in 5 Minuten)
Du möchtest deinen eigenen Relay-Server (auf einem VPS, Heimserver, Raspberry Pi oder per Docker) betreiben? Hier ist die einfache Kurz-Anleitung in Stichpunkten (ausführliche Anleitung in **[POCKETBASE_SETUP.md](./POCKETBASE_SETUP.md)**):

* **1. PocketBase starten:**
  * Lade die einzelne Binary von [pocketbase.io](https://pocketbase.io/docs/) herunter (oder nutze Docker) und starte sie mit `./pocketbase serve --http="0.0.0.0:8090"`.
  * Öffne das Admin-Menü im Browser unter `http://DEINE-SERVER-IP:8090/_/` und erstelle dein Admin-Login.
* **2. Collection `messages` erstellen:**
  * Lege unter *Collections* ➔ *+ New collection* eine Base-Collection mit dem Namen **`messages`** an.
  * Füge diese **5 Felder** hinzu:
    * `room` (*Plain text*)
    * `text` (*Plain text*)
    * `type` (*Plain text*)
    * `sender` (*Plain text*)
    * `file` (*File* – *Max file size* auf z. B. `52428800` / 50 MB setzen)
* **3. API Rules freischalten (Unlock):**
  * Öffne in der Collection `messages` den Reiter **API Rules**.
  * Schalte alle 5 Regeln (*List/Search, View, Create, Update, Delete*) frei (**Unlock / leeres Feld**), damit die Apps verschlüsselte Nachrichten zustellen und nach Empfang wieder löschen können, und klicke auf **Save**.
* **4. In Adlos eintragen:**
  * Öffne in der Adlos-App die **Einstellungen (⚙️)**, trage deine Server-Adresse unter **PocketBase Server** ein und tippe auf **Speichern** – fertig!
* *(Optional)* Für Zero-Knowledge FCM-Push-Wecksignale siehe [`pb_hooks/README.md`](./pb_hooks/README.md).
