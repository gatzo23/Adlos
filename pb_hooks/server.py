#!/usr/bin/env python3
"""
FCM Push Companion Server for PocketBase in Docker.
Listens on internal port 5000 and sends Signal-style data pushes to Google FCM.
"""

import os
import json
from http.server import HTTPServer, BaseHTTPRequestHandler
import firebase_admin
from firebase_admin import credentials, messaging

cred_path = os.path.join(os.path.dirname(__file__), "service-account.json")

def init_firebase():
    if not firebase_admin._apps and os.path.exists(cred_path):
        try:
            cred = credentials.Certificate(cred_path)
            firebase_admin.initialize_app(cred)
            print("FCM Helper: Firebase erfolgreich initialisiert!", flush=True)
            return True
        except Exception as e:
            print(f"FCM Helper: Fehler bei Firebase-Initialisierung: {e}", flush=True)
            return False
    return bool(firebase_admin._apps)

init_firebase()

class PushHandler(BaseHTTPRequestHandler):
    def do_POST(self):
        try:
            content_length = int(self.headers.get('Content-Length', 0))
            body = self.rfile.read(content_length)
            data = json.loads(body.decode('utf-8'))
            topic = data.get('topic')
            msg_id = data.get('msg_id', '')

            if not topic:
                self.send_response(400)
                self.end_headers()
                self.wfile.write(b"Missing topic")
                return

            if not init_firebase():
                self.send_response(500)
                self.end_headers()
                self.wfile.write(b"service-account.json fehlt oder ungueltig")
                return

            # Signal-Style Zero-Knowledge Data Message:
            # Reines hochpriorisiertes Wecksignal ohne Text, Fotos oder Absendernamen
            msg = messaging.Message(
                topic=topic,
                data={
                    "action": "sync",
                    "room": topic.replace("room_", ""),
                    "msg_id": str(msg_id),
                },
                android=messaging.AndroidConfig(priority="high"),
            )
            res = messaging.send(msg)
            print(f"FCM Push erfolgreich an {topic} gesendet: {res}", flush=True)

            self.send_response(200)
            self.end_headers()
            self.wfile.write(b"OK")
        except Exception as e:
            print(f"Fehler beim Push-Senden: {e}", flush=True)
            self.send_response(500)
            self.end_headers()
            self.wfile.write(str(e).encode('utf-8'))

    def log_message(self, format, *args):
        pass

if __name__ == "__main__":
    host = os.environ.get("HOST", "127.0.0.1")
    port = int(os.environ.get("PORT", 5000))
    server = HTTPServer((host, port), PushHandler)
    print(f"FCM Helper Companion laeuft auf {host}:{port}...", flush=True)
    server.serve_forever()
