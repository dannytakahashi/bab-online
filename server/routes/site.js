/**
 * The public pages' shared frame (/support, /privacy, /terms,
 * /delete-account): one header, footer and stylesheet, in the web client's
 * colors (client/tokens/tokens.json: felt, surface, text, primary, gold,
 * plaque) and its cream plaque logo.
 *
 * Plain server-rendered HTML with no script: the site's CSP allows inline
 * styles but only same-origin scripts, images and fonts, so the art is
 * served from client/assets by the root static (/assets/...), and the FAQ
 * uses <details>. Text is written straight into the templates: nothing here
 * takes user input.
 */

'use strict';

const SUPPORT_EMAIL = 'support@zalberico.com';
const ISSUES_URL = 'https://github.com/dannytakahashi/bab-online/issues';

// The storefront-neutral App Store link (client/src/boot/deviceGate.js), so
// a player outside the US lands in their own store. One app record: the
// same link opens the Mac App Store on a Mac.
const APP_STORE_URL = 'https://apps.apple.com/app/id6759510890';
const PLAY_STORE_URL = 'https://play.google.com/store/apps/details?id=com.babonline.android';

// The Mac version is on the App Store (1.2.12, December 2026): the download
// line, the FAQ and /delete-account name the Mac
const MAC_APP_STORE_LIVE = true;

const NAV = [
    ['/', 'Play'],
    ['/support', 'Support'],
    ['/privacy', 'Privacy'],
    ['/terms', 'Terms'],
];

