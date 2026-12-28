// pb_hooks/security.pb.js
// Hardening hook for Adlos Zero-Knowledge Ephemeral PocketBase Relay (PocketBase v0.23+ JSVM)
//
// NOTE: PocketBase JSVM executes each hook handler in an isolated Goja VM scope,
// so all constants and helpers are intentionally defined inside each handler.
//
// Protections included:
//   1. Per-IP, per-room, and dedicated file-upload rate limiting on message creation (HTTP 429)
//   2. Strict field validation (room format, message type format, payload size caps)
//   3. Anti-scraping guard: rejects unfiltered or wildcard list requests on `messages`
//   4. Optional shared relay token (`ADLOS_RELAY_SECRET` env var -> `X-Adlos-Relay-Token` header)
//   5. Automatic server-side ephemeral TTL cleanup (1h for signaling/sync/pairing, 24h for messages)

// 0. Ensure `messages.text` field allows payloads up to 2 MB (PocketBase defaults to 5000 chars when max=0)
//    so large encrypted sync_data/pairing_data and WebRTC SDP payloads are governed by the hook limits below.
onBootstrap((e) => {
    e.next();
    try {
        const MIN_TEXT_MAX_LEN = 2097152;
        const col = e.app.findCollectionByNameOrId("messages");
        const textField = col ? col.fields.getByName("text") : null;
        if (textField && (!textField.max || textField.max < MIN_TEXT_MAX_LEN)) {
            textField.max = MIN_TEXT_MAX_LEN;
            e.app.save(col);
            console.log("[Adlos Security] Raised messages.text max length to " + MIN_TEXT_MAX_LEN + ".");
        }
    } catch (ex) {
        console.log("[Adlos Security] messages.text max-length check skipped: " + ex);
    }
});

// 1. Validate & rate-limit incoming message creation
onRecordCreateRequest((e) => {
    const ROOM_ID_RE = /^[a-zA-Z0-9_-]{3,64}$/;
    const MSG_TYPE_RE = /^[a-z][a-z0-9_]{1,47}$/;
    const LARGE_TEXT_TYPES = {
        sync_data: true,
        pairing_data: true,
        sync_message_mirror: true,
    };
    const MAX_TEXT_LEN = 65536;                // 64 KB for normal encrypted messages
    const MAX_SYNC_TEXT_LEN = 2097152;         // 2 MB for encrypted sync/pairing payloads
    const DEFAULT_IP_RATE_LIMIT = 60;          // requests per minute per client IP
    const DEFAULT_ROOM_RATE_LIMIT = 120;       // requests per minute per room
    const DEFAULT_FILE_UPLOAD_RATE_LIMIT = 15; // file uploads per minute per client IP (anti-disk-DoS)

    const secret = ($os.getenv("ADLOS_RELAY_SECRET") || "").trim();
    if (secret && !(e.hasSuperuserAuth && e.hasSuperuserAuth())) {
        const provided = (e.request.header.get("X-Adlos-Relay-Token") || "").trim();
        if (provided !== secret) {
            throw new ForbiddenError("Missing or invalid relay access token.");
        }
    }

    const bumpRate = (bucketKey, maxPerMinute) => {
        const minuteSlot = Math.floor(Date.now() / 60000);
        const storeKey = "adlos_rl:" + bucketKey;
        let entry = $app.store().get(storeKey);
        if (!entry || entry.slot !== minuteSlot) {
            entry = { slot: minuteSlot, count: 1 };
        } else {
            entry = { slot: minuteSlot, count: entry.count + 1 };
        }
        $app.store().set(storeKey, entry);
        if (entry.count > maxPerMinute) {
            throw new ApiError(429, "Rate limit exceeded. Please slow down.", {});
        }
    };

    const ipLimit = parseInt($os.getenv("ADLOS_RATE_LIMIT_PER_MIN") || "", 10) || DEFAULT_IP_RATE_LIMIT;
    const fileLimit = parseInt($os.getenv("ADLOS_FILE_UPLOAD_LIMIT_PER_MIN") || "", 10) || DEFAULT_FILE_UPLOAD_RATE_LIMIT;
    const clientIp = (e.realIP && e.realIP()) ? e.realIP() : "unknown";
    bumpRate("ip:" + clientIp, ipLimit);

    const fileVal = e.record.get("file");
    const hasFile = Array.isArray(fileVal) ? fileVal.length > 0 : Boolean(fileVal);
    if (hasFile) {
        bumpRate("file_ip:" + clientIp, fileLimit);
    }

    const room = (e.record.getString("room") || "").trim();
    if (!ROOM_ID_RE.test(room)) {
        throw new BadRequestError("Invalid room identifier.");
    }
    bumpRate("room:" + room, DEFAULT_ROOM_RATE_LIMIT);

    const msgType = (e.record.getString("type") || "text").trim();
    if (!MSG_TYPE_RE.test(msgType)) {
        throw new BadRequestError("Unsupported message type.");
    }

    const text = e.record.getString("text") || "";
    const maxLen = LARGE_TEXT_TYPES[msgType] ? MAX_SYNC_TEXT_LEN : MAX_TEXT_LEN;
    if (text.length > maxLen) {
        throw new BadRequestError("Message payload exceeds maximum allowed size.");
    }

    return e.next();
}, "messages");

