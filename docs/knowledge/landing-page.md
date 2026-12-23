# Landing page

Operational knowledge for `web/landing/`, the plain HTML site at `https://crocapp.dev/`. The Docusaurus site under `/docs` is `docs-site.md`.

## What is in it

| Path | Purpose |
|---|---|
| `index.html`, `styles.css`, `app.js` | The landing page. `app.js` only enhances (the theme toggle, and keeping the hero `<picture>` sources in step with a pinned theme); the page reads with JavaScript off. The FAQ is native `<details>` |
| `theme-init.js` | Loaded synchronously in the `<head>` of every page: sets `data-theme` from `localStorage` before first paint. External so the CSP needs no hash |
| `r/index.html`, `r/receive.js` | The receive-link page behind `https://crocapp.dev/r/#<code>`. It offers to open the app, get the app or receive in a browser. `receive.js` parses the fragment and fills the links |
| `privacy/`, `support/` | Static pages |
| `.well-known/apple-app-site-association` | Universal links for `/r/` and `/r` (exactly the paths `TransferLink` parses), for both app IDs (`com.bakirgdev.CrocApp` and `.direct`, each with the team prefix) |
| `.well-known/security.txt` | The address `SECURITY.md` hands out |
| `llms.txt`, `robots.txt` | Crawler and assistant files. `robots.txt` lists the sitemap that `assemble-site.sh` writes and the docs one |
| `CNAME`, `404.html` | Custom domain and not-found page |
| `web/landing/assets/img/` | `mascot-web.webp`, the store badges (SVG), `og.jpg` (the social card, also used by the docs site; regenerate it with `scripts/social-cards.swift`, `design/brand.md`, "Assets"), `favicon/` (the app-icon based favicon set and `site.webmanifest`, also used by the docs site) and `screenshots/{mac,iphone}/` (the hero shots, WebP, a light and dark file each) |

## How it ships

`scripts/assemble-site.sh` copies `web/landing/` to the site root, copies `design/tokens.css` beside it (the only copy that ships; `index.html` links `tokens.css`, which is never committed under `web/landing/`) and puts the built Docusaurus site under `/docs`. `.github/workflows/github-pages.yml` runs it on a push to `main` and deploys. The pre-merge build is the `site build` job in `ci.yml`. One deploy always ships both surfaces: `docs-site.md`, "One workflow publishes both surfaces".

The script fails the build unless these hold:

- `CNAME`, `index.html` and `404.html` exist at the root.
- `.well-known/security.txt` exists. It is a dot-path, so it reaches production only while `github-pages.yml` keeps `include-hidden-files: true`.
- `.well-known/apple-app-site-association` exists and lists both app IDs.
- `r/index.html` sets `<meta name="referrer" content="no-referrer">` and loads no remote `script`, `link`, `img` or `iframe`. The code lives in the URL fragment, so the page must not leak it. Its one network hop is a link the user clicks, to getcroc.com.

## Content-Security-Policy

Every landing page (`index.html`, `privacy/`, `support/`, `r/`, `404.html`) carries the same `<meta http-equiv="Content-Security-Policy">`: `default-src 'self'` plus `script-src`, `style-src`, `img-src` and `connect-src` of `'self'`, and `object-src`, `base-uri` and `form-action` at `'none'`. `connect-src` is `'self'` rather than `'none'` only so Lighthouse's robots.txt audit can fetch the file; the pages make no requests of their own. GitHub Pages cannot send headers, so a meta tag is all there is (`frame-ancestors` is ignored there). The docs site has no CSP.

The policy forbids inline script and style, `data:` images and any remote host, and nothing on the pages needs them (JSON-LD is data, not script). To add a resource, load it from a file in the same origin. If a page truly needs another origin, widen the one directive for it in every page that loads it, and record why in `THREAT-MODEL.md`, "Privacy". A violation shows only in the browser console, so load each changed page once with the console open: `scripts/assemble-site.sh` does not check the policy.

## Images

Screenshots are WebP, one file per theme, and the hero uses `<picture>` with a `<source media="(prefers-color-scheme: dark)" data-theme-source>` so only the variant that matches the OS downloads. A manual theme pin cannot reach a `<source>` before parse, so `app.js` rewrites that `media` to `all` or `not all` on load and on toggle. Trade-off: a pin that disagrees with the OS fetches the OS variant first, then the pinned one. Every image has `width` and `height`; the Mac hero image has `fetchpriority="high"`. No image is `loading="lazy"`: the badges and the footer mascot are sized by CSS (`width: auto`, a token), and Chrome flags a lazy image whose CSS width differs from its attributes. `scripts/capture-screenshots.sh --copy-web` writes the WebP files and needs `cwebp` (`brew install webp`).

