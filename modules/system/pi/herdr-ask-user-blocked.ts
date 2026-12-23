// Bridge pi's program status into Herdr's agent attention:
// - ask_user_question dialogs report OSC 7501 `blocked` (needs attention),
// - host-side inference yields (bg_wait / bg_wait_for_task / /bg-wait) report
//   `working` instead of pi's post-settle `done`/`idle`, because the agent is
//   still waiting on a timer or background task and is not ready for new work.
//
// Why the question part exists: @juicesharp/rpiv-ask-user-question mounts its
// dialog via ctx.ui.custom() without pi's `blocked` option, so pi keeps
// reporting plain `working` while the question waits. This file lives outside
// the npm package, so it survives both nix rebuilds and pi reinstalling/updating
// the plugin. If the plugin gains native `blocked` support upstream, that half
// is simply redundant: it writes the same status pi would.
//
// Why the wait part exists: a yielding wait returns terminate=true, so pi's
// agent turn settles and ProgramStatusReporter reports `done` even though a
// host-side timer/task watch is still armed. Re-assert `working` while
// pi-bg-handoff's wait UI is publishing a waiting segment.
//
// Mechanics:
// - ask-user events on pi's bus: rpiv:ask-user:prompt / rpiv:ask-user:blocked;
// - pi-bg-handoff's wait UI publishes into the shared Symbol.for footer slot
//   (Symbol.for("pi-bg-handoff.footer:v1")); wrap it at session start to track
//   active host waits without polling.
// Re-asserting on a timer, rather than writing once, is deliberate: pi's own
// reporter writes `working`/`done` at lifecycle boundaries, and a later tick
// of ours restores the right status after any such write. Sequence format
// matches pi's own formatProgramStatus().

const BLOCKED_EVENT = "rpiv:ask-user:blocked";
const PROMPT_EVENT = "rpiv:ask-user:prompt";
const FOOTER_SLOT = Symbol.for("pi-bg-handoff.footer:v1");
const PROXY_MARK = Symbol.for("frogix.pi.herdr-status-proxy");
const REASSERT_MS = 1000;
// Give a wake-triggered agent run time to start before treating a wait end as
// a plain idle transition; agent_start cancels this restore timer.
const RESTORE_DELAY_MS = 700;

export default function (pi) {
	// Only meaningful when pi owns a real terminal; print/RPC hosts have no
	// program status consumer and the tools are stripped there anyway.
	if (!process.stdout.isTTY) return;

	const headers = new Map();
	const blockedHeaders = new Map();
	let waiting = false;
	let agentActive = false;
	let timer;
	let restoreTimer;
	let footerProxyCleanup;

	const sequence = (state, { kind, message } = {}) => {
		const pairs = [`state=${state}`, "app=pi"];
		if (state === "blocked" && kind) pairs.push(`kind=${kind}`);
		if (message) {
			// pi formats the message as base64 (formatProgramStatus); first line only.
			const firstLine = String(message).split(/\r?\n/, 1)[0].trim();
			if (firstLine) pairs.push(`msg=${Buffer.from(firstLine, "utf8").toString("base64")}`);
		}
		return `\x1b]7501;${pairs.join(":")}\x1b\\`;
	};

	const write = (text) => {
		try {
			process.stdout.write(text);
		} catch {
			// stdout closed (shutdown mid-wait); session_shutdown clears timers.
		}
	};

	const latestHeader = () => {
		let header;
		for (const value of blockedHeaders.values()) header = value;
		return header ?? "Needs your answers";
	};

	const hasOverride = () => blockedHeaders.size > 0 || waiting;
	const writeCurrent = () => {
		if (blockedHeaders.size > 0) {
			write(sequence("blocked", { kind: "question", message: latestHeader() }));
			return;
		}
		if (waiting) write(sequence("working", { message: "Waiting" }));
	};

	const stopTimer = () => {
		if (timer !== undefined) clearInterval(timer);
		timer = undefined;
	};
	const cancelRestore = () => {
		if (restoreTimer !== undefined) clearTimeout(restoreTimer);
		restoreTimer = undefined;
	};
	const ensureTimer = () => {
		if (!hasOverride()) {
			stopTimer();
			return;
		}
		writeCurrent();
		if (timer === undefined) {
			timer = setInterval(writeCurrent, REASSERT_MS);
			timer.unref?.();
		}
	};
	const scheduleRestore = () => {
		cancelRestore();
		if (hasOverride() || agentActive) return;
		restoreTimer = setTimeout(() => {
			restoreTimer = undefined;
			if (hasOverride() || agentActive) return;
			write(sequence("idle"));
		}, RESTORE_DELAY_MS);
		restoreTimer.unref?.();
	};

	const installFooterProxy = () => {
		const slot = globalThis[FOOTER_SLOT];
		if (!slot || typeof slot !== "object" || slot[PROXY_MARK]) return;
		const original = slot;
		const proxy = {
			requestRefresh() {
				return original.requestRefresh();
			},
			setWaitingSegment(segment) {
				const active = typeof segment === "string" && segment.trim().length > 0;
				if (active !== waiting) {
					waiting = active;
					if (waiting) {
						cancelRestore();
						ensureTimer();
					} else if (blockedHeaders.size > 0) {
						ensureTimer();
					} else {
						stopTimer();
						if (!agentActive) scheduleRestore();
					}
				}
				return original.setWaitingSegment(segment);
			},
		};
		proxy[PROXY_MARK] = true;
		globalThis[FOOTER_SLOT] = proxy;
		footerProxyCleanup = () => {
			if (globalThis[FOOTER_SLOT] === proxy) globalThis[FOOTER_SLOT] = original;
		};
	};

	installFooterProxy();

	pi.events.on(PROMPT_EVENT, (data) => {
		const id = data?.toolCallId;
		const header = data?.questions?.[0]?.header;
		if (typeof id !== "string" || typeof header !== "string") return;
		headers.set(id, header);
		if (blockedHeaders.has(id)) {
			blockedHeaders.set(id, header);
			ensureTimer();
		}
	});

	pi.events.on(BLOCKED_EVENT, (data) => {
		const id = data?.toolCallId;
		if (typeof id !== "string") return;
		if (data?.active === true) {
			blockedHeaders.set(id, headers.get(id) ?? "Needs your answers");
			cancelRestore();
			ensureTimer();
		} else if (blockedHeaders.delete(id)) {
			headers.delete(id);
			if (hasOverride()) ensureTimer();
			else stopTimer();
		}
	});

	pi.on("agent_start", () => {
		agentActive = true;
		cancelRestore();
	});

	pi.on("agent_settled", () => {
		agentActive = false;
		if (!hasOverride()) return;
		// ProgramStatusReporter reports done/error after extension handlers run;
		// re-assert after that write, then the interval keeps it in place.
		const reassert = () => {
			if (hasOverride()) writeCurrent();
		};
		const a = setTimeout(reassert, 0);
		a.unref?.();
		const b = setTimeout(reassert, 50);
		b.unref?.();
	});

	pi.on("session_start", () => {
		agentActive = false;
		installFooterProxy();
	});

	pi.on("session_shutdown", () => {
		stopTimer();
		cancelRestore();
		headers.clear();
		blockedHeaders.clear();
		waiting = false;
		agentActive = false;
		footerProxyCleanup?.();
		footerProxyCleanup = undefined;
	});
}
