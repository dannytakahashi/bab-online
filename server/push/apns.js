/**
 * APNs sender (token-based auth over HTTP/2; Node's http2 and crypto, no
 * dependency). One HTTP/2 session per origin (production, sandbox),
 * reopened when it closes or fails; the provider token (an ES256 JWT,
 * iss = team id, kid = key id) is cached for 50 minutes (Apple refuses one
 * older than an hour and also one refreshed more than once in 20 minutes).
 *
 * send(device, {body, lobbyId, host?} | {kind: 'test', title, body} |
 * {kind: 'widgets'}) resolves (never rejects) to
 *   {ok, status, reason, remove}
 * where `remove` says the device token is dead: 410 Unregistered, or 400
 * BadDeviceToken / DeviceTokenNotForTopic (a token of another app or of the
 * other environment). 403 ExpiredProviderToken / InvalidProviderToken
 * drops the cached JWT so the next send signs a fresh one, but only once
 * it is MIN_REFRESH_MS (20 min) old (Apple answers TooManyProviderTokenUpdates
 * to faster refreshes); InvalidProviderToken also logs one warning per
 * provider token (a wrong APNS_KEY_ID / APNS_TEAM_ID / key, not an expired
 * one).
 *
 * The payload and headers are contract/README.md "Game notifications
 * (push)". A device row's environment picks the host: 'sandbox' (Debug
 * builds) api.sandbox.push.apple.com, anything else api.push.apple.com.
 * The apns-topic is the configured topic, except a Debug Mac build
 * (platform 'macos', environment 'sandbox'), whose bundle id is
 * `<topic>.dev` (iOSClient project.pbxproj, Debug
 * PRODUCT_BUNDLE_IDENTIFIER[sdk=macosx*]).
 *
 * Kind 'widgets' (push/widgetPush.js) is a WidgetKit push: push type
 * widgets, priority 5, the app's topic (the same .dev rule) followed by
 * .push-type.widgets, and a body that only says the content changed.
 * Never log a device token or the JWT.
 */

'use strict';

const http2 = require('http2');
const { signJwt } = require('./jwt');
const { createModuleLogger } = require('../utils/logger');

const JWT_TTL_MS = 50 * 60 * 1000;
const REQUEST_TIMEOUT_MS = 10000;
const EXPIRATION_S = 600;
const DEAD_400 = new Set(['BadDeviceToken', 'DeviceTokenNotForTopic']);
const STALE_JWT = new Set(['ExpiredProviderToken', 'InvalidProviderToken']);
// Apple refuses a provider token refreshed more often than this
const MIN_REFRESH_MS = 20 * 60 * 1000;
const MAC_DEBUG_SUFFIX = '.dev';
// The Settings button's test notification (server/push/testPush.js)
const TEST_KIND = 'test';
// The widgets' "read the lists again" (server/push/widgetPush.js)
const WIDGET_KIND = 'widgets';
const WIDGET_TOPIC_SUFFIX = '.push-type.widgets';

/** The apns-topic for a device row (a Debug Mac build has the .dev bundle id). */
function topicFor(topic, device) {
    return device?.platform === 'macos' && device?.environment === 'sandbox' ? `${topic}${MAC_DEBUG_SUFFIX}` : topic;
}

/** What the headers say for each kind of push (a new-game notification has none). */
const HEADERS = {
    [TEST_KIND]: { type: 'alert', priority: '10', topicSuffix: '', collapseId: 'test-push' },
    [WIDGET_KIND]: { type: 'widgets', priority: '5', topicSuffix: WIDGET_TOPIC_SUFFIX, collapseId: 'widget' }
};
const NEW_GAME_HEADERS = { type: 'alert', priority: '10', topicSuffix: '', collapseId: 'new-game' };

/** The APNs JSON body: a new-game notification, the Settings button's test (kind 'test') or a widget nudge. */
function payload({ kind, title, body, lobbyId, host }) {
    if (kind === WIDGET_KIND) return { aps: { 'content-changed': true } };
    if (kind === TEST_KIND) {
        return { aps: { alert: { title, body }, sound: 'default', 'thread-id': 'test' }, kind: TEST_KIND };
    }
    return {
        aps: { alert: { body }, sound: 'default', 'thread-id': 'new-games' },
        kind: 'newGame',
        lobbyId,
        ...(host && { host })
    };
}

/**
 * @param {{key, keyId, teamId, topic, origins: {production, sandbox}}} config - server/push/config.js apns()
 * @param {{now?: () => number, timeoutMs?: number, log?: {warn: Function}}} [options]
 */
function createApnsSender(config, { now = Date.now, timeoutMs = REQUEST_TIMEOUT_MS, log = createModuleLogger('push') } = {}) {
    const { key, keyId, teamId, topic, origins } = config;
    let jwt = null;
    let jwtAt = 0;
    // The JWT already warned about (one InvalidProviderToken warning each)
    let warnedJwt = null;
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
        const sentJwt = providerToken();
        const { type, priority, topicSuffix, collapseId } = HEADERS[notification.kind] || NEW_GAME_HEADERS;
        const headers = {
            ':method': 'POST',
            ':path': `/3/device/${device.token}`,
            authorization: `bearer ${sentJwt}`,
            'apns-push-type': type,
            'apns-priority': priority,
            'apns-topic': topicFor(topic, device) + topicSuffix,
            'apns-expiration': String(Math.floor(now() / 1000) + EXPIRATION_S),
            'apns-collapse-id': collapseId,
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
                if (status === 403 && STALE_JWT.has(reason) && jwt === sentJwt) {
                    if (reason === 'InvalidProviderToken' && warnedJwt !== sentJwt) {
                        warnedJwt = sentJwt;
                        log.warn('APNs refused the provider token (InvalidProviderToken): check APNS_KEY, APNS_KEY_ID and APNS_TEAM_ID');
                    }
                    if (now() - jwtAt >= MIN_REFRESH_MS) jwt = null;
                }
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

module.exports = { createApnsSender, payload, topicFor, JWT_TTL_MS, MIN_REFRESH_MS, EXPIRATION_S };
