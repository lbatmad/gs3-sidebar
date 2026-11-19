/**
 * gs3 profile channel — a direct HUD ↔ session channel for loading profiles.
 *
 * The gs3-hud rail derives this socket's path from its --pane argument
 * (/tmp/gs3-profile-<uid>-<pane>.sock) and sends no text or keys to the agent
 * pane: a profile click loads the profile through this socket instead of
 * typing a command into the chat. The pane id arrives as the gs3-herdr-pane
 * command-line argument (the flag is owned by the herdr-session bridge and
 * read here straight from argv); without it there is no rail to serve and
 * the extension stays dormant.
 *
 * Protocol: one JSON request per connection, one JSON reply per line.
 *   {"id":..,"method":"get","params":{}}
 *       → {"result":{"profile":null | {name, models}}}   models: role → {model, tier?}
 *   {"id":..,"method":"use","params":{"name":".."}}
 *       → {"result":{"ok":true,"profile":{name, models}}}
 *       → {"result":{"ok":false,"error":"..","names":[..]}}
 *
 * "use" requests the native profiles owner's session action. The owner may
 * persist a session snapshot; this channel never writes shared routing or
 * sends profile names as command text.
 *
 * The socket base is fixed /tmp on purpose: the bundled shell rebuilds the
 * environment, so TMPDIR differs between the rail and the agent process.
 */
import net from "node:net";
import { readFileSync, unlinkSync, chmodSync, statSync } from "node:fs";
import { join, dirname } from "node:path";
import { homedir } from "node:os";
import { createRequire } from "node:module";
import { pathToFileURL } from "node:url";
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

type NativeSeams = {
	resolveGentlePiConfigHome(env: NodeJS.ProcessEnv, home: string): string;
	readSessionProfileAuthority(manager: unknown): { available: boolean; binding?: { name: string; modelProfiles: ModelConfig } };
};

// Normal Pi calls the factory with only pi. The explicit loader is for isolated tests.
async function nativeSeams(test?: { root: string; load(path: string): Promise<any> }): Promise<NativeSeams | undefined> {
	try {
		let root: string, load: (path: string) => Promise<any>;
		if (test) ({ root, load } = test);
		else {
			const runtime = createRequire(process.argv[1]);
			root = dirname(runtime.resolve("gentle-pi/package.json"));
			const { createJiti } = await import(pathToFileURL(runtime.resolve("jiti")).href);
			const jiti = createJiti(pathToFileURL(join(root, "package.json")).href);
			load = (path) => jiti.import(pathToFileURL(path).href);
		}
		const [config, authority] = await Promise.all([
			load(join(root, "lib", "gentle-shell-bundled.ts")),
			load(join(root, "lib", "session-profile-authority.ts")),
		]);
		if (typeof config.resolveGentlePiConfigHome !== "function" || typeof authority.readSessionProfileAuthority !== "function") return undefined;
		return { resolveGentlePiConfigHome: config.resolveGentlePiConfigHome, readSessionProfileAuthority: authority.readSessionProfileAuthority };
	} catch { return undefined; }
}
// Fixed /tmp by default: the bundled shell rebuilds the environment, so TMPDIR differs between
// the rail and the agent process. GS3_PROFILE_SOCKET_DIR lets an isolated runner point both sides
// at a short scratch directory (unix socket paths cap at ~104 bytes).
// Used verbatim, with no trimming: the rail reads the same variable with the same rule, and any
// normalisation on one side alone would make the two derive different socket files.
const SOCKET_BASE = process.env.GS3_PROFILE_SOCKET_DIR || "/tmp";

interface RoutingEntry {
	model?: string;
	tier?: string;
}
type ModelConfig = Record<string, RoutingEntry>;

function readProfiles(native: NativeSeams): { names: string[] } | undefined {
	try {
		const home = native.resolveGentlePiConfigHome(process.env, homedir());
		const store = JSON.parse(readFileSync(join(home, "profiles.json"), "utf8"));
		if (!store || store.kind !== "gentle-pi.agent_model_profiles" || store.version !== 1 || !store.profiles || typeof store.profiles !== "object" || Array.isArray(store.profiles)) return undefined;
		return { names: Object.keys(store.profiles) };
	} catch { return undefined; }
}

