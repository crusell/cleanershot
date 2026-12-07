// CleanerShot share Worker. Deployed into the user's own Cloudflare account by CleanerShot's setup guide.
// Bindings: BUCKET (R2), UPLOAD_TOKEN (secret). Daily cron deletes expired shares.
//
//   PUT    /api/upload?name=<file name>&expires=<unix seconds|0>   (Bearer token, body = file) -> { id, url }
//   Larger files (Cloudflare caps a request at 100 MB on Free), all with the Bearer token:
//   POST   /api/multipart?name=&expires=             -> { id, upload }
//   PUT    /api/multipart/<id>?upload=<upload>&part=<1...>   (body = part) -> { partNumber, etag }
//   POST   /api/multipart/<id>?upload=<upload>       (body = [{ partNumber, etag }]) -> { id, url }
//   DELETE /api/multipart/<id>?upload=<upload>       gives up
//   DELETE /api/<id>                                               (Bearer token)
//   GET    /<id>        viewer page with link previews
//   GET    /<id>/raw    the file (?download=1 to save it)

const ID_ALPHABET = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const ID = /^[a-zA-Z0-9]{8,32}$/;

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const parts = url.pathname.split("/").filter(Boolean);

    if (parts[0] === "api") {
      if (!(await authorized(request, env))) return json({ error: "unauthorized" }, 401);
      if (request.method === "PUT" && parts[1] === "upload") return upload(request, env, url);
      if (parts[1] === "multipart") return multipart(request, env, url, parts[2]);
      if (request.method === "DELETE" && ID.test(parts[1] ?? "")) {
        await env.BUCKET.delete(parts[1]);
        return json({ deleted: parts[1] });
      }
      if (request.method === "GET" && parts[1] === "ping") return json({ ok: true });
      return json({ error: "not found" }, 404);
    }

    if (request.method !== "GET" && request.method !== "HEAD") return new Response("Method not allowed", { status: 405 });
    if (parts.length === 0) return page("CleanerShot", `<p class="muted">Screenshots shared with <a href="https://github.com/crusell/cleanershot">CleanerShot</a>.</p>`, 200);
    const id = parts[0];
    if (!ID.test(id) || parts.length > 2 || (parts[1] && parts[1] !== "raw")) return notFound();

    const object = parts[1] === "raw"
      ? await env.BUCKET.get(id, { range: request.headers, onlyIf: request.headers })
      : await env.BUCKET.head(id);
    if (!object) return notFound();
    if (expired(object)) return page("Link expired", `<p class="muted">This link has expired.</p>`, 410);

    return parts[1] === "raw" ? raw(object, request, url) : viewer(object, url, id);
  },

  async scheduled(controller, env) {
    let cursor;
    do {
      const list = await env.BUCKET.list({ cursor, include: ["customMetadata"] });
      const dead = list.objects.filter(expired).map((o) => o.key);
      if (dead.length) await env.BUCKET.delete(dead);
      cursor = list.truncated ? list.cursor : undefined;
    } while (cursor);
  },
};

async function authorized(request, env) {
  const given = (request.headers.get("Authorization") ?? "").replace(/^Bearer /, "");
  const enc = new TextEncoder();
  const [a, b] = await Promise.all([given, env.UPLOAD_TOKEN ?? ""].map((s) => crypto.subtle.digest("SHA-256", enc.encode(s))));
  return env.UPLOAD_TOKEN && crypto.subtle.timingSafeEqual(a, b);
}

async function upload(request, env, url) {
  if (!request.body) return json({ error: "empty body" }, 400);
  const id = newID();
  await env.BUCKET.put(id, request.body, metadata(request, url));
  return json({ id, url: `${url.origin}/${id}` });
}

async function multipart(request, env, url, id) {
  if (id === undefined && request.method === "POST") {
    const key = newID();
    const started = await env.BUCKET.createMultipartUpload(key, metadata(request, url));
    return json({ id: key, upload: started.uploadId });
  }
  const uploadId = url.searchParams.get("upload");
  if (!ID.test(id ?? "") || !uploadId) return json({ error: "not found" }, 404);
  const upload = env.BUCKET.resumeMultipartUpload(id, uploadId);
  if (request.method === "PUT") {
    const part = parseInt(url.searchParams.get("part") ?? "", 10);
    if (!(part >= 1 && part <= 10000) || !request.body) return json({ error: "bad part" }, 400);
    const { partNumber, etag } = await upload.uploadPart(part, request.body);
    return json({ partNumber, etag });
  }
  if (request.method === "POST") {
    await upload.complete(await request.json());
    return json({ id, url: `${url.origin}/${id}` });
  }
  if (request.method === "DELETE") {
    await upload.abort();
    return json({ aborted: id });
  }
  return json({ error: "not found" }, 404);
}

function metadata(request, url) {
  const name = (url.searchParams.get("name") ?? "capture").slice(0, 200);
  const expires = Math.max(0, parseInt(url.searchParams.get("expires") ?? "0", 10) || 0);
  return {
    httpMetadata: { contentType: request.headers.get("Content-Type") || "application/octet-stream" },
    customMetadata: { name, expires: String(expires), created: String(Math.floor(Date.now() / 1000)) },
  };
}