const STYLE = `
:root {
    color-scheme: dark;
    --felt-edge: #071d15; --felt-deep: #0b2e22; --felt-base: #0f3d2e; --felt-light: #145a41;
    --s0: #0c1411; --s1: #131d19; --s2: #1b2722; --s3: #25342d;
    --line: rgb(255 255 255 / 0.12); --line-strong: rgb(255 255 255 / 0.22);
    --text: #f4f7f5; --text-2: #c3cfca; --dim: #93a39c;
    --primary: #3ccf84; --primary-hover: #5bdc99; --on-primary: #04230f;
    --gold: #f2c14e; --paper: #f5efe0; --paper-edge: #e9dfc9; --paper-white: #fffdf8; --rule: #c5a04d;
    --serif: Georgia, "Times New Roman", serif;
    --sans: -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", Roboto, "Helvetica Neue", Arial, sans-serif;
}
* { box-sizing: border-box; }
html { scroll-behavior: smooth; }
@media (prefers-reduced-motion: reduce) { html { scroll-behavior: auto; } }
body { margin: 0; background: var(--s0); color: var(--text-2); font: 16px/1.65 var(--sans); -webkit-font-smoothing: antialiased; }
a { color: var(--primary); text-underline-offset: 0.18em; }
a:hover { color: var(--primary-hover); }
:focus-visible { outline: 2px solid var(--gold); outline-offset: 3px; border-radius: 4px; }
strong { color: var(--text); font-weight: 600; }
h1, h2, h3 { color: var(--text); font-family: var(--serif); font-weight: 700; line-height: 1.2; letter-spacing: -0.01em; }
.skip { position: absolute; left: -999px; top: 8px; z-index: 10; background: var(--gold); color: var(--on-primary); padding: 8px 14px; border-radius: 8px; }
.skip:focus { left: 8px; }
.wrap { width: min(1120px, 100% - 40px); margin: 0 auto; }
.wrap--prose { width: min(760px, 100% - 40px); }

/* header */
.site-header { position: sticky; top: 0; z-index: 5; background: rgb(12 20 17 / 0.86); backdrop-filter: saturate(140%) blur(12px); -webkit-backdrop-filter: saturate(140%) blur(12px); border-bottom: 1px solid var(--line); }
.site-header .wrap { display: flex; align-items: center; gap: 16px; min-height: 60px; }
.brand { display: flex; align-items: center; gap: 10px; color: var(--text); text-decoration: none; font: 700 18px/1 var(--serif); }
.brand:hover { color: var(--text); }
.brand img { width: 32px; height: 32px; border-radius: 8px; }
.site-nav { margin-left: auto; display: flex; gap: 4px; flex-wrap: wrap; }
.site-nav a { color: var(--text-2); text-decoration: none; font-size: 15px; font-weight: 500; padding: 7px 12px; border-radius: 999px; }
.site-nav a:hover { color: var(--text); background: var(--s2); }
.site-nav a[aria-current="page"] { color: var(--text); background: var(--s3); }
.site-nav a.nav-play { color: var(--on-primary); background: var(--primary); }
.site-nav a.nav-play:hover { background: var(--primary-hover); }
@media (max-width: 560px) {
    .site-header { position: static; }
    .site-header .wrap { flex-wrap: wrap; gap: 4px 12px; padding: 10px 0; }
    .site-nav { margin-left: -12px; width: 100%; }
    .site-nav a { padding: 6px 12px; }
}

/* the felt band at the top of every page */
.felt { position: relative; background: radial-gradient(ellipse 80% 90% at 50% 35%, var(--felt-light) 0%, var(--felt-base) 45%, var(--felt-deep) 80%, var(--felt-edge) 100%); border-bottom: 1px solid var(--line); overflow: hidden; }
.felt::after { content: ""; position: absolute; inset: auto 0 0; height: 6px; background: linear-gradient(90deg, transparent, rgb(197 160 77 / 0.45), transparent); }
.page-head { padding: 56px 0 44px; }
.page-head h1 { font-size: clamp(32px, 5vw, 44px); margin: 0 0 10px; }
.page-head p { margin: 0; color: var(--text-2); font-size: 18px; max-width: 60ch; }
.eyebrow { display: inline-block; color: var(--gold); font: 600 13px/1 var(--sans); letter-spacing: 0.12em; text-transform: uppercase; margin-bottom: 14px; }

/* prose pages */
.prose { padding: 40px 0 64px; }
.prose h2 { font-size: 26px; margin: 2.2em 0 0.6em; padding-top: 0.6em; border-top: 1px solid var(--line); scroll-margin-top: 84px; }
.prose h2:first-of-type { border-top: 0; padding-top: 0; }
.prose h3 { font-size: 20px; margin: 1.6em 0 0.4em; }
.prose p { margin: 0.8em 0; }
.prose ul, .prose ol { margin: 0.8em 0; padding-left: 1.3em; }
.prose li { margin: 0.55em 0; }
.prose li::marker { color: var(--primary); }
.meta { color: var(--dim); font-size: 15px; }
.panel { background: var(--s1); border: 1px solid var(--line); border-radius: 16px; padding: 22px 26px; margin: 24px 0; }
.panel h2, .panel h3 { margin-top: 0; border: 0; padding: 0; }
.panel--gold { border-color: rgb(242 193 78 / 0.35); background: linear-gradient(180deg, rgb(242 193 78 / 0.07), transparent 70%), var(--s1); }
.toc { columns: 2 220px; column-gap: 28px; list-style: none; padding: 0 !important; margin: 0; }
.toc li { margin: 0 0 6px; break-inside: avoid; }
.toc a { color: var(--text-2); text-decoration: none; }
.toc a:hover { color: var(--primary); text-decoration: underline; }
.steps { list-style: none; padding: 0 !important; display: grid; gap: 14px; counter-reset: step; }
.steps > li { margin: 0; background: var(--s1); border: 1px solid var(--line); border-radius: 14px; padding: 18px 20px 18px 64px; position: relative; counter-increment: step; }
.steps > li::before { content: counter(step); position: absolute; left: 18px; top: 16px; width: 30px; height: 30px; border-radius: 50%; background: var(--felt-base); border: 1px solid var(--rule); color: var(--paper); font: 700 15px/28px var(--serif); text-align: center; }

/* buttons */
.btn { display: inline-flex; align-items: center; gap: 10px; min-height: 52px; padding: 8px 18px 8px 14px; border-radius: 14px; text-decoration: none; font-weight: 600; line-height: 1.15; border: 1px solid var(--line-strong); background: rgb(12 20 17 / 0.55); color: var(--text); }
.btn:hover { color: var(--text); background: rgb(12 20 17 / 0.8); border-color: rgb(255 255 255 / 0.4); }
.btn small { display: block; font-size: 12px; font-weight: 500; color: var(--text-2); letter-spacing: 0.02em; }
.btn svg { width: 26px; height: 26px; flex: none; fill: currentColor; }
.btn--primary { background: var(--primary); border-color: var(--primary); color: var(--on-primary); }
.btn--primary small { color: rgb(4 35 15 / 0.75); }
.btn--primary:hover { background: var(--primary-hover); border-color: var(--primary-hover); color: var(--on-primary); }

/* the plaque logo (client/styles/screens.css .auth-plaque, without the splash) */
.plaque { container-type: inline-size; width: min(400px, 100%); }
.plaque__card { position: relative; height: 48.43cqw; border-radius: 5cqw; background: radial-gradient(ellipse 60% 110% at 50% 50%, var(--paper-white) 0%, var(--paper) 72%, var(--paper-edge) 100%); box-shadow: 0 12px 32px rgb(0 0 0 / 0.5); forced-color-adjust: none; }
.plaque__card::before, .plaque__card::after { content: ""; position: absolute; inset: 1.82cqw; border: 1.5px solid rgb(197 160 77 / 0.75); border-radius: 3.41cqw; }
.plaque__card::after { inset: 2.73cqw; border: 1px solid rgb(15 61 46 / 0.3); border-radius: 2.73cqw; }
.plaque__suit { position: absolute; color: rgb(15 61 46 / 0.34); font: 3.6cqw/1.15 var(--serif); font-variant-emoji: text; }
.plaque__suit--tl { left: 5.2cqw; top: 4.16cqw; } .plaque__suit--tr { right: 5.2cqw; top: 4.16cqw; }
.plaque__suit--bl { left: 5.2cqw; bottom: 4.16cqw; } .plaque__suit--br { right: 5.2cqw; bottom: 4.16cqw; }
.plaque__art { position: absolute; left: 10cqw; top: 5.5cqw; width: 80cqw; aspect-ratio: 723 / 337; filter: drop-shadow(0 2px 3px rgb(0 0 0 / 0.16)); }
.plaque__jokers { position: absolute; right: 0; top: 0; height: 100%; width: auto; }
.plaque__letters { position: absolute; left: 6.087%; top: 6.829%; width: 64.453%; height: auto; }

/* the support page */
.hero { display: grid; grid-template-columns: minmax(0, 1fr) minmax(0, 1.05fr); gap: 44px; align-items: center; padding: 56px 0 64px; }
.hero h1 { font-size: clamp(34px, 4.6vw, 54px); margin: 28px 0 16px; }
.hero .lede { font-size: 19px; color: var(--text-2); margin: 0 0 28px; max-width: 34em; }
.get { display: flex; flex-wrap: wrap; gap: 10px; }
.fine { color: var(--dim); font-size: 14px; margin: 16px 0 0; }
.shots { position: relative; padding: 0 0 8% 0; }
.shots__mac { display: block; width: 100%; height: auto; border-radius: 12px; border: 1px solid var(--line-strong); box-shadow: 0 24px 60px rgb(0 0 0 / 0.55); }
.shots__phone { position: absolute; right: -2%; bottom: 0; width: 27%; height: auto; border-radius: 13% / 6%; border: 5px solid #0a0f0d; box-shadow: 0 0 0 1px var(--line-strong), 0 20px 50px rgb(0 0 0 / 0.6); }
@media (max-width: 880px) {
    .hero { grid-template-columns: 1fr; gap: 36px; padding-top: 40px; }
    .shots { max-width: 640px; }
}
.quick { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 12px; margin: -28px auto 0; position: relative; z-index: 1; }
.quick a { display: block; background: var(--s1); border: 1px solid var(--line); border-radius: 14px; padding: 16px 18px; text-decoration: none; color: var(--text-2); font-size: 15px; box-shadow: 0 8px 24px rgb(0 0 0 / 0.35); }
.quick a strong { display: block; font-size: 16px; margin-bottom: 2px; }
.quick a:hover { border-color: var(--primary); background: var(--s2); }
@media (max-width: 720px) { .quick { grid-template-columns: 1fr; } }
.section { padding: 72px 0 0; }
.section > h2, .section-head h2 { font-size: clamp(28px, 3.6vw, 36px); margin: 0 0 8px; scroll-margin-top: 84px; }
.section-head p { margin: 0 0 28px; color: var(--dim); font-size: 17px; }
.features { display: grid; grid-template-columns: repeat(3, minmax(0, 1fr)); gap: 16px; }
.feature { background: var(--s1); border: 1px solid var(--line); border-radius: 16px; padding: 22px 22px 20px; }
.feature h3 { font-size: 19px; margin: 12px 0 6px; }
.feature p { margin: 0; font-size: 15.5px; }
.suit { display: inline-grid; place-items: center; width: 40px; height: 40px; border-radius: 10px; background: var(--paper); color: var(--felt-base); font: 22px/1 var(--serif); font-variant-emoji: text; box-shadow: inset 0 0 0 1px rgb(197 160 77 / 0.6); }
/* The four-colour deck (client/tokens/tokens.json card.*, client cardFaces.js CARD_INK): spades black, hearts red, diamonds blue, clubs green. */
.suit--spades { color: #1a1a1a; } .suit--hearts { color: #d91a1a; } .suit--diamonds { color: #1f5bd8; } .suit--clubs { color: #0f7a33; }
@media (max-width: 900px) { .features { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
@media (max-width: 600px) { .features { grid-template-columns: 1fr; } }
.rules { display: grid; grid-template-columns: repeat(4, minmax(0, 1fr)); gap: 16px; list-style: none; padding: 0; margin: 0; counter-reset: rule; }
.rules li { background: linear-gradient(180deg, rgb(20 90 65 / 0.35), transparent 75%), var(--s1); border: 1px solid var(--line); border-radius: 16px; padding: 20px; counter-increment: rule; }
.rules li::before { content: counter(rule); display: block; color: var(--gold); font: 700 30px/1 var(--serif); margin-bottom: 10px; }
.rules h3 { font-size: 18px; margin: 0 0 6px; }
.rules p { margin: 0; font-size: 15px; }
@media (max-width: 900px) { .rules { grid-template-columns: repeat(2, minmax(0, 1fr)); } }
@media (max-width: 560px) { .rules { grid-template-columns: 1fr; } }
.faq { max-width: 820px; }
.faq details { background: var(--s1); border: 1px solid var(--line); border-radius: 14px; margin: 0 0 10px; }
.faq details[open] { border-color: var(--line-strong); }
.faq summary { cursor: pointer; list-style: none; padding: 16px 52px 16px 20px; color: var(--text); font-weight: 600; position: relative; }
.faq summary::-webkit-details-marker { display: none; }
.faq summary::after { content: "+"; position: absolute; right: 20px; top: 50%; translate: 0 -50%; color: var(--primary); font: 400 24px/1 var(--sans); }
.faq details[open] summary::after { content: "\\2212"; }
.faq summary:hover { color: var(--primary-hover); }
.faq details > :not(summary) { margin: 0 20px 14px; }
.faq ol { padding-left: 1.2em; }
.contact { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 16px; }
.contact .panel { margin: 0; }
.contact .panel h3 { font-size: 19px; margin-bottom: 6px; }
.contact .panel p { margin: 0 0 6px; }
@media (max-width: 720px) { .contact { grid-template-columns: 1fr; } }

/* footer */
.site-footer { margin-top: 88px; border-top: 1px solid var(--line); background: var(--s1); color: var(--dim); font-size: 14.5px; }
.site-footer .wrap { display: flex; flex-wrap: wrap; gap: 16px 32px; justify-content: space-between; padding: 28px 0 36px; }
.site-footer nav { display: flex; flex-wrap: wrap; gap: 6px 20px; }
.site-footer a { color: var(--text-2); text-decoration: none; }
.site-footer a:hover { color: var(--primary); text-decoration: underline; }
.prose + .site-footer, main > .prose:last-child { margin-top: 0; }
`;

