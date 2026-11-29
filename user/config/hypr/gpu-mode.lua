-- Session GPU display mode switcher (managed by ~/.local/bin/gpu-mode).
-- Reads "igpu" (default) or "egpu" from ~/.config/hypr/gpu-mode.state.
-- Always falls back to the AMD iGPU if the RTX 5090 eGPU is not connected.

local state_file = (os.getenv("HOME") or "") .. "/.config/hypr/gpu-mode.state"
local mode = "igpu"

local f = io.open(state_file, "r")
if f then
  local content = (f:read("*l") or ""):gsub("%s+", "")
  f:close()
  if content == "egpu" or content == "igpu" then
    mode = content
  end
end

local has_igpu = o.shell_succeeds("test -e /dev/dri/amd-igpu")
local has_egpu = o.shell_succeeds("test -e /dev/dri/nvidia-egpu")

if mode == "egpu" and has_egpu then
  hl.env("AQ_DRM_DEVICES", "/dev/dri/nvidia-egpu")
  hl.env("NVD_BACKEND", "direct")
  hl.env("LIBVA_DRIVER_NAME", "nvidia")
  hl.env("__GLX_VENDOR_LIBRARY_NAME", "nvidia")
elseif has_igpu then
  hl.env("AQ_DRM_DEVICES", "/dev/dri/amd-igpu")
  -- Override default/hypr/nvidia.lua when the eGPU is present (boot_vga=1)
  -- but the desktop display is driven by the AMD Radeon 8060S.
  hl.env("LIBVA_DRIVER_NAME", "radeonsi")
  hl.env("__GLX_VENDOR_LIBRARY_NAME", "mesa")
end
