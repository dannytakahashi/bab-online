/**
 * POST /api/widget/games: the open lobbies, games in progress and running
 * tournaments for the Home Screen / Lock Screen / desktop widget (the iOS
 * and Mac apps' BABOnlineWidget extension). Plain HTTP, not the socket
 * contract: a widget has no socket.
 *
 *   Authorization: Bearer <the device's saved session token>
 *   {username, push?: {token, platform: 'ios' | 'macos', environment?: 'sandbox' | 'production'}}
 *
 *   200  contract/widget/games-v1.json (game/widgetList.js)
 *   400  {error: 'badRequest'}   not JSON, a wrong type, a body over BODY_LIMIT
 *   401  {error: 'signedOut'}    no account by that exact name with that live
 *                                session. One answer for an unknown name, a
 *                                wrong, revoked or expired token, a merged,
 *                                renamed or deleted account and a missing
 *                                header, so it says nothing about accounts
 *   429  {error: 'slowDown'}     over a limit (Retry-After in seconds)
 *   503  {error: 'unavailable'}  no database
 * Every answer is Cache-Control: no-store.
 *
 * The session is only read (sessionTokens.hasLiveSession): this route NEVER
 * writes the user document, so it neither extends, migrates nor rotates a
 * session, and an account that only a widget asks for still expires. The one
 * thing written is the widget's own push address, when `push` is there
 * (push/widgetDevices.js: rarely, not per request). A write that fails is
 * logged and the lists are still answered.
 *
 * Limits (rateLimiter buckets; in memory):
 *   - widgetIp, per client address (utils/clientIp; IPv6 by its /64), every
 *     request, before the body is read. A home has several people with
 *     several devices with several widgets behind one address, all woken by
 *     one push, so it is wide;
 *   - widgetFailedIp, per client address, charged for a 401 only and much
 *     tighter: over it the address is refused before any database read.
 *     When its map is full of failing addresses, one that is not in it is
 *     let through (widgetIp still counts it), so a host with many IPv6 /64s
 *     cannot lock every other widget out;
 *   - widgetAccount, per account, only once the session checked out, so
 *     nobody without it can use up a player's budget.
 * An address that cannot be told (clientIp null) counts under one shared key
 * in widgetIp and has no widgetFailedIp key.
 *
 * No cookie is read and no CORS header is sent, so a web page elsewhere can
 * neither call it as the player nor read an answer. The token and the
 * Authorization header are never logged, nor is a body.
 */

'use strict';

const express = require('express');
const Joi = require('joi');
const { getClientIp, ipBucketKey } = require('../utils/clientIp');
const { hashToken, hasLiveSession } = require('../utils/sessionTokens');
const { createModuleLogger } = require('../utils/logger');
const widgetList = require('../game/widgetList');
const devices = require('../push/devices');
const widgetDevices = require('../push/widgetDevices');
const widgetPush = require('../push/widgetPush');
const defaultLimiter = require('../socket/rateLimiter');

const logger = createModuleLogger('widget');

const BODY_LIMIT = '2kb';
const STATUS = Object.freeze({ badRequest: 400, signedOut: 401, slowDown: 429, unavailable: 503 });

// Strict (no conversion): an object where a string belongs is refused here,
// so no query operator ever reaches Mongo. Unknown keys are ignored
const REQUEST = Joi.object({
    username: Joi.string().min(1).max(100).required(),
    push: Joi.object({
        token: Joi.string().pattern(/^[0-9a-fA-F]+$/).min(2).max(512).required(),
        platform: Joi.string().valid('ios', 'macos').required(),
        environment: Joi.string().valid('sandbox', 'production').default('production')
    }).unknown(true).allow(null)
}).unknown(true).required();

const BEARER = /^Bearer ([\x21-\x7e]{1,200})$/i;
const SESSION_PROJECTION = Object.freeze({ _id: 0, username: 1, mergedInto: 1, sessionToken: 1, sessionTokens: 1 });

/**
 * @param {Object} deps
 * @param {() => Object|null} deps.getUsersCollection
 * @param {() => Object|null} [deps.getWidgetDevicesCollection]
 * @param {Object} [deps.limiter] - {peek, take} (socket/rateLimiter)
 * @param {() => number} [deps.now]
 */
