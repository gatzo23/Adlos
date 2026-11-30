#!/usr/bin/env python3
"""
Manuelles Test-Skript zum Prüfen des FCM-Wecksignals über die Kommandozeile.
Aufruf:
  python3 send_fcm.py room_<DEINE_KONTAKT_ID> [OPTIONALE_MSG_ID]
"""

import os
import sys

import firebase_admin
from firebase_admin import credentials, messaging


def main() -> None:
    if len(sys.argv) < 2:
        print("Verwendung: python3 send_fcm.py <topic> [msg_id]")
        print("Beispiel:   python3 send_fcm.py room_13fm5m5s9zhjfxa")
        sys.exit(1)

    topic = sys.argv[1].strip()
    msg_id = sys.argv[2].strip() if len(sys.argv) > 2 else ""

    default_cred = os.path.join(os.path.dirname(os.path.abspath(__file__)), "service-account.json")
    cred_path = os.environ.get("SERVICE_ACCOUNT_PATH", default_cred)

    if not os.path.isfile(cred_path):
        print(f"Fehler: '{cred_path}' wurde nicht gefunden.", file=sys.stderr)
        sys.exit(1)

    if not firebase_admin._apps:
        cred = credentials.Certificate(cred_path)
        firebase_admin.initialize_app(cred)

    room_id = topic[5:] if topic.startswith("room_") else topic
    message = messaging.Message(
        topic=topic,
        data={
            "action": "sync",
            "room": room_id,
            "msg_id": msg_id,
        },
        android=messaging.AndroidConfig(priority="high"),
    )

    response = messaging.send(message)
    print(f"FCM-Testpush erfolgreich an Topic '{topic}' gesendet: {response}")


if __name__ == "__main__":
    main()
