// @ts-check
// --dir: a static build folder served on 127.0.0.1, answering the way most static hosts do.
import { createServer } from "node:http";
import { createReadStream, realpathSync, statSync } from "node:fs";
import { extname, isAbsolute, join, relative, sep } from "node:path";
import { pipeline } from "node:stream";

const TEXT = "; charset=utf-8";
const TYPES = {
  ".html": "text/html" + TEXT,
  ".htm": "text/html" + TEXT,
  ".css": "text/css" + TEXT,
  ".js": "text/javascript" + TEXT,
  ".mjs": "text/javascript" + TEXT,
  ".txt": "text/plain" + TEXT,
  ".md": "text/markdown" + TEXT,
  ".xml": "application/xml",
  ".json": "application/json",
  ".webmanifest": "application/manifest+json",
  ".gz": "application/gzip",
  ".pdf": "application/pdf",
  ".svg": "image/svg+xml",
  ".png": "image/png",
  ".jpg": "image/jpeg",
  ".jpeg": "image/jpeg",
  ".gif": "image/gif",
  ".webp": "image/webp",
  ".avif": "image/avif",
  ".ico": "image/x-icon",
  ".woff": "font/woff",
  ".woff2": "font/woff2",
  ".ttf": "font/ttf",
  ".otf": "font/otf",
  ".mp4": "video/mp4",
  ".webm": "video/webm",
};

/** @param {string} folder @returns {Promise<{ origin: string, close: () => void }>} */
export function serveFolder(folder) {
  const root = realpathSync(folder);
  // A path resolves only to a file inside the folder: links are followed first, so none leads out of it.
  const inside = path => {
    if (path.includes("\0")) return null;
    try {
      const real = realpathSync(join(root, path)),
        rel = relative(root, real);
      return rel === ".." || rel.startsWith(".." + sep) || isAbsolute(rel) ? null : { real, stat: statSync(real) };
    } catch {
      return null;
    }
  };
  const send = (req, res, status, { real, stat }) => {
    res.writeHead(status, {
      "Content-Type": TYPES[extname(real).toLowerCase()] || "application/octet-stream",
      "Content-Length": stat.size,
    });
    if (req.method === "HEAD") res.end();
    else pipeline(createReadStream(real), res, () => {});
  };
  const server = createServer((req, res) => {
    if (req.method !== "GET" && req.method !== "HEAD") return void res.writeHead(405, { Allow: "GET, HEAD" }).end();
    const url = new URL(req.url || "/", "http://x");
    let path;
    try {
      path = decodeURIComponent(url.pathname);
    } catch {
      return void res.writeHead(400).end();
    }
    // A folder's address gets its slash first, so the links in its index.html resolve as they will on the host.
    if (!path.endsWith("/") && inside(path)?.stat.isDirectory())
      return void res.writeHead(301, { Location: url.pathname + "/" + url.search }).end();
    for (const p of path.endsWith("/") ? [path + "index.html"] : [path, path + ".html"]) {
      const f = inside(p);
      if (f?.stat.isFile()) return send(req, res, 200, f);
    }
    // https://docs.github.com/en/pages/getting-started-with-github-pages/creating-a-custom-404-page-for-your-github-pages-site
    const notFound = inside("/404.html");
    if (notFound?.stat.isFile()) send(req, res, 404, notFound);
    else res.writeHead(404, { "Content-Type": "text/plain" + TEXT }).end("Not found");
  });
  return new Promise((ok, fail) =>
    server.once("error", fail).listen(0, "127.0.0.1", () =>
      ok({
        origin: `http://127.0.0.1:${/** @type {import("node:net").AddressInfo} */ (server.address()).port}`,
        close: () => {
          server.closeAllConnections();
          server.close();
        },
      }),
    ),
  );
}
