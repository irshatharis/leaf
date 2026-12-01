// Runs only for /media and /downloads (wrangler.jsonc). Static assets answer a Range request unreliably (the whole
// file, or 416 for a range that fits, depending on Accept-Encoding), and Safari plays a video only from a server that
// answers ranges; a DMG download can resume with them too. So the whole file is asked for, and the range cut here.
export default {
  async fetch(request, env) {
    const range = request.method === "GET" ? request.headers.get("Range") : null;
    const response = await env.ASSETS.fetch(new Request(request.url, { method: request.method }));
    if (response.status !== 200) return response;
    const headers = new Headers(response.headers);
    headers.set("Accept-Ranges", "bytes");
    // The asset store has no type for .dmg and sends application/octet-stream.
    if (new URL(request.url).pathname.endsWith(".dmg")) headers.set("Content-Type", "application/x-apple-diskimage");
    if (!range) return new Response(response.body, { status: 200, headers });

    const body = await response.arrayBuffer();
    const size = body.byteLength;
    const match = /^bytes=(\d*)-(\d*)$/.exec(range.trim());
    let start = NaN;
    let end = size - 1;
    if (match && match[1] !== "") {
      start = Number(match[1]);
      if (match[2] !== "") end = Math.min(Number(match[2]), size - 1);
    } else if (match && match[2] !== "") {
      start = Math.max(size - Number(match[2]), 0);
    }
    if (!(start <= end)) {
      return new Response(null, { status: 416, headers: { "Content-Range": `bytes */${size}` } });
    }
    headers.set("Content-Range", `bytes ${start}-${end}/${size}`);
    headers.set("Content-Length", String(end - start + 1));
    return new Response(body.slice(start, end + 1), { status: 206, headers });
  },
};
