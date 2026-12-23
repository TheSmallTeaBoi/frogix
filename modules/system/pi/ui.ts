/**
 * Compact, repo-owned footer for the frogix pi setup.
 *
 * pi-polish styles the transcript and the editor marker but leaves pi's stock
 * footer alone. The stock footer prints the cwd, the automode extension's
 * verbose `AM ● a:N d:N ca:N cd:N` status, and the background-tasks status
 * separately. This replaces it with the pieces we actually want:
 *
 * - branch/session on the first line (no cwd),
 * - token/context stats with `BG: <running>` right after the token stats,
 * - model + thinking level on the right, prefixed with `auto` only while
 *   pi-automode is enabled.
 *
 * The automode and background-tasks status rows are folded into those two
 * indicators (when those packages are installed), so the footer stays one
 * status line when idle instead of three.
 *
 * The startup splash is disabled via `quietStartup = true` (no header is
 * installed in its place).
 *
 * It also preserves the full chat transcript across compaction: pi 1.8.0 clears
 * the transcript and re-renders only the compacted context entries, so an
 * automatic compaction looks like a new chat. The patch below keeps the already
 * rendered transcript, appends the new compaction summary, and renders the full
 * active branch on resume/reload so old messages remain visible while the model
 * still only receives the compacted context. Remove this once pi exposes a
 * transcript-history option for compaction.
 *
 * The rest of pi's transcript chrome is brought in line with pi-polish too:
 * pi's own compaction/branch-summary and skill components draw purple boxes,
 * so they are patched to the same borderless `●` + dim rows, and
 * customMessageBg is made transparent for third-party message blocks (for
 * example pi-subagents) that still use it. Background-task wakes, waits,
 * completions and log reads get pi-polish-style renderers here as well:
 * pi-agent-wait sends custom messages without a renderer, so pi falls back to
 * a purple `[pi-agent-wait:wake]` box, and the background manager's own
 * renderer uses its own `[bg completed]` prose instead of the `●` + dim rows
 * pi-polish uses for the rest of the transcript.
 *
 * pi-polish's grouped tool row stays anchored at the first tool call of a run,
 * so transcript rows inserted mid-run (background-task notifications, wait
 * wakes, compaction summaries) would otherwise sit below a stale group row
 * while new tool activity keeps updating above them. Every rendered boundary
 * closes the current pi-polish group live and during session_start replay, so
 * the next tool call starts a fresh row below the inserted message.
 *
 * It also suppresses pi-polish's `✻ Worked for … · done …` turn summary when
 * the turn ended only because a host-side wait (`bg_wait` /
 * `bg_wait_for_task`) yielded inference. The turn is still alive waiting on
 * the timer/task, so showing a finished-turn marker is misleading. While a
 * yielded wait is the prominent state, its `waiting <task>` text is rendered in
 * the same orange working line pi-polish uses for `Preparing a tool call` and
 * friends, instead of as plain footer stats; compact waits armed while the
 * agent keeps working stay in the footer. Wrapping pi-polish's
 * `pi-polish-turn` widget keeps its normal turn summary for every real turn.
 */
import {
  BranchSummaryMessageComponent,
  CompactionSummaryMessageComponent,
  CustomMessageComponent,
  InteractiveMode,
  SkillInvocationMessageComponent,
  Theme,
  keyHint,
  keyText,
  type ExtensionAPI,
} from "@earendil-works/pi-coding-agent";
import { Container, Markdown, MouseRegion, Text, truncateToWidth, visibleWidth } from "@earendil-works/pi-tui";

type ExtensionStatuses = ReadonlyMap<string, string>;
type FooterData = {
  readonly getGitBranch: () => string | null | undefined;
  readonly getExtensionStatuses: () => ExtensionStatuses;
  readonly getAvailableProviderCount: () => number;
  readonly onBranchChange: (callback: () => void) => () => void;
};

