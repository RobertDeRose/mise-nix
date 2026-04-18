-- mise-nix installer (modular refactored version)
-- Main installation hook - delegates to specialized modules

local platform = require("platform")
local backend = require("backend")

function PLUGIN:BackendInstall(ctx)
  local tool = ctx.tool
  local requested_version = ctx.version
  local install_path = ctx.install_path

  platform.check_nix_available()

  local result = backend.install_single(tool, requested_version, install_path)

  return { version = result.version }
end