// Store marks (simple glyphs, drawn here: no outside requests)
const ICON_APPLE = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M16.37 12.6c-.02-2.13 1.74-3.16 1.82-3.21-1-1.45-2.54-1.65-3.08-1.67-1.31-.13-2.56.77-3.22.77-.67 0-1.69-.75-2.78-.73-1.43.02-2.75.83-3.49 2.11-1.49 2.58-.38 6.4 1.07 8.5.71 1.02 1.55 2.17 2.66 2.13 1.07-.04 1.47-.69 2.76-.69 1.29 0 1.65.69 2.78.67 1.15-.02 1.88-1.04 2.58-2.07.81-1.19 1.15-2.34 1.17-2.4-.03-.01-2.24-.86-2.27-3.41zM14.25 6.34c.59-.71.98-1.7.88-2.69-.85.03-1.87.57-2.48 1.28-.54.63-1.02 1.64-.89 2.61.94.07 1.9-.48 2.49-1.2z"/></svg>';
const ICON_PLAY = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M4.2 2.6c-.25.26-.4.67-.4 1.2v16.4c0 .53.15.94.4 1.2l.06.06 9.19-9.19v-.22L4.26 2.54l-.06.06zM16.52 15.33l-3.07-3.07v-.22l3.07-3.07.07.04 3.63 2.06c1.04.59 1.04 1.55 0 2.14l-3.63 2.06-.07.06zM16.6 15.27 13.45 12.1l-9.25 9.25c.34.36.9.4 1.54.05l10.86-6.13M16.6 8.95 5.74 2.8c-.64-.36-1.2-.31-1.54.05l9.25 9.25 3.15-3.15z"/></svg>';
const ICON_WEB = '<svg viewBox="0 0 24 24" aria-hidden="true"><path d="M12 2a10 10 0 1 0 0 20 10 10 0 0 0 0-20zm6.93 6h-2.95a15.7 15.7 0 0 0-1.38-3.56A8.03 8.03 0 0 1 18.93 8zM12 4.04c.83 1.2 1.48 2.53 1.91 3.96h-3.82c.43-1.43 1.08-2.76 1.91-3.96zM4.26 14a7.9 7.9 0 0 1 0-4h3.38a16.5 16.5 0 0 0 0 4H4.26zm.81 2h2.95c.32 1.25.78 2.45 1.38 3.56A7.99 7.99 0 0 1 5.07 16zm2.95-8H5.07a7.99 7.99 0 0 1 4.33-3.56A15.7 15.7 0 0 0 8.02 8zM12 19.96A14.1 14.1 0 0 1 10.09 16h3.82A14.1 14.1 0 0 1 12 19.96zM14.34 14H9.66a14.7 14.7 0 0 1 0-4h4.68a14.7 14.7 0 0 1 0 4zm.26 5.56c.6-1.11 1.06-2.31 1.38-3.56h2.95a8.03 8.03 0 0 1-4.33 3.56zM16.36 14a16.5 16.5 0 0 0 0-4h3.38a7.9 7.9 0 0 1 0 4h-3.38z"/></svg>';