// 2. Prevent blind scraping / full-table enumeration of `messages`
onRecordsListRequest((e) => {
    const secret = ($os.getenv("ADLOS_RELAY_SECRET") || "").trim();
    if (secret && !(e.hasSuperuserAuth && e.hasSuperuserAuth())) {
        const provided = (e.request.header.get("X-Adlos-Relay-Token") || "").trim();
        if (provided !== secret) {
            throw new ForbiddenError("Missing or invalid relay access token.");
        }
    }

    if (e.hasSuperuserAuth && e.hasSuperuserAuth()) {
        return e.next();
    }

    const info = e.requestInfo();
    const filter = ((info && info.query && info.query["filter"]) ? String(info.query["filter"]) : "").trim();
    const hasExactRoom = /\broom\s*=\s*["'][a-zA-Z0-9_-]{3,64}["']/.test(filter);
    const hasAllowedControlType = /\btype\s*=\s*["'](handshake|group_invite|server_migration|call_offer)["']/.test(filter);
    const hasWildcardRoom = /\broom\s*(!=|~|!~)/.test(filter);
    if (!filter || (!hasExactRoom && !hasAllowedControlType) || hasWildcardRoom) {
        throw new ForbiddenError("Listing messages requires an explicit room equality filter.");
    }

    return e.next();
}, "messages");

// 3. Enforce optional relay secret on deletes as well
onRecordDeleteRequest((e) => {
    const secret = ($os.getenv("ADLOS_RELAY_SECRET") || "").trim();
    if (secret && !(e.hasSuperuserAuth && e.hasSuperuserAuth())) {
        const provided = (e.request.header.get("X-Adlos-Relay-Token") || "").trim();
        if (provided !== secret) {
            throw new ForbiddenError("Missing or invalid relay access token.");
        }
    }
    return e.next();
}, "messages");

// 4. Server-side Ephemeral TTL Cleanup (runs every 15 minutes)
cronAdd("adlos_ttl_cleanup", "*/15 * * * *", () => {
    try {
        const ttlHours = parseInt($os.getenv("ADLOS_MESSAGE_TTL_HOURS") || "", 10) || 24;
        const now = Date.now();
        const cutoffDefault = new Date(now - ttlHours * 3600 * 1000)
            .toISOString()
            .replace("T", " ")
            .replace("Z", "");
        const cutoffEphemeral = new Date(now - 3600 * 1000)
            .toISOString()
            .replace("T", " ")
            .replace("Z", "");

        // Purge stale signaling, sync & pairing payloads older than 1 hour
        const staleEphemeral = $app.findRecordsByFilter(
            "messages",
            "(type = 'sync_data' || type = 'pairing_data' || type = 'call_offer' || type = 'call_answer' || type = 'call_candidate' || type = 'call_hangup' || type = 'call_reject' || type = 'ice_candidate' || type = 'call_end') && created < {:cutoff}",
            "-created",
            500,
            0,
            { cutoff: cutoffEphemeral }
        );
        for (const rec of staleEphemeral) {
            $app.delete(rec);
        }

        // Purge any remaining messages older than TTL (default 24h)
        const staleMessages = $app.findRecordsByFilter(
            "messages",
            "created < {:cutoff}",
            "-created",
            500,
            0,
            { cutoff: cutoffDefault }
        );
        for (const rec of staleMessages) {
            $app.delete(rec);
        }

        const totalDeleted = staleEphemeral.length + staleMessages.length;
        if (totalDeleted > 0) {
            console.log("[Adlos TTL Cleanup] Purged " + totalDeleted + " expired relay records.");
        }
    } catch (ex) {
        console.log("[Adlos TTL Cleanup] Error: " + ex);
    }
});