## Head

Every landing page links `site.webmanifest`, the 96px PNG, `favicon.ico` and the apple-touch icon (the set is the app icon, `design/brand.md`, "Favicon recipe"; the docs site reuses it), and sets description, Open Graph and Twitter tags with `og.jpg`. The indexable pages (home, privacy, support) add a canonical link, and `404.html` and `r/` add `noindex`. The two `<meta name="theme-color">` literals are `--bg-base` light and dark, and the theme toggle rewrites them. The docs site's tagline, `<title>` and social image repeat the landing headline.

## Crawler files

- `llms.txt` is hand-written to the llmstxt.org shape: an H1, a blockquote, then H2 sections of `- [Title](url): note` lines. It is the only `llms.txt` and links every docs page, so a docs page added, renamed or removed is edited here too.
- `sitemap.xml` is not in the tree: `scripts/assemble-site.sh` writes it, listing the landing, support and privacy pages with each page's last commit date as `lastmod` (hence the Pages workflow's `fetch-depth: 0`). A new indexable page is added to the loop there. The JSON-LD in `index.html` is one `@graph` (`SoftwareApplication`, `Person`, `WebSite`); validate it by parsing it as JSON and with the Schema.org validator after an edit. The docs sitemap is generated.
- `robots.txt` lists both sitemaps and turns away AI training crawlers. Search engines and AI assistants stay allowed. The site is not proxied by Cloudflare, so this file is the only control.

## Performance checks

Lighthouse is `npx lighthouse` (13.6.0 when last run, the chrome-devtools MCP tool omits performance) against the output of `scripts/assemble-site.sh` served locally, mobile (the default preset) and `--preset=desktop`. `python3 -m http.server` sends no compression, which drags mobile scores down (landing 80, docs home 70); GitHub Pages compresses, so serve through a gzip server for numbers that mean anything. A layout shift that shows only in some runs is found by repeating the run 6 to 8 times and reading `LayoutShift` events from the saved trace (`--save-assets`). That is how the hero's 0.39 shift was traced: `.hero__mockup` is a grid item with auto inline margins, so without `width: 100%` it shrink-wraps to about 50 px until its images load. The theme toggle keeps its slot while hidden (`:root[data-js] .icon-btn[hidden]`, with `data-js` set by `theme-init.js`), so `app.js` unhiding it does not move the nav.

## security.txt

`crocapp.dev` has DNS records pointing straight at GitHub Pages (185.199.108.153 to 185.199.111.153), so Cloudflare does not proxy it and cannot serve a `security.txt` of its own. The file therefore stays in `web/landing/.well-known/` and ships with the artifact. `SECURITY.md` hands out its address.

## Rules

- Visual and copy rules are `design/principles.md`, "Web", and `design/voice.md`. Colors come from the tokens, with no raw color in the page or its stylesheet (`scripts/verify-design.sh` checks).
- Run `scripts/verify-design.sh` after touching `styles.css` or the page, and `scripts/verify-docs.sh` after touching a path this file names.

## Hand-maintained

Nothing checks these:

- No page, JSON-LD or crawler file names a release version, so a release edits none of them. The Download section says "available now" (the app is live on both App Stores, and both release a new version automatically once App Review approves it), the Mac card's **Download Disk Image** button links the latest GitHub release, and both store badges link the App Store listing (`https://apps.apple.com/app/crocapp/id6805675003`, one record for iOS and macOS). The JSON-LD carries `downloadUrl`, `installUrl` (the App Store listing) and `datePublished`, which stays the first public release. Keep it that way: a new version string on the site is a new hand edit.
- `security.txt` has an `Expires` field to renew (keep it at least six months out).
- The site-wide copy (`index.html` feature lists, `llms.txt`) describes what `main` ships. It can run ahead of the released version, so merge copy for an unreleased feature with the release.
- GitHub Pages serves the AASA as `application/octet-stream`, because the file has no extension and Pages cannot set a header. Apple accepts it today; re-test universal links on a device if Apple tightens the content-type check (#216).
