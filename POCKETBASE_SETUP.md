# 🗄️ Eigenen PocketBase-Server für Adlos einrichten (Schritt-für-Schritt)

Adlos ist standardmäßig sofort startklar mit `https://your-pocketbase.example.com`. Wenn du deinen **eigenen Relay-Server** (z. B. auf einem Raspberry Pi, Heimserver oder VPS) betreiben möchtest, bist du in **5 Minuten** fertig!

> 💡 **Gut zu wissen:** Der PocketBase-Server speichert keine Klartext-Daten. Alle Nachrichten und Dateien sind auf den Endgeräten mit **AES-256-CBC** Ende-zu-Ende-verschlüsselt und werden nach der Zustellung automatisch wieder vom Server gelöscht (*Burn-after-Reading*).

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
  2. 📝 **Plain text** ➔ Name: `text`
  3. 📝 **Plain text** ➔ Name: `type`
  4. 📝 **Plain text** ➔ Name: `sender`
  5. 📁 **File** ➔ Name: `file` *(unter Optionen rechts bei **Max file size** z. B. `52428800` für 50 MB eintragen)*

---

## 3. Zugriffsregeln (API Rules) freigeben
Damit die Adlos-Apps verschlüsselte Pakete ablegen, abrufen und nach dem Lesen sofort wieder löschen können:

* Wechsle in der Collection `messages` oben auf den Reiter **API Rules**.
* Klicke bei **allen 5 Regeln** (*List/Search*, *View*, *Create*, *Update*, *Delete*) jeweils auf **Set empty (Unlock)**, sodass dort überall **ein leeres Feld** (bzw. kein Schloss-Symbol mehr) steht.
* Klicke unten rechts auf **Save changes**.

---

## 4. Server in der Adlos-App eintragen
* Öffne die **Adlos-App** ➔ **Einstellungen (⚙️)**.
* Trage unter **PocketBase Server** deine Server-Adresse ein:
  * Im Heimnetz / VPN z. B.: `http://192.168.178.50:8090`
  * Mit eigener Domain (Reverse Proxy / HTTPS) z. B.: `https://pb.meinedomain.de`
* Tippe auf **Speichern** – fertig! *(Adlos informiert deine bestehenden Kontakte automatisch und verschlüsselt über deinen Server-Umzug).*

---

## 5. Optional: per Docker starten (`docker-compose.yml`)
Falls du lieber Docker nutzt, reicht diese minimale `docker-compose.yml`:

```yaml
services:
  pocketbase:
    image: ghcr.io/muchobien/pocketbase:latest
    container_name: adlos_pocketbase
    restart: unless-stopped
    ports:
      - "8090:8090"
    volumes:
      - ./pb_data:/pb_data
```
Starten mit `docker compose up -d` und anschließend wie oben in **Schritt 2 & 3** einmalig die `messages`-Collection anlegen.
