# 🏠 Adlos Server Self-Hosting – Komplette Anleitung

Mit den Dateien in diesem Ordner kannst du deinen **eigenen Adlos-Relay-Server** inklusive **Zero-Knowledge Push-Benachrichtigungen (FCM)** komplett selbst betreiben – entweder in **2 Minuten per Docker Compose** oder **nativ per Systemd auf einem Linux-VPS / Raspberry Pi / Heimserver**.

---

## 🔐 Wie die Architektur funktioniert (Zero-Storage & Zero-Knowledge)

1. **PocketBase als verschlüsselter Briefkasten (`:8090`):**
   Alle Nachrichten, Bilder, Videos, Sprachnachrichten und Aufgaben werden bereits auf den Endgeräten mit **AES-256-CBC** Ende-zu-Ende-verschlüsselt. Sobald das Empfängergerät eine Nachricht abgeholt und lokal in SQLite gespeichert hat, wird sie sofort wieder vom Server gelöscht (*Burn-after-Reading*).
2. **FCM Push-Helper als stummes Wecksignal (`:5000`):**
   Damit Android-Smartphones im Ruhezustand keinen Akku durch dauerhafte Hintergrundverbindungen verbrauchen, löst PocketBase über `pb_hooks/push.pb.js` bei einer neuen Nachricht den lokalen Python-Dienst `fcm-helper/server.py` aus.
   Dieser schickt über Firebase Cloud Messaging (FCM) **nur ein inhaltsloses Wecksignal** (`action: sync` + Raum-ID, **ohne** Klartext, **ohne** Absendernamen, **ohne** Bilder). Das Smartphone wacht kurz auf, lädt das Paket direkt von deinem PocketBase-Server und entschlüsselt es lokal.

---

## 📂 Inhalt dieses Ordners

```text
self hosting/
├── README.md                                 # Diese Komplett-Anleitung
├── docker-compose.yml                        # Komplett-Stack für Docker (PocketBase + FCM-Helper)
├── pb_hooks/
│   └── push.pb.js                            # PocketBase-Hook (funktioniert in Docker & nativ)
├── fcm-helper/
│   ├── Dockerfile                            # Container-Build für den Python FCM-Helper
│   ├── requirements.txt                      # Python-Abhängigkeit (firebase-admin)
│   ├── server.py                             # Lokaler HTTP-Dienst auf Port 5000 für FCM-Weckrufe
│   ├── send_fcm.py                           # Kommandozeilen-Skript zum Testen von FCM-Pushes
│   └── service-account.json.example          # Vorlage für den Firebase Service-Account-Key
├── systemd/
│   ├── pocketbase.service                    # Systemd-Dienst für native Linux-Installation
│   └── adlos-fcm-helper.service              # Systemd-Dienst für den Python FCM-Helper
└── reverse-proxy/
    ├── nginx-pocketbase.conf                 # Fertige Nginx-Konfiguration (inkl. SSE-Streaming)
    └── Caddyfile                             # Alternative Caddy-Konfiguration (Auto-HTTPS)
```

---

## 🔑 Vorbereitung: Firebase Service-Account-Key (`service-account.json`)

Damit dein Server Android-Geräte per Push aufwecken kann, benötigt `fcm-helper` eine Datei namens **`service-account.json`**:

