describe("server integration", function()
  local server

  before_each(function()
    for key in pairs(package.loaded) do
      if key:match("^copy") then
        package.loaded[key] = nil
      end
    end
    server = require("copy.server.init")
  end)

  after_each(function()
    if server and server.state and server.state.server then
      pcall(server.stop)
    end
  end)

  it("starts and stops the websocket server", function()
    local success, port = server.start({ port_range = { min = 10000, max = 65535 } }, "test-token-12345")

    assert.is_true(success)
    assert.is_number(port)
    assert.is_true(server.get_status().running)

    local stopped = server.stop()
    assert.is_true(stopped)
    assert.is_false(server.get_status().running)
  end)

  it("registers editor context methods", function()
    local success = server.start({ port_range = { min = 10000, max = 65535 } }, "test-token-12345")
    assert.is_true(success)

    assert.is_function(server.state.handlers["get_current_selection"])
    assert.is_function(server.state.handlers["get_current_buffer"])
    assert.is_function(server.state.handlers["get_open_buffers"])
    assert.is_function(server.state.handlers["get_diagnostics"])
    assert.is_function(server.state.handlers["get_workspace_folders"])
  end)

  it("returns bridge metadata from initialize", function()
    server.register_handlers()
    local result = server.state.handlers.initialize({}, {})

    assert.equals("2025-06-18", result.protocolVersion)
    assert.equals("copy-neovim", result.serverInfo.name)
    assert.is_table(result.capabilities.methods)
  end)
end)
