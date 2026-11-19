#!/usr/bin/env node
// Isolated native lifecycle + authority + launch routing through the gs3 socket.
// GENTLE_PI_TEST_ROOT and JITI_PATH are supplied by the caller, never installed paths.
import assert from "node:assert/strict";
import { mkdtempSync, mkdirSync, writeFileSync, readFileSync, rmSync } from "node:fs";
import { join } from "node:path";
import { tmpdir } from "node:os";
import { fileURLToPath } from "node:url";
import net from "node:net";

const root = process.env.GENTLE_PI_TEST_ROOT;
if (!root || !process.env.JITI_PATH || !process.env.PI_TEST_ENTRY) throw new Error("GENTLE_PI_TEST_ROOT, JITI_PATH and PI_TEST_ENTRY are required");
const { createJiti } = await import(process.env.JITI_PATH);
const jiti = createJiti(import.meta.url);
const load = (path) => jiti.import(path);
const [integration, authority, freeze, bundled] = await Promise.all([
  load(join(root, "lib/session-profile-integration.ts")),
  load(join(root, "lib/session-profile-authority.ts")),
  load(join(root, "lib/session-profile-freeze.ts")),
  load(join(root, "lib/gentle-shell-bundled.ts")),
]);
const scratch = mkdtempSync(join(tmpdir(), "gs3-native-"));
const sockets = mkdtempSync("/tmp/gs3n-");
const prefix = join(scratch, "prefix");
const home = join(prefix, "config/gentle-ai");
mkdirSync(home, { recursive: true });
const catalog = { kind: "gentle-pi.agent_model_profiles", version: 1, profiles: {
  alpha: { explore: { model: "provider/alpha" } }, beta: { explore: { model: "provider/beta" } },
} };
const catalogPath = join(home, "profiles.json");
const other = join(scratch, "other-session.jsonl");
writeFileSync(catalogPath, JSON.stringify(catalog));
writeFileSync(other, "other session unchanged\n");
const beforeCatalog = readFileSync(catalogPath, "utf8"), beforeOther = readFileSync(other, "utf8");
process.env.GS3_PROFILE_SOCKET_DIR = sockets;
const install = await jiti.import(fileURLToPath(new URL("../../.pi/extensions/profile-server.ts", import.meta.url)), { default: true });
process.env.GENTLE_SHELL_PREFIX = prefix;
process.env.GENTLE_PI_CONFIG_HOME = join(scratch, "missing-fallback");
delete process.env.GENTLE_SHELL_CONFIG_HOME;
bundled.setBundledInstallForTesting({ root: prefix });
process.argv = ["node", "fixture", "--gs3-herdr-pane", "native"];
const path = join(sockets, `gs3-profile-${process.getuid()}-native.sock`);
const file = join(scratch, "session.jsonl");
let rows = [], serial = 0, id = "isolated-session", serviceAvailable = true, gate;
const manager = {
  getSessionId: () => id, getSessionFile: () => file, getBranch: () => rows,
  getEntry: (entryId) => rows.find((entry) => entry.id === entryId),
  getHeader: () => ({ type: "session", id }),
};
function save() { writeFileSync(file, [JSON.stringify({ type: "session", id }), ...rows.map((r) => JSON.stringify(r))].join("\n") + "\n"); }
function append(type, data) {
  rows.push({ type: "custom", customType: type, data, id: `e${++serial}`, parentId: rows.at(-1)?.id ?? null, timestamp: new Date().toISOString() });
  save();
}
save();
const owner = integration.createSessionProfileIntegration();
owner.start(manager, append, { reason: "startup" });
const handlers = {};
const pi = {
  on: (name, fn) => (handlers[name] ??= []).push(fn), registerCommand() {},
  events: { on() {}, emit(channel, request) {
    if (channel !== "gentle:desktop:profiles-service" || !serviceAvailable) return;
    request.respond({ schema: "gentle-pi.desktop-profiles-service/v1", dispose() {}, async apply(input) {
      if (input.mode !== "session" || !catalog.profiles[input.profile]) return { status: "unknown_profile" };
      const outcome = await integration.runCurrentSessionProfileSelection(manager, async (attachment, current) => {
        if (gate) await gate;
        if (!current()) return undefined;
        return attachment.bind(input.profile, catalog.profiles[input.profile]);
      });
      if (!outcome) return { status: "not_applied" };
      authority.publishSessionProfileOutcome(manager, outcome);
      return { status: outcome.state.status === "bound" ? "applied" : "not_applied" };
    } });
  } },
};
const ctx = { mode: "tui", sessionManager: manager };
const fire = async (name) => { for (const fn of handlers[name] ?? []) await fn({}, ctx); };
const request = (method, params = {}) => new Promise((resolve, reject) => {
  const client = net.createConnection(path); let data = "";
  const timeout = setTimeout(() => { client.destroy(); reject(new Error("socket timeout")); }, 2000);
  client.on("error", reject); client.on("connect", () => client.write(JSON.stringify({ id: 1, method, params }) + "\n"));
  client.on("data", (chunk) => { data += chunk; if (data.includes("\n")) { clearTimeout(timeout); client.destroy(); resolve(JSON.parse(data)); } });
});
let count = 0;
function check(name, condition) { assert.ok(condition, name); console.log(`PASS ${name}`); count++; }
try {
  install(pi, { root, load });
  await fire("session_start");
  await new Promise((resolve) => setTimeout(resolve, 100));
  check("native authority initially unbound", (await request("get")).result.profile === null);
  for (const name of ["alpha", "beta"]) {
    const reply = await request("use", { name });
    check(`native owner selects ${name}`, reply.result.ok && reply.result.profile.models.explore.model === `provider/${name}`);
    const resolution = freeze.resolveSessionProfile({ sessionId: id, cwd: scratch, configHome: home });
    check(`native launch route follows ${name}`, freeze.sessionProfileRoutingAt(resolution, { cwd: scratch, configHome: home }).explore.model === `provider/${name}`);
  }
  globalThis[Symbol.for("gentle-pi:session-profile-bindings")].set(id, { name: "old", origin: "user", modelProfiles: { explore: { model: "provider/old" } } });
  check("authority repairs clobbered map before launch", (await request("get")).result.profile.name === "beta" && freeze.sessionProfileModelProfiles(freeze.resolveSessionProfile({ sessionId: id, cwd: scratch, configHome: home })).explore.model === "provider/beta");
  const prior = readFileSync(file, "utf8");
  check("unknown profile rejected", !(await request("use", { name: "missing" })).result.ok && readFileSync(file, "utf8") === prior);
  serviceAvailable = false;
  check("unavailable owner rejected", !(await request("use", { name: "alpha" })).result.ok && readFileSync(file, "utf8") === prior);
  serviceAvailable = true;
  let release; gate = new Promise((resolve) => { release = resolve; });
  const pending = request("use", { name: "alpha" });
  await new Promise((resolve) => setTimeout(resolve, 30));
  check("concurrent request is busy", (await request("use", { name: "beta" })).result.error === "busy");
  // Change the actual manager identity before the queued native selection executes.
  id = "replacement-session"; release();
  const stale = await pending;
  check("stale selection is explicitly rejected", stale.result.ok === false && stale.result.error === "stale session");
  check("stale selection leaves session bytes unchanged", readFileSync(file, "utf8") === prior);
  id = "isolated-session"; gate = undefined;
  let releaseLifecycle; gate = new Promise((resolve) => { releaseLifecycle = resolve; });
  const oldRequest = request("use", { name: "alpha" });
  await new Promise((resolve) => setTimeout(resolve, 30));
  await fire("session_shutdown");
  owner.shutdown(manager, { reason: "new" });
  id = "new-session";
  releaseLifecycle();
  const oldReply = await oldRequest;
  check("shutdown rejects the old session request", oldReply.result.ok === false && oldReply.result.error === "stale session");
  check("shutdown prevents the native owner appending", readFileSync(file, "utf8") === prior);
  id = "isolated-session"; gate = undefined;
  owner.start(manager, append, { reason: "reload" });
  await fire("session_start");
  await new Promise((resolve) => setTimeout(resolve, 100));
  check("other session and global catalog untouched", readFileSync(other, "utf8") === beforeOther && readFileSync(catalogPath, "utf8") === beforeCatalog);
  writeFileSync(catalogPath, "invalid");
  check("invalid store rejected without session write", (await request("use", { name: "alpha" })).result.error === "no store" && readFileSync(file, "utf8") === prior);
  delete process.env.GENTLE_SHELL_PREFIX;
  check("missing store rejected without session write", (await request("use", { name: "alpha" })).result.error === "no store" && readFileSync(file, "utf8") === prior);
  await fire("session_shutdown");
  writeFileSync(catalogPath, beforeCatalog);
  delete process.env.GENTLE_SHELL_PREFIX;
  process.env.GENTLE_PI_CONFIG_HOME = home;
  process.argv = ["node", process.env.PI_TEST_ENTRY, "--gs3-herdr-pane", "native"];
  for (const key of Object.keys(handlers)) delete handlers[key];
  install(pi); // Production runtime resolution: no injected root or loader.
  await fire("session_start");
  await new Promise((resolve) => setTimeout(resolve, 100));
  const runtimeGet = await request("get");
  check("production runtime loader reads native authority", runtimeGet.result?.profile?.name === "beta");
  const runtimeUse = await request("use", { name: "alpha" });
  check("production runtime loader resolves effective catalog", runtimeUse.result?.ok === true && runtimeUse.result.profile.name === "alpha");
  console.log(`${count} passed, 0 failed`);
} finally {
  await fire("session_shutdown"); owner.shutdown(manager, { reason: "quit" });
  bundled.setBundledInstallForTesting(undefined);
  rmSync(scratch, { recursive: true, force: true }); rmSync(sockets, { recursive: true, force: true });
}
