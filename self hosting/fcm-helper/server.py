#!/usr/bin/env python3
"""
Adlos FCM Zero-Knowledge Push Companion Server.
Lauscht lokal (Standard: 127.0.0.1:5000, in Docker: 0.0.0.0:5000) und verschickt
inhaltslose Signal-Style Data-Pushes über Google Firebase Cloud Messaging (FCM).
"""

import json
import os
from http.server import BaseHTTPRequestHandler, HTTPServer

import firebase_admin
from firebase_admin import credentials, messaging

DEFAULT_CRED_PATH = os.path.join(os.path.dirname(os.path.abspath(__file__)), "service-account.json")
CRED_PATH = os.environ.get("SERVICE_ACCOUNT_PATH", DEFAULT_CRED_PATH)


def init_firebase() -> bool:
    """Initialisiert das Firebase Admin SDK, sobald service-account.json vorhanden ist."""
    if firebase_admin._apps:
        return True
    if not os.path.isfile(CRED_PATH):
        print(
            f"[FCM Helper] Warnung: '{CRED_PATH}' nicht gefunden. "
            "Lege deinen Firebase Service-Account-Key dort ab, um FCM-Pushes zu aktivieren.",
            flush=True,
        )
        return False
    try:
        cred = credentials.Certificate(CRED_PATH)
        firebase_admin.initialize_app(cred)
        print(f"[FCM Helper] Firebase erfolgreich initialisiert ({CRED_PATH}).", flush=True)
        return True
    except Exception as exc:
        print(f"[FCM Helper] Fehler bei Firebase-Initialisierung: {exc}", flush=True)
        return False


class PushHandler(BaseHTTPRequestHandler):
    def do_GET(self):
        if self.path == "/health":
            ready = init_firebase()
            status = 200 if ready else 503
            self.send_response(status)
            self.send_header("Content-Type", "application/json")
            self.end_headers()
            self.wfile.write(json.dumps({"ok": ready}).encode("utf-8"))
            return
        self.send_response(404)
        self.end_headers()

    def do_POST(self):
        if self.path != "/push":
            self.send_response(404)
            self.end_headers()
            return

        try:
            content_length = int(self.headers.get("Content-Length", 0))
            body = self.rfile.read(content_length)
            data = json.loads(body.decode("utf-8"))
            topic = str(data.get("topic") or "").strip()
            msg_id = str(data.get("msg_id") or "").strip()

            if not topic:
                self.send_response(400)
                self.end_headers()
                self.wfile.write(b"Missing topic")
                return

            if not init_firebase():
                self.send_response(503)
                self.end_headers()
                self.wfile.write(b"service-account.json fehlt oder ungueltig")
                return

            room_id = topic[5:] if topic.startswith("room_") else topic

            # Zero-Knowledge Data Message:
            # Keinerlei Nachrichtentext, Absendername oder Medien an Google – nur ein Wecksignal.
            msg = messaging.Message(
                topic=topic,
                data={
                    "action": "sync",
                    "room": room_id,
                    "msg_id": msg_id,
                },
                android=messaging.AndroidConfig(priority="high"),
            )
            res = messaging.send(msg)
            print(f"[FCM Helper] Push erfolgreich an '{topic}' gesendet: {res}", flush=True)

            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"OK")
        except Exception as exc:
            print(f"[FCM Helper] Fehler beim Push-Senden: {exc}", flush=True)
            self.send_response(500)
            self.end_headers()
            self.wfile.write(str(exc).encode("utf-8"))

    def log_message(self, format, *args):
        # Unterdrückt Standard-Access-Logs für saubere Systemd/Docker-Logs
        pass


if __name__ == "__main__":
    init_firebase()
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", "5000"))
    server = HTTPServer((host, port), PushHandler)
    print(f"[FCM Helper] Lauscht auf http://{host}:{port} ...", flush=True)
    server.serve_forever()
