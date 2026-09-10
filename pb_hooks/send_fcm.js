#!/usr/bin/env node
/**
 * Lightweight FCM Push Dispatcher for Adlos & PocketBase (Node.js version).
 * Signal-Style: Zero-Knowledge Data Message (No sensitive content sent to Google).
 */

const admin = require('firebase-admin');
const path = require('path');
const fs = require('fs');

const topic = process.argv[2];
const msgId = process.argv[3] || '';

if (!topic) {
  console.error("Usage: send_fcm.js <topic> [msg_id]");
  process.exit(1);
}

const credPath = path.join(__dirname, 'service-account.json');
if (!fs.existsSync(credPath)) {
  console.error("Error: service-account.json not found in pb_hooks/");
  process.exit(1);
}

const serviceAccount = require(credPath);

if (!admin.apps.length) {
  admin.initializeApp({
    credential: admin.credential.cert(serviceAccount)
  });
}

const message = {
  topic: topic,
  data: {
    action: 'sync',
    room: topic.replace('room_', ''),
    msg_id: msgId
  },
  android: {
    priority: 'high'
  }
};

admin.messaging().send(message)
  .then((response) => {
    console.log('Successfully sent message:', response);
  })
  .catch((error) => {
    console.error('Error sending message:', error);
    process.exit(1);
  });
