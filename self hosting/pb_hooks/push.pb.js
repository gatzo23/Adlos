// pb_hooks/push.pb.js
// Adlos Zero-Knowledge Silent Push Hook für PocketBase (v0.23+)
// Funktioniert sowohl nativ (127.0.0.1:5000) als auch in Docker Compose (fcm-helper:5000).

onRecordCreate((e) => {
    e.next();
    try {
        if (e.record && e.record.collection().name === "messages") {
            const room = e.record.get("room") || "";
            const msgId = e.record.id || "";

            // Multi-Device-Sync-Nachrichten (sync_*) und Web-QR-Pairing-Sessions (pair_*) brauchen keinen Handy-Weckruf
            if (room && !room.startsWith("sync_") && !room.startsWith("pair_")) {
                const safeRoom = room.replace(/[^a-zA-Z0-9-_.~%]/g, "_");
                const topic = "room_" + safeRoom;
                const payload = JSON.stringify({ topic: topic, msg_id: msgId });

                console.log("[FCM Push] Neue Nachricht -> Sende Push fuer Topic: " + topic);

                let res;
                try {
                    // 1. Versuch: Lokaler Systemd-Dienst (Nativ / Bare-Metal)
                    res = $http.send({
                        url: "http://127.0.0.1:5000/push",
                        method: "POST",
                        headers: { "Content-Type": "application/json" },
                        body: payload,
                        timeout: 5,
                    });
                } catch (_) {
                    // 2. Versuch: Interner Docker-Compose-Hostname
                    res = $http.send({
                        url: "http://fcm-helper:5000/push",
                        method: "POST",
                        headers: { "Content-Type": "application/json" },
                        body: payload,
                        timeout: 5,
                    });
                }

                console.log("[FCM Push] Status: " + res.statusCode);
            }
        }
    } catch (ex) {
        console.log("[FCM Push] Fehler: " + ex);
    }
});
