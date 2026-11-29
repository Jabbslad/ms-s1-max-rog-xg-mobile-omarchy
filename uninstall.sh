#!/bin/bash
set -euo pipefail

if [[ $EUID -eq 0 ]]; then
  echo "Run ./uninstall.sh as your normal user (it uses sudo where needed)." >&2
  exit 1
fi

echo "==> Checking sudo access..."
sudo -v

echo "==> Disabling and removing systemd service, udev rules, modprobe, and Limine drop-in..."
sudo systemctl disable rog-xg-mobile-rebar.service 2>/dev/null || true
sudo rm -f \
  /etc/systemd/system/rog-xg-mobile-rebar.service \
  /etc/systemd/system/ollama.service.d/egpu.conf \
  /etc/udev/rules.d/90-dri-gpu-symlinks.rules \
  /etc/udev/rules.d/91-rog-xg-mobile-hotplug.rules \
  /etc/modprobe.d/nvidia.conf \
  /etc/limine-entry-tool.d/egpu.conf \
  /usr/local/bin/rog-xg-mobile-init

sudo systemctl daemon-reload
sudo udevadm control --reload-rules

if command -v limine-update >/dev/null 2>&1; then
  echo "==> Rebuilding Limine bootloader..."
  sudo limine-update
fi

echo "==> Removing user scripts and Hyprland GPU mode config..."
rm -f \
  "$HOME/.local/bin/egpu-run" \
  "$HOME/.local/bin/gpu-mode" \
  "$HOME/.local/bin/gpu-mode-apply-helper" \
  "$HOME/.config/hypr/gpu-mode.lua" \
  "$HOME/.config/hypr/gpu-mode.state"

HYPR_LUA="$HOME/.config/hypr/hyprland.lua"
if [[ -f "$HYPR_LUA" ]] && grep -Fq 'require("hypr.gpu-mode")' "$HYPR_LUA"; then
  cp "$HYPR_LUA" "${HYPR_LUA}.bak.$(date +%s)"
  sed -i '/require("hypr\.gpu-mode")/d' "$HYPR_LUA"
  echo "Removed require(\"hypr.gpu-mode\") from $HYPR_LUA"
fi

echo "==> Uninstall complete. Reboot to return to stock boot parameters."
echo "    (NVIDIA packages were left installed; remove them manually with pacman if desired.)"
