const { describeTarget, mongoUri, redactUri, DB_NAME } = require('../cli');
const { spawnSync } = require('child_process');
const path = require('path');
const { dbNameFrom } = require('../../config/dbName');

describe('describeTarget: the "Database:" line the admin scripts print', () => {
    test('names the database actually written (DB_NAME, else babonline), never the URI path', () => {
        // The scripts' database is the server's: DB_NAME, else babonline
        expect(DB_NAME).toBe(dbNameFrom(process.env));
        expect(dbNameFrom({})).toBe('babonline');
        expect(describeTarget('mongodb://localhost:27017/bab-admin-3949', 'babonline'))
            .toBe("mongodb://localhost:27017 (database babonline; the URI's /bab-admin-3949 is ignored)");
        expect(describeTarget('mongodb://localhost:27017', 'babonline')).toBe('mongodb://localhost:27017 (database babonline)');
        expect(describeTarget('mongodb://localhost:27017/', 'babonline')).toBe('mongodb://localhost:27017 (database babonline)');
        // a path naming the database written is not called out
        expect(describeTarget('mongodb://localhost:27017/babonline', 'babonline')).toBe('mongodb://localhost:27017 (database babonline)');
        expect(describeTarget('mongodb://localhost:27017/x', 'bab_scratch')).toBe("mongodb://localhost:27017 (database bab_scratch; the URI's /x is ignored)");
    });

    test('keeps the password redacted and drops query options', () => {
        // Built from parts on a reserved, non-resolvable host so the source
        // never holds a credential-shaped URI (GitHub secret scanning flagged
        // the literal form; it was never a real credential)
        const pw = ['not', 'a', 'secret'].join('-');
        const out = describeTarget(`mongodb+srv://user:${pw}@db.example.invalid/?retryWrites=true&w=majority`, 'babonline');
        expect(out).toBe('mongodb+srv://user:***@db.example.invalid (database babonline)');
        expect(out).not.toContain(pw);
        const withPath = describeTarget(`mongodb+srv://user:${pw}@db.example.invalid/test?retryWrites=true`, 'babonline');
        expect(withPath).toBe("mongodb+srv://user:***@db.example.invalid (database babonline; the URI's /test is ignored)");
        expect(withPath).not.toContain(pw);
        expect(redactUri('mongodb://a:b@h/db')).toBe('mongodb://a:***@h/db');
    });
});

describe('mongoUri: which database the admin scripts connect to', () => {
    test('the local default only when MONGO_URI is not set at all', () => {
        expect(mongoUri({})).toBe('mongodb://localhost:27017');
        expect(mongoUri({ MONGO_URI: 'mongodb://db.example.invalid:27017' })).toBe('mongodb://db.example.invalid:27017');
    });

    test('a MONGO_URI that is set but empty is refused, never the local default', () => {
        // `MONGO_URI="$MONGO_PUBLIC_URL"` under railway run while the database
        // has no public access: the copy is empty
        for (const empty of ['', ' ', '\t\n']) {
            expect(() => mongoUri({ MONGO_URI: empty })).toThrow(/MONGO_URI is set but empty/);
        }
        expect(() => mongoUri({ MONGO_URI: '' })).toThrow(/Nothing was read or written/);
    });

    test('a script run with an empty MONGO_URI stops before connecting', () => {
        // dotenv never replaces a variable that is set, even to '', so .env
        // cannot fill it in; the script must exit 1 with the message and no
        // "Database:" line (it never reached connect's MongoClient)
        const script = path.join(__dirname, '../../../scripts/backfill-badges.js');
        const r = spawnSync(process.execPath, [script], {
            env: { ...process.env, MONGO_URI: '' },
            encoding: 'utf8',
            timeout: 20000
        });
        expect(r.status).toBe(1);
        expect(r.stderr).toMatch(/MONGO_URI is set but empty/);
        expect(r.stdout).not.toMatch(/Database:/);
        expect(r.stderr).not.toMatch(/ECONNREFUSED/);
    });
});
