/**
 * APNs sender (token-based auth over HTTP/2; Node's http2 and crypto, no
 * dependency). One HTTP/2 session per origin (production, sandbox),
 * reopened when it closes or fails; the provider token (an ES256 JWT,
 * iss = team id, kid = key id) is cached for 50 minutes (Apple refuses one
 * older than an hour and also one refreshed more than once in 20 minutes).
 *
 * send(device, {body, lobbyId}) resolves (never rejects) to
 *   {ok, status, reason, remove}
 * where `remove` says the device token is dead: 410 Unregistered, or 400
 * BadDeviceToken / DeviceTokenNotForTopic (a token of another app or of the
 * other environment). 403 ExpiredProviderToken / InvalidProviderToken
 * drops the cached JWT so the next send signs a fresh one.
 *
 * The payload and headers are contract/README.md "Game notifications
 * (push)". A device row's environment picks the host: 'sandbox' (Debug
 * builds) api.sandbox.push.apple.com, anything else api.push.apple.com.
 * Never log a device token or the JWT.
 */

'use strict';

const http2 = require('http2');
const { signJwt } = require('./jwt');

const JWT_TTL_MS = 50 * 60 * 1000;
const REQUEST_TIMEOUT_MS = 10000;
const EXPIRATION_S = 600;
const DEAD_400 = new Set(['BadDeviceToken', 'DeviceTokenNotForTopic']);
const STALE_JWT = new Set(['ExpiredProviderToken', 'InvalidProviderToken']);

/** The APNs JSON body for a new-game notification. */
function payload({ body, lobbyId }) {
    return {
        aps: { alert: { body }, sound: 'default', 'thread-id': 'new-games' },
        kind: 'newGame',
        lobbyId
    };
}

/**
 * @param {{key, keyId, teamId, topic, origins: {production, sandbox}}} config - server/push/config.js apns()
 * @param {{now?: () => number, timeoutMs?: number}} [options]
 */
function createApnsSender(config, { now = Date.now, timeoutMs = REQUEST_TIMEOUT_MS } = {}) {
    const { key, keyId, teamId, topic, origins } = config;
    let jwt = null;
    let jwtAt = 0;
    const sessions = new Map();

    function providerToken() {
        const t = now();
        if (!jwt || t - jwtAt >= JWT_TTL_MS) {
            jwtAt = t;
            jwt = signJwt({ alg: 'ES256', kid: keyId }, { iss: teamId, iat: Math.floor(t / 1000) }, key);
        }
        return jwt;
    }

    function session(origin) {
        const open = sessions.get(origin);
        if (open && !open.closed && !open.destroyed) return open;
        const s = http2.connect(origin);
        const forget = () => { if (sessions.get(origin) === s) sessions.delete(origin); };
        // An unhandled session 'error' would crash the process
        s.on('error', forget);
        s.on('close', forget);
        s.on('goaway', forget);
        // Idle sessions never keep the process (or a test run) alive
        s.unref?.();
        sessions.set(origin, s);
        return s;
    }

    function send(device, notification) {
        const origin = device.environment === 'sandbox' ? origins.sandbox : origins.production;
        const body = JSON.stringify(payload(notification));
        const headers = {
            ':method': 'POST',
            ':path': `/3/device/${device.token}`,
            authorization: `bearer ${providerToken()}`,
            'apns-push-type': 'alert',
            'apns-priority': '10',
            'apns-topic': topic,
            'apns-expiration': String(Math.floor(now() / 1000) + EXPIRATION_S),
            'apns-collapse-id': 'new-game',
            'content-type': 'application/json'
        };
        return new Promise((resolve) => {
            let done = false;
            const finish = (result) => {
                if (done) return;
                done = true;
                resolve(result);
            };
            let req;
            try {
                req = session(origin).request(headers);
            } catch (error) {
                finish({ ok: false, status: 0, reason: error.code || 'connect failed', remove: false });
                return;
            }
            let status = 0;
            const chunks = [];
            req.setTimeout(timeoutMs, () => {
                req.close(http2.constants.NGHTTP2_CANCEL);
                finish({ ok: false, status: 0, reason: 'timeout', remove: false });
            });
            req.on('response', (h) => { status = Number(h[':status']) || 0; });
            req.on('data', (c) => chunks.push(c));
            req.on('end', () => {
                let reason = null;
                try {
                    reason = chunks.length ? JSON.parse(Buffer.concat(chunks).toString('utf8')).reason || null : null;
                } catch {
                    reason = null;
                }
                if (status === 403 && STALE_JWT.has(reason)) jwt = null;
                const remove = status === 410 || (status === 400 && DEAD_400.has(reason));
                finish({ ok: status === 200, status, reason, remove });
            });
            req.on('error', (error) => finish({ ok: false, status: 0, reason: error.code || 'request failed', remove: false }));
            req.end(body);
        });
    }

    function close() {
        for (const s of sessions.values()) s.close();
        sessions.clear();
    }

    return { platform: 'apns', send, close };
}

module.exports = { createApnsSender, payload, JWT_TTL_MS, EXPIRATION_S };
