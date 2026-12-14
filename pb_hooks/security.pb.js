// pb_hooks/security.pb.js
// Hardening hook for Adlos Zero-Knowledge Ephemeral PocketBase Relay (PocketBase v0.23+ JSVM)
//
// Protections included:
//   1. Per-IP and per-room rate limiting on message creation (HTTP 429)
//   2. Strict field validation (room format, message type allowlist, payload size caps)
//   3. Anti-scraping guard: rejects unfiltered list requests on `messages`
//   4. Optional shared relay token (`ADLOS_RELAY_SECRET` env var -> `X-Adlos-Relay-Token` header)
//   5. Automatic server-side ephemeral TTL cleanup (1h for signaling/sync, 24h for messages)

const ALLOWED_TYPES = {
    text: true,
    image: true,
    video: true,
    audio: true,
    file: true,
    task: true,
    location: true,
    handshake: true,
    group_invite: true,
    call_offer: true,
    call_answer: true,
    ice_candidate: true,
    call_end: true,
    sync_data: true,
    server_migration: true,
    bot_action: true,
};

const ROOM_ID_RE = /^[a-zA-Z0-9_-]{3,64}$/;
const MAX_TEXT_LEN = 65536;          // 64 KB for normal encrypted messages
const MAX_SYNC_TEXT_LEN = 2097152;   // 2 MB for encrypted sync_data payloads
const DEFAULT_IP_RATE_LIMIT = 60;    // requests per minute per client IP
const DEFAULT_ROOM_RATE_LIMIT = 120; // requests per minute per room

function _checkRelaySecret(e) {
    const secret = ($os.getenv("ADLOS_RELAY_SECRET") || "").trim();
    if (!secret) return;
    if (e.hasSuperuserAuth && e.hasSuperuserAuth()) return;
    const provided = (e.request.header.get("X-Adlos-Relay-Token") || "").trim();
    if (provided !== secret) {
        throw new ForbiddenError("Missing or invalid relay access token.");
    }
}

function _bumpRateCounter(bucketKey, maxPerMinute) {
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
}

// 1. Validate & rate-limit incoming message creation
onRecordCreateRequest((e) => {
    _checkRelaySecret(e);

    const ipLimit = parseInt($os.getenv("ADLOS_RATE_LIMIT_PER_MIN") || "", 10) || DEFAULT_IP_RATE_LIMIT;
    const clientIp = (e.realIP && e.realIP()) ? e.realIP() : "unknown";
    _bumpRateCounter("ip:" + clientIp, ipLimit);

    const room = (e.record.getString("room") || "").trim();
    if (!ROOM_ID_RE.test(room)) {
        throw new BadRequestError("Invalid room identifier.");
    }
    _bumpRateCounter("room:" + room, DEFAULT_ROOM_RATE_LIMIT);

    const msgType = (e.record.getString("type") || "text").trim();
    if (!ALLOWED_TYPES[msgType]) {
        throw new BadRequestError("Unsupported message type.");
    }

    const text = e.record.getString("text") || "";
    const maxLen = msgType === "sync_data" ? MAX_SYNC_TEXT_LEN : MAX_TEXT_LEN;
    if (text.length > maxLen) {
        throw new BadRequestError("Message payload exceeds maximum allowed size.");
    }

    return e.next();
}, "messages");

// 2. Prevent blind scraping / full-table enumeration of `messages`
onRecordsListRequest((e) => {
    _checkRelaySecret(e);

    if (e.hasSuperuserAuth && e.hasSuperuserAuth()) {
        return e.next();
    }

    const filter = (e.request.url.query().get("filter") || "").trim();
    if (!filter || !/\broom\s*(=|~)/.test(filter)) {
        throw new ForbiddenError("Listing messages requires an explicit room filter.");
    }

    return e.next();
}, "messages");

// 3. Enforce optional relay secret on deletes as well
onRecordDeleteRequest((e) => {
    _checkRelaySecret(e);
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

        // Purge stale signaling & sync payloads older than 1 hour
        const staleEphemeral = $app.findRecordsByFilter(
            "messages",
            "(type = 'sync_data' || type = 'call_offer' || type = 'call_answer' || type = 'ice_candidate' || type = 'call_end') && created < {:cutoff}",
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