function stripAnsi(text: string): string {
  return text.replace(/\x1b\[[0-9;]*m/g, "");
}

function sanitizeStatusText(text: string): string {
  return stripAnsi(text).replace(/[\r\n\t]/g, " ").replace(/ +/g, " ").trim();
}

function isAutomodeKey(key: string): boolean {
  return key === "pi-automode" || key.toLowerCase().includes("automode");
}

/** pi-automode sets `AM ● ...` while enabled and `AM ○ ...` while disabled. */
export function isAutoModeEnabled(statuses: ExtensionStatuses): boolean {
  for (const [key, text] of statuses) {
    if (isAutomodeKey(key) && text.includes("●")) return true;
  }
  return false;
}

/**
 * background-tasks renders one shared row such as
 * ` bg 2 running · /jobs · 5s waiting `; waits reuse the same status row.
 */
export function backgroundActivity(statuses: ExtensionStatuses): {
  running: number;
  waiting?: string;
  waitingProminent?: boolean;
} {
  const raw = statuses.get("background-tasks");
  if (!raw) return { running: 0 };
  const text = stripAnsi(raw);
  const runningMatch = text.match(/\b(\d+)\s+running\b/i);
  const running = runningMatch ? Number(runningMatch[1]) : 0;
  const waitMatch = text.match(/\bwaiting\s+([^·]+?)(?=\s+·\s+|$)/i);
  const waiting = waitMatch ? waitMatch[1].trim() : undefined;
  if (!waiting) return { running };
  const waitingProminent = /[⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏]\s+waiting\b/i.test(text);
  return { running, waiting, waitingProminent };
}

export function runningBackgroundTaskCount(statuses: ExtensionStatuses): number {
  return backgroundActivity(statuses).running;
}

const FOOTER_SLOT = Symbol.for("pi-bg-handoff.footer:v1");
const WAIT_SLOT_PROXY = Symbol.for("frogix.pi.waitWorkingProxy");
const WAIT_PATCHED = Symbol.for("frogix.pi.waitWorkingPatched");
const WAIT_ORANGE = "\x1b[38;2;217;119;87m";
const WAIT_RESET = "\x1b[0m";
const WAIT_SPINNER_FRAMES = "⠋⠙⠹⠸⠼⠴⠦⠧⠇⠏";

const waitWorking = {
  segment: undefined as string | undefined,
  ctx: undefined as any,
  interactive: undefined as any,
  shown: false,
  indicator: undefined as any,
  message: undefined as string | undefined,
};

function parseWaitingSegment(segment: string | undefined): { prominent: boolean; label: string } | undefined {
  if (typeof segment !== "string") return undefined;
  const text = sanitizeStatusText(segment);
  if (!text) return undefined;
  // wait-ui's segment is either `⠋ waiting <label>` (prominent/idle) or
  // `waiting <label>` (compact while the agent keeps working).
  const prefix = `([${WAIT_SPINNER_FRAMES}])?`;
  const match = text.match(new RegExp(`^${prefix}\\s*waiting\\s+(.+)$`, "i"));
  if (!match) return undefined;
  return { prominent: Boolean(match[1]), label: match[2].trim() };
}

function waitWorkingMessage(label: string): string {
  return `${WAIT_ORANGE}waiting ${label}${WAIT_RESET}`;
}

function showWaitWorking(interactive: any, ctx: any, parsed: { label: string }): void {
  if (!interactive || !ctx?.hasUI) return;
  const active = interactive.activeStatusIndicator;
  if (active && active.kind !== "working") return;
  const message = waitWorkingMessage(parsed.label);
  waitWorking.ctx = ctx;
  ctx.ui.setWorkingMessage(message);
  if (interactive.activeStatusIndicator?.kind !== "working") {
    interactive.showWorkingStatusIndicator();
  }
  waitWorking.shown = true;
  waitWorking.indicator = interactive.activeStatusIndicator;
  waitWorking.message = message;
  interactive.ui?.requestRender?.();
}

function clearWaitWorking(streaming: boolean): void {
  const interactive = waitWorking.interactive;
  const ctx = waitWorking.ctx;
  const indicator = waitWorking.indicator;
  if (waitWorking.shown && interactive) {
    const stillOurs =
      indicator &&
      interactive.activeStatusIndicator === indicator &&
      interactive.activeStatusIndicator.kind === "working";
    // Once a wake starts a new turn, pi-polish owns this indicator again; only
    // take it down when the wait ended while pi is still idle.
    if (stillOurs && !streaming) {
      interactive.clearStatusIndicator("working");
    }
    if (ctx?.hasUI && interactive.workingMessage === waitWorking.message) {
      ctx.ui.setWorkingMessage(undefined);
    }
    interactive.ui?.requestRender?.();
  }
  waitWorking.shown = false;
  waitWorking.indicator = undefined;
  waitWorking.message = undefined;
}

function syncWaitWorking(): void {
  const interactive = waitWorking.interactive;
  const ctx = waitWorking.ctx;
  if (!interactive || !ctx?.hasUI) return;
  const parsed = parseWaitingSegment(waitWorking.segment);
  if (parsed?.prominent) {
    showWaitWorking(interactive, ctx, parsed);
    return;
  }
  if (waitWorking.shown) {
    clearWaitWorking(Boolean(interactive.session?.isStreaming));
  }
}

function installWaitWorkingPatches(): void {
  const proto = InteractiveMode.prototype as any;
  if (!proto || proto[WAIT_PATCHED]) return;
  proto[WAIT_PATCHED] = true;

  const originalHandleEvent = proto.handleEvent;
  if (typeof originalHandleEvent === "function") {
    proto.handleEvent = function (this: any, ...args: any[]) {
      waitWorking.interactive = this;
      return originalHandleEvent.apply(this, args);
    };
  }

  const originalSetFooter = proto.setExtensionFooter;
  if (typeof originalSetFooter === "function") {
    proto.setExtensionFooter = function (this: any, ...args: any[]) {
      waitWorking.interactive = this;
      return originalSetFooter.apply(this, args);
    };
  }

  const originalClear = proto.clearStatusIndicator;
  if (typeof originalClear === "function") {
    proto.clearStatusIndicator = function (this: any, kind: any, ...rest: any[]) {
      waitWorking.interactive = this;
      if (kind === "working") {
        const parsed = parseWaitingSegment(waitWorking.segment);
        if (parsed?.prominent && waitWorking.ctx?.hasUI) {
          showWaitWorking(this, waitWorking.ctx, parsed);
          return;
        }
      }
      return originalClear.call(this, kind, ...rest);
    };
  }
}

function installWaitSlotProxy(): void {
  const slot = (globalThis as any)[FOOTER_SLOT];
  if (!slot || typeof slot !== "object" || slot[WAIT_SLOT_PROXY]) return;
  const original = slot;
  const proxy: any = {
    requestRefresh() {
      return original.requestRefresh();
    },
    setWaitingSegment(segment: string | undefined) {
      const result = original.setWaitingSegment(segment);
      waitWorking.segment = typeof segment === "string" && segment.trim() ? segment : undefined;
      syncWaitWorking();
      return result;
    },
  };
  proxy[WAIT_SLOT_PROXY] = true;
  (globalThis as any)[FOOTER_SLOT] = proxy;
}

function formatTokens(count: number): string {
  if (count < 1000) return count.toString();
  if (count < 10000) return `${(count / 1000).toFixed(1)}k`;
  if (count < 1000000) return `${Math.round(count / 1000)}k`;
  if (count < 10000000) return `${(count / 1000000).toFixed(1)}M`;
  return `${Math.round(count / 1000000)}M`;
}

interface UsageTotals {
  input: number;
  output: number;
  cacheRead: number;
  cacheWrite: number;
  cost: number;
}

function addUsage(totals: UsageTotals, usage: any): void {
  if (!usage) return;
  totals.input += usage.input ?? 0;
  totals.output += usage.output ?? 0;
  totals.cacheRead += usage.cacheRead ?? 0;
  totals.cacheWrite += usage.cacheWrite ?? 0;
  totals.cost += typeof usage.cost === "number" ? usage.cost : (usage.cost?.total ?? 0);
}

function messageText(message: any): string {
  if (typeof message?.content === "string") return message.content;
  if (!Array.isArray(message?.content)) return "";
  return message.content
    .filter((part: any) => part?.type === "text" && typeof part.text === "string")
    .map((part: any) => part.text)
    .join("\n");
}

function taskName(task: any): string {
  const name = typeof task?.name === "string" ? task.name.trim() : "";
  if (name) return name;
  const description = typeof task?.description === "string" ? task.description.trim() : "";
  if (description) return description;
  const command = typeof task?.command === "string" ? task.command.trim() : "";
  if (command) return command.split("\n")[0].slice(0, 80);
  return typeof task?.id === "string" && task.id ? task.id : "background task";
}

function statusColor(status: string): string {
  if (status === "completed") return "success";
  if (status === "failed") return "error";
  if (status === "killed") return "warning";
  return "accent";
}

function formatDuration(ms: number): string {
  const secs = Math.max(0, ms) / 1000;
  if (secs >= 60) {
    const mins = Math.floor(secs / 60);
    const rest = Math.round(secs % 60);
    return `${mins}m ${rest}s`;
  }
  return secs < 10 ? `${secs.toFixed(1)}s` : `${Math.round(secs)}s`;
}

function taskHead(task: any, theme: any): string {
  const status = typeof task?.status === "string" ? task.status : "completed";
  const color = statusColor(status);
  const name = taskName(task);
  const id = typeof task?.id === "string" && task.id ? ` · ${task.id}` : "";
  const exit =
    typeof task?.exitCode === "number" && task.exitCode !== 0 ? ` · exit ${task.exitCode}` : "";
  const error =
    typeof task?.error === "string" && task.error.trim()
      ? ` · ${task.error.trim().split("\n")[0].slice(0, 120)}`
      : "";
  return (
    `${theme.fg(color, "● ")}${theme.fg("toolTitle", `Background task "${name}"`)} ` +
    `${theme.fg(color, status)}${theme.fg("dim", id + exit)}${error ? theme.fg("error", error) : ""}`
  );
}

function taskDetailLines(task: any, theme: any): string[] {
  const lines: string[] = [];
  const command = typeof task?.command === "string" ? task.command.trim() : "";
  if (command) {
    lines.push(theme.fg("dim", `  └ $ ${command.split("\n")[0]}`));
  }
  if (typeof task?.outputPath === "string" && task.outputPath) {
    lines.push(theme.fg("dim", `    output: ${task.outputPath}`));
  }
  if (typeof task?.error === "string" && task.error.trim()) {
    lines.push(theme.fg("error", `    error: ${task.error.trim().split("\n")[0]}`));
  }
  return lines;
}

function expandedContentLines(theme: any, content: string): string[] {
  return content
    .trim()
    .split("\n")
    .map((line) => theme.fg("toolOutput", `  ${line}`));
}

function formatBytes(count: number): string {
  if (count < 1024) return `${count}B`;
  if (count < 1024 * 1024) return `${(count / 1024).toFixed(1)}KB`;
  return `${(count / (1024 * 1024)).toFixed(1)}MB`;
}

const emptyComponent = {
  invalidate() {},
  render(): string[] {
    return [];
  },
};

function wakeHead(details: any, content: string, theme: any): { head: string; task?: any } {
  if (details?.batched) {
    const events = Array.isArray(details.events) ? details.events : [];
    const count = typeof details.count === "number" ? details.count : events.length;
    return {
      head:
        theme.fg("accent", "● ") +
        theme.fg("toolTitle", `${count} background event${count === 1 ? "" : "s"} ready`),
    };
  }

  const task =
    details && typeof details === "object" && details.task && typeof details.task === "object"
      ? details.task
      : undefined;
  if (task) {
    if (details.outcome === "terminal") return { head: taskHead(task, theme), task };
    if (details.outcome === "timeout") {
      const label = `${taskName(task)}${typeof task.id === "string" && task.id ? ` · ${task.id}` : ""}`;
      const after =
        typeof details.requestedMs === "number" ? ` after ${formatDuration(details.requestedMs)}` : "";
      return {
        head:
          theme.fg("warning", "● ") +
          theme.fg("toolTitle", "Wait timed out") +
          theme.fg("dim", ` · ${label}${after}`),
        task,
      };
    }
    if (details.outcome === "watch-error") {
      return {
        head:
          theme.fg("error", "● ") +
          theme.fg("toolTitle", "Background task watch failed") +
          theme.fg("dim", ` · ${taskName(task)}`),
        task,
      };
    }
  }

  if (details?.kind === "duration") {
    const after =
      typeof details.requestedMs === "number" ? ` after ${formatDuration(details.requestedMs)}` : "";
    const color = details.outcome === "elapsed" ? "accent" : "warning";
    const reason = typeof details.reason === "string" && details.reason.trim() ? details.reason.trim() : "";
    return {
      head:
        theme.fg(color, "● ") +
        theme.fg("toolTitle", `Wait finished${after}`) +
        (reason ? theme.fg("dim", ` · ${reason}`) : ""),
    };
  }

  if (details?.outcome === "watch-error") {
    return { head: theme.fg("error", "● ") + theme.fg("toolTitle", "Wait failed") };
  }
  const first = content
    .split("\n")
    .map((line) => line.trim())
    .find(Boolean);
  return {
    head:
      theme.fg("accent", "● ") +
      theme.fg("toolTitle", (first ?? "Wait event").slice(0, 120)),
  };
}

const UI_THEME_KEY = Symbol.for("frogix.pi.ui.theme");
const STYLE_PATCHED = Symbol.for("frogix.pi.polish-ui.v1");
const CUSTOM_BG_PATCHED = Symbol.for("frogix.pi.customMessageBg.v1");

function activeTheme(): any {
  return (globalThis as any)[UI_THEME_KEY];
}

function patchOnce(proto: any, method: string, wrap: (original: (...args: any[]) => any) => (...args: any[]) => any): void {
  if (!proto || typeof proto[method] !== "function" || proto[method][STYLE_PATCHED]) return;
  const replacement: any = wrap(proto[method]);
  replacement[STYLE_PATCHED] = true;
  proto[method] = replacement;
}

function unpinOutputPad(proto: any): void {
  if (!proto || typeof proto.setOutputPad !== "function" || proto.setOutputPad[STYLE_PATCHED]) return;
  const noop: any = function () {};
  noop[STYLE_PATCHED] = true;
  proto.setOutputPad = noop;
}

function installPolishComponents(theme: any): void {
  if (theme) (globalThis as any)[UI_THEME_KEY] = theme;

  // Third-party transcript blocks such as pi-subagents still draw a Box with
  // customMessageBg. pi-polish is borderless, so keep those blocks readable
  // on the terminal background instead of introducing a second visual style.
  if (!(Theme.prototype as any)[CUSTOM_BG_PATCHED]) {
    const originalBg = Theme.prototype.bg;
    const patchedBg: any = function (this: Theme, color: any, text: string) {
      if (color === "customMessageBg") return text;
      return originalBg.call(this, color, text);
    };
    patchedBg[CUSTOM_BG_PATCHED] = true;
    (Theme.prototype as any).bg = patchedBg;
  }

  const expandKey = () => keyText("app.tools.expand") || "click";

  function summaryRow(expanded: boolean, label: string, suffix = ""): string {
    const theme = activeTheme();
    const title = `${theme.fg("success", "● ")}${theme.fg("toolTitle", label)}${suffix}`;
    if (expanded) return title;
    return `${title} ${theme.fg("dim", `(${expandKey()} to expand)`)}`;
  }

  const patchSummary = (proto: any, kind: "compaction" | "branch") => {
    patchOnce(proto, "updateDisplay", () => function (this: any) {
      const theme = activeTheme();
      this.bgFn = undefined;
      this.paddingX = 0;
      this.paddingY = 0;
      this.clear();
      if (!theme) return;
      const content = new Container();
      let row: string;
      if (kind === "compaction") {
        const tokens = Number(this.message?.tokensBefore ?? 0).toLocaleString("en-US");
        row = summaryRow(this.expanded, "Compacted from", ` ${theme.fg("dim", `${tokens} tokens`)}`);
      } else {
        const from = typeof this.message?.fromId === "string" && this.message.fromId
          ? ` ${theme.fg("dim", `· from ${this.message.fromId}`)}`
          : "";
        row = summaryRow(this.expanded, "Branch summary", from);
      }
      content.addChild(new Text(row, 0, 0));
      if (this.expanded && typeof this.message?.summary === "string" && this.message.summary.trim()) {
        content.addChild(
          new Markdown(this.message.summary, 2, 0, this.markdownTheme, {
            color: (text: string) => theme.fg("customMessageText", text),
          }),
        );
      }
      this.addChild(
        new MouseRegion(content, (event: any) => {
          if (event.type !== "click" || event.button !== "left") return undefined;
          this.setExpanded(!this.expanded);
          return { handled: true };
        }),
      );
    });
    unpinOutputPad(proto);
  };

  patchSummary(CompactionSummaryMessageComponent.prototype, "compaction");
  patchSummary(BranchSummaryMessageComponent.prototype, "branch");

  patchOnce(SkillInvocationMessageComponent.prototype, "updateDisplay", () => function (this: any) {
    const theme = activeTheme();
    this.bgFn = undefined;
    this.paddingX = 0;
    this.paddingY = 0;
    this.clear();
    if (!theme) return;
    const content = new Container();
    const name = this.skillBlock?.name ?? "skill";
    const row = summaryRow(this.expanded, "Skill", ` ${theme.fg("accent", name)}`);
    content.addChild(new Text(row, 0, 0));
    if (this.expanded && typeof this.skillBlock?.content === "string" && this.skillBlock.content.trim()) {
      content.addChild(
        new Markdown(this.skillBlock.content, 2, 0, this.markdownTheme, {
          color: (text: string) => theme.fg("customMessageText", text),
        }),
      );
    }
    this.addChild(
      new MouseRegion(content, (event: any) => {
        if (event.type !== "click" || event.button !== "left") return undefined;
        this.setExpanded(!this.expanded);
        return { handled: true };
      }),
    );
  });
  unpinOutputPad(SkillInvocationMessageComponent.prototype);

  patchOnce(CustomMessageComponent.prototype, "rebuild", () => function (this: any) {
    if (this.customComponent) {
      this.removeChild(this.customComponent);
      this.customComponent = undefined;
    }
    this.removeChild(this.box);
    const theme = activeTheme();
    if (this.customRenderer) {
      try {
        const component = this.customRenderer(
          this.message,
          { expanded: this._expanded, outputPad: this.outputPad, keyText, keyHint },
          theme,
        );
        if (component) {
          this.customComponent = component;
          this.addChild(component);
          return;
        }
      } catch {
        // Fall through to the borderless default row, like pi does.
      }
    }
    if (!theme) return;
    this.addChild(this.box);
    this.box.setBgFn(undefined);
    this.box.setPaddingX(0);
    this.box.paddingY = 0;
    this.box.clear();
    const label = `${theme.fg("accent", "● ")}${theme.fg("toolTitle", this.message.customType)}`;
    this.box.addChild(new Text(label, 0, 0));
    let text = "";
    if (typeof this.message.content === "string") {
      text = this.message.content;
    } else if (Array.isArray(this.message.content)) {
      text = this.message.content
        .filter((part: any) => part?.type === "text" && typeof part.text === "string")
        .map((part: any) => part.text)
        .join("\n");
    }
    if (text.trim()) {
      this.box.addChild(
        new Markdown(text, 2, 0, this.markdownTheme, {
          color: (line: string) => theme.fg("customMessageText", line),
        }),
      );
    }
  });
}

const POLISH_TURN_WIDGET = "pi-polish-turn";
const POLISH_TURN_WRAPPED = Symbol.for("frogix.pi.polishTurnWrapped");
const POLISH_TURN_SUPPRESSED = Symbol.for("frogix.pi.polishTurnSuppressed");

function setPolishTurnSuppressed(active: boolean): void {
  (globalThis as any)[POLISH_TURN_SUPPRESSED] = active;
}

function isPolishTurnSuppressed(): boolean {
  return Boolean((globalThis as any)[POLISH_TURN_SUPPRESSED]);
}

function wrapPolishTurnFactory(factory: any): any {
  if (typeof factory !== "function" || factory[POLISH_TURN_WRAPPED]) return factory;
  const wrapped: any = function (tui: any, theme: any) {
    const inner = factory(tui, theme);
    return {
      dispose: () => inner?.dispose?.(),
      invalidate: () => inner?.invalidate?.(),
      render: (width: number) => (isPolishTurnSuppressed() ? [] : (inner?.render(width) ?? [])),
    };
  };
  wrapped[POLISH_TURN_WRAPPED] = true;
  return wrapped;
}

function installTurnLineSuppression(ctx: any): void {
  const ui = ctx?.ui;
  if (!ui || typeof ui.setWidget !== "function") return;
  const PATCHED = Symbol.for("frogix.pi.turnWidgetPatched");
  if (!ui[PATCHED]) {
    ui[PATCHED] = true;
    const original = ui.setWidget.bind(ui);
    ui.setWidget = function (key: any, content: any, options: any) {
      if (key === POLISH_TURN_WIDGET && typeof content === "function") {
        content = wrapPolishTurnFactory(content);
      }
      return original(key, content, options);
    };
  }
  // Fallback if pi-polish registered before this extension loaded: wrap its
  // existing widget factory once, after all session_start handlers finish.
  const timer = setTimeout(() => {
    try {
      const shown = ui[Symbol.for("pi-extensions.widgets")];
      const existing = shown?.get?.(POLISH_TURN_WIDGET);
      if (typeof existing === "function" && !existing[POLISH_TURN_WRAPPED]) {
        const wrapped = wrapPolishTurnFactory(existing);
        shown.set(POLISH_TURN_WIDGET, wrapped);
        ui.setWidget(POLISH_TURN_WIDGET, wrapped);
      }
    } catch {
      // best effort; pi-polish is optional
    }
  }, 0);
  timer.unref?.();
}

function lastTurnYieldedHostWait(ctx: any): boolean {
  const entries = ctx?.sessionManager?.getEntries?.() ?? [];
  if (!Array.isArray(entries)) return false;
  for (let index = entries.length - 1; index >= 0; index -= 1) {
    const entry = entries[index];
    if (!entry || entry.type !== "message" || !entry.message) continue;
    const message = entry.message;
    if (message.role === "toolResult") {
      if (message.details?.outcome !== "yielded") return false;
      return message.toolName === "bg_wait" || message.toolName === "bg_wait_for_task";
    }
    if (message.role === "assistant" || message.role === "user") return false;
  }
  return false;
}

const TRANSCRIPT_PATCHED = Symbol.for("frogix.pi.transcript.v1");

function withFullBranchEntries(interactive: any, run: () => any): any {
  const sessionManager = interactive.sessionManager;
  if (
    !sessionManager ||
    typeof sessionManager.buildContextEntries !== "function" ||
    typeof sessionManager.getBranch !== "function"
  ) {
    return run();
  }
  const hadOwn = Object.prototype.hasOwnProperty.call(sessionManager, "buildContextEntries");
  const original = sessionManager.buildContextEntries;
  sessionManager.buildContextEntries = function (this: any) {
    return this.getBranch();
  };
  try {
    return run();
  } finally {
    if (hadOwn) sessionManager.buildContextEntries = original;
    else delete sessionManager.buildContextEntries;
  }
}

async function preserveTranscriptAroundCompaction(
  interactive: any,
  run: () => Promise<any> | any,
): Promise<any> {
  const chat = interactive.chatContainer;
  if (!chat || !Array.isArray(chat.children) || chat.children.length === 0) {
    return run();
  }
  const before = [...chat.children];
  const addedSummary: any[] = [];
  const addedCost: any[] = [];
  const hadOwnAddMessage = Object.prototype.hasOwnProperty.call(interactive, "addMessageToChat");
  const originalAddMessage = interactive.addMessageToChat;
  const hadOwnAddCost = Object.prototype.hasOwnProperty.call(interactive, "addCompactionCostNotice");
  const originalAddCost = interactive.addCompactionCostNotice;

  interactive.addMessageToChat = function (this: any, message: any, options?: any) {
    if (message?.role !== "compactionSummary") return originalAddMessage.call(this, message, options);
    const start = this.chatContainer.children.length;
    const result = originalAddMessage.call(this, message, options);
    addedSummary.push(...this.chatContainer.children.slice(start));
    return result;
  };
  interactive.addCompactionCostNotice = function (this: any, notice: any) {
    if (notice?.kind !== "compaction") return originalAddCost.call(this, notice);
    const start = this.chatContainer.children.length;
    const result = originalAddCost.call(this, notice);
    addedCost.push(...this.chatContainer.children.slice(start));
    return result;
  };

  try {
    const result = await run();
    if (addedSummary.length > 0 || addedCost.length > 0) {
      chat.clear();
      for (const child of before) chat.addChild(child);
      for (const child of addedSummary) chat.addChild(child);
      for (const child of addedCost) chat.addChild(child);
      interactive.footer?.invalidate?.();
      interactive.ui?.requestRender?.();
    }
    return result;
  } finally {
    if (hadOwnAddMessage) interactive.addMessageToChat = originalAddMessage;
    else delete interactive.addMessageToChat;
    if (hadOwnAddCost) interactive.addCompactionCostNotice = originalAddCost;
    else delete interactive.addCompactionCostNotice;
  }
}

function installTranscriptPersistence(): void {
  const proto = InteractiveMode.prototype as any;
  if (!proto || proto[TRANSCRIPT_PATCHED]) return;
  proto[TRANSCRIPT_PATCHED] = true;

  const originalHandleEvent = proto.handleEvent;
  if (typeof originalHandleEvent === "function") {
    proto.handleEvent = function (this: any, event: any) {
      if (event?.type === "compaction_end" && event.result) {
        return preserveTranscriptAroundCompaction(this, () => originalHandleEvent.call(this, event));
      }
      return originalHandleEvent.call(this, event);
    };
  }

  for (const method of ["renderInitialMessages", "rebuildChatFromMessages"]) {
    const original = proto[method];
    if (typeof original !== "function") continue;
    proto[method] = function (this: any, ...args: any[]) {
      return withFullBranchEntries(this, () => original.apply(this, args));
    };
  }
}
installTranscriptPersistence();
installWaitWorkingPatches();

const POLISH_TOOLS_EXTENSION = /[/\\]pi-polish[/\\]extensions[/\\]tools\.(?:ts|js)$/;
const POLISH_BOUNDARY_PATCHED = Symbol.for("frogix.pi.polishBoundary.v1");
const POLISH_HISTORY_WRAPPED = Symbol.for("frogix.pi.polishHistoryBoundary.v1");

function polishToolsExtension(interactive: any): any | undefined {
  const extensions = interactive?.session?.extensionRunner?.extensions;
  if (!Array.isArray(extensions)) return undefined;
  return extensions.find((ext: any) => {
    for (const candidate of [ext?.resolvedPath, ext?.path]) {
      if (typeof candidate === "string" && POLISH_TOOLS_EXTENSION.test(candidate)) return true;
    }
    return false;
  });
}

/**
 * pi-polish folds every run of consecutive grouped tool calls into one row
 * anchored at the first call's chat position. It closes the run on user
 * messages, assistant text, and agent start/end, but not on transcript rows
 * inserted mid-run such as background-task notifications, wait wakes, or a
 * compaction summary. Those rows are appended to the chat while later tool
 * calls keep re-rendering the earlier group row above them, so notifications
 * pile up at the bottom and new activity updates before them. Close the current
 * pi-polish group at each inserted row so the next tool call starts a new
 * group below it and the transcript stays chronological.
 */
function closePolishToolGroup(interactive: any): void {
  const handlers = polishToolsExtension(interactive)?.handlers?.get?.("tool_execution_start");
  if (!Array.isArray(handlers)) return;
  for (const handler of handlers) {
    try {
      // pi-polish resets its current group when tool_execution_start names a
      // tool it does not group. Call only its handler, never a broadcast event,
      // so no other extension's tool listeners see a synthetic tool.
      const result = handler(
        {
          type: "tool_execution_start",
          toolCallId: "frogix-pi-polish-boundary",
          toolName: "frogix-pi-polish-boundary",
          args: {},
        },
        undefined,
      );
      if (result && typeof result.catch === "function") result.catch(() => {});
    } catch {
      // Best effort: pi-polish is optional and its internals may change.
    }
  }
}

function withPolishHistoryBoundaries(entries: any): any[] {
  if (!Array.isArray(entries)) return entries;
  const out: any[] = [];
  let injected = false;
  for (const entry of entries) {
    out.push(entry);
    const boundary =
      (entry?.type === "custom_message" && entry.display !== false) ||
      entry?.type === "compaction" ||
      entry?.type === "branch_summary";
    if (!boundary) continue;
    // pi-polish's session_start replay only closes a group on a user message
    // or assistant text; an empty user message resets it without rendering.
    out.push({ type: "message", message: { role: "user", content: [] } });
    injected = true;
  }
  return injected ? out : entries;
}

function installPolishHistoryBoundary(interactive: any): void {
  const ext = polishToolsExtension(interactive);
  if (!ext || ext[POLISH_HISTORY_WRAPPED]) return;
  const handlers = ext.handlers?.get?.("session_start");
  if (!Array.isArray(handlers) || handlers.length === 0) return;
  ext[POLISH_HISTORY_WRAPPED] = true;
  ext.handlers.set(
    "session_start",
    handlers.map((handler: any) => async function (this: any, event: any, ctx: any) {
      const sessionManager = ctx?.sessionManager;
      const hadOwn = sessionManager && Object.prototype.hasOwnProperty.call(sessionManager, "getBranch");
      const originalGetBranch = sessionManager?.getBranch;
      if (sessionManager && typeof originalGetBranch === "function") {
        sessionManager.getBranch = function (this: any, ...args: any[]) {
          return withPolishHistoryBoundaries(originalGetBranch.apply(this, args));
        };
        try {
          return await handler(event, ctx);
        } finally {
          if (hadOwn) sessionManager.getBranch = originalGetBranch;
          else delete sessionManager.getBranch;
        }
      }
      return await handler(event, ctx);
    }),
  );
}

const POLISH_BOUNDARY_MESSAGE_ROLES = new Set([
  "custom",
  "compactionSummary",
  "branchSummary",
  "bashExecution",
]);

function installPolishBoundaryPatches(): void {
  const proto = InteractiveMode.prototype as any;
  if (!proto || proto[POLISH_BOUNDARY_PATCHED]) return;
  proto[POLISH_BOUNDARY_PATCHED] = true;

  const originalAddMessageToChat = proto.addMessageToChat;
  if (typeof originalAddMessageToChat === "function") {
    proto.addMessageToChat = function (this: any, message: any, options?: any) {
      if (POLISH_BOUNDARY_MESSAGE_ROLES.has(message?.role)) closePolishToolGroup(this);
      return originalAddMessageToChat.call(this, message, options);
    };
  }

  const originalAddCustomEntry = proto.addCustomEntryToChat;
  if (typeof originalAddCustomEntry === "function") {
    proto.addCustomEntryToChat = function (this: any, entry: any) {
      closePolishToolGroup(this);
      return originalAddCustomEntry.call(this, entry);
    };
  }

  const originalBind = proto.bindCurrentSessionExtensions;
  if (typeof originalBind === "function") {
    proto.bindCurrentSessionExtensions = function (this: any, ...args: any[]) {
      installPolishHistoryBoundary(this);
      return originalBind.apply(this, args);
    };
  }
}
installPolishBoundaryPatches();

export default function (pi: ExtensionAPI) {
  installWaitSlotProxy();
  pi.registerMessageRenderer("background-task-notification", (message: any, options: any, theme: any) => {
    const details = message?.details;
    const task =
      details && typeof details === "object" && details.task && typeof details.task === "object"
        ? details.task
        : details;
    if (!task || typeof task !== "object") {
      const first =
        messageText(message)
          .split("\n")
          .map((line: string) => line.trim())
          .find(Boolean) ?? "Background task finished";
      return new Text(`${theme.fg("accent", "● ")}${theme.fg("toolTitle", first.slice(0, 120))}`, 0, 0);
    }
    const lines = [taskHead(task, theme)];
    if (options?.expanded) lines.push(...taskDetailLines(task, theme));
    return new Text(lines.join("\n"), 0, 0);
  });

  pi.registerMessageRenderer("pi-agent-wait:wake", (message: any, options: any, theme: any) => {
    const content = messageText(message);
    const { head, task } = wakeHead(message?.details, content, theme);
    const lines = [head];
    if (options?.expanded) {
      if (task) lines.push(...taskDetailLines(task, theme));
      if (content.trim()) lines.push(...expandedContentLines(theme, content));
    }
    return new Text(lines.join("\n"), 0, 0);
  });

  // pi-polish has no bg_logs row, so the background package's own two-line
  // title/path renderer shows up verbatim. Fold it into the same quiet row /
  // dot / expanded-tree convention as the other pi-polish rows. The two
  // host-wait tools register no renderer at all, so their default pi frame
  // would show `bg_wait`/`bg_wait_for_task` instead of a readable row.
  pi.registerToolRenderer((toolName, next) => {
    if (toolName === "bg_wait" || toolName === "bg_wait_for_task") {
      return {
        renderShell: "self",
        renderCall(args: any, theme: any, context: any) {
          const running = Boolean(context.isPartial);
          const mark = context.isError
            ? theme.fg("error", "● ")
            : running
              ? theme.fg("accent", "● ")
              : "  ";
          let label: string;
          if (toolName === "bg_wait") {
            const seconds = typeof args?.seconds === "number" ? `${args.seconds}s` : "timer";
            const reason = typeof args?.reason === "string" ? args.reason.trim() : "";
            label =
              `${theme.fg(running ? "toolTitle" : "dim", `Wait ${seconds}`)}` +
              (reason ? theme.fg("dim", ` · ${reason}`) : "");
          } else {
            const id = typeof args?.taskId === "string" ? args.taskId : "";
            const timeout =
              typeof args?.timeoutSeconds === "number" ? ` · up to ${args.timeoutSeconds}s` : "";
            label =
              `${theme.fg(running ? "toolTitle" : "dim", "Wait for task")}` +
              (id ? ` ${theme.fg(running ? "accent" : "dim", id)}` : "") +
              theme.fg("dim", timeout);
          }
          return new Text(mark + label, 0, 0);
        },
        renderResult(result: any, options: any, theme: any, context: any) {
          if (options?.isPartial) return emptyComponent;
          if (!options?.expanded) return emptyComponent;
          const text = messageText(result).trim();
          if (!text) return emptyComponent;
          const lines = text.split("\n").map((line: string) => theme.fg(context?.isError ? "error" : "toolOutput", `  ${line}`));
          return {
            invalidate() {},
            render: (width: number) => lines.map((line: string) => truncateToWidth(line, width)),
          };
        },
      };
    }
    if (toolName !== "bg_logs") return next();
    return {
      renderShell: "self",
      renderCall(args: any, theme: any, context: any) {
        const id = typeof args?.taskId === "string" ? args.taskId : "";
        const idSuffix = id ? theme.fg("dim", ` · ${id}`) : "";
        if (context.isError) {
          return new Text(
            `${theme.fg("error", "● ")}${theme.fg("toolTitle", "Read background log")}${idSuffix}${theme.fg("error", " · failed")}`,
            0,
            0,
          );
        }
        const running = context.executionStarted && context.isPartial;
        if (running || (!context.executionStarted && context.isPartial)) {
          const color = running ? "accent" : "dim";
          return new Text(
            `${theme.fg(color, "● ")}${theme.fg("toolTitle", "Reading background log")}${idSuffix}`,
            0,
            0,
          );
        }
        if (context.expanded) {
          return new Text(
            `${theme.fg("success", "● ")}${theme.fg("toolTitle", "Read background log")}${idSuffix}`,
            0,
            0,
          );
        }
        return new Text(`  ${theme.fg("dim", "Read background log")}${idSuffix}`, 0, 0);
      },
      renderResult(result: any, options: any, theme: any, context: any) {
        if (options?.isPartial) return emptyComponent;
        const details = result?.details ?? {};
        const task = details.task;
        const lines: string[] = [];
        if (options?.expanded) {
          const id =
            typeof task?.id === "string" && task.id
              ? ` · ${task.id}`
              : typeof context?.args?.taskId === "string" && context.args.taskId
                ? ` · ${context.args.taskId}`
                : "";
          const mode = details.tail === false ? "head" : "tail";
          const bytes = typeof details.bytesRead === "number" ? ` ${formatBytes(details.bytesRead)}` : "";
          const truncated = details.truncated ? " · truncated" : "";
          lines.push(
            `  ${theme.fg("dim", "└")} ${theme.fg("toolTitle", taskName(task))}${theme.fg("dim", `${id} · ${mode}${bytes}${truncated}`)}`,
          );
          if (typeof details.path === "string" && details.path) {
            lines.push(theme.fg("dim", `    Full output: ${details.path}`));
          }
          const output = messageText(result);
          if (output.trim()) {
            const outLines = output.replace(/\n$/, "").split("\n");
            const shown = outLines.slice(0, 60);
            for (const line of shown) lines.push(theme.fg("toolOutput", `    ${line}`));
            if (outLines.length > shown.length) {
              lines.push(theme.fg("dim", `    … ${outLines.length - shown.length} more lines`));
            }
          }
        } else if (context?.isError) {
          const first = messageText(result)
            .trim()
            .split("\n")
            .find((line: string) => line.trim());
          if (first) lines.push(theme.fg("error", `  └ ${first.slice(0, 200)}`));
        }
        return {
          invalidate() {},
          render: (width: number) => lines.map((line) => truncateToWidth(line, width)),
        };
      },
    };
  });

  pi.on("agent_start", () => {
    setPolishTurnSuppressed(false);
    if (waitWorking.shown) clearWaitWorking(true);
  });

  pi.on("agent_end", (_event, ctx) => {
    setPolishTurnSuppressed(lastTurnYieldedHostWait(ctx));
  });

  pi.on("agent_settled", () => {
    syncWaitWorking();
  });

  pi.on("session_shutdown", () => {
    setPolishTurnSuppressed(false);
    if (waitWorking.shown) clearWaitWorking(false);
    waitWorking.segment = undefined;
    waitWorking.ctx = undefined;
    waitWorking.interactive = undefined;
  });

  pi.on("session_start", (_event, ctx) => {
    if (!ctx.hasUI) return;
    setPolishTurnSuppressed(false);
    waitWorking.ctx = ctx;
    waitWorking.segment = undefined;
    installWaitSlotProxy();
    installTurnLineSuppression(ctx);
    installPolishComponents(ctx.ui.theme);
    ctx.ui.setFooter((tui, theme, footerData: FooterData) => {
      const unsub = footerData.onBranchChange(() => tui.requestRender());

      return {
        dispose: unsub,
        invalidate() {},
        render(width: number): string[] {
          const entries = ctx.sessionManager.getEntries();
          const totals: UsageTotals = { input: 0, output: 0, cacheRead: 0, cacheWrite: 0, cost: 0 };
          let latestCacheHitRate: number | undefined;

          for (const entry of entries as any[]) {
            if (entry.type === "usage") {
              addUsage(totals, entry.usage);
            } else if (entry.type === "message" && entry.message?.role === "assistant") {
              addUsage(totals, entry.message.usage);
              const usage = entry.message.usage;
              if (usage) {
                const promptTokens = (usage.input ?? 0) + (usage.cacheRead ?? 0) + (usage.cacheWrite ?? 0);
                latestCacheHitRate = promptTokens > 0 ? ((usage.cacheRead ?? 0) / promptTokens) * 100 : undefined;
              }
            } else if (entry.type === "message" && entry.message?.role === "toolResult" && entry.message.usage) {
              addUsage(totals, entry.message.usage);
            } else if ((entry.type === "branch_summary" || entry.type === "compaction") && entry.usage) {
              addUsage(totals, entry.usage);
            }
          }

          const statuses = footerData.getExtensionStatuses();
          const autoEnabled = isAutoModeEnabled(statuses);
          const { running, waiting, waitingProminent } = backgroundActivity(statuses);

          const statsParts: string[] = [];
          const dimPart = (text: string) => theme.fg("dim", text);
          if (totals.input) statsParts.push(dimPart(`↑${formatTokens(totals.input)}`));
          if (totals.output) statsParts.push(dimPart(`↓${formatTokens(totals.output)}`));
          if (totals.cacheRead) statsParts.push(dimPart(`R${formatTokens(totals.cacheRead)}`));
          if (totals.cacheWrite) statsParts.push(dimPart(`W${formatTokens(totals.cacheWrite)}`));
          if ((totals.cacheRead > 0 || totals.cacheWrite > 0) && latestCacheHitRate !== undefined) {
            statsParts.push(dimPart(`CH${latestCacheHitRate.toFixed(1)}%`));
          }
          if (totals.cost) statsParts.push(dimPart(`$${totals.cost.toFixed(3)}`));
          if (running > 0) statsParts.push(theme.fg("accent", `BG: ${running}`));
          if (waiting && !(waitingProminent && waitWorking.shown)) {
            statsParts.push(theme.fg("accent", `waiting ${waiting}`));
          }

          const model = ctx.model;
          const contextUsage = ctx.getContextUsage();
          const contextWindow = contextUsage?.contextWindow ?? model?.contextWindow ?? 0;
          const contextPercentValue = contextUsage?.percent ?? 0;
          const contextPercent =
            contextUsage?.percent !== null && contextUsage?.percent !== undefined
              ? contextPercentValue.toFixed(1)
              : "?";
          const compactionEnabled = (() => {
            try {
              return (pi as any).getSettings?.().compaction?.enabled !== false;
            } catch {
              return true;
            }
          })();
          const autoCompactIndicator = compactionEnabled ? " (auto)" : "";
          const contextDisplay =
            contextPercent === "?"
              ? `?/${formatTokens(contextWindow)}${autoCompactIndicator}`
              : `${contextPercent}%/${formatTokens(contextWindow)}${autoCompactIndicator}`;
          let contextStr: string;
          if (contextPercentValue > 90) contextStr = theme.fg("error", contextDisplay);
          else if (contextPercentValue > 70) contextStr = theme.fg("warning", contextDisplay);
          else contextStr = dimPart(contextDisplay);
          statsParts.push(contextStr);

          let statsLeft = statsParts.join(" ");
          let statsLeftWidth = visibleWidth(statsLeft);
          if (statsLeftWidth > width) {
            statsLeft = truncateToWidth(statsLeft, width, theme.fg("dim", "..."));
            statsLeftWidth = visibleWidth(statsLeft);
          }

          const modelName = model?.id || "no-model";
          let rightBase = modelName;
          if (model?.reasoning) {
            const level = pi.getThinkingLevel?.() || "off";
            rightBase = level === "off" ? `${modelName} • thinking off` : `${modelName} • ${level}`;
          }

          const autoPrefix = autoEnabled ? "auto " : "";
          let rightSide = rightBase;
          if (footerData.getAvailableProviderCount() > 1 && model) {
            const withProvider = `(${model.provider}) ${rightBase}`;
            if (statsLeftWidth + 2 + visibleWidth(autoPrefix + withProvider) <= width) {
              rightSide = withProvider;
            }
          }
          rightSide = autoPrefix + rightSide;
          const renderRight = (plain: string) => {
            if (autoEnabled && plain.startsWith("auto ")) {
              return `${theme.fg("accent", "auto")} ${theme.fg("dim", plain.slice(5))}`;
            }
            return theme.fg("dim", plain);
          };

          const rightWidth = visibleWidth(rightSide);
          const minPadding = 2;
          let statsLine: string;
          if (statsLeftWidth + minPadding + rightWidth <= width) {
            const padding = " ".repeat(width - statsLeftWidth - rightWidth);
            statsLine = statsLeft + padding + renderRight(rightSide);
          } else {
            const availableForRight = width - statsLeftWidth - minPadding;
            if (availableForRight > 0) {
              const truncatedRight = truncateToWidth(rightSide, availableForRight, "");
              const truncatedRightWidth = visibleWidth(truncatedRight);
              const padding = " ".repeat(Math.max(0, width - statsLeftWidth - truncatedRightWidth));
              statsLine = statsLeft + padding + renderRight(truncatedRight);
            } else {
              statsLine = statsLeft;
            }
          }

          const lines: string[] = [];
          const branch = footerData.getGitBranch();
          const sessionName = ctx.sessionManager.getSessionName();
          const locationParts: string[] = [];
          if (branch) locationParts.push(`(${branch})`);
          if (sessionName) locationParts.push(sessionName);
          if (locationParts.length > 0) {
            lines.push(truncateToWidth(theme.fg("dim", locationParts.join(" • ")), width, theme.fg("dim", "...")));
          }
          lines.push(statsLine);

          // Keep any unrelated extension statuses, but not the two we folded
          // into the stats/model line.
          const visibleStatuses = Array.from(statuses.entries())
            .filter(([key]) => {
              if (key === "background-tasks" || key === "pi-agent-wait:waiting-status") return false;
              if (isAutomodeKey(key)) return false;
              return true;
            })
            .sort(([a], [b]) => a.localeCompare(b))
            .map(([, text]) => sanitizeStatusText(text))
            .filter((text) => text.length > 0);
          if (visibleStatuses.length > 0) {
            lines.push(truncateToWidth(visibleStatuses.join(" "), width, theme.fg("dim", "...")));
          }

          return lines;
        },
      };
    });
  });
}
