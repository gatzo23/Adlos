#!/usr/bin/env python3
"""
Lightweight FCM Push Dispatcher for Adlos & PocketBase.
Signal-Style: Zero-Knowledge Data Message (No sensitive content sent to Google).
"""

import sys
import os
import firebase_admin
from firebase_admin import credentials, messaging

def main():
    if len(sys.argv) < 2:
        print("Usage: send_fcm.py <topic> [msg_id]")
        sys.exit(1)

    topic = sys.argv[1]
    msg_id = sys.argv[2] if len(sys.argv) > 2 else ""

    # Path to service account key JSON from Firebase Console
    cred_path = os.path.join(os.path.dirname(__file__), "service-account.json")
    if not os.path.exists(cred_path):
        print(f"Error: {cred_path} not found. Please place service-account.json in pb_hooks/")
        sys.exit(1)

    try:
        if not firebase_admin._apps:
            cred = credentials.Certificate(cred_path)
            firebase_admin.initialize_app(cred)

        # Zero-Knowledge Data Message:
        # NO chat text, NO sender names, NO attachments sent to Google.
        # Only a high-priority wake-up signal containing the room topic and message ID.
        message = messaging.Message(
            topic=topic,
            data={
                "action": "sync",
                "room": topic.replace("room_", ""),
                "msg_id": msg_id,
            },
            android=messaging.AndroidConfig(
                priority="high",
            ),
        )

        response = messaging.send(message)
        print(f"Successfully sent FCM push to topic {topic}: {response}")
    except Exception as e:
        print(f"FCM Error: {e}", file=sys.stderr)
        sys.exit(1)

if __name__ == "__main__":
    main()
