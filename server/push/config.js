/**
 * Game notifications: what the environment configures (read per call, so a
 * test or a restart with new variables sees it; the senders are built once
 * from it, newGamePush.senders).
 *
 *   NEW_GAME_PUSH        false / off / 0 / no / disabled: no notification is
 *                        sent (devices are still stored and acked)
 *   WIDGET_PUSH          the same values: no widget nudge is sent
 *                        (push/widgetPush.js; widgets still get their lists)
 *   APNS_KEY             the APNs auth key (.p8) as PEM text, with real
 *                        newlines or literal \n escapes, or base64 of it
 *   APNS_KEY_ID          its key id
 *   APNS_TEAM_ID         the Apple team (default 9SYNY7K2HE)
 *   APNS_TOPIC           the app's bundle id (default com.bab-online.BABOnline)
 *   FCM_SERVICE_ACCOUNT  a Firebase service account JSON, raw or base64
 *
 * Without APNs (or FCM) credentials that platform's devices get nothing:
 * logStatus says so once at boot. Never log a key or a token.
 *
 * Test hooks, honored only when NODE_ENV is not 'production' and the host
 * is localhost or 127.0.0.1 (http:// allowed there; APNs then speaks h2c
 * with prior knowledge): PUSH_APNS_ORIGIN (both APNs environments),
 * PUSH_FCM_ORIGIN, PUSH_FCM_TOKEN_URL. Anything else is ignored with a
 * warning at boot.
 */

'use strict';

const crypto = require('crypto');

const DEFAULT_TEAM_ID = '9SYNY7K2HE';
const DEFAULT_TOPIC = 'com.bab-online.BABOnline';
const APNS_ORIGINS = Object.freeze({
    production: 'https://api.push.apple.com',
    sandbox: 'https://api.sandbox.push.apple.com'
});
const FCM_ORIGIN = 'https://fcm.googleapis.com';
const FCM_TOKEN_URL = 'https://oauth2.googleapis.com/token';
const OFF = new Set(['false', 'off', '0', 'no', 'disabled']);
const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1']);

const isOff = (v) => typeof v === 'string' && OFF.has(v.trim().toLowerCase());

/** Is sending on (NEW_GAME_PUSH not turned off)? */
function enabled(env = process.env) {
    return !isOff(env.NEW_GAME_PUSH);
}

/** Is the widget nudge on (WIDGET_PUSH not turned off)? */
function widgetEnabled(env = process.env) {
    return !isOff(env.WIDGET_PUSH);
}

const pemLike = (text) => /-----BEGIN [A-Z ]+-----/.test(text);

/** PEM text from an env value: real newlines, literal \n escapes, or base64 of the PEM. Else null. */
function pemFrom(value) {
    if (typeof value !== 'string' || !value.trim()) return null;
    const unescaped = value.replace(/\\n/g, '\n').trim();
    if (pemLike(unescaped)) return unescaped;
    try {
        const decoded = Buffer.from(value.trim(), 'base64').toString('utf8').replace(/\\n/g, '\n').trim();
        if (pemLike(decoded)) return decoded;
    } catch {
        // not base64
    }
    return null;
}

/** A private KeyObject from an env value, or null (unreadable). */
function privateKeyFrom(value) {
    const pem = pemFrom(value);
    if (!pem) return null;
    try {
        return crypto.createPrivateKey(pem);
    } catch {
        return null;
    }
}

/**
 * A test hook's URL: honored only off production and on a local host.
 * @returns {{url: URL|null, ignored: string|null}}
 */
function testUrl(env, name) {
    const raw = env[name];
    if (typeof raw !== 'string' || !raw.trim()) return { url: null, ignored: null };
    if (env.NODE_ENV === 'production') return { url: null, ignored: `${name} is ignored in production` };
    let url;
    try {
        url = new URL(raw.trim());
    } catch {
        return { url: null, ignored: `${name} is not a URL` };
    }
    if (!LOCAL_HOSTS.has(url.hostname) || !['http:', 'https:'].includes(url.protocol)) {
        return { url: null, ignored: `${name} must be http(s) on localhost or 127.0.0.1` };
    }
    return { url, ignored: null };
}

