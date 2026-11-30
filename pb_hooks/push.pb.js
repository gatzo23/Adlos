// pb_hooks/push.pb.js
// Signal-Style Zero-Knowledge Silent Push via FCM Topics

onRecordCreate((e) => {
    e.next();
    try {
        if (e.record && e.record.collection().name === "messages") {
            const room = e.record.get("room") || "";
            const msgId = e.record.id || "";
            if (room && !room.startsWith("sync_")) {
                const safeRoom = room.replace(/[^a-zA-Z0-9-_.~%]/g, "_");
                const topic = "room_" + safeRoom;
                console.log("[FCM Push] Neue Nachricht -> Sende Push fuer Topic: " + topic);
                let res;
                try {
                    res = $http.send({
                        url: "http://127.0.0.1:5000/push",
                        method: "POST",
                        headers: { "Content-Type": "application/json" },
                        body: JSON.stringify({ topic: topic, msg_id: msgId }),
                        timeout: 5
                    });
                } catch (_) {
                    res = $http.send({
                        url: "http://fcm-helper:5000/push",
                        method: "POST",
                        headers: { "Content-Type": "application/json" },
                        body: JSON.stringify({ topic: topic, msg_id: msgId }),
                        timeout: 5
                    });
                }
                console.log("[FCM Push] Status: " + res.statusCode);
            }
        }
    } catch (ex) {
        console.log("[FCM Push] Fehler: " + ex);
    }
});
