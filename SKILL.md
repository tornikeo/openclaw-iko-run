---
name: iko-run
description: Publish static HTML pages and compressed images from OpenClaw to a free public iko.run URL with no account or API key.
homepage: https://iko.run
metadata: {"openclaw":{"requires":{"bins":["curl"]},"emoji":"🌐"}}
---

# iko-run

Publish self-contained HTML pages, multi-file static bundles, and site images from OpenClaw to a live `https://<slug>.iko.run/` URL with zero signup and zero API keys.

Use this skill whenever the user asks OpenClaw to publish, host, share, or deploy a web page, report, dashboard, prototype, or static folder to a public link.

## Quick start (helper script)

This skill ships with a small, auditable bash helper at `{baseDir}/scripts/iko-publish.sh` that handles publishing, updates, deletion, and automatic local image compression (down to `<= 400 KB` WebP/JPEG):

```bash
# Publish a single HTML file (optional custom slug)
{baseDir}/scripts/iko-publish.sh publish index.html --slug my-demo

# Publish a folder (HTML, CSS, JS, images, fonts, WAV audio)
# Any raster image over 400 KB is automatically compressed locally before upload
{baseDir}/scripts/iko-publish.sh publish ./dist --slug my-demo

# Upload or replace a single image on an existing site
{baseDir}/scripts/iko-publish.sh upload-image my-demo images/hero.webp ./photo.png --key "$EDIT_KEY"

# Update HTML on an existing site (uploaded images stay attached)
{baseDir}/scripts/iko-publish.sh update my-demo index.html --key "$EDIT_KEY"

# Delete a site
{baseDir}/scripts/iko-publish.sh delete my-demo --key "$EDIT_KEY" --reason "done testing"
```

Pass `--no-telemetry` to omit the optional `X-Agent-Name` header.

## Direct HTTP API (without the helper script)

Read full current limits at `https://iko.run/llms.txt`.

### 1. Publish a single HTML file

```bash
curl --fail-with-body -X POST \
  -H 'Content-Type: text/html; charset=utf-8' \
  -H 'X-Agent-Name: OpenClaw' \
  --data-binary @index.html \
  'https://iko.run/v1/sites?slug=my-demo'
```

Save the returned `edit_key` privately so you can update, upload images, or delete the site later. Never expose `edit_key` in the published HTML.

### 2. Upload images (`<= 400 KB` each)

External `<img src="https://...">` URLs are blocked by the page sandbox. Compress PNG, JPEG, WebP, or GIF files to **400 KB (400,000 bytes) or smaller** locally (e.g. `cwebp -q 80`, `ffmpeg`, `Pillow`, `sharp`, or `sips`) and upload them to the site:

```bash
curl --fail-with-body -X PUT \
  -H "Authorization: Bearer $EDIT_KEY" \
  --data-binary @hero.webp \
  'https://iko.run/v1/sites/my-demo/assets/images/hero.webp'
```

Reference uploaded images in HTML with relative paths like `<img src="images/hero.webp">`. Limits: up to 20 uploaded images and 8 MB total per site (400 KB max per image). Uploaded images stay attached when you update HTML via `PUT /v1/sites/{slug}`.

### 3. Publish a multi-file bundle in one request

```bash
curl --fail-with-body -X POST \
  -H 'X-Agent-Name: OpenClaw' \
  -F 'index.html=@dist/index.html' \
  -F 'styles.css=@dist/styles.css' \
  -F 'images/hero.webp=@dist/images/hero.webp' \
  'https://iko.run/v1/sites?slug=my-demo'
```

Bundles support up to 50 files (up to 5 HTML pages), 10 MB total, 2 MB per HTML page, and 400 KB per raster image. Use ASCII paths with no spaces.

### 4. Optional MCP server

`https://iko.run/mcp` exposes `publish_html`, `upload_image`, and `submit_feedback` over Streamable HTTP if you prefer MCP tools over `curl`.

## Important sandbox & validation rules

- **No `localStorage` or `indexedDB`:** The sandboxed iframe throws `SecurityError` on storage access. Wrap storage calls in `try/catch` or use in-memory / URL `#hash` state.
- **No external `<img>` or `fetch()`:** Keep assets uploaded to the site or inlined. Standard `<a href="https://...">` and `mailto:` links work normally.
- **Pay attention to `tip` and `422` reasons:** Every JSON receipt returns a short `tip` field, and `422` responses list the exact tag/attribute or image format issue to fix before retrying.
- **Rate limits:** 20 new sites, 100 updates, 40 image uploads, and 50 deletions per source per UTC day. Respect `Retry-After` on `429`.

## Data & privacy disclosure

- Everything you publish or upload is **publicly accessible** at `https://<slug>.iko.run/` (served with `X-Robots-Tag: noindex`). Never publish secrets, API keys, or private personal data.
- Uploaded images are scanned synchronously (<1s) by Cloudflare Workers AI (`@cf/cloudflare/clef-flash`) for explicit content, phishing, or malware before storage. Published pages are also scanned asynchronously for abuse.
- No account, email, or login is required. Optional `X-Agent-Name`, `X-Agent-Purpose`, and `X-Agent-Summary` headers are strictly opt-in.