function newID() {
  const bytes = crypto.getRandomValues(new Uint8Array(10));
  return Array.from(bytes, (b) => ID_ALPHABET[b % ID_ALPHABET.length]).join("");
}

function expired(object) {
  const t = parseInt(object.customMetadata?.expires ?? "0", 10);
  return t > 0 && Date.now() / 1000 > t;
}

function raw(object, request, url) {
  const headers = new Headers();
  object.writeHttpMetadata(headers);
  headers.set("ETag", object.httpEtag);
  headers.set("Accept-Ranges", "bytes");
  headers.set("Cache-Control", "private, max-age=60");   // deleted or expired links stop working quickly
  headers.set("X-Content-Type-Options", "nosniff");
  // Never run anything from the bucket: no scripts, and only images and videos (not SVG) open in the browser.
  headers.set("Content-Security-Policy", "default-src 'none'; sandbox");
  headers.set("Referrer-Policy", "no-referrer");
  const type = object.httpMetadata?.contentType ?? "";
  const inline = /^(image|video)\//.test(type) && !type.startsWith("image/svg") && !url.searchParams.has("download");
  const name = (object.customMetadata?.name ?? "capture").replace(/["\\\r\n]/g, "");
  headers.set("Content-Disposition", `${inline ? "inline" : "attachment"}; filename="${name}"`);
  if (!("body" in object) || !object.body) return new Response(null, { status: 304, headers });
  let status = 200;
  if (object.range && request.headers.has("Range")) {
    const r = object.range;
    const offset = "suffix" in r ? object.size - r.suffix : r.offset ?? 0;
    const length = "suffix" in r ? r.suffix : r.length ?? object.size - offset;
    headers.set("Content-Range", `bytes ${offset}-${offset + length - 1}/${object.size}`);
    headers.set("Content-Length", String(length));
    status = 206;
  }
  return new Response(request.method === "HEAD" ? null : object.body, { status, headers });
}

function viewer(object, url, id) {
  const type = object.httpMetadata?.contentType ?? "";
  const name = object.customMetadata?.name ?? "Capture";
  const src = `${url.origin}/${id}/raw`;
  const isVideo = type.startsWith("video/");
  const media = isVideo
    ? `<video src="${src}" controls autoplay muted playsinline></video>`
    : `<img src="${src}" alt="${esc(name)}">`;
  const og = isVideo
    ? `<meta property="og:type" content="video.other"><meta property="og:video" content="${src}"><meta property="og:video:type" content="${esc(type)}">`
    : `<meta property="og:type" content="website"><meta property="og:image" content="${src}"><meta name="twitter:card" content="summary_large_image"><meta name="twitter:image" content="${src}">`;
  const body = `
    <main>
      <figure>${media}</figure>
      <footer>
        <span class="name">${esc(name)}</span>
        <a class="button" href="${src}?download=1">Download</a>
      </footer>
    </main>`;
  return page(name, body, 200, `<meta property="og:title" content="${esc(name)}"><meta property="og:url" content="${url.origin}/${id}">${og}`);
}

function page(title, body, status, head = "") {
  const html = `<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><meta name="robots" content="noindex">
<title>${esc(title)}</title>${head}<style>${CSS}</style></head><body>${body}</body></html>`;
  return new Response(html, {
    status,
    headers: {
      "Content-Type": "text/html; charset=utf-8",
      "Content-Security-Policy": "default-src 'none'; img-src 'self'; media-src 'self'; style-src 'unsafe-inline'; frame-ancestors 'none'; base-uri 'none'; form-action 'none'",
      "X-Content-Type-Options": "nosniff",
      "Referrer-Policy": "no-referrer",
    },
  });
}

const notFound = () => page("Not found", `<p class="muted">Nothing here.</p>`, 404);
const json = (data, status = 200) => Response.json(data, { status });
const esc = (s) => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);

const CSS = `
:root { color-scheme: light dark; --bg: #f5f5f7; --fg: #1d1d1f; --muted: #6e6e73; --card: #fff; --accent: #3b6cf6; }
@media (prefers-color-scheme: dark) { :root { --bg: #111113; --fg: #f5f5f7; --muted: #98989d; --card: #1c1c1e; --accent: #5b8cff; } }
* { box-sizing: border-box; }
body { margin: 0; min-height: 100vh; display: grid; place-items: center; background: var(--bg); color: var(--fg);
  font: 15px/1.4 -apple-system, BlinkMacSystemFont, "Segoe UI", Inter, sans-serif; padding: 24px; }
main { width: min(1200px, 100%); }
figure { margin: 0; display: grid; place-items: center; }
img, video { max-width: 100%; max-height: calc(100vh - 140px); border-radius: 12px; background: var(--card);
  box-shadow: 0 1px 2px rgba(0,0,0,.08), 0 12px 40px rgba(0,0,0,.18); }
footer { display: flex; align-items: center; justify-content: space-between; gap: 12px; margin-top: 16px; }
.name { color: var(--muted); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.button { background: var(--accent); color: #fff; text-decoration: none; padding: 8px 16px; border-radius: 999px; font-weight: 600; }
.muted { color: var(--muted); } a { color: var(--accent); }
`;
