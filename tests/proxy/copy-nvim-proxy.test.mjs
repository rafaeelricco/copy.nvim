import test from "node:test";
import assert from "node:assert/strict";

import {
  TOOLS,
  createMcpServer,
  createNvimCaller,
} from "../../scripts/copy-nvim-proxy.js";

test("lists the five Neovim context tools", async () => {
  const server = createMcpServer({ callNvim: async () => ({}) });
  const response = await server.handle({ jsonrpc: "2.0", id: 1, method: "tools/list" });

  assert.equal(response.result.tools.length, 5);
  assert.deepEqual(response.result.tools.map((tool) => tool.name), TOOLS);
});

test("maps tools/call to matching WebSocket JSON-RPC method", async () => {
  const calls = [];
  const server = createMcpServer({
    callNvim: async (method, params) => {
      calls.push({ method, params });
      return { text: "selected" };
    },
  });

  const response = await server.handle({
    jsonrpc: "2.0",
    id: 2,
    method: "tools/call",
    params: { name: "get_current_selection", arguments: {} },
  });

  assert.deepEqual(calls, [{ method: "get_current_selection", params: {} }]);
  assert.equal(response.result.isError, false);
  assert.deepEqual(response.result.structuredContent, { text: "selected" });
});

test("returns a clear MCP tool error when bridge state is missing", async () => {
  const server = createMcpServer({
    callNvim: async () => {
      const error = new Error("missing");
      error.code = "ENOENT";
      throw error;
    },
  });

  const response = await server.handle({
    jsonrpc: "2.0",
    id: 3,
    method: "tools/call",
    params: { name: "get_current_buffer", arguments: {} },
  });

  assert.equal(response.result.isError, true);
  assert.match(response.result.content[0].text, /Neovim bridge is not running/);
});

test("callNvim sends the matching websocket JSON-RPC method", async () => {
  const sent = [];
  class FakeWebSocket {
    constructor(url) {
      this.url = url;
      this.listeners = new Map();
      queueMicrotask(() => this.listeners.get("open")?.({}));
    }

    addEventListener(name, callback) {
      this.listeners.set(name, callback);
    }

    send(payload) {
      sent.push(JSON.parse(payload));
      this.listeners.get("message")?.({
        data: JSON.stringify({ jsonrpc: "2.0", id: sent[0].id, result: { ok: true } }),
      });
    }

    close() {}
  }

  const callNvim = createNvimCaller({
    readBridgeState: () => ({ websocketUrl: "ws://127.0.0.1:1234/?token=test" }),
    createWebSocket: (url) => new FakeWebSocket(url),
  });

  const result = await callNvim("get_diagnostics", {});

  assert.deepEqual(result, { ok: true });
  assert.equal(sent[0].method, "get_diagnostics");
});
