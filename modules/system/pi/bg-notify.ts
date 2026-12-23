// bg-notify.ts — deliver completed background task notifications as the tasks
// finish, mid-turn via steering, while skipping tasks the agent already read.
//
// pi-bg-handoff's background manager normally sends a completion notification
// with triggerTurn immediately when a task reaches a terminal state, but its
// followUp delivery waits until the agent has no more tool calls and never
// suppresses tasks the agent already inspected with bg_logs/bg_status. This
// extension takes over notifications for agent-launched tasks:
// - bg_run calls are forced silent in the manager and tracked here;
// - handoff tasks are silent via pi-bg-handoff.json ("policy": "silent") and
//   parsed from the Bash result/block message;
// - terminal events are delivered as steering messages immediately, so a task
//   finishing during an active run is injected after the current tool batch
//   (and starts a turn when the agent is idle);
// - any terminal task read via bg_logs, bg_status, or bg_kill before delivery
//   is dropped from the pending set;
// - once injected, a task id is marked delivered so a duplicate terminal event
//   or late status response cannot inject the same task twice;
// - status responses and terminal events for owned tasks are marked as
//   native-wake before pi-agent-wait sees them, so an armed bg_wait_for_task
//   watch does not also queue its own wake (which would otherwise arrive later
//   for a task we already delivered or the agent already read).
import type { ExtensionAPI, ExtensionContext } from "@earendil-works/pi-coding-agent";

const TERMINAL_CHANNEL = "pi-background-tasks:terminal:v1";
const TERMINAL_SCHEMA = "pi-background-tasks.extension-terminal.v1";
const REQUEST_CHANNEL = "pi-background-tasks:request:v1";
const RESPONSE_CHANNEL = "pi-background-tasks:response:v1";
const REQUEST_SCHEMA = "pi-background-tasks.extension-request.v1";
const RESPONSE_SCHEMA = "pi-background-tasks.extension-response.v1";
const TASK_ID_PATTERN = /\bbackground task\s+(b[0-9a-f]{8})\b/gi;

type TaskSnapshot = {
  id: string;
  name?: string;
  command?: string;
  status: string;
  outputPath?: string;
  exitCode?: number;
  error?: string;
  [key: string]: unknown;
};

function textOf(value: unknown): string {
  if (typeof value === "string") return value;
  if (!value || typeof value !== "object") return "";
  const record = value as Record<string, unknown>;
  if (typeof record.text === "string") return record.text;
  const content = Array.isArray(record.content) ? record.content : [];
  return content
    .map((part) => {
      if (!part || typeof part !== "object") return "";
      const block = part as Record<string, unknown>;
      return block.type === "text" && typeof block.text === "string" ? block.text : "";
    })
    .filter(Boolean)
    .join("\n");
}

function terminalStatus(status: unknown): boolean {
  return status === "completed" || status === "failed" || status === "killed";
}