/**
 * APNs settings. `config` is null when the credentials are missing or
 * unreadable (`problem` says which; nothing secret in it).
 * @returns {{config: {key, keyId, teamId, topic, origins: {production, sandbox}, testOrigin: boolean}|null, problem: string|null, ignored: string[]}}
 */
function apns(env = process.env) {
    const ignored = [];
    if (!env.APNS_KEY || !env.APNS_KEY_ID) {
        return { config: null, problem: 'no APNS_KEY / APNS_KEY_ID', ignored };
    }
    const key = privateKeyFrom(env.APNS_KEY);
    if (!key || key.asymmetricKeyType !== 'ec') {
        return { config: null, problem: 'APNS_KEY is not a readable EC private key (PEM, \\n escapes or base64)', ignored };
    }
    const hook = testUrl(env, 'PUSH_APNS_ORIGIN');
    if (hook.ignored) ignored.push(hook.ignored);
    const origin = hook.url ? hook.url.origin : null;
    return {
        config: {
            key,
            keyId: String(env.APNS_KEY_ID).trim(),
            teamId: (env.APNS_TEAM_ID || DEFAULT_TEAM_ID).trim(),
            topic: (env.APNS_TOPIC || DEFAULT_TOPIC).trim(),
            origins: origin ? { production: origin, sandbox: origin } : { ...APNS_ORIGINS },
            testOrigin: Boolean(origin)
        },
        problem: null,
        ignored
    };
}

/** The service account from FCM_SERVICE_ACCOUNT (raw JSON or base64 of it), or null. */
function serviceAccountFrom(value) {
    if (typeof value !== 'string' || !value.trim()) return null;
    const attempts = [value.trim()];
    try {
        attempts.push(Buffer.from(value.trim(), 'base64').toString('utf8'));
    } catch {
        // not base64
    }
    for (const text of attempts) {
        let json;
        try {
            json = JSON.parse(text);
        } catch {
            continue;
        }
        if (!json || typeof json !== 'object') continue;
        const { project_id: projectId, client_email: clientEmail, private_key: pem } = json;
        if (typeof projectId !== 'string' || typeof clientEmail !== 'string' || typeof pem !== 'string') continue;
        const key = privateKeyFrom(pem);
        if (!key) continue;
        return { projectId, clientEmail, key };
    }
    return null;
}

/**
 * FCM settings, like apns().
 * @returns {{config: {serviceAccount: {projectId, clientEmail, key}, origin: string, tokenUrl: string, testOrigin: boolean}|null, problem: string|null, ignored: string[]}}
 */
function fcm(env = process.env) {
    const ignored = [];
    if (!env.FCM_SERVICE_ACCOUNT) return { config: null, problem: 'no FCM_SERVICE_ACCOUNT', ignored };
    const serviceAccount = serviceAccountFrom(env.FCM_SERVICE_ACCOUNT);
    if (!serviceAccount) {
        return { config: null, problem: 'FCM_SERVICE_ACCOUNT is not a service account JSON with a readable private key', ignored };
    }
    const origin = testUrl(env, 'PUSH_FCM_ORIGIN');
    const tokenUrl = testUrl(env, 'PUSH_FCM_TOKEN_URL');
    for (const h of [origin, tokenUrl]) if (h.ignored) ignored.push(h.ignored);
    return {
        config: {
            serviceAccount,
            origin: origin.url ? origin.url.origin : FCM_ORIGIN,
            tokenUrl: tokenUrl.url ? tokenUrl.url.href : FCM_TOKEN_URL,
            testOrigin: Boolean(origin.url || tokenUrl.url)
        },
        problem: null,
        ignored
    };
}

module.exports = {
    enabled, widgetEnabled, apns, fcm, pemFrom, privateKeyFrom, serviceAccountFrom,
    DEFAULT_TEAM_ID, DEFAULT_TOPIC, APNS_ORIGINS, FCM_ORIGIN, FCM_TOKEN_URL
};
