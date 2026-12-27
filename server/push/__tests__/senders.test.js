/**
 * The APNs sender against a local h2c fake (node's http2 server, no TLS;
 * a runtime-generated P-256 key) and the FCM sender against a local HTTP
 * fake (OAuth token endpoint + messages:send, a runtime-generated RSA key),
 * plus the env parsing of server/push/config.js. No key or token-shaped
 * literal is in this file: keys are generated, hosts are 127.0.0.1.
 */

'use strict';

const crypto = require('crypto');
const http = require('http');
const http2 = require('http2');
const { createApnsSender } = require('../apns');
const { createFcmSender } = require('../fcm');
const { verifyJwt } = require('../jwt');
const config = require('../config');

const ec = () => crypto.generateKeyPairSync('ec', { namedCurve: 'prime256v1' });
const rsa = () => crypto.generateKeyPairSync('rsa', { modulusLength: 2048 });
const pemOf = (key) => key.export({ type: 'pkcs8', format: 'pem' });
const HEX = 'ab'.repeat(32);

// ------------------------------------------------------------------ APNs

describe('APNs sender (h2c fake)', () => {
    let server;
    let origin;
    let requests;
    let answer;
    const { privateKey, publicKey } = ec();

    beforeAll(async () => {
        server = http2.createServer();
        server.on('stream', (stream, headers) => {
            const chunks = [];
            stream.on('data', (c) => chunks.push(c));
            stream.on('end', () => {
                const req = { headers, body: JSON.parse(Buffer.concat(chunks).toString('utf8')) };
                requests.push(req);
                const [status, body] = answer(req);
                stream.respond({ ':status': status, 'content-type': 'application/json' });
                stream.end(body ? JSON.stringify(body) : undefined);
            });
        });
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        origin = `http://127.0.0.1:${server.address().port}`;
    });

    afterAll(async () => {
        await new Promise((resolve) => server.close(resolve));
    });

    beforeEach(() => {
        requests = [];
        answer = () => [200, null];
    });

    const make = (opts) => createApnsSender({
        key: privateKey, keyId: 'KEYID12345', teamId: '9SYNY7K2HE', topic: 'com.bab-online.BABOnline',
        origins: { production: origin, sandbox: origin }
    }, opts);

    test('headers, a valid ES256 provider token and the payload', async () => {
        const sender = make({ now: () => 1_800_000_000_000 });
        const res = await sender.send({ token: HEX, environment: 'production' }, { body: 'alice is starting a game!', lobbyId: 'lobby-1', host: 'alice' });
        sender.close();
        expect(res).toEqual({ ok: true, status: 200, reason: null, remove: false });
        expect(requests).toHaveLength(1);
        const { headers, body } = requests[0];
        expect(headers[':method']).toBe('POST');
        expect(headers[':path']).toBe(`/3/device/${HEX}`);
        expect(headers['apns-push-type']).toBe('alert');
        expect(headers['apns-priority']).toBe('10');
        expect(headers['apns-topic']).toBe('com.bab-online.BABOnline');
        expect(headers['apns-expiration']).toBe(String(1_800_000_000 + 600));
        expect(headers['apns-collapse-id']).toBe('new-game');
        expect(body).toEqual({
            aps: { alert: { body: 'alice is starting a game!' }, sound: 'default', 'thread-id': 'new-games' },
            kind: 'newGame', lobbyId: 'lobby-1', host: 'alice'
        });
        const [scheme, jwt] = headers.authorization.split(' ');
        expect(scheme).toBe('bearer');
        const decoded = verifyJwt(jwt, publicKey);
        expect(decoded).toEqual({ header: { alg: 'ES256', kid: 'KEYID12345' }, claims: { iss: '9SYNY7K2HE', iat: 1_800_000_000 } });
        // and another key does not verify it
        expect(verifyJwt(jwt, ec().publicKey)).toBeNull();
    });

    test('the Settings button\'s test (kind test): a titled alert with no lobby, its own collapse id', async () => {
        const sender = make();
        const res = await sender.send({ token: HEX, environment: 'sandbox' }, require('../testPush').TEST_NOTIFICATION);
        sender.close();
        expect(res).toEqual({ ok: true, status: 200, reason: null, remove: false });
        const { headers, body } = requests[0];
        expect(headers['apns-collapse-id']).toBe('test-push');
        expect(headers['apns-push-type']).toBe('alert');
        expect(body).toEqual({
            aps: { alert: { title: 'BAB Online', body: 'Test notification: game notifications work on this device.' }, sound: 'default', 'thread-id': 'test' },
            kind: 'test'
        });
    });

    test('the provider token is reused for 50 minutes, then re-signed', async () => {
        let t = 1_800_000_000_000;
        const sender = make({ now: () => t });
        const tokenOf = async () => {
            await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
            return requests.at(-1).headers.authorization;
        };
        const first = await tokenOf();
        t += 49 * 60 * 1000;
        expect(await tokenOf()).toBe(first);
        t += 60 * 1000;
        const third = await tokenOf();
        sender.close();
        expect(third).not.toBe(first);
        expect(verifyJwt(third.split(' ')[1], publicKey).claims.iat).toBe(Math.floor(t / 1000));
    });

    test('410 and 400 BadDeviceToken / DeviceTokenNotForTopic mark the device for removal; other failures do not', async () => {
        const sender = make();
        const cases = [
            [410, { reason: 'Unregistered' }, true],
            [400, { reason: 'BadDeviceToken' }, true],
            [400, { reason: 'DeviceTokenNotForTopic' }, true],
            [400, { reason: 'BadCollapseId' }, false],
            [429, { reason: 'TooManyRequests' }, false],
            [500, { reason: 'InternalServerError' }, false],
        ];
        for (const [status, body, remove] of cases) {
            answer = () => [status, body];
            const res = await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
            expect({ status, res }).toEqual({ status, res: { ok: false, status, reason: body.reason, remove } });
        }
        sender.close();
    });

    test('403 ExpiredProviderToken drops a provider token at least 20 minutes old: the next send signs a new one', async () => {
        let t = 1_800_000_000_000;
        const sender = make({ now: () => t });
        await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        const first = requests[0].headers.authorization;
        answer = () => [403, { reason: 'ExpiredProviderToken' }];
        t += 20 * 60 * 1000;
        await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        answer = () => [200, null];
        t += 1000;
        await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        sender.close();
        expect(requests[1].headers.authorization).toBe(first);
        expect(requests[2].headers.authorization).not.toBe(first);
    });

    test('403 InvalidProviderToken: never re-signed more than once in 20 minutes (TooManyProviderTokenUpdates), one warning per token', async () => {
        let t = 1_800_000_000_000;
        const warn = jest.fn();
        const sender = make({ now: () => t, log: { warn } });
        answer = () => [403, { reason: 'InvalidProviderToken' }];
        for (let i = 0; i < 5; i++) {
            const res = await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
            expect(res).toEqual({ ok: false, status: 403, reason: 'InvalidProviderToken', remove: false });
            t += 1000;
        }
        expect(new Set(requests.map((r) => r.headers.authorization)).size).toBe(1);
        expect(warn).toHaveBeenCalledTimes(1);
        expect(warn.mock.calls[0][0]).toMatch(/APNS_KEY_ID/);
        // 20 minutes after it was signed: one new token, and one more warning for it
        t = 1_800_000_000_000 + 20 * 60 * 1000;
        await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        sender.close();
        const tokens = requests.map((r) => r.headers.authorization);
        expect(new Set(tokens).size).toBe(2);
        expect(tokens.at(-1)).not.toBe(tokens[0]);
        expect(warn).toHaveBeenCalledTimes(2);
    });

    test('apns-topic: the configured topic, except a Debug Mac build (macos + sandbox) gets <topic>.dev', async () => {
        const sender = make();
        const rows = [
            { platform: 'ios', environment: 'production' },
            { platform: 'ios', environment: 'sandbox' },
            { platform: 'macos', environment: 'production' },
            { platform: 'macos', environment: 'sandbox' },
        ];
        for (const row of rows) await sender.send({ token: HEX, ...row }, { body: 'x', lobbyId: 'l' });
        sender.close();
        expect(requests.map((r) => r.headers['apns-topic'])).toEqual([
            'com.bab-online.BABOnline', 'com.bab-online.BABOnline', 'com.bab-online.BABOnline', 'com.bab-online.BABOnline.dev'
        ]);
    });

    test('a widget nudge: push type widgets, priority 5, the widgets topic after the bundle id\'s, and no name or text', async () => {
        const sender = make({ now: () => 1_800_000_000_000 });
        const rows = [
            { platform: 'ios', environment: 'production' },
            { platform: 'ios', environment: 'sandbox' },
            { platform: 'macos', environment: 'production' },
            { platform: 'macos', environment: 'sandbox' },
        ];
        for (const row of rows) {
            expect(await sender.send({ token: HEX, username: 'alice', ...row }, require('../widgetPush').NUDGE)).toEqual({ ok: true, status: 200, reason: null, remove: false });
        }
        sender.close();
        expect(requests.map((r) => r.headers['apns-topic'])).toEqual([
            'com.bab-online.BABOnline.push-type.widgets', 'com.bab-online.BABOnline.push-type.widgets',
            'com.bab-online.BABOnline.push-type.widgets', 'com.bab-online.BABOnline.dev.push-type.widgets'
        ]);
        for (const { headers, body } of requests) {
            expect(headers).toMatchObject({
                ':method': 'POST', ':path': `/3/device/${HEX}`, 'apns-push-type': 'widgets', 'apns-priority': '5',
                'apns-collapse-id': 'widget', 'apns-expiration': String(1_800_000_000 + 600), 'content-type': 'application/json'
            });
            expect(verifyJwt(headers.authorization.split(' ')[1], publicKey)).toBeTruthy();
            expect(body).toEqual({ aps: { 'content-changed': true } });
        }
    });

    test('sandbox and production rows go to their own origin', async () => {
        const seen = [];
        const other = http2.createServer();
        other.on('stream', (stream) => { seen.push('sandbox'); stream.respond({ ':status': 200 }); stream.end(); });
        await new Promise((resolve) => other.listen(0, '127.0.0.1', resolve));
        const sender = createApnsSender({
            key: privateKey, keyId: 'K', teamId: 'T', topic: 'com.bab-online.BABOnline',
            origins: { production: origin, sandbox: `http://127.0.0.1:${other.address().port}` }
        });
        await sender.send({ token: HEX, environment: 'sandbox' }, { body: 'x', lobbyId: 'l' });
        await sender.send({ token: HEX, environment: 'production' }, { body: 'x', lobbyId: 'l' });
        sender.close();
        await new Promise((resolve) => other.close(resolve));
        expect(seen).toEqual(['sandbox']);
        expect(requests).toHaveLength(1);
    });

    test('a refused connection resolves as a failure, never throws, never removes', async () => {
        const closed = http2.createServer();
        await new Promise((resolve) => closed.listen(0, '127.0.0.1', resolve));
        const port = closed.address().port;
        await new Promise((resolve) => closed.close(resolve));
        const sender = createApnsSender({ key: privateKey, keyId: 'K', teamId: 'T', topic: 'x', origins: { production: `http://127.0.0.1:${port}`, sandbox: `http://127.0.0.1:${port}` } });
        const res = await sender.send({ token: HEX }, { body: 'x', lobbyId: 'l' });
        sender.close();
        expect(res.ok).toBe(false);
        expect(res.remove).toBe(false);
    });
});

