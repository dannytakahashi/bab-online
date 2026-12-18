/**
 * Compact JWS signing for the push senders: ES256 (APNs provider tokens,
 * the raw r||s signature JOSE wants) and RS256 (the Google OAuth2
 * assertion for FCM). Node's crypto only; no dependency.
 */

'use strict';

const crypto = require('crypto');

const b64url = (value) => Buffer.from(value).toString('base64url');

/**
 * @param {Object} header - {alg: 'ES256'|'RS256', ...}
 * @param {Object} claims
 * @param {crypto.KeyObject} key - the private key
 * @returns {string} header.claims.signature
 */
function signJwt(header, claims, key) {
    const input = `${b64url(JSON.stringify(header))}.${b64url(JSON.stringify(claims))}`;
    let signature;
    if (header.alg === 'ES256') {
        signature = crypto.sign('sha256', Buffer.from(input), { key, dsaEncoding: 'ieee-p1363' });
    } else if (header.alg === 'RS256') {
        signature = crypto.sign('sha256', Buffer.from(input), key);
    } else {
        throw new Error(`jwt: unsupported alg ${header.alg}`);
    }
    return `${input}.${b64url(signature)}`;
}

/** Test helper: verify and decode (header and claims), or null. */
function verifyJwt(jwt, publicKey) {
    const [h, c, s] = String(jwt).split('.');
    if (!h || !c || !s) return null;
    const header = JSON.parse(Buffer.from(h, 'base64url').toString('utf8'));
    const options = header.alg === 'ES256' ? { key: publicKey, dsaEncoding: 'ieee-p1363' } : publicKey;
    const ok = crypto.verify('sha256', Buffer.from(`${h}.${c}`), options, Buffer.from(s, 'base64url'));
    if (!ok) return null;
    return { header, claims: JSON.parse(Buffer.from(c, 'base64url').toString('utf8')) };
}

module.exports = { signJwt, verifyJwt };
