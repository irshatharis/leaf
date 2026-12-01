// Checks a deployed copy of the site and screenshots it: every page and asset answers with the right status and type,
// the video answers range requests, the tooling isn't published, and each page in light and dark at desktop and phone
// width, with what it downloads.
// Usage: Site/tools/check.sh <base url> <screenshot folder>
import puppeteer from "puppeteer-core";
import { mkdirSync } from "node:fs";

const [base, out] = process.argv.slice(2);
mkdirSync(out, { recursive: true });
let failed = 0;
const check = (ok, what) => { console.log(`${ok ? "ok  " : "FAIL"} ${what}`); if (!ok) failed++; };

const expected = [
  ["/", 200, "text/html"],
  ["/download", 200, "text/html"],
  ["/privacy", 200, "text/html"],
  ["/no-such-page", 404, "text/html"],
  ["/style.css", 200, "text/css"],
  ["/icon.webp", 200, "image/webp"],
  ["/favicon.png", 200, "image/png"],
  ["/apple-touch-icon.png", 200, "image/png"],
  ["/media/poster.jpg", 200, "image/jpeg"],
  ["/media/video.mp4", 200, "video/mp4"],
  ...["daily", "todos", "palette", "outline"].flatMap((n) =>
    ["light", "dark"].map((a) => [`/media/${n}-${a}.webp`, 200, "image/webp"])),
  ["/downloads/Leaf.dmg", 200, "application/x-apple-diskimage"],
  ["/deploy.sh", 404], ["/worker.js", 404], ["/wrangler.jsonc", 404], ["/tools/screenshots.sh", 404], ["/.assetsignore", 404], ["/_headers", 404],
];
for (const [path, status, type] of expected) {
  const response = await fetch(base + path, { redirect: "follow" });
  const got = response.headers.get("content-type") ?? "";
  const bytes = (await response.arrayBuffer()).byteLength;
  check(response.status === status && (!type || got.startsWith(type)),
    `${path} ${response.status} ${got} ${bytes} B${response.status !== status ? ` (wanted ${status})` : ""}`);
}

const video = base + "/media/video.mp4";
const full = await fetch(video);
const size = (await full.arrayBuffer()).byteLength;
check(full.headers.get("accept-ranges") === "bytes", `/media/video.mp4 Accept-Ranges: ${full.headers.get("accept-ranges")}`);
for (const [range, status, contentRange, length] of [
  ["bytes=0-1023", 206, `bytes 0-1023/${size}`, 1024],
  ["bytes=0-1", 206, `bytes 0-1/${size}`, 2],
  [`bytes=${size - 100}-`, 206, `bytes ${size - 100}-${size - 1}/${size}`, 100],
  ["bytes=-500", 206, `bytes ${size - 500}-${size - 1}/${size}`, 500],
  [`bytes=${size}-`, 416, `bytes */${size}`, 0],
]) {
  const r = await fetch(video, { headers: { Range: range } });
  const got = (await r.arrayBuffer()).byteLength;
  check(r.status === status && r.headers.get("content-range") === contentRange && got === length,
    `/media/video.mp4 Range ${range}: ${r.status} ${r.headers.get("content-range")} ${got} B`);
}
const dmg = await fetch(base + "/downloads/Leaf.dmg", { method: "HEAD" });
console.log(`info /downloads/Leaf.dmg content-disposition: ${dmg.headers.get("content-disposition")}`);

const browser = await puppeteer.launch({
  executablePath: "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome",
  headless: true,
});
const sizes = { desktop: { width: 1440, height: 900, deviceScaleFactor: 1 }, phone: { width: 390, height: 844, deviceScaleFactor: 2, isMobile: true, hasTouch: true } };
for (const page of ["/", "/download", "/privacy"]) {
  for (const [device, viewport] of Object.entries(sizes)) {
    for (const scheme of ["light", "dark"]) {
      const context = await browser.createBrowserContext();
      const tab = await context.newPage();
      await tab.setViewport(viewport);
      await tab.emulateMediaFeatures([{ name: "prefers-color-scheme", value: scheme }]);
      const problems = [];
      // The irshath.com zone injects Cloudflare Web Analytics into every host (its free plan allows no exclusion rule);
      // the site's CSP blocks it on purpose so the "no analytics" promise holds.
      tab.on("console", (m) => { if (m.type() === "error" && !m.text().includes("static.cloudflareinsights.com")) problems.push(m.text()); });
      tab.on("pageerror", (e) => problems.push(String(e)));
      let firstLoad = 0;
      const network = await tab.createCDPSession();
      await network.send("Network.enable");
      network.on("Network.loadingFinished", (e) => { firstLoad += e.encodedDataLength; });
      await tab.goto(base + page, { waitUntil: "networkidle0" });
      const atFirstLoad = firstLoad;
      const overflow = await tab.evaluate(() => document.documentElement.scrollWidth - window.innerWidth);
      await tab.evaluate(async () => {
        for (let y = 0; y < document.body.scrollHeight; y += 600) { window.scrollTo(0, y); await new Promise((r) => setTimeout(r, 60)); }
        window.scrollTo(0, 0);
      });
      await tab.waitForNetworkIdle();
      const broken = await tab.evaluate(() => [...document.images].filter((i) => !i.complete || i.naturalWidth === 0).map((i) => i.currentSrc || i.src));
      const name = `${page === "/" ? "home" : page.slice(1)}-${device}-${scheme}.png`;
      await tab.screenshot({ path: `${out}/${name}`, fullPage: true });
      check(problems.length === 0 && broken.length === 0 && overflow <= 0,
        `${name} transfers ${(atFirstLoad / 1024).toFixed(1)} KiB on load, ${(firstLoad / 1024).toFixed(1)} KiB scrolled to the end` +
        `${overflow > 0 ? `, ${overflow}px wider than the screen` : ""}${broken.length ? `, broken images ${broken}` : ""}${problems.length ? `, errors ${problems}` : ""}`);
      await context.close();
    }
  }
}
await browser.close();
console.log(failed ? `${failed} failed` : "all passed");
process.exit(failed ? 1 : 0);