function escapeXml(value: string): string {
  return value
    .replace(/&/g, "&amp;")
    .replace(/</g, "&lt;")
    .replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;")
    .replace(/'/g, "&apos;");
}

function taskName(task: TaskSnapshot): string {
  const name = typeof task.name === "string" ? task.name.trim() : "";
  if (name) return name;
  const command = typeof task.command === "string" ? task.command.trim() : "";
  return command || task.id;
}

function notificationContent(task: TaskSnapshot): string {
  const status = typeof task.status === "string" ? task.status : "completed";
  const name = taskName(task);
  const exit = task.exitCode === undefined ? "" : `\n  <exit-code>${String(task.exitCode)}</exit-code>`;
  const error = task.error ? `\n  <error>${escapeXml(String(task.error))}</error>` : "";
  const output = task.outputPath ? `\n  <output-file>${escapeXml(String(task.outputPath))}</output-file>` : "";
  return [
    "<background-task-notification>",
    `  <task-id>${escapeXml(task.id)}</task-id>`,
    `  <task-name>${escapeXml(name)}</task-name>`,
    `  <status>${escapeXml(status)}</status>`,
    exit,
    error,
    output,
    `  <summary>${escapeXml(`Background task ${JSON.stringify(name)} ${status}`)}</summary>`,
    "  <guidance>Terminal state and output metadata are durable. Do not call bg_status to reconfirm; use bg_logs only if output is needed.</guidance>",
    "</background-task-notification>",
  ]
    .filter(Boolean)
    .join("\n");
}

export default function (pi: ExtensionAPI) {
  let currentCtx: ExtensionContext | undefined;
  let flushTimer: NodeJS.Timeout | undefined;
  let requestSeq = 0;

  const agentTaskIds = new Set<string>();
  const readTaskIds = new Set<string>();
  const deliveredTaskIds = new Set<string>();
  const pendingTerminal = new Map<string, TaskSnapshot>();
  const runWakeIntent = new Map<string, boolean>();

  function markRead(task: Partial<TaskSnapshot> | undefined) {
    if (!task || typeof task.id !== "string") return;
    if (!terminalStatus(task.status)) return;
    readTaskIds.add(task.id);
    pendingTerminal.delete(task.id);
  }

  function readFromDetails(details: unknown) {
    if (!details || typeof details !== "object") return;
    const record = details as Record<string, unknown>;
    if (record.task && typeof record.task === "object") {
      markRead(record.task as Partial<TaskSnapshot>);
    }
    if (Array.isArray(record.tasks)) {
      for (const task of record.tasks) {
        if (task && typeof task === "object") markRead(task as Partial<TaskSnapshot>);
      }
    }
  }

  function queueTerminal(task: TaskSnapshot) {
    if (!task || typeof task.id !== "string") return;
    if (!terminalStatus(task.status)) return;
    if (!agentTaskIds.has(task.id)) return;
    if (readTaskIds.has(task.id) || deliveredTaskIds.has(task.id)) return;
    pendingTerminal.set(task.id, task);
    scheduleFlush();
  }

  function parseTaskIds(value: unknown, onId: (id: string) => void) {
    const text = textOf(value);
    if (!text) return;
    TASK_ID_PATTERN.lastIndex = 0;
    let match: RegExpExecArray | null;
    while ((match = TASK_ID_PATTERN.exec(text)) !== null) onId(match[1]);
  }

  function requestStatus(taskId: string) {
    const requestId = `frogix-bg-notify-${process.pid}-${++requestSeq}`;
    let timer: NodeJS.Timeout | undefined;
    let unsubscribe: (() => void) | undefined;
    const finish = () => {
      if (timer) clearTimeout(timer);
      unsubscribe?.();
    };
    unsubscribe = pi.events.on(RESPONSE_CHANNEL, (frame) => {
      if (!frame || typeof frame !== "object") return;
      const response = frame as Record<string, unknown>;
      if (response.schema_version !== RESPONSE_SCHEMA || response.request_id !== requestId) return;
      finish();
      if (!response.ok) return;
      const result = response.result as { tasks?: TaskSnapshot[] } | undefined;
      for (const task of result?.tasks ?? []) {
        if (task && task.id === taskId) queueTerminal(task);
      }
    });
    timer = setTimeout(finish, 5000);
    timer.unref?.();
    try {
      pi.events.emit(REQUEST_CHANNEL, {
        schema_version: REQUEST_SCHEMA,
        request_id: requestId,
        operation: "status",
        payload: { taskId },
      });
    } catch {
      finish();
    }
  }

  function trackHandoffTaskId(value: unknown) {
    parseTaskIds(value, (id) => {
      if (agentTaskIds.has(id)) return;
      agentTaskIds.add(id);
      // A very fast command can finish before its id is parsed from the Bash
      // result. Ask the manager once for the current snapshot; if it is still
      // running, the terminal event will cover it.
      requestStatus(id);
    });
  }

  function flush() {
    flushTimer = undefined;
    for (const id of readTaskIds) pendingTerminal.delete(id);
    const ready = [...pendingTerminal.values()].filter((task) => terminalStatus(task.status));
    pendingTerminal.clear();
    if (ready.length === 0) return;
    const idle = currentCtx?.isIdle() ?? true;
    ready.forEach((task, index) => {
      const last = index === ready.length - 1;
      pi.sendMessage(
        {
          customType: "background-task-notification",
          content: notificationContent(task),
          display: true,
          details: task,
        },
        // While a run is active, steer injects after the current assistant
        // turn/tool batch, before the next model request. When idle, earlier
        // batched messages append and the last starts the run.
        { deliverAs: "steer", triggerTurn: idle ? last : true },
      );
      deliveredTaskIds.add(task.id);
    });
  }

  function scheduleFlush() {
    if (flushTimer !== undefined) return;
    flushTimer = setTimeout(flush, 0);
    flushTimer.unref?.();
  }

  // pi-agent-wait decides whether to suppress its own wake from the task
  // snapshot it receives, not the task's real registry flags. Our bg_run tasks
  // were forced silent for the manager because this extension owns their
  // wake, so restore the native-wake flags on the shared EventBus frames before
  // the agent-wait runtime sees them. Otherwise an armed bg_wait_for_task watch
  // queues a second wake that is held while we process this one, then fires
  // after the run settles for a task already received or read.
  const markNativeWake = (task: TaskSnapshot | undefined) => {
    if (!task || typeof task.id !== "string" || !agentTaskIds.has(task.id)) return;
    task.notifyOnCompletion = true;
    task.triggerOnCompletion = true;
  };

  const unsubscribeResponse = pi.events.on(RESPONSE_CHANNEL, (frame) => {
    if (!frame || typeof frame !== "object") return;
    const response = frame as { schema_version?: string; ok?: boolean; result?: unknown };
    if (response.schema_version !== RESPONSE_SCHEMA || !response.ok) return;
    const result = response.result as { tasks?: TaskSnapshot[] } | undefined;
    if (Array.isArray(result?.tasks)) {
      for (const task of result.tasks) markNativeWake(task);
    }
  });

  const unsubscribeTerminal = pi.events.on(TERMINAL_CHANNEL, (frame) => {
    if (!frame || typeof frame !== "object") return;
    const terminal = frame as { schema_version?: string; task?: TaskSnapshot };
    if (terminal.schema_version !== TERMINAL_SCHEMA || !terminal.task?.id) return;
    markNativeWake(terminal.task);
    queueTerminal(terminal.task);
  });

  pi.on("session_start", (_event, ctx) => {
    currentCtx = ctx;
  });

  pi.on("session_shutdown", () => {
    if (flushTimer !== undefined) {
      clearTimeout(flushTimer);
      flushTimer = undefined;
    }
    unsubscribeResponse();
    unsubscribeTerminal();
  });


  pi.on("tool_call", async (event, ctx) => {
    currentCtx = ctx;
    if (event.toolName !== "bg_run") return;
    const input = event.input as Record<string, unknown>;
    const explicitNoNotify = input.notifyOnCompletion === false || input.notifyOnCompletion === "false";
    const explicitNoTrigger = input.triggerOnCompletion === false || input.triggerOnCompletion === "false";
    runWakeIntent.set(event.toolCallId, !explicitNoNotify && !explicitNoTrigger);
    // The manager must stay silent for agent-launched tasks so this extension
    // can steer notifications in as they finish and suppress already-read ones.
    input.notifyOnCompletion = false;
    input.triggerOnCompletion = false;
  });

  pi.on("tool_result", (event, ctx) => {
    currentCtx = ctx;
    if (event.toolName === "bg_logs" || event.toolName === "bg_status" || event.toolName === "bg_kill") {
      readFromDetails(event.details);
      return;
    }
    if (event.toolName === "bg_run") {
      const details = event.details as { task?: TaskSnapshot } | undefined;
      const task = details?.task;
      const intent = runWakeIntent.get(event.toolCallId);
      runWakeIntent.delete(event.toolCallId);
      if (task?.id && intent !== false) {
        agentTaskIds.add(task.id);
        if (terminalStatus(task.status)) queueTerminal(task);
      }
      return;
    }
    if (event.toolName === "bash") {
      // A timed-out foreground command handed off from tool_result gets the
      // task id appended to the result text.
      for (const part of event.content ?? []) {
        if (part?.type === "text") trackHandoffTaskId(part.text);
      }
    }
  });

  pi.on("tool_execution_end", (event, ctx) => {
    currentCtx = ctx;
    // A pre-execution handoff blocks the Bash tool call before tool_result, so
    // its message only appears in tool_execution_end's result.
    if (event.toolName === "bash" && event.isError) {
      trackHandoffTaskId(event.result);
    }
  });
}
