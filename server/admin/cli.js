/**
 * Shared plumbing for the admin scripts in scripts/: connect to MongoDB using
 * the same MONGO_URI as the server, show which database is targeted, and ask
 * for confirmation before writing.
 */

require('dotenv').config();
const readline = require('readline');
const { dbNameFrom, uriPathDb } = require('../config/dbName');

const DEFAULT_URI = 'mongodb://localhost:27017';
// The server's database (server/database.js): DB_NAME, else 'babonline'
const DB_NAME = dbNameFrom();

/** Replaces the password in a MongoDB URI with *** ("//user:<password>@" becomes "//user:***@"). */
function redactUri(uri) {
    return uri.replace(/\/\/([^:/@]+):([^@]+)@/, '//$1:***@');
}

/**
 * What the scripts print as "Database:". The scripts (like the server,
 * server/database.js) use DB_NAME, else `babonline`, whatever path MONGO_URI
 * names, so show the server without its path plus the database actually
 * written: "mongodb://host:27017 (database babonline)", and a path that
 * names another database as ignored.
 */
function describeTarget(uri, dbName = DB_NAME) {
    const server = redactUri(uri).replace(/^(mongodb(?:\+srv)?:\/\/[^/?]+)[^?]*/, '$1');
    const pathDb = uriPathDb(uri);
    const ignored = pathDb && pathDb !== dbName ? `; the URI's /${pathDb} is ignored` : '';
    return `${server.replace(/\?.*$/, '')} (database ${dbName}${ignored})`;
}

/**
 * The URI the scripts connect to: MONGO_URI (or .env's), else the local
 * default when it is not set at all. A MONGO_URI that is set but empty is
 * refused: it comes from a copy of a variable that is missing, as in
 * `railway run -- sh -c 'MONGO_URI="$MONGO_PUBLIC_URL" ...'` while the
 * database has no public access, and falling back to localhost there would
 * read (or with --apply write) a local database instead of production.
 */
function mongoUri(env = process.env) {
    const uri = env.MONGO_URI;
    if (uri === undefined) return DEFAULT_URI;
    if (!uri.trim()) {
        throw new Error('MONGO_URI is set but empty, so the variable it was copied from is missing ' +
            '(with railway run, check the service has it). Nothing was read or written. ' +
            'Unset MONGO_URI to use the local default (' + DEFAULT_URI + ').');
    }
    return uri;
}

async function connect() {
    const { MongoClient } = require('mongodb');
    const uri = mongoUri();
    const client = await MongoClient.connect(uri, { serverSelectionTimeoutMS: 10000 });
    const db = client.db(DB_NAME);
    return {
        client,
        uri: describeTarget(uri),
        db: {
            users: db.collection('users'),
            gameRecords: db.collection('gameRecords'),
            reports: db.collection('reports'),
            passwordResets: db.collection('passwordResets'),
            adminAudit: db.collection('adminAudit'),
            tournamentRecords: db.collection('tournamentRecords'),
            pushDevices: db.collection('pushDevices'),
            widgetDevices: db.collection('widgetDevices')
        }
    };
}

/** Resolves true only if the operator types `expected` exactly. */
function confirm(question, expected) {
    if (!process.stdin.isTTY) return Promise.resolve(false);
    const rl = readline.createInterface({ input: process.stdin, output: process.stdout });
    return new Promise(resolve => {
        rl.question(`${question} Type ${expected} to continue: `, answer => {
            rl.close();
            resolve(answer.trim() === expected);
        });
    });
}

module.exports = { connect, confirm, mongoUri, redactUri, describeTarget, DB_NAME };
