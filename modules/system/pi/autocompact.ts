// autocompact.ts — choose pi's automatic compaction threshold as a percentage of
// the active model's context window or as an absolute token count.
//
// pi only exposes compaction via `compaction.reserveTokens` (free tokens left
// below the window), while the Nix-managed settings.json wins over user edits on
// every launch. Like default-model.ts, the choice therefore lives in a
// user-owned sidecar, ~/.pi/agent/autocompact.json, and is applied by wrapping
// SettingsManager.getCompactionSettings(). The wrapper maps the chosen threshold
// back to reserveTokens for whichever model is active, so one setting follows
// model switches without a rebuild.
import { existsSync, mkdirSync, readFileSync, unlinkSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { dirname, join } from "node:path";
import { SettingsManager, type ExtensionAPI } from "@earendil-works/pi-coding-agent";

type Choice =
  | { mode: "percent"; value: number }
  | { mode: "tokens"; value: number };

const FILE_NAME = "autocompact.json";
const PERCENT_OPTIONS = ["50%", "60%", "70%", "75%", "80%", "85%", "90%", "95%"];
const TOKEN_OPTIONS = ["50k", "100k", "150k", "200k", "250k", "300k", "400k", "500k", "600k", "800k", "1M"];
const PATCH_KEY = Symbol.for("frogix.pi.autocompact.v1");

function agentDir(): string {
  const env = process.env.PI_CODING_AGENT_DIR?.trim();
  return env ? env.replace(/^~(?=$|\/)/, homedir()) : join(homedir(), ".pi", "agent");
}

function choicePath(): string {
  return join(agentDir(), FILE_NAME);
}

function loadChoice(): Choice | undefined {
  const path = choicePath();
  if (!existsSync(path)) return undefined;
  try {
    const raw = JSON.parse(readFileSync(path, "utf8")) as Record<string, unknown>;
    const value = raw.value;
    if (raw.mode === "percent" && typeof value === "number" && Number.isFinite(value) && value > 0 && value < 100) {
      return { mode: "percent", value };
    }
    if (raw.mode === "tokens" && typeof value === "number" && Number.isInteger(value) && value > 0) {
      return { mode: "tokens", value };
    }
  } catch {
    // corrupt sidecar: fall back to pi's own settings
  }
  return undefined;
}

function saveChoice(choice: Choice): void {
  const path = choicePath();
  mkdirSync(dirname(path), { recursive: true });
  writeFileSync(path, `${JSON.stringify(choice, null, 2)}\n`, { mode: 0o600 });
}

function clearChoice(): void {
  try {
    unlinkSync(choicePath());
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
  }
}

function formatTokens(n: number): string {
  return Math.round(n).toLocaleString("en-US");
}

function parsePercent(text: string): number | undefined {
  const m = text.trim().match(/^(\d+(?:\.\d+)?)\s*%$/);
  if (!m) return undefined;
  const value = Number(m[1]);
  return Number.isFinite(value) && value > 0 && value < 100 ? value : undefined;
}

function parseTokens(text: string): number | undefined {
  const m = text.trim().match(/^(\d+(?:\.\d+)?)\s*([kKmM])?$/);
  if (!m) return undefined;
  const value = Number(m[1]) * (m[2]?.toLowerCase() === "k" ? 1_000 : m[2]?.toLowerCase() === "m" ? 1_000_000 : 1);
  const rounded = Math.round(value);
  return Number.isInteger(rounded) && rounded > 0 ? rounded : undefined;
}

function describe(choice: Choice | undefined, contextWindow?: number): string {
  if (!choice) return "Auto-compact: pi default (compaction.reserveTokens/keepRecentTokens)";
  const window = typeof contextWindow === "number" && contextWindow > 0 ? Math.floor(contextWindow) : undefined;
  if (choice.mode === "percent") {
    if (!window) return `Auto-compact: ${choice.value}% of context window`;
    const threshold = Math.max(1, Math.min(Math.floor((window * choice.value) / 100), window));
    return `Auto-compact: ${choice.value}% of ${formatTokens(window)} = after ${formatTokens(threshold)} tokens (reserve ${formatTokens(window - threshold)})`;
  }
  if (!window) return `Auto-compact: after ${formatTokens(choice.value)} tokens`;
  const threshold = Math.max(1, Math.min(choice.value, window));
  const pct = ((threshold / window) * 100).toFixed(1);
  return `Auto-compact: after ${formatTokens(choice.value)} tokens = ${pct}% of ${formatTokens(window)} (reserve ${formatTokens(window - threshold)})`;
}

// Install the prototype wrapper once per process, even across /reload.
type PatchState = {
  original: (model?: { provider: string; id: string; contextWindow?: number }) => {
    enabled: boolean;
    reserveTokens: number;
    keepRecentTokens: number;
  };
  getChoice: () => Choice | undefined;
};

let choice = loadChoice();
let patch = (SettingsManager.prototype as unknown as Record<symbol, PatchState | undefined>)[PATCH_KEY];
if (!patch) {
  const original = SettingsManager.prototype.getCompactionSettings;
  patch = { original, getChoice: () => undefined };
  Object.defineProperty(SettingsManager.prototype, PATCH_KEY, {
    value: patch,
    configurable: true,
  });
  (SettingsManager.prototype as unknown as { getCompactionSettings: unknown }).getCompactionSettings =
    function (this: SettingsManager, model?: { provider: string; id: string; contextWindow?: number }) {
      const base = patch!.original.call(this, model);
      const selected = patch!.getChoice();
      if (!selected || !base.enabled) return base;
      const contextWindow =
        typeof model?.contextWindow === "number" && Number.isFinite(model.contextWindow)
          ? Math.floor(model.contextWindow)
          : undefined;
      if (!contextWindow || contextWindow <= 0) return base;
      const desired =
        selected.mode === "percent"
          ? Math.floor((contextWindow * selected.value) / 100)
          : Math.floor(selected.value);
      const threshold = Math.max(1, Math.min(desired, contextWindow));
      return { ...base, reserveTokens: Math.max(0, contextWindow - threshold) };
    };
}
patch.getChoice = () => choice;

export default function (pi: ExtensionAPI) {
  const apply = (next: Choice | undefined, ctx: { ui: { notify: (msg: string, level?: string) => void } }) => {
    choice = next;
    ctx.ui.notify(describe(choice, (ctx as { model?: { contextWindow?: number } }).model?.contextWindow), "info");
  };

  const parseArg = (text: string): Choice | "clear" | undefined => {
    const trimmed = text.trim();
    if (!trimmed) return undefined;
    const lower = trimmed.toLowerCase();
    if (["clear", "off", "default", "reset"].includes(lower)) return "clear";
    const percent = parsePercent(trimmed);
    if (percent !== undefined) return { mode: "percent", value: percent };
    const percentMatch = lower.match(/^(?:percent|percentage)\s+(.+)$/);
    if (percentMatch) {
      const value = parsePercent(percentMatch[1]);
      if (value !== undefined) return { mode: "percent", value };
    }
    const tokenMatch = lower.match(/^tokens?\s+(.+)$/);
    if (tokenMatch) {
      const value = parseTokens(tokenMatch[1]);
      if (value !== undefined) return { mode: "tokens", value };
    }
    const tokens = parseTokens(trimmed);
    if (tokens !== undefined) return { mode: "tokens", value: tokens };
    return undefined;
  };

  pi.registerCommand("autocompact", {
    description:
      "Choose auto-compaction threshold: percentage of context window or token count (e.g. 80%, 200k, show, reset)",
    handler: async (args, ctx) => {
      const text = args.trim();
      const lower = text.toLowerCase();
      if (lower === "show" || lower === "status") {
        ctx.ui.notify(describe(choice, ctx.model?.contextWindow), "info");
        return;
      }
      if (lower) {
        const parsed = parseArg(text);
        if (!parsed) {
          ctx.ui.notify("Usage: /autocompact [80% | 200k | 200000 | percentage 80 | tokens 200k | show | reset]", "warning");
          return;
        }
        if (parsed === "clear") {
          clearChoice();
          apply(undefined, ctx);
          return;
        }
        saveChoice(parsed);
        apply(parsed, ctx);
        return;
      }
      if (!ctx.hasUI) {
        ctx.ui.notify(describe(choice, ctx.model?.contextWindow), "info");
        return;
      }
      const kind = await ctx.ui.select("Auto-compact threshold", [
        "Percentage of context window",
        "Token count",
        "Show current",
        "Reset to pi default",
      ]);
      if (kind === undefined) return;
      if (kind === "Show current") {
        ctx.ui.notify(describe(choice, ctx.model?.contextWindow), "info");
        return;
      }
      if (kind === "Reset to pi default") {
        clearChoice();
        apply(undefined, ctx);
        return;
      }
      if (kind === "Percentage of context window") {
        const picked = await ctx.ui.select("Compact after what percentage of the context window?", [
          ...PERCENT_OPTIONS,
          "Custom percentage…",
        ]);
        if (picked === undefined) return;
        let value: number | undefined;
        if (picked === "Custom percentage…") {
          const raw = await ctx.ui.input("Percentage of context window (1-99)", "80");
          if (raw === undefined) return;
          value = parsePercent(raw.trim().endsWith("%") ? raw.trim() : `${raw.trim()}%`);
        } else {
          value = parsePercent(picked);
        }
        if (value === undefined) {
          ctx.ui.notify("Percentage must be between 1 and 99.", "error");
          return;
        }
        const next: Choice = { mode: "percent", value };
        saveChoice(next);
        apply(next, ctx);
        return;
      }
      if (kind === "Token count") {
        const picked = await ctx.ui.select("Compact after how many tokens?", [...TOKEN_OPTIONS, "Custom token count…"]);
        if (picked === undefined) return;
        let value: number | undefined;
        if (picked === "Custom token count…") {
          const raw = await ctx.ui.input("Token count (e.g. 200k or 200000)", "200k");
          if (raw === undefined) return;
          value = parseTokens(raw);
        } else {
          value = parseTokens(picked);
        }
        if (value === undefined) {
          ctx.ui.notify("Token count must be a positive number, optionally with k or M.", "error");
          return;
        }
        const next: Choice = { mode: "tokens", value };
        saveChoice(next);
        apply(next, ctx);
      }
    },
  });
}