function header(path) {
    const links = NAV.map(([href, label]) => {
        const current = href === path ? ' aria-current="page"' : '';
        const cls = href === '/' ? ' class="nav-play"' : '';
        return `<a href="${href}"${cls}${current}>${label}</a>`;
    }).join('');
    return `<a class="skip" href="#main">Skip to content</a>
<header class="site-header"><div class="wrap">
    <a class="brand" href="/support"><img src="/assets/app-icon.webp" alt="" width="32" height="32">BAB Online</a>
    <nav class="site-nav" aria-label="Site">${links}</nav>
</div></header>`;
}

function footer() {
    return `<footer class="site-footer"><div class="wrap">
    <div>BAB Online · Back Alley Bridge, free with no ads.<br><a href="mailto:${SUPPORT_EMAIL}">${SUPPORT_EMAIL}</a></div>
    <nav aria-label="Footer">
        <a href="/">Play in your browser</a>
        <a href="/support">Support</a>
        <a href="/privacy">Privacy Policy</a>
        <a href="/terms">Terms of Use</a>
        <a href="/delete-account">Delete your account</a>
        <a href="${ISSUES_URL}">Report a bug</a>
    </nav>
</div></footer>`;
}

/**
 * A whole page.
 * @param {Object} o
 * @param {string} o.path - this page's path (marks its nav link)
 * @param {string} o.title - the <title>
 * @param {string} o.description - the meta description
 * @param {string} o.body - the <main> content
 */