function createWidgetRouter({ getUsersCollection, getWidgetDevicesCollection = widgetDevices.collection, limiter = defaultLimiter, now = () => Date.now() }) {
    const router = express.Router();
    const json = express.json({ limit: BODY_LIMIT, strict: true, type: () => true });

    function refuse(res, error, retryAfterMs = 0) {
        if (retryAfterMs > 0) res.setHeader('Retry-After', String(Math.ceil(retryAfterMs / 1000)));
        res.status(STATUS[error]).json({ error });
    }

    /** `username`'s account while `hash` is one of its live sessions, else null. Read only. */
    async function signedIn(users, username, hash) {
        const user = await users.findOne({ username }, { projection: SESSION_PROJECTION });
        return user && !user.mergedInto && hasLiveSession(user, hash, new Date(now())) ? user : null;
    }

    /** Keep the widget's push address. Never throws. */
    async function notePush(users, username, hash, push) {
        const coll = getWidgetDevicesCollection();
        if (!coll) return;
        const { platform, environment } = push;
        const token = push.token.toLowerCase();
        try {
            const res = await widgetDevices.note(coll, { username, platform, token, environment, now: new Date(now()) });
            if (!res.written) return;
            // Sign out everywhere, a deletion or a rename that ran since the
            // session was read has already cleared or moved the rows: this
            // one must not outlive it
            if (!(await signedIn(users, username, hash))) {
                await devices.unregister(coll, { username, token });
                return;
            }
            if (res.isNew || res.moved) {
                logger.info('Widget device on', { username, platform, environment, ...(res.moved && { moved: true }), ...(res.pruned && { pruned: res.pruned }) });
            }
        } catch (error) {
            logger.warn('Widget device not saved', { username, platform, error: error.message });
        }
    }

    router.post('/api/widget/games', (req, res, next) => {
        res.setHeader('Cache-Control', 'no-store');
        const ip = getClientIp({ handshake: { address: req.socket?.remoteAddress, headers: req.headers } });
        req.widgetIpKey = ip ? ipBucketKey(ip) : null;
        const all = limiter.take('widgetIp', req.widgetIpKey ?? 'unknown', now());
        if (!all.ok) return refuse(res, 'slowDown', all.retryAfterMs);
        const failed = req.widgetIpKey ? limiter.peek('widgetFailedIp', req.widgetIpKey, now()) : { ok: true };
        if (!failed.ok) return refuse(res, 'slowDown', failed.retryAfterMs);
        if (!req.is('application/json')) return refuse(res, 'badRequest');
        // (a parse error carries the raw body: never logged)
        return json(req, res, (error) => (error ? refuse(res, 'badRequest') : next()));
    }, async (req, res) => {
        const { error: invalid, value: body } = REQUEST.validate(req.body, { convert: false });
        if (invalid) return refuse(res, 'badRequest');
        const signedOut = () => {
            if (req.widgetIpKey) limiter.take('widgetFailedIp', req.widgetIpKey, now());
            return refuse(res, 'signedOut');
        };
        const token = BEARER.exec(req.headers.authorization || '')?.[1];
        if (!token) return signedOut();
        const users = getUsersCollection();
        if (!users) return refuse(res, 'unavailable');
        const hash = hashToken(token);
        try {
            const user = await signedIn(users, body.username, hash);
            if (!user) return signedOut();
            const account = limiter.take('widgetAccount', user.username, now());
            if (!account.ok) return refuse(res, 'slowDown', account.retryAfterMs);
            if (body.push) await notePush(users, user.username, hash, body.push);
            const lists = widgetList.build(user.username, now());
            // (in the same step: the nudge knows what this widget shows)
            if (body.push) widgetPush.listsRead(body.push.token.toLowerCase());
            return res.status(200).json(lists);
        } catch (error) {
            logger.error('Widget list failed', { error: error.message });
            return refuse(res, 'unavailable');
        }
    });

    return router;
}

module.exports = { createWidgetRouter, BODY_LIMIT };