// ------------------------------------------------------------------ FCM

describe('FCM sender (HTTP fake)', () => {
    let server;
    let base;
    let calls;
    let sendAnswer;
    let tokenAnswer;
    const { privateKey, publicKey } = rsa();

    beforeAll(async () => {
        server = http.createServer((req, res) => {
            const chunks = [];
            req.on('data', (c) => chunks.push(c));
            req.on('end', () => {
                const body = Buffer.concat(chunks).toString('utf8');
                calls.push({ method: req.method, url: req.url, headers: req.headers, body });
                const [status, json] = req.url === '/token' ? tokenAnswer() : sendAnswer();
                res.writeHead(status, { 'content-type': 'application/json' });
                res.end(JSON.stringify(json));
            });
        });
        await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
        base = `http://127.0.0.1:${server.address().port}`;
    });

    afterAll(async () => {
        await new Promise((resolve) => server.close(resolve));
    });

    let accessN;
    beforeEach(() => {
        calls = [];
        accessN = 0;
        tokenAnswer = () => [200, { access_token: `access-${++accessN}`, expires_in: 3600, token_type: 'Bearer' }];
        sendAnswer = () => [200, { name: 'projects/demo-project/messages/1' }];
    });

    const make = (opts) => createFcmSender({
        serviceAccount: { projectId: 'demo-project', clientEmail: 'push@demo-project.iam.example.invalid', key: privateKey },
        origin: base, tokenUrl: `${base}/token`
    }, opts);

    test('OAuth: an RS256 assertion for the firebase.messaging scope, then the v1 message', async () => {
        const sender = make({ now: () => 1_800_000_000_000 });
        const res = await sender.send({ token: 'fcm-registration-token' }, { body: 'alice is starting a game!', lobbyId: 'lobby-1', host: 'alice' });
        expect(res).toEqual({ ok: true, status: 200, reason: null, remove: false });
        expect(calls.map((c) => c.url)).toEqual(['/token', '/v1/projects/demo-project/messages:send']);

        const form = new URLSearchParams(calls[0].body);
        expect(form.get('grant_type')).toBe('urn:ietf:params:oauth:grant-type:jwt-bearer');
        const decoded = verifyJwt(form.get('assertion'), publicKey);
        expect(decoded.header).toEqual({ alg: 'RS256', typ: 'JWT' });
        expect(decoded.claims).toEqual({
            iss: 'push@demo-project.iam.example.invalid',
            scope: 'https://www.googleapis.com/auth/firebase.messaging',
            aud: `${base}/token`, iat: 1_800_000_000, exp: 1_800_000_000 + 3600
        });

        expect(calls[1].headers.authorization).toBe('Bearer access-1');
        expect(JSON.parse(calls[1].body)).toEqual({
            message: {
                token: 'fcm-registration-token',
                notification: { title: 'BAB Online', body: 'alice is starting a game!' },
                data: { kind: 'newGame', lobbyId: 'lobby-1', host: 'alice' },
                android: { ttl: '600s', priority: 'HIGH', collapse_key: 'new-game', notification: { channel_id: 'new_games', tag: 'new-game' } }
            }
        });
    });

    test('the Settings button\'s test (kind test): title, body, data kind test, its own collapse key', async () => {
        const sender = make();
        await sender.send({ token: 'fcm-registration-token' }, require('../testPush').TEST_NOTIFICATION);
        expect(JSON.parse(calls.at(-1).body)).toEqual({
            message: {
                token: 'fcm-registration-token',
                notification: { title: 'BAB Online', body: 'Test notification: game notifications work on this device.' },
                data: { kind: 'test' },
                android: { ttl: '600s', priority: 'HIGH', collapse_key: 'test-push', notification: { channel_id: 'new_games', tag: 'test-push' } }
            }
        });
    });

    test('the access token is cached until a minute before it expires', async () => {
        let t = 1_800_000_000_000;
        const sender = make({ now: () => t });
        await sender.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
        t += 58 * 60 * 1000;
        await sender.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
        t += 60 * 1000;
        await sender.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
        expect(calls.filter((c) => c.url === '/token')).toHaveLength(2);
        expect(calls.filter((c) => c.url !== '/token').map((c) => c.headers.authorization)).toEqual(['Bearer access-1', 'Bearer access-1', 'Bearer access-2']);
    });

    test('404 UNREGISTERED and 400 INVALID_ARGUMENT naming the token remove the device; other errors (a bare 404 NOT_FOUND too) do not', async () => {
        const sender = make();
        const cases = [
            [404, { error: { code: 404, status: 'NOT_FOUND', message: 'Requested entity was not found.', details: [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' }] } }, true],
            [400, { error: { code: 400, status: 'INVALID_ARGUMENT', message: 'The registration token is not a valid FCM registration token', details: [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'INVALID_ARGUMENT' }] } }, true],
            [400, { error: { code: 400, status: 'INVALID_ARGUMENT', message: 'Invalid value', details: [{ '@type': 'type.googleapis.com/google.rpc.BadRequest', fieldViolations: [{ field: 'message.token', description: 'Invalid registration token' }] }] } }, true],
            [400, { error: { code: 400, status: 'INVALID_ARGUMENT', message: 'Invalid JSON payload received.', details: [{ '@type': 'type.googleapis.com/google.rpc.BadRequest', fieldViolations: [{ field: 'message.android.ttl' }] }] } }, false],
            [404, { error: { code: 404, status: 'NOT_FOUND', message: 'Requested entity was not found.' } }, false],
            [404, { error: { code: 404, status: 'NOT_FOUND', message: 'Requested entity was not found.', details: [] } }, false],
            [429, { error: { code: 429, status: 'RESOURCE_EXHAUSTED', message: 'Quota exceeded' } }, false],
            [503, { error: { code: 503, status: 'UNAVAILABLE', message: 'Try later' } }, false],
        ];
        for (const [status, json, remove] of cases) {
            sendAnswer = () => [status, json];
            const res = await sender.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
            expect({ status, ok: res.ok, remove: res.remove }).toEqual({ status, ok: false, remove });
            // the reason is the FcmError code when there is one, else the status
            const code = json.error.details?.find((d) => d.errorCode)?.errorCode;
            expect({ status, reason: res.reason }).toEqual({ status, reason: code || json.error.status });
        }
    });

    test('a 401 drops the access token; an OAuth failure is a failed send, not a throw', async () => {
        const sender = make();
        sendAnswer = () => [401, { error: { code: 401, status: 'UNAUTHENTICATED' } }];
        await sender.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
        sendAnswer = () => [200, {}];
        await sender.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
        expect(calls.filter((c) => c.url === '/token')).toHaveLength(2);

        const broken = make();
        tokenAnswer = () => [400, { error: 'invalid_grant' }];
        const res = await broken.send({ token: 'a' }, { body: 'x', lobbyId: 'l' });
        expect(res).toEqual({ ok: false, status: 0, reason: 'oauth 400 invalid_grant', remove: false });
    });
});

// ------------------------------------------------------------------ config

describe('config (env parsing)', () => {
    const ecPem = pemOf(ec().privateKey);

    test('APNS_KEY as PEM, with literal \\n escapes, or base64; defaults for team and topic', () => {
        for (const value of [ecPem, ecPem.replace(/\n/g, '\\n'), Buffer.from(ecPem).toString('base64')]) {
            const { config: c, problem } = config.apns({ APNS_KEY: value, APNS_KEY_ID: 'K1' });
            expect(problem).toBeNull();
            expect(c.key.asymmetricKeyType).toBe('ec');
            expect([c.keyId, c.teamId, c.topic]).toEqual(['K1', '9SYNY7K2HE', 'com.bab-online.BABOnline']);
            expect(c.origins).toEqual({ production: 'https://api.push.apple.com', sandbox: 'https://api.sandbox.push.apple.com' });
        }
        expect(config.apns({ APNS_KEY: ecPem, APNS_KEY_ID: 'K', APNS_TEAM_ID: 'TEAM', APNS_TOPIC: 'x.y' }).config).toMatchObject({ teamId: 'TEAM', topic: 'x.y' });
    });

    test('missing or unreadable credentials: no config, a reason without the key', () => {
        expect(config.apns({}).problem).toBe('no APNS_KEY / APNS_KEY_ID');
        expect(config.apns({ APNS_KEY: ecPem }).config).toBeNull();
        const bad = config.apns({ APNS_KEY: 'not a key', APNS_KEY_ID: 'K' });
        expect(bad.config).toBeNull();
        expect(bad.problem).toMatch(/not a readable EC private key/);
        // an RSA key is not an APNs key
        expect(config.apns({ APNS_KEY: pemOf(rsa().privateKey), APNS_KEY_ID: 'K' }).config).toBeNull();
    });

    test('test origins only off production and only on localhost / 127.0.0.1', () => {
        const base = { APNS_KEY: ecPem, APNS_KEY_ID: 'K' };
        expect(config.apns({ ...base, PUSH_APNS_ORIGIN: 'http://127.0.0.1:38123' }).config.origins).toEqual({ production: 'http://127.0.0.1:38123', sandbox: 'http://127.0.0.1:38123' });
        expect(config.apns({ ...base, PUSH_APNS_ORIGIN: 'http://localhost:38123', NODE_ENV: 'development' }).config.testOrigin).toBe(true);
        const prod = config.apns({ ...base, PUSH_APNS_ORIGIN: 'http://127.0.0.1:38123', NODE_ENV: 'production' });
        expect(prod.config.origins.production).toBe('https://api.push.apple.com');
        expect(prod.ignored).toEqual(['PUSH_APNS_ORIGIN is ignored in production']);
        const remote = config.apns({ ...base, PUSH_APNS_ORIGIN: 'https://push.example.invalid' });
        expect(remote.config.origins.production).toBe('https://api.push.apple.com');
        expect(remote.ignored).toEqual(['PUSH_APNS_ORIGIN must be http(s) on localhost or 127.0.0.1']);
    });

    test('FCM_SERVICE_ACCOUNT raw or base64; the test hooks; a broken one is refused', () => {
        const json = JSON.stringify({ type: 'service_account', project_id: 'demo-project', client_email: 'push@demo-project.iam.example.invalid', private_key: pemOf(rsa().privateKey) });
        for (const value of [json, Buffer.from(json).toString('base64')]) {
            const { config: c } = config.fcm({ FCM_SERVICE_ACCOUNT: value });
            expect(c.serviceAccount).toMatchObject({ projectId: 'demo-project', clientEmail: 'push@demo-project.iam.example.invalid' });
            expect([c.origin, c.tokenUrl]).toEqual(['https://fcm.googleapis.com', 'https://oauth2.googleapis.com/token']);
        }
        const hooked = config.fcm({ FCM_SERVICE_ACCOUNT: json, PUSH_FCM_ORIGIN: 'http://127.0.0.1:38001', PUSH_FCM_TOKEN_URL: 'http://127.0.0.1:38001/token' }).config;
        expect([hooked.origin, hooked.tokenUrl]).toEqual(['http://127.0.0.1:38001', 'http://127.0.0.1:38001/token']);
        expect(config.fcm({}).problem).toBe('no FCM_SERVICE_ACCOUNT');
        expect(config.fcm({ FCM_SERVICE_ACCOUNT: '{"project_id":"p"}' }).config).toBeNull();
    });

    test('NEW_GAME_PUSH: on unless false / off / 0 / no / disabled', () => {
        expect(config.enabled({})).toBe(true);
        expect(config.enabled({ NEW_GAME_PUSH: 'true' })).toBe(true);
        for (const v of ['false', 'off', '0', 'no', 'disabled', ' FALSE ']) expect(config.enabled({ NEW_GAME_PUSH: v })).toBe(false);
    });
});
