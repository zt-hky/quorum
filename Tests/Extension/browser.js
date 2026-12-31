// A real Chromium with the unpacked extension, the meeting sites pointed at a local server with the fixture pages, and the stand-in
// host. Needs a Chromium that still takes --load-extension (Chromium or Chrome for Testing) and openssl. Set CHROMIUM to pick one.
import { chmodSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

const here = import.meta.dir;
const extensionID = "penanhdcjhmljfhinjkjflpoidpoekof";

export async function until(check, ms = 8000, what = "condition") {
  const end = Date.now() + ms;
  for (;;) {
    const value = await check();
    if (value) return value;
    if (Date.now() > end) throw new Error(`timed out: ${typeof what === "function" ? what() : what}`);
    await Bun.sleep(50);
  }
}

export async function start() {
  const dir = mkdtempSync(join(tmpdir(), "quorum-ext-"));
  const extension = join(dir, "extension"), profile = join(dir, "profile"), log = join(dir, "host.log"), version = join(dir, "version");
  cpSync(join(here, "../../extension"), extension, { recursive: true });
  writeFileSync(log, "");
  writeFileSync(version, JSON.parse(readFileSync(join(extension, "manifest.json"), "utf8")).version);

  const host = join(dir, "host.sh");
  writeFileSync(host, `#!/bin/sh\nQUORUM_LOG='${log}' QUORUM_VERSION='${version}' exec '${process.execPath}' '${join(here, "host.js")}'\n`);
  chmodSync(host, 0o755);
  const hosts = join(profile, "NativeMessagingHosts"), hostManifest = join(hosts, "vn.io.kyng.quorum.json");
  mkdirSync(hosts, { recursive: true });
  const installHost = () => writeFileSync(hostManifest, JSON.stringify({
    name: "vn.io.kyng.quorum", description: "test", type: "stdio", path: host, allowed_origins: [`chrome-extension://${extensionID}/`],
  }));
  installHost();
  // As in the user's browser: without developer mode Chromium switches an unpacked extension off when it reloads.
  mkdirSync(join(profile, "Default"));
  writeFileSync(join(profile, "Default/Preferences"), JSON.stringify({ extensions: { ui: { developer_mode: true } } }));

  Bun.spawnSync(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1", "-subj", "/CN=localhost",
    "-keyout", join(dir, "key.pem"), "-out", join(dir, "cert.pem")], { stderr: "ignore" });
  const page = (name) => new Response(Bun.file(join(here, "fixtures", name)), { headers: { "content-type": "text/html; charset=utf-8" } });
  const server = Bun.serve({
    port: 0, hostname: "127.0.0.1",
    tls: { key: Bun.file(join(dir, "key.pem")), cert: Bun.file(join(dir, "cert.pem")) },
    fetch(request) {
      const url = new URL(request.url);
      const site = (request.headers.get("host") || url.host).split(":")[0];
      if (site === "meet.google.com") return page("meet.html");
      if (site === "teams.microsoft.com") return page("teams.html");
      if (site === "app.zoom.us") return page(url.pathname.endsWith("/join") ? "zoom-frame.html" : "zoom.html");
      return new Response("", { status: 404 });
    },
  });

  const chrome = Bun.spawn([process.env.CHROMIUM || "chromium", "--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`,
    `--load-extension=${extension}`, `--disable-extensions-except=${extension}`, `--host-resolver-rules=MAP * 127.0.0.1:${server.port}`,
    "--ignore-certificate-errors", "--no-first-run", "--no-default-browser-check", "about:blank"], { stdout: "ignore", stderr: "ignore" });
  const active = join(profile, "DevToolsActivePort");
  const [port, path] = await until(() => {
    const lines = existsSync(active) ? readFileSync(active, "utf8").split("\n") : [];
    return lines.length > 1 && lines;
  }, 20000, "Chromium to start");
  const socket = new WebSocket(`ws://127.0.0.1:${port}${path}`);
  await new Promise((resolve, reject) => { socket.onopen = resolve; socket.onerror = reject; });
  let id = 0;
  const waiting = new Map();
  socket.onmessage = ({ data }) => {
    const { id, result, error } = JSON.parse(data);
    if (!waiting.has(id)) return;
    const [resolve, reject] = waiting.get(id);
    waiting.delete(id);
    error ? reject(new Error(error.message)) : resolve(result);
  };
  const cdp = (method, params = {}, sessionId) => new Promise((resolve, reject) => {
    waiting.set(++id, [resolve, reject]);
    socket.send(JSON.stringify({ id, method, params, sessionId }));
  });

  /** A new tab in front. `run` evaluates in the page; `sim` drives the fixture, which for Zoom is inside the iframe. */
  async function open(url) {
    const { targetId } = await cdp("Target.createTarget", { url });
    const { sessionId } = await cdp("Target.attachToTarget", { targetId, flatten: true });
    const run = async (expression) => {
      const { result, exceptionDetails } = await cdp("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true }, sessionId);
      if (exceptionDetails) throw new Error(exceptionDetails.exception?.description || exceptionDetails.text);
      return result.value;
    };
    const sim = url.includes("zoom.us") ? "document.querySelector('#webclient')?.contentWindow?.sim" : "window.sim";
    await until(() => run(`Boolean(${sim})`).catch(() => false), 10000, `fixture of ${url}`);
    return {
      run,
      sim: (call) => run(`${sim}.${call}`),
      front: () => cdp("Target.activateTarget", { targetId }),
      close: () => cdp("Target.closeTarget", { targetId }),
    };
  }

  const messages = (from = 0) => readFileSync(log, "utf8").split("\n").filter(Boolean).map((line) => JSON.parse(line)).slice(from);
  return {
    open,
    messages,
    installHost,
    removeHost: () => rmSync(hostManifest),
    /** What an update of the app does: rewrite the extension's folder, and its host then announces the newer version. */
    update(next) {
      const file = join(extension, "manifest.json");
      writeFileSync(file, JSON.stringify({ ...JSON.parse(readFileSync(file, "utf8")), version: next }));
      writeFileSync(version, next);
    },
    async stop() {
      socket.close();
      chrome.kill();
      await chrome.exited;
      server.stop(true);
      rmSync(dir, { recursive: true, force: true });
    },
  };
}