type OwnerService = { schema: string; apply(request: { profile: string; mode: "session" }): Promise<{ status: string; notes?: Array<{ level: string; text: string }> }>; dispose(): void };
function discover(pi: ExtensionAPI, context: ExtensionContext): Promise<OwnerService | undefined> {
	return new Promise((resolve) => {
		let settled = false;
		const timer = setTimeout(() => { settled = true; resolve(undefined); }, 100);
		const respond = (value: OwnerService) => {
			if (!value || value.schema !== "gentle-pi.desktop-profiles-service/v1" || typeof value.apply !== "function" || typeof value.dispose !== "function") return;
			if (settled) { try { value.dispose(); } catch {} return; }
			settled = true; clearTimeout(timer); resolve(value);
		};
		try { pi.events.emit("gentle:desktop:profiles-service", { context, respond }); }
		catch { settled = true; clearTimeout(timer); resolve(undefined); }
	});
}

/**
 * The pane id the gs3 launcher passed as --gs3-herdr-pane. The herdr-session bridge owns that
 * flag's registration; registering it here too is a loader conflict (resource-loader's
 * detectExtensionConflicts reports two extensions registering one flag as an error), and
 * getFlag would hide the value anyway (loader.js: a flag is only visible to the extension
 * that registered it). The value therefore comes straight from the command line the launcher
 * built, stopping at the "--" separator so a user argument can never pose as a pane.
 */
function paneFromArgv(argv: readonly string[] = process.argv): string | undefined {
	for (let i = 0; i < argv.length; i++) {
		const arg = argv[i]!;
		if (arg === "--") return undefined;
		if (arg === "--gs3-herdr-pane") {
			const value = argv[i + 1];
			return typeof value === "string" && value.length > 0 && value !== "--" ? value : undefined;
		}
		if (arg.startsWith("--gs3-herdr-pane=")) {
			const value = arg.slice("--gs3-herdr-pane=".length);
			return value.length > 0 ? value : undefined;
		}
	}
	return undefined;
}

function socketPath(pane: string): string {
	return join(SOCKET_BASE, `gs3-profile-${process.getuid()}-${pane}.sock`);
}

function reply(socket: net.Socket, payload: Record<string, unknown>): void {
	socket.end(`${JSON.stringify(payload)}\n`);
}

/**
 * Push one event to the rail. The rail listens on /tmp/gs3-agent-<uid>-<pane>.sock (0600), the
 * extension connects, writes one JSON line and closes. A missing rail or a failed connect is
 * silent on purpose: the channel is a nicety, it must never disturb the session.
 */
function pushAgentEvent(pane: string, type: "blocked" | "working" | "idle" | "note", text: string, socket: net.Socket | undefined): Promise<boolean> {
	if (socket) return Promise.resolve(false);
	const base = process.env.GS3_AGENT_EVENT_DIR?.trim() || "/tmp";
	const path = join(base, `gs3-agent-${process.getuid()}-${pane}.sock`);
	// The caller decides what a failed delivery means: hooks stay silent, an explicit command
	// tells the human the truth.
	return new Promise((resolve) => {
		let settled = false;
		const finish = (ok: boolean) => { if (settled) return; settled = true; clearTimeout(timer); client.destroy(); resolve(ok); };
		const client = net.createConnection(path);
		const timer = setTimeout(() => finish(false), 500);
		client.on("error", () => finish(false));
		client.on("close", () => finish(false));
		client.on("connect", () => {
			client.write(`${JSON.stringify({ type, text, ts: Date.now() })}\n`, () => finish(true));
		});
	});
}