> **Wichtiger Hinweis zur App-Zuordnung:**
> Eine Android-App empfängt FCM-Signale immer genau von dem Firebase-Projekt, dessen `google-services.json` beim Bau der App eingebunden war:
> - **Eigenes App-Build / Fork:** Erstelle in der [Firebase Console](https://console.firebase.google.com/) ein kostenloses Projekt, lege deine Android-App an, lade `google-services.json` in `android/app/` (vor dem App-Build) und generiere unter **Projekteinstellungen ⚙️ → Dienstkonten → Neuen privaten Schlüssel generieren** deine `service-account.json`.
> - **Eigener Server für ein bestehendes Firebase-Projekt:** Lade im zugehörigen Firebase-Projekt unter **Projekteinstellungen ⚙️ → Dienstkonten** den Dienstkonto-Schlüssel herunter und speichere ihn als `fcm-helper/service-account.json`.

*(Ohne FCM – z. B. im reinen lokalen WLAN/Desktop-Betrieb – funktioniert PocketBase ebenfalls problemlos; Nachrichten auf geschlossenen Android-Handys erscheinen dann beim nächsten Öffnen der App.)*

---

## 🚀 Variante A: Schnellstart mit Docker Compose (Empfohlen)

Voraussetzung: `docker` und `docker compose` sind auf deinem Server installiert.

### 1. Ordner auf den Server kopieren
Kopiere den gesamten Ordner `self hosting` auf deinen Server (z. B. nach `/opt/adlos-server`):

```bash
mkdir -p /opt/adlos-server
# Dateien aus "self hosting/" nach /opt/adlos-server kopieren
cd /opt/adlos-server
```

### 2. `service-account.json` ablegen
Kopiere deine heruntergeladene Firebase-Schlüsseldatei exakt an diesen Pfad:

```bash
cp /pfad/zu/deiner-firebase-datei.json /opt/adlos-server/fcm-helper/service-account.json
chmod 600 /opt/adlos-server/fcm-helper/service-account.json
```

*(Wichtig: Lege die Datei an, **bevor** du `docker compose up` ausführst – sonst erstellt Docker an dieser Stelle versehentlich einen leeren Ordner!)*

### 3. Container bauen & starten
```bash
cd /opt/adlos-server
docker compose up -d --build
```

Prüfe kurz die Logs:
```bash
docker compose logs -f
```
Du solltest sehen:
- `adlos_fcm_helper`: `[FCM Helper] Firebase erfolgreich initialisiert` & `Lauscht auf http://0.0.0.0:5000 ...`
- `adlos_pocketbase`: `Server started at http://0.0.0.0:8090`

Weiter geht es unten bei **„🗄️ PocketBase-Tabelle `messages` einmalig anlegen“**!

---

## 🛠️ Variante B: Native Installation auf Ubuntu / Debian VPS (Systemd, ohne Docker)

Diese Variante entspricht 1:1 einem schlanken Linux-VPS-Setup (PocketBase + Python-Venv als Systemd-Dienste, beide sicher an `127.0.0.1` gebunden).

### 1. Pakete installieren & Ordner anlegen
```bash
sudo apt update
sudo apt install -y unzip curl python3 python3-venv python3-pip

sudo mkdir -p /opt/pocketbase/pb_hooks /opt/pocketbase/fcm-helper
```

### 2. PocketBase herunterladen (Linux amd64 – für Raspberry Pi `linux_arm64` wählen)
```bash
PB_VERSION="0.25.9"
curl -L "https://github.com/pocketbase/pocketbase/releases/download/v${PB_VERSION}/pocketbase_${PB_VERSION}_linux_amd64.zip" -o /tmp/pb.zip
sudo unzip -o /tmp/pb.zip -d /opt/pocketbase/
sudo chmod +x /opt/pocketbase/pocketbase
rm /tmp/pb.zip
```

### 3. Hook & FCM-Helper kopieren + Python-Umgebung einrichten
Kopiere aus diesem Ordner:
- `pb_hooks/push.pb.js` ➔ `/opt/pocketbase/pb_hooks/push.pb.js`
- `fcm-helper/server.py`, `send_fcm.py`, `requirements.txt` ➔ `/opt/pocketbase/fcm-helper/`
- Deine echte `service-account.json` ➔ `/opt/pocketbase/fcm-helper/service-account.json`

Anschließend die isolierte Python-Umgebung erstellen:
```bash
sudo chmod 600 /opt/pocketbase/fcm-helper/service-account.json
sudo python3 -m venv /opt/pocketbase/fcm_venv
sudo /opt/pocketbase/fcm_venv/bin/pip install --upgrade pip
sudo /opt/pocketbase/fcm_venv/bin/pip install -r /opt/pocketbase/fcm-helper/requirements.txt
```

### 4. Systemd-Dienste aktivieren & starten
Kopiere die beiden `.service`-Dateien aus `systemd/` nach `/etc/systemd/system/`:

```bash
sudo cp systemd/adlos-fcm-helper.service /etc/systemd/system/
sudo cp systemd/pocketbase.service /etc/systemd/system/

sudo systemctl daemon-reload
sudo systemctl enable --now adlos-fcm-helper.service
sudo systemctl enable --now pocketbase.service
```

Status prüfen:
```bash
sudo systemctl status adlos-fcm-helper pocketbase
```
- `adlos-fcm-helper` lauscht nur intern auf `127.0.0.1:5000` (nicht aus dem Internet erreichbar).
- `pocketbase` lauscht lokal auf `127.0.0.1:8090`.

### 5. Erstes Admin-Konto für PocketBase anlegen
Bei neueren PocketBase-Versionen (ab v0.23) erstellst du den Admin-Zugang bequem direkt auf dem Server per Befehl:
```bash
sudo /opt/pocketbase/pocketbase superuser upsert admin@deinedomain.de DeinSicheresPasswort123!
```
*(Bei Docker Compose entsprechend: `docker exec -it adlos_pocketbase pocketbase superuser upsert admin@deinedomain.de DeinSicheresPasswort123!`)*

---

## 🌐 HTTPS & Domain einrichten (Reverse Proxy)

Für den Einsatz über das Internet (und für Android/Web-Clients) sollte PocketBase immer über **HTTPS** (z. B. `https://pb.deinedomain.de`) erreichbar sein.

### Option 1: Nginx + Let's Encrypt (Certbot)
1. Installiere Nginx & Certbot:
   ```bash
   sudo apt install -y nginx certbot python3-certbot-nginx
   ```
2. Kopiere `reverse-proxy/nginx-pocketbase.conf` nach `/etc/nginx/sites-available/adlos-pocketbase.conf` und passe `server_name pb.deinedomain.de;` auf deine Domain an.
3. Aktiviere die Seite & hole das kostenlose SSL-Zertifikat:
   ```bash
   sudo ln -s /etc/nginx/sites-available/adlos-pocketbase.conf /etc/nginx/sites-enabled/
   sudo nginx -t && sudo systemctl reload nginx
   sudo certbot --nginx -d pb.deinedomain.de
   ```

> ⚠️ **Wichtig bei eigenen Proxys / Cloudflare:**
> In `nginx-pocketbase.conf` ist `proxy_buffering off;` gesetzt. Das ist entscheidend, damit PocketBase Server-Sent Events (`/api/realtime`) verzögerungsfrei an geöffnete Apps streamen kann!

### Option 2: Caddy (vollautomatisches HTTPS ohne Certbot)
Kopiere den Block aus `reverse-proxy/Caddyfile` in `/etc/caddy/Caddyfile`, ersetze `pb.deinedomain.de` durch deine Domain und lade Caddy neu (`sudo systemctl reload caddy`).

---

## 🗄️ PocketBase-Tabelle `messages` einmalig anlegen

1. Öffne das PocketBase Admin-Dashboard im Browser: **`https://pb.deinedomain.de/_/`** und melde dich an.
2. Klicke links auf **Collections** ➔ **+ New collection**:
   - **Name:** `messages`
   - **Type:** *Base collection*
3. Lege im Reiter **Fields** genau diese **5 Felder** an:
   - 📝 **Plain text** ➔ Name: `room`
   - 📝 **Plain text** ➔ Name: `text`
   - 📝 **Plain text** ➔ Name: `type`
   - 📝 **Plain text** ➔ Name: `sender`
   - 📁 **File** ➔ Name: `file` *(Klicke rechts beim Feld `file` auf das Zahnrad ⚙️ und setze **Max file size** auf `52428800` für 50 MB Uploads)*
4. Wechsle oben auf den Reiter **API Rules**:
   - Klicke bei **allen 5 Regeln** (*List/Search*, *View*, *Create*, *Update*, *Delete*) jeweils auf **Set empty / Unlock** (sodass die Felder leer sind und **kein Schloss-Symbol** mehr angezeigt wird).
   - *Hintergrund:* Adlos nutzt keine Server-Benutzerkonten; alle Inhalte sind bereits Ende-zu-Ende-verschlüsselt und müssen nach Zustellung vom Empfängergerät gelöscht werden können.
5. Klicke unten rechts auf **Save changes**.

---

## 📱 Server in Adlos & Home Assistant (`adloshacs`) eintragen

1. **In der Adlos-App:**
   Öffne **Adlos** ➔ **Einstellungen ⚙️** ➔ trage unter **PocketBase Server** deine URL ein (z. B. `https://pb.deinedomain.de`) ➔ **Speichern**.
   *(Bestehende Kontakte und gekoppelte Desktop-/Web-Geräte werden automatisch verschlüsselt über deinen neuen Server informiert!)*
2. **In Home Assistant (`adloshacs`):**
   Trage in der Integration dieselbe Basis-URL (`https://pb.deinedomain.de`) ein oder scanne den neuen Bot-QR-Code.
3. **Optional – eigener Adlos Web-Client & eigene App-Builds:**
   - Für eigene Flutter-Builds kannst du deine Relay-URL als Standard in `secrets.json` (siehe `secrets.example.json` im Repo-Root) unter `ADLOS_RELAY_URL` hinterlegen (`flutter build apk --release --dart-define-from-file=secrets.json` bzw. `flutter build web --release --dart-define-from-file=secrets.json`).
   - Die fertige Web-App lässt sich zusätzlich über die `docker-compose.yml` im Repo-Root (`ghcr.io/gatzo23/adlos-web:latest`) starten.

---

## ✅ Funktionstest & Fehlersuche

### 1. Prüfen, ob der FCM-Helper bereit ist
Auf dem Server ausführen:
```bash
curl http://127.0.0.1:5000/health
```
*(Bei Docker: `docker exec adlos_fcm_helper python -c "import urllib.request; print(urllib.request.urlopen('http://127.0.0.1:5000/health').read())"`)*
Erwartete Antwort: `{"ok": true}` (Falls `false`, prüfe Pfad und Inhalt von `service-account.json`).

### 2. Direktes Test-Wecksignal an dein Smartphone senden
Finde in Adlos unter *Mein QR-Code / Einstellungen* deine 15-stellige Kontakt-ID heraus (z. B. `a1b2c3d4e5f6g7h`) und führe auf dem Server aus:
```bash
# Nativ (Systemd):
/opt/pocketbase/fcm_venv/bin/python /opt/pocketbase/fcm-helper/send_fcm.py room_DEINE_KONTAKT_ID

# Oder in Docker:
docker exec adlos_fcm_helper python send_fcm.py room_DEINE_KONTAKT_ID
```
Erscheint `FCM-Testpush erfolgreich ... gesendet: projects/.../messages/...`, ist die Verbindung zu Google FCM 100 % intakt.

### 3. Live-Logs beim Nachrichteneingang beobachten
- **Mit Docker:**
  ```bash
  docker compose logs -f pocketbase fcm-helper
  ```
- **Mit Systemd:**
  ```bash
  sudo journalctl -u pocketbase -u adlos-fcm-helper -f
  ```
Sobald jemand (oder Home Assistant) eine Nachricht sendet, siehst du dort live:
```text
[FCM Push] Neue Nachricht -> Sende Push fuer Topic: room_...
[FCM Helper] Push erfolgreich an 'room_...' gesendet: projects/.../messages/...
[FCM Push] Status: 200
```
