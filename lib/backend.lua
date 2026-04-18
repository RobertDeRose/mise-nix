local platform = require("platform")
local vscode = require("vscode")
local jetbrains = require("jetbrains")
local neovim = require("neovim")
local flake = require("flake")
local install = require("install")
local vsix = require("vsix")
local version = require("version")

local M = {}

function M.classify_tool(tool, requested_version)
  if vscode.is_extension(tool) then
    return "vscode"
  end

  if jetbrains.is_plugin(tool) then
    return "jetbrains"
  end

  if neovim.is_plugin(tool) then
    return "neovim"
  end

  if flake.is_reference(tool) or flake.is_reference(requested_version) then
    return "flake"
  end

  return "nixhub"
end

function M.resolve_flake_ref(tool, requested_version)
  if vscode.is_extension(tool) then
    return tool:match("^vscode%-extensions%.") and ("nixpkgs#" .. tool) or tool
  end

  if jetbrains.is_plugin(tool) then
    local plugin_info = jetbrains.extract_plugin_info(tool)
    if not plugin_info then
      error("Invalid JetBrains plugin format: " .. tool)
    end
    return string.format(
      "github:theCapypara/nix-jetbrains-plugins#plugins.%s.%s.\"%s\".\"%s\"",
      plugin_info.system,
      plugin_info.ide,
      plugin_info.version,
      plugin_info.plugin_id
    )
  end

  if neovim.is_plugin(tool) then
    return "nixpkgs#" .. neovim.extract_flake_ref(tool)
  end

  if flake.is_reference(tool) then
    return tool
  end

  return requested_version
end

function M.resolve_nixhub_release(tool)
  local current_os = platform.normalize_os(RUNTIME.osType)
  local current_arch = RUNTIME.archType:lower()
  return version.resolve_version(tool, nil, current_os, current_arch)
end

function M.resolve_nixhub_flake_ref(tool, requested_version)
  local current_os = platform.normalize_os(RUNTIME.osType)
  local current_arch = RUNTIME.archType:lower()
  local release = version.resolve_version(tool, requested_version, current_os, current_arch)
  local platform_build = release.platforms and release.platforms[1]
  if not platform_build then
    error("No platform build found for version " .. release.version)
  end

  local repo_url = platform.get_nixpkgs_repo_url()
  local repo_ref = repo_url:gsub("https://github.com/", "github:")
  return {
    version = release.version,
    flake_ref = string.format(
      "%s/%s#%s",
      repo_ref,
      platform_build.commit_hash,
      platform_build.attribute_path
    ),
  }
end

function M.install_single(tool, requested_version, install_path)
  local kind = M.classify_tool(tool, requested_version)

  if kind == "vscode" then
    local flake_ref = M.resolve_flake_ref(tool, requested_version)
    return install.from_flake(flake_ref, requested_version, install_path)
  end

  if kind == "jetbrains" then
    local flake_ref = M.resolve_flake_ref(tool, requested_version)
    local build_result = vsix.from_flake(flake_ref, "")
    local nix_store_path = vsix.choose_best_output(build_result.outputs, flake_ref)
    platform.verify_build(nix_store_path, flake_ref)
    jetbrains.install_plugin_from_store(nix_store_path, tool)
    return {
      version = build_result.version,
      store_path = nix_store_path,
      is_jetbrains = true,
    }
  end

  if kind == "neovim" then
    local flake_ref = M.resolve_flake_ref(tool, requested_version)
    local build_result = vsix.from_flake(flake_ref, requested_version or "")
    local nix_store_path = vsix.choose_best_output(build_result.outputs, flake_ref)
    platform.verify_build(nix_store_path, flake_ref)
    neovim.install_plugin_from_store(nix_store_path, tool)
    return {
      version = build_result.version,
      store_path = nix_store_path,
      is_neovim = true,
    }
  end

  if kind == "flake" then
    if flake.is_reference(tool) then
      return install.from_flake(tool, requested_version, install_path)
    end
    return install.from_flake(requested_version, "", install_path)
  end

  return install.from_nixhub(tool, requested_version, install_path)
end

return M