export default function profileChannelExtension(pi: ExtensionAPI, test?: { root: string; load(path: string): Promise<any> }): void {
	const native = nativeSeams(test);
	// The bridge owns the gs3-herdr-pane flag; this extension registers nothing of its own
	// (a second registration is the loader conflict this file used to trigger) and reads the
	// pane from argv instead.
	let server: net.Server | undefined;
	let serving = "";
	let sessionId: string | undefined;
	let context: ExtensionContext | undefined;
	let epoch = 0;
	let busy = false;

	async function currentBinding(): Promise<{ name: string; models: ModelConfig } | null | undefined> {
		try {
			const host = context, manager = host?.sessionManager, seams = await native;
			if (!seams || !manager || context !== host || manager.getSessionId() !== sessionId) return undefined;
			const file = manager.getSessionFile();
			const result = seams.readSessionProfileAuthority(manager);
			if (context !== host || manager.getSessionId() !== sessionId || manager.getSessionFile() !== file || result?.available !== true) return undefined;
			if (!result.binding) return null;
			if (typeof result.binding.name !== "string" || !result.binding.modelProfiles || typeof result.binding.modelProfiles !== "object") return undefined;
			return { name: result.binding.name, models: result.binding.modelProfiles };
		} catch { return undefined; }
	}

	async function handle(request: unknown, socket: net.Socket): Promise<void> {
		const id = (request as { id?: unknown })?.id;
		const method = (request as { method?: unknown })?.method;
		const params = (request as { params?: Record<string, unknown> })?.params ?? {};
		if (method === "get") {
			const profile = await currentBinding();
			if (profile === undefined) reply(socket, { id, error: { message: "profile authority unavailable" } });
			else reply(socket, { id, result: { profile } });
			return;
		}
		if (method === "use") {
			const host = context, requestEpoch = epoch, manager = host?.sessionManager;
			let requestSession: string | undefined, requestFile: string | undefined;
			try { requestSession = manager?.getSessionId(); requestFile = manager?.getSessionFile(); } catch { /* unavailable */ }
			const current = () => {
				try { return !!manager && !!requestSession && requestSession === sessionId && epoch === requestEpoch && context === host && manager.getSessionId() === requestSession && manager.getSessionFile() === requestFile; }
				catch { return false; }
			};
			const seams = await native;
			const store = seams && readProfiles(seams);
			if (!store) {
				reply(socket, { id, result: { ok: false, error: "no store" } });
				return;
			}
			const name = params.name;
			if (typeof name !== "string" || !store.names.includes(name)) {
				reply(socket, { id, result: { ok: false, error: "not found", names: store.names } });
				return;
			}
			if (sessionId === undefined) {
				reply(socket, { id, result: { ok: false, error: "no session id" } });
				return;
			}
			if (busy || !host) { reply(socket, { id, result: { ok: false, error: busy ? "busy" : "unavailable" } }); return; }
			if (!current()) { reply(socket, { id, result: { ok: false, error: "stale session" } }); return; }
			busy = true;
			let service: OwnerService | undefined;
			try {
				service = await discover(pi, host);
				if (!current()) { reply(socket, { id, result: { ok: false, error: "stale session" } }); return; }
				if (!service) { reply(socket, { id, result: { ok: false, error: "unavailable" } }); return; }
				const result = await service.apply({ profile: name, mode: "session" });
				if (!current()) { reply(socket, { id, result: { ok: false, error: "stale session" } }); return; }
				if (result?.status !== "applied") { reply(socket, { id, result: { ok: false, error: result?.status ?? "unavailable" } }); return; }
				const profile = await currentBinding();
				if (!current()) { reply(socket, { id, result: { ok: false, error: "stale session" } }); return; }
				if (!profile || profile.name !== name) { reply(socket, { id, result: { ok: false, error: "authority unavailable" } }); return; }
				// The owner's result has no structured live-model outcome. Never infer it
				// from translated human-facing notice text.
				const live = profile.models.orchestrator?.model ? "unknown" : "none";
				reply(socket, { id, result: { ok: true, live, profile } });
			} catch { reply(socket, { id, result: { ok: false, error: "unavailable" } }); }
			finally { try { service?.dispose(); } catch {} busy = false; }
			return;
		}
		reply(socket, { id, error: { message: "unknown method" } });
	}

	function stop(): void {
		// `serving` holds the socket path; closing the listener removes it too, and this
		// unlink also covers a path left behind by a crashed previous session.
		const path = serving;
		serving = "";
		const running = server;
		server = undefined;
		running?.close();
		if (path) {
			try {
				unlinkSync(path);
			} catch {
				// Already gone.
			}
		}
	}

	function start(pane: string): void {
		const path = socketPath(pane);
		if (serving === path) return;
		stop();
		// A previous session may have died without unlinking its socket.
		try {
			unlinkSync(path);
		} catch {
			// Nothing stale.
		}
		const listening = net.createServer((socket) => {
			socket.on("error", () => socket.destroy());
			let data = "";
			socket.on("data", (chunk) => {
				data += chunk;
				if (data.length > 65536) {
					socket.destroy();
					return;
				}
				const newline = data.indexOf("\n");
				if (newline === -1) return;
				const line = data.slice(0, newline);
				// JSON.parse runs before any promise exists, so it needs its own guard; the
				// handler's asynchronous failures are answered separately.
				let parsed: unknown;
				try {
					parsed = JSON.parse(line);
				} catch {
					reply(socket, { error: { message: "malformed request" } });
					return;
				}
				handle(parsed, socket).catch(() => reply(socket, { error: { message: "request failed" } }));
			});
		});
		listening.on("error", () => {
			// An asynchronous bind failure must not leave the process on a restrictive umask.
			process.umask(previousUmask);
			// Another listener (a second session on the same pane) wins; stay dormant.
			if (server === listening) stop();
		});
		const previousUmask = process.umask(0o077);
		try {
			listening.listen(path, () => {
				process.umask(previousUmask);
			// 0600 from the first byte: the window between bind and chmod is what a
			// permissive umask would leave open to another local user.
			try {
				chmodSync(path, 0o600);
				if ((statSync(path).mode & 0o077) !== 0) throw new Error("permissive socket");
			} catch {
				// Refuse to serve rather than expose the session's routing on an open socket.
				listening.close();
				try {
					unlinkSync(path);
				} catch {
					// Already gone.
				}
				return;
			}
				server = listening;
				serving = path;
			});
		} catch (error) {
			process.umask(previousUmask);
			throw error;
		}
	}

	pi.on("session_start", (_event, ctx) => {
		// Headless modes (RPC/JSON/print) have no PTY and no rail beside them.
		if (ctx?.mode !== "tui") return;
		try {
			sessionId = ctx.sessionManager?.getSessionId?.() ?? undefined;
		} catch {
			sessionId = undefined;
		}
		context = ctx;
		epoch++;
		const pane = paneFromArgv();
		if (pane === undefined) return;
		start(pane);
	});
	// MAIN · Agente: the rail shows what this process says, not what the screen suggests.
	pi.registerCommand("gs3", {
		description: "Send a note to the gs3 rail: /gs3 note <text>",
		handler: (args, ctx) => {
			const text = (args ?? "").trim().replace(/^note\s+/i, "");
			const pane = paneFromArgv();
			if (pane === undefined) { ctx.ui.notify("gs3: no hay rail asociado a esta sesión.", "warning"); return; }
			if (text.length === 0) { ctx.ui.notify("gs3: usá /gs3 note <texto>.", "info"); return; }
			void pushAgentEvent(pane, "note", text, undefined).then((sent) => {
				ctx.ui.notify(sent ? "gs3: nota enviada al rail." : "gs3: el rail no está escuchando; la nota no llegó.", sent ? "info" : "warning");
			});
		},
	});
	// The herdr integration already knows when the session blocks; forward it verbatim.
	pi.events.on("herdr:blocked", (data: { active?: boolean; label?: string } | undefined) => {
		const pane = paneFromArgv();
		if (pane === undefined) return;
		void pushAgentEvent(pane, data?.active ? "blocked" : "idle", data?.label ?? (data?.active ? "esperando aprobación" : "desbloqueado"), undefined);
	});
	pi.on("session_start", (_event, ctx) => {
		if (ctx?.mode !== "tui") return;
		const pane = paneFromArgv();
		if (pane !== undefined) void pushAgentEvent(pane, "idle", "sesión iniciada", undefined);
	});
	pi.on("agent_start", (_event, ctx) => {
		if (ctx?.mode !== "tui") return;
		const pane = paneFromArgv();
		if (pane !== undefined) void pushAgentEvent(pane, "working", "turno en marcha", undefined);
	});
	// The rail is told when the turn ends too: without this the last event stays `working` — and a
	// finished turn keeps claiming to run — because `agent_start` only ever reports a beginning.
	pi.on("agent_settled", (event) => {
		const pane = paneFromArgv();
		if (pane !== undefined) void pushAgentEvent(pane, "idle", event?.aborted ? "turno cancelado" : "turno terminado", undefined);
	});
	pi.on("session_shutdown", () => { epoch++; context = undefined; sessionId = undefined; stop(); });
}
