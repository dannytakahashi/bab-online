/**
 * The web page's icons (scripts/build-icons.js): every page fetches the
 * favicon, the phone gate included, so it stays small (it was a 176 KB
 * nine-size .ico).
 */

const fs = require('fs');
const path = require('path');
const sharp = require('sharp');

const CLIENT = path.join(__dirname, '..', '..', 'client');
const PNG_MAGIC = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);

function icoEntries(buf) {
    expect(buf.readUInt16LE(0)).toBe(0);
    expect(buf.readUInt16LE(2)).toBe(1);
    const n = buf.readUInt16LE(4);
    return Array.from({ length: n }, (_, i) => {
        const e = 6 + 16 * i;
        const size = buf.readUInt32LE(e + 8);
        const offset = buf.readUInt32LE(e + 12);
        return { w: buf.readUInt8(e) || 256, h: buf.readUInt8(e + 1) || 256, data: buf.subarray(offset, offset + size) };
    });
}

test('favicon.ico: 16/32/48 px PNG entries, a few KB', async () => {
    const buf = fs.readFileSync(path.join(CLIENT, 'favicon.ico'));
    expect(buf.length).toBeLessThan(16 * 1024);
    const entries = icoEntries(buf);
    expect(entries.map((e) => [e.w, e.h])).toEqual([[16, 16], [32, 32], [48, 48]]);
    for (const e of entries) {
        expect(e.data.subarray(0, 8).equals(PNG_MAGIC)).toBe(true);
        const meta = await sharp(e.data).metadata();
        expect([meta.width, meta.height]).toEqual([e.w, e.h]);
    }
});

test('the PNG icon and the apple-touch-icon exist at their sizes', async () => {
    for (const [file, size] of [['assets/icons/icon-192.png', 192], ['assets/icons/apple-touch-icon.png', 180]]) {
        const buf = fs.readFileSync(path.join(CLIENT, file));
        expect(buf.length).toBeLessThan(32 * 1024);
        const meta = await sharp(buf).metadata();
        expect([file, meta.format, meta.width, meta.height]).toEqual([file, 'png', size, size]);
    }
});

test('the page links all three', () => {
    const html = fs.readFileSync(path.join(CLIENT, 'index.html'), 'utf8');
    expect(html).toContain('<link rel="icon" href="/favicon.ico" sizes="16x16 32x32 48x48">');
    expect(html).toContain('<link rel="icon" type="image/png" href="/assets/icons/icon-192.png" sizes="192x192">');
    expect(html).toContain('<link rel="apple-touch-icon" href="/assets/icons/apple-touch-icon.png">');
});

test("the phone gate's app icon is the 288 px WebP (96 px at 3x)", async () => {
    const buf = fs.readFileSync(path.join(CLIENT, 'assets/app-icon.webp'));
    expect(buf.length).toBeLessThan(16 * 1024);
    const meta = await sharp(buf).metadata();
    expect([meta.format, meta.width, meta.height]).toEqual(['webp', 288, 288]);
});

describe('the iOS app icon (AppIcon.appiconset, iOSClient/generate_icon.swift)', () => {
    const SET = path.join(__dirname, '..', '..', 'iOSClient/BABOnline/Resources/Assets.xcassets/AppIcon.appiconset');
    const images = JSON.parse(fs.readFileSync(path.join(SET, 'Contents.json'), 'utf8')).images;
    const byAppearance = (value) => images.find((im) => (value
        ? (im.appearances || []).some((a) => a.appearance === 'luminosity' && a.value === value)
        : !im.appearances));

    test('has the any, dark and tinted appearances, each a universal iOS 1024 image', () => {
        expect(images).toHaveLength(3);
        for (const value of [null, 'dark', 'tinted']) {
            const im = byAppearance(value);
            expect([value, im && im.idiom, im && im.platform, im && im.size]).toEqual([value, 'universal', 'ios', '1024x1024']);
        }
    });

    test('every file exists at 1024 px; the App Store icon (any) has no alpha channel', async () => {
        for (const value of [null, 'dark', 'tinted']) {
            const meta = await sharp(fs.readFileSync(path.join(SET, byAppearance(value).filename))).metadata();
            expect([value, meta.format, meta.width, meta.height]).toEqual([value, 'png', 1024, 1024]);
            if (value === null) expect(meta.hasAlpha).toBe(false);
        }
    });
});

describe('the macOS app icon (AppIconMac.appiconset, generate_icon.swift --mac)', () => {
    const SET = path.join(__dirname, '..', '..', 'iOSClient/BABOnline/Resources/Assets.xcassets/AppIconMac.appiconset');
    const images = JSON.parse(fs.readFileSync(path.join(SET, 'Contents.json'), 'utf8')).images;

    test('has every mac size at 1x and 2x', () => {
        const slots = images.map((im) => `${im.idiom} ${im.size}@${im.scale}`).sort();
        const want = [16, 32, 128, 256, 512].flatMap((s) => ['1x', '2x'].map((sc) => `mac ${s}x${s}@${sc}`)).sort();
        expect(slots).toEqual(want);
    });

    test('every file is a PNG at its size times its scale', async () => {
        for (const im of images) {
            const px = parseInt(im.size, 10) * parseInt(im.scale, 10);
            const meta = await sharp(fs.readFileSync(path.join(SET, im.filename))).metadata();
            expect([im.filename, meta.format, meta.width, meta.height]).toEqual([im.filename, 'png', px, px]);
        }
    });
});
