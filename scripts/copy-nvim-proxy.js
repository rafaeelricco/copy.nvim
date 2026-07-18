#!/usr/bin/env node
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const PROTOCOL_VERSION = "2025-06-18";
const SERVER_INFO = { name: "copy-nvim", version: "0.1.0" };

export const TOOLS = [
  "get_current_selection",
  "get_current_buffer",
  "get_open_buffers",
  "get_diagnostics",
  "get_workspace_folders",
];

const TOOL_DESCRIPTIONS = {
  get_current_selection: "Return the current Neovim visual selection text, file path, and line range.",
  get_current_buffer: "Return the current Neovim buffer text and metadata.",
  get_open_buffers: "List loaded Neovim buffers and metadata without full buffer text.",
  get_diagnostics: "Return current Neovim diagnostics with file paths and 1-based ranges.",
  get_workspace_folders: "Return Neovim workspace folders from cwd and LSP clients.",
};

export function bridgeStatePath(env = process.env, platform = process.platform) {
  if (env.COPY_NVIM_BRIDGE_STATE) {
    return env.COPY_NVIM_BRIDGE_STATE;
  }

  const isWin = platform === "win32";
  const nvimStateName = isWin ? "nvim-data" : "nvim";

  if (env.XDG_STATE_HOME) {
    return path.join(env.XDG_STATE_HOME, nvimStateName, "copy.nvim", "bridge.json");
  }

  if (isWin) {
    const localAppData =
      env.LOCALAPPDATA ?? path.join(os.homedir(), "AppData", "Local");
    return path.join(localAppData, "nvim-data", "copy.nvim", "bridge.json");
  }

  return path.join(os.homedir(), ".local", "state", "nvim", "copy.nvim", "bridge.json");
}

export function toolDefinitions() {
  return TOOLS.map((name) => ({
    name,
    description: TOOL_DESCRIPTIONS[name],
    inputSchema: {
      type: "object",
      properties: {},
      additionalProperties: false,
    },
  }));
}

function readJsonFile(filePath) {
  return JSON.parse(fs.readFileSync(filePath, "utf8"));
}

function userFacingBridgeError(error) {
  if (error?.code === "ENOENT") {
    return "Neovim bridge is not running. Start Neovim with copy.nvim loaded and run :CopyBridgeStart.";
  }
  return error?.message ?? String(error);
}

function textFromMessageData(data) {
  if (typeof data === "string") {
    return Promise.resolve(data);
  }
  if (data instanceof ArrayBuffer) {
    return Promise.resolve(Buffer.from(data).toString("utf8"));
  }
  if (ArrayBuffer.isView(data)) {
    return Promise.resolve(Buffer.from(data.buffer, data.byteOffset, data.byteLength).toString("utf8"));
  }
  if (data && typeof data.arrayBuffer === "function") {
    return data.arrayBuffer().then((buffer) => Buffer.from(buffer).toString("utf8"));
  }
  return Promise.resolve(String(data));
}

export function createNvimCaller({
  readBridgeState = () => readJsonFile(bridgeStatePath()),
  createWebSocket = (url) => new WebSocket(url),
  requestTimeoutMs = 5000,
} = {}) {
  return function callNvim(method, params = {}) {
    const state = readBridgeState();
    if (!state.websocketUrl) {
      throw new Error("Bridge state is missing websocketUrl. Restart the bridge with :CopyBridgeStart.");
    }

    return new Promise((resolve, reject) => {
      const id = Date.now();
      const ws = createWebSocket(state.websocketUrl);
      let isSettled = false;
      const timeout = setTimeout(() => {
        try {
          ws.close();
        } catch {
          // Ignore close failures after timeout.
        }
        reject(new Error("Timed out waiting for Neovim bridge response."));
      }, requestTimeoutMs);

      const settle = (fn, value) => {
        if (isSettled) {
          return;
        }
        isSettled = true;
        clearTimeout(timeout);
        try {
          ws.close();
        } catch {
          // Ignore close failures after a settled request.
        }
        fn(value);
      };

      ws.addEventListener("open", () => {
        ws.send(JSON.stringify({ jsonrpc: "2.0", id, method, params }));
      });
      ws.addEventListener("message", (event) => {
        textFromMessageData(event.data)
          .then((text) => {
            const response = JSON.parse(text);
            if (response.id !== id) {
              return;
            }
            if (response.error) {
              settle(reject, new Error(response.error.data || response.error.message || "Neovim bridge request failed."));
            } else {
              settle(resolve, response.result);
            }
          })
          .catch((error) => settle(reject, error));
      });
      ws.addEventListener("error", () => {
        settle(reject, new Error("Unable to connect to Neovim bridge. Run :CopyBridgeStart in Neovim."));
      });
      ws.addEventListener("close", () => {
        clearTimeout(timeout);
      });
    });
  };
}

function success(id, result) {
  return { jsonrpc: "2.0", id, result };
}

function failure(id, code, message, data) {
  return {
    jsonrpc: "2.0",
    id,
    error: data === undefined ? { code, message } : { code, message, data },
  };
}

function toolError(message) {
  return {
    content: [{ type: "text", text: message }],
    isError: true,
  };
}

function toolSuccess(result) {
  return {
    content: [{ type: "text", text: JSON.stringify(result) }],
    structuredContent: result,
    isError: false,
  };
}

export function createMcpServer(options = {}) {
  const callNvim = options.callNvim ?? createNvimCaller(options);

  return {
    async handle(message) {
      if (!message || message.jsonrpc !== "2.0" || typeof message.method !== "string") {
        return failure(message?.id ?? null, -32600, "Invalid Request");
      }

      if (message.id === undefined || message.id === null) {
        return undefined;
      }

      if (message.method === "initialize") {
        return success(message.id, {
          protocolVersion: message.params?.protocolVersion ?? PROTOCOL_VERSION,
          capabilities: { tools: { listChanged: false } },
          serverInfo: SERVER_INFO,
          instructions: "Use these read-only tools only when the user asks for live Neovim editor context.",
        });
      }

      if (message.method === "tools/list") {
        return success(message.id, { tools: toolDefinitions() });
      }

      if (message.method === "tools/call") {
        const name = message.params?.name;
        if (!TOOLS.includes(name)) {
          return failure(message.id, -32602, "Unknown tool: " + String(name));
        }

        try {
          return success(message.id, toolSuccess(await callNvim(name, message.params?.arguments ?? {})));
        } catch (error) {
          return success(message.id, toolError(userFacingBridgeError(error)));
        }
      }

      return failure(message.id, -32601, "Method not found");
    },
  };
}

export function write(message) {
  process.stdout.write(`${JSON.stringify(message)}\n`);
}

export function runStdio(server = createMcpServer()) {
  let buffer = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk) => {
    buffer += chunk;
    const lines = buffer.split(/\r?\n/);
    buffer = lines.pop() ?? "";
    for (const line of lines) {
      if (line.trim() === "") {
        continue;
      }
      Promise.resolve()
        .then(() => server.handle(JSON.parse(line)))
        .then((response) => {
          if (response) {
            write(response);
          }
        })
        .catch((error) => {
          write(failure(null, -32603, "Internal error", error?.message ?? String(error)));
        });
    }
  });
}

const isMain = process.argv[1] && fileURLToPath(import.meta.url) === path.resolve(process.argv[1]);
if (isMain) {
  runStdio();
}
