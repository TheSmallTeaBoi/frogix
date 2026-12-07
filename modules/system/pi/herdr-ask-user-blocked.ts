// Bridge @juicesharp/rpiv-ask-user-question's questionnaire into Herdr's
// agent attention: while a question waits, re-assert pi's blocked program
// status (OSC 7501), which is what Herdr's agent list shows as
// "needs attention".
//
// Why this exists: the plugin mounts its dialog via ctx.ui.custom() without
// pi's `blocked` option, so pi keeps reporting plain `working` while the
// question waits. This file lives outside the npm package, so it survives
// both nix rebuilds and pi reinstalling/updating the plugin. If the plugin
// gains native `blocked` support (one line on their side — pi's own
// select()/input() pass it), this bridge is simply redundant: it writes the
// same status pi would.
//
// Mechanics: the plugin emits public events on pi's bus —
//   rpiv:ask-user:prompt   { toolCallId, questions: [{ header, ... }] }
//   rpiv:ask-user:blocked  { active, toolCallId }
// On active=true we re-assert the blocked sequence once a second until
// active=false (or shutdown). Re-asserting on a timer, rather than writing
// once, is deliberate: pi's own reporter writes `working` when the dialog
// mounts (and again if the questionnaire remounts, e.g. yielding its slot to
// an overlay), and a later tick of ours re-asserts blocked after any such
// write. Sequence format matches pi's own formatProgramStatus().

const BLOCKED_EVENT = "rpiv:ask-user:blocked";
const PROMPT_EVENT = "rpiv:ask-user:prompt";
const REASSERT_MS = 1000;

export default function (pi) {
	// Only meaningful when pi owns a real terminal; print/RPC hosts have no
	// program status consumer and the tool is stripped there anyway.
	if (!process.stdout.isTTY) return;

	// toolCallId -> interval handle, and the header to report for it.
	const timers = new Map();
	const headers = new Map();

	const sequence = (header) => {
		const message = typeof header === "string" && header.trim() ? header : "Needs your answers";
		// pi formats the message as base64 (formatProgramStatus); first line only.
		const firstLine = message.split(/\r?\n/, 1)[0].trim();
		const encoded = Buffer.from(firstLine, "utf8").toString("base64");
		return `\x1b]7501;state=blocked:app=pi:kind=question:msg=${encoded}\x1b\\`;
	};

	pi.events.on(PROMPT_EVENT, (data) => {
		const id = data?.toolCallId;
		const header = data?.questions?.[0]?.header;
		if (typeof id === "string" && typeof header === "string") headers.set(id, header);
	});

	pi.events.on(BLOCKED_EVENT, (data) => {
		const id = data?.toolCallId;
		if (data?.active === true) {
			if (typeof id === "string" && !timers.has(id)) {
				const header = headers.get(id);
				const write = () => {
					try {
						process.stdout.write(sequence(header));
					} catch {
						// stdout closed (shutdown mid-wait); session_shutdown clears the timer.
					}
				};
				// Immediately, then once a second: the event fires just before the
				// dialog mounts, and pi's own reporter writes `working` at that mount
				// (and again on remounts, e.g. slot-yield to an overlay). The interval
				// re-asserts blocked after any such write; without it a one-shot
				// would be clobbered for the whole wait.
				write();
				const timer = setInterval(write, REASSERT_MS);
				timer.unref?.();
				timers.set(id, timer);
			}
		} else if (typeof id === "string" && timers.has(id)) {
			clearInterval(timers.get(id));
			timers.delete(id);
		}
	});

	pi.on("session_shutdown", () => {
		for (const timer of timers.values()) clearInterval(timer);
		timers.clear();
		headers.clear();
	});
}
