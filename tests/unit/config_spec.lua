describe("config", function()
  local config

  before_each(function()
    package.loaded["copy.config"] = nil
    config = require("copy.config")
  end)

  it("accepts send keymap overrides", function()
    local result = config.apply({ send = { keymap = false, register = '"' } })

    assert.equals(false, result.send.keymap)
    assert.equals('"', result.send.register)
  end)

  it("rejects invalid send registers", function()
    local ok = pcall(function()
      config.apply({ send = { register = "" } })
    end)

    assert.is_false(ok)
  end)
end)
