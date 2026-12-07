# Sharing links (Cloudflare)

CleanerShot can turn a capture into a link on **your own domain**, served from **your own Cloudflare account**. Nothing passes through anyone else's servers.

## How it works

- A small Worker (`cshot-share`) and an R2 bucket (`cshot-share`) live in your Cloudflare account.
- **Copy Link** on a drawer card uploads the file to the Worker, which stores it in R2 under a random 10-character ID, then copies `https://share.example.com/<id>` to the clipboard.
- The link opens a clean viewer page (image or video, Download button, link previews in Slack/iMessage). `/<id>/raw` serves the bare file.
- **Expiry** (Settings › Sharing): never, 1, 7 or 30 days. Expired links answer *410 Gone* immediately; a daily cron deletes them from R2.
- **Delete Shared Link** in the card's context menu removes the file from R2.

The Worker source is [`CShot/Sharing/worker.js`](../CShot/Sharing/worker.js). Test it with `node tests/worker.test.mjs` (mock R2, no account needed).

## Setup (automatic)

Settings › Sharing › **Set Up Sharing…**, or **Copy Link** before setup:

1. Create a free Cloudflare account. R2 asks for a payment method once; the free tier includes 10 GB.
2. **Create Token** opens Cloudflare with the needed permissions pre-filled: Account Settings Read, Workers Scripts Edit, Workers R2 Storage Edit, Zone Read, Workers Routes Edit, DNS Edit. Paste the token into CleanerShot.
3. Pick a domain on your account plus a subdomain (e.g. `share.example.com`), or a free `workers.dev` address.
4. CleanerShot creates the bucket, deploys the Worker with a fresh random upload secret, adds the cleanup cron, attaches the address, and tests it.

The API token is used only during setup and never stored, so you can delete it in Cloudflare afterwards. CleanerShot keeps just the Worker address (preferences) and the upload secret (Keychain, this Mac only).

## More than one Mac

Set up once, then connect your other Macs with a **setup code**. No Cloudflare token is needed.

1. On the Mac that's set up: Settings › Sharing › **Copy Setup Code**.
2. On the other Mac: open the sharing setup and paste it under **Already set up on another Mac?** CleanerShot checks that the Worker accepts it before saving.

The code holds the Worker address and the upload secret, so treat it like a password. Universal Clipboard or AirDrop are good ways to move it.

If you run the full setup again on an account that already has the Worker, CleanerShot asks first. If this Mac is already connected to that address, the Worker keeps its upload secret and your other Macs stay connected. Otherwise it gets a new secret, and every other Mac needs the new setup code. Existing links keep working.

## Reconnect or remove

- **Reconnect:** if the setup finds CleanerShot's Worker already in your account, choose **Reconnect This Mac**. It keeps the same bucket and domain, and every existing link keeps working; the upload secret only changes if this Mac doesn't have it, and then other Macs need a new setup code. To force a new secret, disconnect first. Settings › Sharing also offers a reconnect when this Mac can't read its secret, for example after switching between differently signed builds.
- **Remove:** **Remove Everything from Cloudflare…** in the setup (after pasting a token) detaches the domain, deletes the Worker, deletes every shared file and the bucket, and disconnects this Mac. All links stop working.

The setup window floats above other windows while you copy the token, and the shrink button turns it into a slim bar you can expand again.

## Limits

- Cloudflare caps a request at 100 MB on the Free plan, so CleanerShot sends files over 16 MB in parts. A Worker set up before 0.8.3 can't take parts: choose **Set Up Again…** and **Reconnect This Mac** to update it. Until then, files over 100 MB are refused.
- Anyone with a link can open it. IDs are random (about 58 bits), and pages are marked `noindex`.
