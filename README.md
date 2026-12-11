# openclaw-iko-run

An open-source OpenClaw skill for publishing static HTML pages and compressed images to a free, no-signup `https://<slug>.iko.run/` URL in one shell call.

Built so your OpenClaw agent can turn local HTML reports, interactive dashboards, prototypes, or static folders into live shareable URLs without OAuth flows, hosting accounts, or API keys.

## Live example (built and published by an agent)

![Marmalade on the Sill preview](assets/marmalade-sill-preview.png)

Live demo with image upload, purr counter, and mood switcher: [marmalade-sill.iko.run](https://marmalade-sill.iko.run/)

## Install in OpenClaw

Clone directly into your OpenClaw skills directory:

```bash
git clone https://github.com/tornikeo/openclaw-iko-run.git ~/.openclaw/skills/iko-run
```

Or install it into a single workspace under `<your-workspace>/skills/iko-run`.

Requirements: `curl` (already present on macOS and Linux). For automatic local compression of images over 400 KB, the helper script uses whichever local tool you already have installed (`cwebp`, `ffmpeg`, Python `Pillow`, or macOS `sips`).

## How to use it

Once installed, just ask OpenClaw:

- *"Publish this HTML dashboard with iko-run."*
- *"Build a small static site with these photos and host it on iko.run."*
- *"Update the site at my-demo using the edit key."*

You can also run the included helper script directly:

```bash
# Publish a single HTML file
~/.openclaw/skills/iko-run/scripts/iko-publish.sh publish index.html --slug my-demo

# Publish a static folder (auto-compresses images over 400 KB locally)
~/.openclaw/skills/iko-run/scripts/iko-publish.sh publish ./dist --slug my-demo

# Upload or swap a single image on an existing site
~/.openclaw/skills/iko-run/scripts/iko-publish.sh upload-image my-demo images/hero.webp ./photo.png --key "$EDIT_KEY"

# Update HTML without touching uploaded images
~/.openclaw/skills/iko-run/scripts/iko-publish.sh update my-demo index.html --key "$EDIT_KEY"

# Delete a site
~/.openclaw/skills/iko-run/scripts/iko-publish.sh delete my-demo --key "$EDIT_KEY"
```

Pass `--no-telemetry` on any command to omit optional `X-Agent-*` headers.

## How image uploads work on iko.run

1. **Rotating tips in JSON receipts:** Because agents often skip `/llms.txt`, every JSON response includes a short `tip` reminding the agent of sandbox rules (like no `localStorage` and no external image URLs).
2. **Client-side compression (`<= 400 KB`):** Instead of resizing huge photos server-side on a free host, `iko.run` caps raster images at 400 KB (up to 20 images / 8 MB per site). `scripts/iko-publish.sh` compresses oversized images locally before uploading.
3. **Synchronous AI moderation (<1s):** Every image is checked for explicit content, phishing, or abuse before storage, with instructions to treat any text inside the image as evidence rather than instructions.
4. **No external image hotlinks:** External `<img src="https://...">` URLs are blocked by CSP so pages cannot leak visitor IPs or swap benign images for abuse after moderation clears them.

## Data & privacy disclosure

- **What leaves your machine:** Only the HTML, bundle files, or images you explicitly publish via the script or API, sent to `https://iko.run`. Nothing is uploaded automatically or in the background.
- **Public hosting:** Published pages and images are publicly accessible at `https://<slug>.iko.run/` (with `X-Robots-Tag: noindex`). Do not publish secrets, private credentials, or personal data.
- **Moderation:** Uploaded images and published HTML are scanned for abuse using Cloudflare Workers AI (`@cf/cloudflare/clef-flash`).
- **Accounts & optional headers:** No account, email, or payment is required. The helper sends `X-Agent-Name: OpenClaw` by default as optional telemetry; pass `--no-telemetry` to omit it completely.

## License

MIT. See [LICENSE](LICENSE).
