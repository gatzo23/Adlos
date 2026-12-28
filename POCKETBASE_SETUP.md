# 🗄️ Eigenen PocketBase-Server für Adlos einrichten (Schritt-für-Schritt)

Adlos ist standardmäßig sofort startklar mit `https://your-pocketbase.example.com`. Wenn du deinen **eigenen Relay-Server** (z. B. auf einem Raspberry Pi, Heimserver oder VPS) betreiben möchtest, bist du in **5 Minuten** fertig!

> 💡 **Gut zu wissen:** Der PocketBase-Server speichert keine Klartext-Daten. Alle Nachrichten und Dateien sind auf den Endgeräten mit **AES-256-GCM (AEAD)** Ende-zu-Ende-verschlüsselt und werden nach der Zustellung sowie serverseitig per TTL automatisch wieder vom Server gelöscht (*Burn-after-Reading*).

---

## 1. PocketBase herunterladen & starten
* Gehe auf **[pocketbase.io/docs](https://pocketbase.io/docs/)** und lade die passende Datei für dein System herunter (Linux, Windows, macOS oder Raspberry Pi / ARM).
* Entpacke die ZIP-Datei (es ist nur eine einzige ausführbare Datei namens `pocketbase`).
* Starte PocketBase im Terminal:
  ```bash
  ./pocketbase serve --http="0.0.0.0:8090"
  ```
* Öffne das Admin-Dashboard im Browser unter: **`http://DEINE-SERVER-IP:8090/_/`** und lege beim ersten Start ein Admin-Konto an.

---

## 2. Collection `messages` anlegen
Adlos benötigt nur **eine einzige Tabelle (Collection)** namens `messages`:

* Klicke links im PocketBase-Menü auf **Collections** ➔ **+ New collection**.
* **Name:** `messages` (Typ: *Base collection*).
* Füge im Reiter **Fields** diese **5 Felder** hinzu:
  1. 📝 **Plain text** ➔ Name: `room`
  2. 📝 **Plain text** ➔ Name: `text` *(unter Optionen rechts bei **Max length** `2097152` für 2 MB eintragen – passend zu `sync_data` / `pairing_data` & großen WebRTC-SDPs; bei `0` greift sonst das PocketBase-Standardlimit von nur 5.000 Zeichen! `pb_hooks/security.pb.js` begrenzt reguläre Nachrichten zusätzlich auf 64 KB und hebt das Feldlimit beim Start automatisch an.)*
  3. 📝 **Plain text** ➔ Name: `type`
  4. 📝 **Plain text** ➔ Name: `sender`
  5. 📁 **File** ➔ Name: `file` *(unter Optionen rechts bei **Max file size** `125829120` für 120 MB eintragen – passend zum 90-MB-Upload-Limit der App inkl. AES-GCM-Verschlüsselung & Multipart-Overhead; bei `0` greift sonst das PocketBase-Standardlimit von nur 5 MB!)*

---

## 3. Zugriffsregeln (API Rules) & Relay-Härtung (WICHTIG!)
Damit die Adlos-Apps verschlüsselte Pakete ablegen, abrufen und nach dem Lesen sofort wieder löschen können:

* Wechsle in der Collection `messages` oben auf den Reiter **API Rules**.
* Schalte **List/Search**, **View**, **Create** und **Delete** frei (**Set empty / Unlock**), lasse **Update** gesperrt (`Locked` – verschlüsselte Nachrichten werden nie nachträglich bearbeitet).
* **Zwingend für öffentliche Relays – `pb_hooks/security.pb.js` aktivieren:**
  Kopiere [`pb_hooks/security.pb.js`](./pb_hooks/security.pb.js) in das `pb_hooks/`-Verzeichnis deiner PocketBase-Instanz. Dieser Hook erzwingt serverseitig:
  * **Rate-Limiting** pro IP (`60/min`, konfigurierbar via `ADLOS_RATE_LIMIT_PER_MIN`) und pro Raum (`120/min`)
  * **Anti-Scraping-Schutz:** Blockiert ungefilterte Listenabfragen ohne expliziten `room`-Filter
  * **Feld- & Größenvalidierung:** Erlaubt nur gültige Raum-IDs, bekannte Nachrichtentypen und begrenzt Payload-Größen
  * **Automatische TTL-Bereinigung (Zero-Storage):** Löscht Signaling-/Sync-Pakete nach **1 Stunde** und alle übrigen Nachrichten automatisch nach **24 Stunden** (`ADLOS_MESSAGE_TTL_HOURS`)
  * *(Optional)* Privater Relay-Token über Umgebungsvariable `ADLOS_RELAY_SECRET` (`X-Adlos-Relay-Token`)

---

## 4. Server in der Adlos-App eintragen
* Öffne die **Adlos-App** ➔ **Einstellungen (⚙️)**.
* Trage unter **PocketBase Server** deine Server-Adresse ein:
  * Im Heimnetz / VPN z. B.: `http://192.168.178.50:8090`
  * Mit eigener Domain (Reverse Proxy / HTTPS) z. B.: `https://pb.meinedomain.de`
* Tippe auf **Speichern** – fertig! *(Adlos informiert deine bestehenden Kontakte automatisch und verschlüsselt über deinen Server-Umzug).*

---

## 4b. Reverse Proxy mit Nginx (wichtig für Uploads bis 90 MB)
Nginx begrenzt Uploads standardmäßig auf **1 MB** (`HTTP 413 Request Entity Too Large`). Setze in deiner Nginx-Konfiguration vor PocketBase mindestens:

```nginx
client_max_body_size 120M;
client_body_timeout 300s;

location / {
    proxy_pass http://127.0.0.1:8090;
    proxy_http_version 1.1;
    proxy_set_header Connection "";
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header X-Forwarded-Proto https;
    proxy_request_buffering off;
    proxy_read_timeout 3600s;
    proxy_send_timeout 3600s;
}
```
> 💡 **Hinweis zu Cloudflare:** Bei aktiver Cloudflare-Proxy-Wolke (Free/Pro) gilt ein hartes Request-Limit von **100 MB**. Mit dem App-Limit von **90 MB** bleibt inkl. AES-256-GCM-Verschlüsselung & Multipart-Overhead genügend Puffer.

---

## 5. Optional: per Docker starten (`docker-compose.yml`)
Falls du lieber Docker nutzt, reicht diese `docker-compose.yml` (inkl. gemountetem `pb_hooks`-Ordner für Rate-Limiting & TTL-Cleanup):

```yaml
services:
  pocketbase:
    image: ghcr.io/muchobien/pocketbase:latest
    container_name: adlos_pocketbase
    restart: unless-stopped
    ports:
      - "8090:8090"
    environment:
      - ADLOS_RATE_LIMIT_PER_MIN=60
      - ADLOS_MESSAGE_TTL_HOURS=24
    volumes:
      - ./pb_data:/pb_data
      - ./pb_hooks:/pb_hooks:ro
```
Starten mit `docker compose up -d` und anschließend wie oben in **Schritt 2 & 3** einmalig die `messages`-Collection anlegen.