function sitePage({ path, title, description, body }) {
    return `<!DOCTYPE html>
<html lang="en">
<head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1.0">
    <title>${title}</title>
    <meta name="description" content="${description}">
    <meta name="theme-color" content="#0c1411">
    <meta property="og:title" content="${title}">
    <meta property="og:description" content="${description}">
    <meta property="og:site_name" content="BAB Online">
    <link rel="icon" href="/favicon.ico">
    <style>${STYLE}</style>
</head>
<body>
${header(path)}
<main id="main">
${body}
</main>
${footer()}
</body>
</html>`;
}

/** The felt band with a page's title. */
function pageHead({ eyebrow, title, lede = '' }) {
    return `<section class="felt"><div class="wrap wrap--prose page-head">
    <span class="eyebrow">${eyebrow}</span>
    <h1>${title}</h1>
    ${lede ? `<p>${lede}</p>` : ''}
</div></section>`;
}

/** The cream plaque logo, as the sign-in screen draws it (no one-liner). */
function plaque() {
    const suits = [['♠︎', 'tl'], ['♥︎', 'tr'], ['♦︎', 'bl'], ['♣︎', 'br']]
        .map(([s, c]) => `<span class="plaque__suit plaque__suit--${c}" aria-hidden="true">${s}</span>`).join('');
    return `<div class="plaque"><div class="plaque__card" role="img" aria-label="BAB Online">${suits}
    <div class="plaque__art"><img class="plaque__jokers" src="/assets/logo-jokers.png" alt=""><img class="plaque__letters" src="/assets/logo-letters.svg" alt=""></div>
</div></div>`;
}

/** The download buttons. */
function getButtons() {
    const apple = MAC_APP_STORE_LIVE ? 'iPhone, iPad, Mac' : 'iPhone, iPad';
    return `<div class="get">
    <a class="btn btn--primary" href="${APP_STORE_URL}">${ICON_APPLE}<span><small>Download on the</small>App Store</span></a>
    <a class="btn" href="${PLAY_STORE_URL}">${ICON_PLAY}<span><small>Get it on</small>Google Play</span></a>
    <a class="btn" href="/">${ICON_WEB}<span><small>Or play in your</small>Browser</span></a>
</div>
<p class="fine">Free on ${apple} and Android, or in your browser on any computer or tablet.${MAC_APP_STORE_LIVE ? '' : ' A Mac app is on its way.'}</p>`;
}

module.exports = {
    sitePage,
    pageHead,
    plaque,
    getButtons,
    SUPPORT_EMAIL,
    ISSUES_URL,
    APP_STORE_URL,
    PLAY_STORE_URL,
    MAC_APP_STORE_LIVE,
};
