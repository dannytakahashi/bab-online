/**
 * Express routes
 */

const express = require('express');
const { getDB } = require('../database');
const { healthHandler } = require('./health');
const { logger } = require('../utils/logger');
const router = express.Router();

// Deploy measurement (docs/claude/server-infra.md, Deploys): the first 200
// from /ready is when Railway's healthcheck can pass and switch traffic to
// this instance; logged once per process
let readyLogged = false;

// The main page (`/`, the built client/dist/index.html) is served by
// server/staticAssets.js, mounted before these routes

// The public pages (/support, /privacy, /terms, /delete-account): ./pages.js
router.use(require('./pages'));

// Apple App Site Association — links iOS app with this domain for password autofill
router.get('/.well-known/apple-app-site-association', (req, res) => {
    res.set('Content-Type', 'application/json');
    res.json({
        webcredentials: {
            apps: ['9SYNY7K2HE.com.bab-online.BABOnline']
        }
    });
});

// Digital Asset Links — the Android app and this site share saved passwords (no
// App Links). The fingerprint is Google Play's app signing key (Play Console, App
// signing), which signs what people install; the upload key never reaches a phone.
// A different key here breaks the sharing: it must be served as JSON, 200, no redirect
router.get('/.well-known/assetlinks.json', (req, res) => {
    const relation = ['delegate_permission/common.get_login_creds'];
    res.set('Content-Type', 'application/json');
    res.json([
        { relation, target: { namespace: 'web', site: 'https://babonline.io' } },
        {
            relation,
            target: {
                namespace: 'android_app',
                package_name: 'com.babonline.android',
                sha256_cert_fingerprints: [
                    '92:F1:C7:91:B5:82:57:F8:B6:35:98:76:87:B0:1B:87:B0:9E:28:7A:EA:7D:41:8F:C4:B1:53:D0:17:D9:C6:B9'
                ]
            }
        }
    ]);
});

// Health check endpoint - is the server running? Always 200, plus the DB
// state and live counts (routes/health.js)
router.get('/health', healthHandler);

/**
 * Deploy survival (LIVE_PERSIST=on, persist/liveStore.js ready()): false
 * while the store's boot sweep (adopting the tables the old instance
 * released) has not finished its first pass, at most 20 s after it
 * started; true otherwise (off, write, 'on' without the unique index) and
 * if the store cannot be read.
 */
function liveGamesReady() {
    try {
        return require('../game/persist/liveStore').getLiveStore().ready() !== false;
    } catch {
        return true;
    }
}

// Readiness check - is the server ready to accept traffic? 200 once connectDB
// has connected and Mongo answers a ping: the Railway deploy healthcheck
// (.railway/railway.ts). With LIVE_PERSIST=on, also once the boot sweep is
// done (503 {checks: {database: 'ok', liveGames: 'sweeping'}} until then,
// 20 s at most), so the new deploy takes traffic with the released tables
// already adopted; it never waits on a table another live instance holds
router.get('/ready', async (req, res) => {
    try {
        // Check database connection
        const db = getDB();
        if (!db) {
            throw new Error('Database not connected');
        }

        await db.admin().ping();

        if (!liveGamesReady()) {
            res.status(503).json({
                status: 'not ready',
                checks: {
                    database: 'ok',
                    liveGames: 'sweeping'
                }
            });
            return;
        }

        if (!readyLogged) {
            readyLogged = true;
            logger.info('Ready: first 200', { at: new Date().toISOString() });
        }
        res.json({
            status: 'ready',
            checks: {
                database: 'ok'
            }
        });
    } catch (error) {
        res.status(503).json({
            status: 'not ready',
            checks: {
                database: 'failed'
            },
            error: error.message
        });
    }
});

// Liveness check - is the server alive and not deadlocked?
router.get('/live', (req, res) => {
    res.json({ status: 'alive' });
});

module.exports = router;
