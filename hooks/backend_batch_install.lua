local backend = require("backend")
local flake = require("flake")
local install = require("install")
local logger = require("logger")
local platform = require("platform")
local shell = require("shell")
local vscode = require("vscode")

local function shell_quote(str)
  return "'" .. tostring(str):gsub("'", "'\\''") .. "'"
end

local function split_lines(output)
  local lines = {}
  for line in tostring(output):gmatch("[^\n]+") do
    table.insert(lines, line)
  end
  return lines
end

local function build_many(items)
  local env_prefix = platform.get_env_prefix()
  local impure_flag = platform.get_impure_flag()
  local refs = {}
  for _, item in ipairs(items) do
    table.insert(refs, shell_quote(item.build_ref))
  end

  local build_cmd = string.format(
    "%snix build %s--json --no-link --print-out-paths %s",
    env_prefix,
    impure_flag,
    table.concat(refs, " ")
  )

  logger.step("Building batched nix targets...")
  local output = shell.exec(build_cmd)
  local lines = split_lines(output)
  if #lines == 0 then
    error("No output returned by batched nix build")
  end

  local json_output = lines[1]
  local path_lines = {}
  for i = 2, #lines do
    table.insert(path_lines, lines[i])
  end

  local json = require("json")
  local builds = json.decode(json_output)
  if type(builds) ~= "table" then
    error("Unexpected batched nix build JSON output")
  end

  local outputs = {}
  for _, build in ipairs(builds) do
    if build.outputs then
      for _, path in pairs(build.outputs) do
        table.insert(outputs, path)
      end
    end
  end

  if #outputs < #items then
    for _, path in ipairs(path_lines) do
      if path ~= "" then
        table.insert(outputs, path)
      end
    end
  end

  if #outputs < #items then
    error("Batched nix build returned fewer outputs than requested targets")
  end

  return outputs
end

local function prepare_item(tool)
  local kind = backend.classify_tool(tool.tool, tool.version)
  if kind == "nixhub" then
    local resolved = backend.resolve_nixhub_flake_ref(tool.tool, tool.version)
    return {
      id = tool.id,
      kind = kind,
      tool = tool.tool,
      version = resolved.version,
      requested_version = tool.version,
      install_path = tool.install_path,
      build_ref = resolved.flake_ref,
    }
  end

  if kind == "flake" then
    local flake_ref = flake.is_reference(tool.tool)
        and tool.tool
        or backend.resolve_flake_ref(tool.tool, tool.version)
    local build_ref = flake.resolve_build_ref(
      flake_ref,
      flake.is_reference(tool.tool) and tool.version or ""
    )
    return {
      id = tool.id,
      kind = kind,
      tool = tool.tool,
      version = build_ref,
      requested_version = tool.version,
      install_path = tool.install_path,
      build_ref = build_ref,
    }
  end

  return {
    id = tool.id,
    kind = kind,
    tool = tool.tool,
    version = tool.version,
    requested_version = tool.version,
    install_path = tool.install_path,
    direct = false,
  }
end

local function install_batched_item(item, nix_store_path)
  platform.verify_build(nix_store_path, item.tool)
  install.standard_tool(nix_store_path, item.install_path, item.tool)
  if item.kind == "flake" then
    install.flake_with_hash_workaround(nix_store_path, item.install_path)
  end
  logger.done(string.format("Successfully installed %s@%s", item.tool, item.version))
  return { version = item.version }
end

function PLUGIN:BackendBatchInstall(ctx)
  platform.check_nix_available()

  local prepared = {}
  local fallback = {}
  local results = {}

  for _, tool in ipairs(ctx.tools) do
    local item = prepare_item(tool)
    if item.kind == "nixhub" or (item.kind == "flake" and not vscode.is_extension(tool.tool)) then
      table.insert(prepared, item)
    else
      table.insert(fallback, tool)
    end
  end

  if #prepared > 0 then
    local outputs = build_many(prepared)
    for idx, item in ipairs(prepared) do
      local nix_store_path = outputs[idx]
      results[item.id] = install_batched_item(item, nix_store_path)
    end
  end

  for _, tool in ipairs(fallback) do
    local ok, result = pcall(function()
      return backend.install_single(tool.tool, tool.version, tool.install_path)
    end)
    if ok then
      results[tool.id] = { version = result.version }
    else
      results[tool.id] = { error = tostring(result) }
    end
  end

  return results
end
