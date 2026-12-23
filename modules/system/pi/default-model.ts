// default-model.ts — choose and persist pi's default model outside the
// Nix-managed settings.json.
//
// Why this exists: pi.nix merges a store-owned settings.json into
// ~/.pi/agent/settings.json on every launch, and its defaultProvider /
// defaultModel keys win over whatever /model or Ctrl+S wrote there. A model
// picked in pi would therefore be reset on the next start, and a fresh machine
// only had the store value. This extension keeps the chosen default in a
// separate user-owned file, ~/.pi/agent/default-model.json, and re-applies it
// when a fresh session starts. `/default-model` opens a picker (or accepts
// `provider/model`, `show`, or `clear`); saving a default through pi's own
// `/model` picker (Ctrl+S) is mirrored into the file too, so either workflow
// survives reboots and nixos-rebuilds.

import { existsSync, mkdirSync, readFileSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { homedir } from "node:os";
import { join } from "node:path";

const FILE_NAME = "default-model.json";

function agentDir() {
  const dir = process.env.PI_CODING_AGENT_DIR;
  if (!dir) return join(homedir(), ".pi", "agent");
  return dir.startsWith("~") ? join(homedir(), dir.slice(1)) : dir;
}

function defaultModelPath() {
  return join(agentDir(), FILE_NAME);
}

function readSavedDefault() {
  const path = defaultModelPath();
  if (!existsSync(path)) return undefined;
  try {
    const data = JSON.parse(readFileSync(path, "utf8"));
    if (
      data &&
      typeof data.provider === "string" &&
      typeof data.model === "string" &&
      data.provider &&
      data.model
    ) {
      return { provider: data.provider, model: data.model };
    }
  } catch {
    // corrupt file: behave as if nothing was saved
  }
  return undefined;
}

function writeSavedDefault(entry) {
  const dir = agentDir();
  const path = defaultModelPath();
  mkdirSync(dir, { recursive: true });
  const tmp = `${path}.${process.pid}.tmp`;
  writeFileSync(
    tmp,
    `${JSON.stringify({ provider: entry.provider, model: entry.model }, null, 2)}\n`,
    { mode: 0o600 },
  );
  renameSync(tmp, path);
}

function clearSavedDefault() {
  const path = defaultModelPath();
  if (existsSync(path)) rmSync(path, { force: true });
}

function cliSelectsModel() {
  return process.argv.some(
    (arg) =>
      arg === "--model" ||
      arg.startsWith("--model=") ||
      arg === "--provider" ||
      arg.startsWith("--provider=") ||
      arg === "--models" ||
      arg.startsWith("--models="),
  );
}

function isFreshSession(event, ctx) {
  if (event.reason !== "startup" && event.reason !== "new") return false;
  // A resumed session already carries messages; keep its recorded model.
  return !ctx.sessionManager.getEntries().some((entry) => entry.type === "message");
}

function modelKey(model) {
  return `${model.provider}/${model.id}`;
}

function uniqueModels(models) {
  const seen = new Set();
  return models.filter((model) => {
    const key = modelKey(model);
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

async function refreshCatalogs(ctx, providers) {
  try {
    await ctx.modelRegistry.refresh({
      allowNetwork: true,
      ...(providers ? { providers } : {}),
      signal: AbortSignal.timeout(8000),
    });
  } catch {
    // offline or slow catalog: fall back to whatever is cached
  }
}

export default function (pi) {
  // guards our own pi.setModel() calls from being mistaken for a user save
  let applying = false;

  pi.on("session_start", async (event, ctx) => {
    if (!isFreshSession(event, ctx) || cliSelectsModel()) return;
    const saved = readSavedDefault();
    const settings = pi.getSettings();
    const desired =
      saved ??
      (settings?.defaultProvider && settings?.defaultModel
        ? { provider: settings.defaultProvider, model: settings.defaultModel }
        : undefined);
    if (!desired) return;
    if (
      ctx.model &&
      ctx.model.provider === desired.provider &&
      ctx.model.id === desired.model
    )
      return;
    let model = ctx.modelRegistry.find(desired.provider, desired.model);
    if (!model) {
      // The provider's live catalog is fetched after startup; refresh on demand
      // so a default model that isn't in the static catalog still resolves.
      await refreshCatalogs(ctx, [desired.provider]);
      model = ctx.modelRegistry.find(desired.provider, desired.model);
    }
    if (!model) {
      if (saved && ctx.hasUI) {
        ctx.ui.notify(
          `Saved default model ${desired.provider}/${desired.model} is not available; using ${ctx.model ? modelKey(ctx.model) : "none"}`,
          "warning",
        );
      }
      return;
    }
    applying = true;
    try {
      const ok = await pi.setModel(model);
      if (!ok && saved && ctx.hasUI) {
        ctx.ui.notify(
          `Saved default model ${modelKey(model)} has no configured API key; keeping ${ctx.model ? modelKey(ctx.model) : "none"}`,
          "warning",
        );
      }
    } finally {
      applying = false;
    }
  });

  // Mirror pi's own persisted-default path (/model picker Ctrl+S) into the
  // sidecar. The built-in save updates the in-memory defaultProvider/defaultModel
  // before emitting model_select, so a non-persisted /model selection does not
  // match and leaves the saved default alone.
  pi.on("model_select", (event, _ctx) => {
    if (applying || event.source !== "set") return;
    const settings = pi.getSettings();
    if (
      settings?.defaultProvider !== event.model.provider ||
      settings?.defaultModel !== event.model.id
    )
      return;
    const saved = readSavedDefault();
    if (saved && saved.provider === event.model.provider && saved.model === event.model.id) return;
    try {
      writeSavedDefault({ provider: event.model.provider, model: event.model.id });
    } catch {
      // sidecar write failure should not break the model switch
    }
  });

  pi.registerCommand("default-model", {
    description:
      "Choose the default model for new sessions (persisted outside the Nix-managed settings.json)",
    handler: async (args, ctx) => {
      const input = args.trim().toLowerCase();
      if (input === "clear" || input === "reset" || input === "none") {
        clearSavedDefault();
        ctx.ui.notify("Saved default model cleared; using settings.json again", "info");
        return;
      }
      if (input === "show" || input === "status") {
        const saved = readSavedDefault();
        ctx.ui.notify(
          saved
            ? `Default model: ${saved.provider}/${saved.model}`
            : "Default model: not saved (using settings.json)",
          "info",
        );
        return;
      }

      let selected;
      const rawInput = args.trim();
      if (rawInput) {
        const slash = rawInput.indexOf("/");
        if (slash > 0) {
          const provider = rawInput.slice(0, slash);
          const id = rawInput.slice(slash + 1);
          let model = ctx.modelRegistry.find(provider, id);
          if (!model) {
            await refreshCatalogs(ctx, [provider]);
            model = ctx.modelRegistry.find(provider, id);
          }
          if (!model) {
            ctx.ui.notify(`Model not found: ${provider}/${id}`, "error");
            return;
          }
          selected = model;
        } else {
          const matches = uniqueModels([
            ...ctx.modelRegistry.getAvailable(),
            ...ctx.modelRegistry.getAll(),
          ]).filter(
            (model) =>
              model.id === rawInput ||
              (model.name ?? "").toLowerCase() === rawInput.toLowerCase(),
          );
          if (matches.length !== 1) {
            ctx.ui.notify(
              matches.length === 0
                ? `No model matches "${rawInput}"; use provider/model`
                : `Ambiguous model "${rawInput}"; use provider/model`,
              "error",
            );
            return;
          }
          selected = matches[0];
        }
      } else {
        if (!ctx.hasUI) {
          ctx.ui.notify("Usage: /default-model provider/model", "error");
          return;
        }
        await refreshCatalogs(ctx);
        const available = [...ctx.modelRegistry.getAvailable()];
        const models = uniqueModels(
          available.length > 0 ? available : [...ctx.modelRegistry.getAll()],
        ).sort(
          (a, b) =>
            a.provider.localeCompare(b.provider) ||
            a.id.localeCompare(b.id),
        );
        if (models.length === 0) {
          ctx.ui.notify("No models available to choose from", "error");
          return;
        }
        const saved = readSavedDefault();
        const labels = models.map((model) => {
          const isSaved =
            saved && saved.provider === model.provider && saved.model === model.id;
          const suffix = model.name && model.name !== model.id ? ` — ${model.name}` : "";
          return `${isSaved ? "★ " : "  "}${modelKey(model)}${suffix}`;
        });
        const pick = await ctx.ui.select("Default model for new sessions", labels);
        if (!pick) return;
        selected = models[labels.indexOf(pick)];
      }

      applying = true;
      let ok = false;
      try {
        ok = await pi.setModel(selected);
      } finally {
        applying = false;
      }
      if (!ok) {
        ctx.ui.notify(
          `No API key configured for ${modelKey(selected)}; default not changed`,
          "error",
        );
        return;
      }
      writeSavedDefault({ provider: selected.provider, model: selected.id });
      ctx.ui.notify(`Default model saved: ${modelKey(selected)}`, "info");
    },
  });
}
