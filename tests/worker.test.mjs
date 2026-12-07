// Run: node tests/worker.test.mjs  (mock R2; no Cloudflare account needed)
import worker from "../CShot/Sharing/worker.js";
import assert from "node:assert";
crypto.subtle.timingSafeEqual = (a, b) => Buffer.from(a).equals(Buffer.from(b));
const store = new Map(), pending = new Map();
let uploads = 0;
const obj = (key, v, body) => ({ key, size: v.data.length, httpEtag: '"e"', httpMetadata: v.http, customMetadata: v.meta,
  writeHttpMetadata: (h) => h.set("Content-Type", v.http.contentType), ...(body ? { body: v.data } : {}) });
const BUCKET = {
  async put(k, body, o) { store.set(k, { data: Buffer.from(await new Response(body).arrayBuffer()), http: o.httpMetadata, meta: o.customMetadata }); },
  async head(k) { const v = store.get(k); return v ? obj(k, v, false) : null; },
  async get(k, o) {
    const v = store.get(k); if (!v) return null;
    const m = /^bytes=-(\d+)$/.exec(o?.range?.get?.("Range") ?? "");
    return m ? { ...obj(k, { ...v, data: v.data.subarray(-m[1]) }, true), size: v.data.length, range: { suffix: +m[1] } } : obj(k, v, true);
  },
  async createMultipartUpload(k, o) { const id = "up" + ++uploads; pending.set(id, { k, o, parts: new Map() }); return { uploadId: id }; },
  resumeMultipartUpload(k, id) {
    const p = () => { const u = pending.get(id); if (!u || u.k !== k) throw new Error("no such upload"); return u; };
    return {
      async uploadPart(n, body) { p().parts.set(n, Buffer.from(await new Response(body).arrayBuffer())); return { partNumber: n, etag: `e${n}` }; },
      async complete(list) { const u = p(); store.set(k, { data: Buffer.concat(list.map((x) => { assert.equal(x.etag, `e${x.partNumber}`); return u.parts.get(x.partNumber); })), http: u.o.httpMetadata, meta: u.o.customMetadata }); pending.delete(id); },
      async abort() { p(); pending.delete(id); },
    };
  },
  async delete(k) { [].concat(k).forEach((x) => store.delete(x)); },
  async list() { return { objects: [...store].map(([k, v]) => obj(k, v, false)), truncated: false }; },
};
const env = { BUCKET, UPLOAD_TOKEN: "secret" };
const req = (path, init = {}) => worker.fetch(new Request("https://share.example.com" + path, init), env);
const auth = { Authorization: "Bearer secret" };

assert.equal((await req("/api/ping")).status, 401);
assert.equal((await req("/api/ping", { headers: { Authorization: "Bearer nope" } })).status, 401);
assert.equal((await req("/api/ping", { headers: auth })).status, 200);
let r = await req("/api/upload?name=shot.png&expires=0", { method: "PUT", headers: { ...auth, "Content-Type": "image/png" }, body: "PNGDATA" });
assert.equal(r.status, 200);
const { id, url } = await r.json();
assert.match(url, new RegExp(`^https://share.example.com/${id}$`));
r = await req(`/${id}`); assert.equal(r.status, 200); const html = await r.text();
assert.ok(html.includes(`og:image" content="https://share.example.com/${id}/raw`)); assert.ok(html.includes("shot.png"));
r = await req(`/${id}/raw`); assert.equal(r.status, 200); assert.equal(r.headers.get("Content-Type"), "image/png"); assert.equal(await r.text(), "PNGDATA");
r = await req(`/${id}/raw`, { headers: { Range: "bytes=-3" } });
assert.equal(r.status, 206); assert.equal(r.headers.get("Content-Range"), "bytes 4-6/7"); assert.equal(await r.text(), "ATA");
assert.match(r.headers.get("Content-Security-Policy"), /sandbox/);
r = await req(`/api/upload?name=x.svg&expires=0`, { method: "PUT", headers: { ...auth, "Content-Type": "image/svg+xml" }, body: "<svg/>" });
const svg = (await r.json()).id;
assert.match((await req(`/${svg}/raw`)).headers.get("Content-Disposition"), /^attachment/);
r = await req(`/${id}/raw?download=1`); assert.match(r.headers.get("Content-Disposition"), /^attachment/);
r = await req(`/api/upload?name=<x>".mov&expires=1`, { method: "PUT", headers: { ...auth, "Content-Type": "video/quicktime" }, body: "V" });
const old = (await r.json()).id;
r = await req(`/${old}`); assert.equal(r.status, 410);
await worker.scheduled({}, env); assert.ok(!store.has(old)); assert.ok(store.has(id));
r = await req(`/api/upload?name=a&expires=0`, { method: "PUT", headers: { ...auth, "Content-Type": "video/mp4" }, body: "V" });
const vid = (await r.json()).id; const vh = await (await req(`/${vid}`)).text(); assert.ok(vh.includes("<video")); 
assert.equal((await req(`/api/${id}`, { method: "DELETE" })).status, 401);
assert.equal((await req(`/api/${id}`, { method: "DELETE", headers: auth })).status, 200);
assert.equal((await req(`/${id}`)).status, 404);
// A large file in parts.
assert.equal((await req("/api/multipart?name=big.mov&expires=0", { method: "POST" })).status, 401);
const begin = async () => (await req("/api/multipart?name=big.mov&expires=0", { method: "POST", headers: { ...auth, "Content-Type": "video/quicktime" } })).json();
const big = await begin(), at = `/api/multipart/${big.id}?upload=${big.upload}`;
const done = [];
for (const [i, body] of ["AAA", "BBB", "C"].entries()) done.push(await (await req(`${at}&part=${i + 1}`, { method: "PUT", headers: auth, body })).json());
assert.equal((await req(`/${big.id}`)).status, 404);   // not there until it's complete
assert.equal((await req(`${at}&part=0`, { method: "PUT", headers: auth, body: "x" })).status, 400);
r = await req(at, { method: "POST", headers: auth, body: JSON.stringify(done) });
assert.equal((await r.json()).url, `https://share.example.com/${big.id}`);
r = await req(`/${big.id}/raw`); assert.equal(await r.text(), "AAABBBC"); assert.equal(r.headers.get("Content-Type"), "video/quicktime");
const gone = await begin();
assert.equal((await req(`/api/multipart/${gone.id}?upload=${gone.upload}`, { method: "DELETE", headers: auth })).status, 200);
assert.equal(pending.size, 0);
assert.equal((await req(`/../etc`)).status, 404);
assert.equal((await req(`/`)).status, 200);
console.log("worker tests ok");
