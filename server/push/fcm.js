/**
 * FCM sender (HTTP v1, global fetch, no dependency). The service account's
 * key signs an RS256 assertion for an OAuth2 access token
 * (scope firebase.messaging), cached until a minute before it expires;
 * then POST /v1/projects/<project_id>/messages:send.
 *
 * send(device, {body, lobbyId, host?} | {kind: 'test', title, body})
 * resolves (never rejects) to
 *   {ok, status, reason, remove}
 * (`reason`: the FcmError errorCode when the answer has one, such as
 * UNREGISTERED, else the error status)
 * where `remove` says the registration token is dead: 404 whose details
 * carry UNREGISTERED (or that names the token), or 400 INVALID_ARGUMENT
 * that names the token; a bare 404 NOT_FOUND keeps the row. A 401
 * drops the cached access token. The message is contract/README.md "Game
 * notifications (push)". Never log a token.
 */

'use strict';

const { signJwt } = require('./jwt');

const SCOPE = 'https://www.googleapis.com/auth/firebase.messaging';
const REQUEST_TIMEOUT_MS = 10000;

/** The FCM v1 message: a new-game notification, or the Settings button's test (kind 'test'). */
function message(token, { kind, title, body, lobbyId, host }) {
    if (kind === 'test') {
        return {
            token,
            notification: { title, body },
            data: { kind: 'test' },
            android: {
                ttl: '600s',
                priority: 'HIGH',
                collapse_key: 'test-push',
                notification: { channel_id: 'new_games', tag: 'test-push' }
            }
        };
    }
    return {
        token,
        notification: { title: 'BAB Online', body },
        data: { kind: 'newGame', lobbyId: String(lobbyId), ...(host && { host: String(host) }) },
        android: {
            ttl: '600s',
            priority: 'HIGH',
            collapse_key: 'new-game',
            notification: { channel_id: 'new_games', tag: 'new-game' }
        }
    };
}

/** The FcmError errorCode in an error body (UNREGISTERED, SENDER_ID_MISMATCH...), or null. */
function errorCode(error) {
    const details = Array.isArray(error?.details) ? error.details : [];
    const hit = details.find((d) => typeof d?.errorCode === 'string');
    return hit ? hit.errorCode : null;
}

/** Does an FCM error body say the registration token itself is bad? */
function namesToken(error) {
    const details = Array.isArray(error?.details) ? error.details : [];
    for (const d of details) {
        if (d?.errorCode === 'UNREGISTERED') return true;
        for (const v of Array.isArray(d?.fieldViolations) ? d.fieldViolations : []) {
            if (v?.field === 'message.token') return true;
        }
    }
    return /registration token/i.test(String(error?.message || ''));
}

/**
 * @param {{serviceAccount: {projectId, clientEmail, key}, origin, tokenUrl}} config - server/push/config.js fcm()
 * @param {{now?: () => number, fetchImpl?: Function, timeoutMs?: number}} [options]
 */
function createFcmSender(config, { now = Date.now, fetchImpl = (...a) => fetch(...a), timeoutMs = REQUEST_TIMEOUT_MS } = {}) {
    const { serviceAccount: { projectId, clientEmail, key }, origin, tokenUrl } = config;
    let access = null;
    let pending = null;

    async function fetchAccessToken() {
        const iat = Math.floor(now() / 1000);
        const assertion = signJwt({ alg: 'RS256', typ: 'JWT' }, { iss: clientEmail, scope: SCOPE, aud: tokenUrl, iat, exp: iat + 3600 }, key);
        const res = await fetchImpl(tokenUrl, {
            method: 'POST',
            headers: { 'content-type': 'application/x-www-form-urlencoded' },
            body: new URLSearchParams({ grant_type: 'urn:ietf:params:oauth:grant-type:jwt-bearer', assertion }).toString(),
            signal: AbortSignal.timeout(timeoutMs)
        });
        const json = await res.json().catch(() => null);
        if (!res.ok || typeof json?.access_token !== 'string') {
            throw new Error(`oauth ${res.status}${json?.error ? ` ${json.error}` : ''}`);
        }
        const lifeS = Number(json.expires_in) > 0 ? Number(json.expires_in) : 3600;
        access = { token: json.access_token, expiresAt: now() + lifeS * 1000 };
        return access.token;
    }

    function accessToken() {
        if (access && now() < access.expiresAt - 60000) return Promise.resolve(access.token);
        if (!pending) pending = fetchAccessToken().finally(() => { pending = null; });
        return pending;
    }

    async function send(device, notification) {
        let bearer;
        try {
            bearer = await accessToken();
        } catch (error) {
            return { ok: false, status: 0, reason: error.message, remove: false };
        }
        let res;
        try {
            res = await fetchImpl(`${origin}/v1/projects/${encodeURIComponent(projectId)}/messages:send`, {
                method: 'POST',
                headers: { authorization: `Bearer ${bearer}`, 'content-type': 'application/json' },
                body: JSON.stringify({ message: message(device.token, notification) }),
                signal: AbortSignal.timeout(timeoutMs)
            });
        } catch (error) {
            return { ok: false, status: 0, reason: error.name === 'TimeoutError' ? 'timeout' : (error.code || 'request failed'), remove: false };
        }
        if (res.ok) return { ok: true, status: res.status, reason: null, remove: false };
        const json = await res.json().catch(() => null);
        const error = json?.error || {};
        if (res.status === 401) access = null;
        // Only an answer about the token deletes the row: a bare 404
        // NOT_FOUND (a wrong project path, say) would otherwise drop every
        // Android device tried
        const remove = (res.status === 404 && namesToken(error))
            || (res.status === 400 && error.status === 'INVALID_ARGUMENT' && namesToken(error));
        return { ok: false, status: res.status, reason: errorCode(error) || error.status || null, remove };
    }

    return { platform: 'fcm', send, close() {} };
}

module.exports = { createFcmSender, message, SCOPE };
