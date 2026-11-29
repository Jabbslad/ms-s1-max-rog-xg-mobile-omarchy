#!/bin/bash
set -euo pipefail

SCRIPT_DIR=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)

INSTALL_CUDA=1
SKIP_PACKAGES=0
DISABLE_IDLE_LOCK=1

for arg in "$@"; do
  case "$arg" in
    --no-cuda)         INSTALL_CUDA=0 ;;
    --skip-packages)   SKIP_PACKAGES=1 ;;
    --keep-idle-lock)  DISABLE_IDLE_LOCK=0 ;;
    -h|--help)
      cat <<'EOF'
Usage: ./install.sh [--no-cuda] [--skip-packages] [--keep-idle-lock]

Installs NVIDIA open kernel modules, Limine kernel parameters, BAR1 resize
boot/hot-plug automation, colon-free DRM udev symlinks, and Hyprland GPU
mode switcher scripts for Minisforum MS-S1 Max + ASUS ROG XG Mobile (2025) RTX 5090
on Omarchy Linux.

Options:
  --no-cuda           Skip installing the Arch 'cuda' toolkit package
  --skip-packages     Skip package installation (only deploy configs & scripts)
  --keep-idle-lock    Leave Omarchy's idle.lock timeout unchanged in shell.json
EOF
      exit 0
      ;;
    *)
      echo "Unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

if [[ $EUID -eq 0 ]]; then
  echo "Run ./install.sh as your normal user (it uses sudo where needed)." >&2
  exit 1
fi

echo "==> Checking sudo access..."
sudo -v

if (( ! SKIP_PACKAGES )); then
  echo "==> Installing required packages..."
  PKGS=(nvidia-utils lib32-nvidia-utils libva-nvidia-driver pciutils bolt ddcutil)
  if pacman -Qq linux-omarchy >/dev/null 2>&1; then
    PKGS=(linux-omarchy-nvidia-open "${PKGS[@]}")
  else
    PKGS=(nvidia-open-dkms "${PKGS[@]}")
  fi
  if (( INSTALL_CUDA )); then
    PKGS+=(cuda)
  fi

  if command -v omarchy >/dev/null 2>&1; then
    omarchy pkg add "${PKGS[@]}"
  else
    sudo pacman -S --needed --noconfirm "${PKGS[@]}"
  fi
fi

echo "==> Installing system configs and BAR1 resize automation..."
sudo install -Dm0644 "$SCRIPT_DIR/system/etc/limine-entry-tool.d/egpu.conf" /etc/limine-entry-tool.d/egpu.conf
sudo install -Dm0644 "$SCRIPT_DIR/system/etc/modprobe.d/nvidia.conf" /etc/modprobe.d/nvidia.conf
sudo install -Dm0644 "$SCRIPT_DIR/system/etc/udev/rules.d/90-dri-gpu-symlinks.rules" /etc/udev/rules.d/90-dri-gpu-symlinks.rules
sudo install -Dm0644 "$SCRIPT_DIR/system/etc/udev/rules.d/91-rog-xg-mobile-hotplug.rules" /etc/udev/rules.d/91-rog-xg-mobile-hotplug.rules
sudo install -Dm0644 "$SCRIPT_DIR/system/etc/systemd/system/rog-xg-mobile-rebar.service" /etc/systemd/system/rog-xg-mobile-rebar.service
sudo install -Dm0644 "$SCRIPT_DIR/system/etc/systemd/system/ollama.service.d/egpu.conf" /etc/systemd/system/ollama.service.d/egpu.conf
sudo install -Dm0755 "$SCRIPT_DIR/system/usr/local/bin/rog-xg-mobile-init" /usr/local/bin/rog-xg-mobile-init

echo "==> Enabling systemd service and reloading udev..."
sudo systemctl daemon-reload
sudo systemctl enable rog-xg-mobile-rebar.service
sudo udevadm control --reload-rules
sudo udevadm trigger --subsystem-match=drm --action=add

echo "==> Updating Limine bootloader..."
if command -v limine-update >/dev/null 2>&1; then
  sudo limine-update
else
  echo "WARNING: 'limine-update' not found. Add these kernel parameters to your bootloader manually:"
  echo "  pcie_port_pm=off pcie_aspm=off thunderbolt.clx=0 amd_iommu=on iommu=pt"
fi

echo "==> Installing user scripts and Hyprland GPU mode config..."
install -Dm0755 "$SCRIPT_DIR/user/local/bin/egpu-run" "$HOME/.local/bin/egpu-run"
install -Dm0755 "$SCRIPT_DIR/user/local/bin/gpu-mode" "$HOME/.local/bin/gpu-mode"
install -Dm0755 "$SCRIPT_DIR/user/local/bin/gpu-mode-apply-helper" "$HOME/.local/bin/gpu-mode-apply-helper"
install -Dm0644 "$SCRIPT_DIR/user/config/hypr/gpu-mode.lua" "$HOME/.config/hypr/gpu-mode.lua"

if [[ ! -f "$HOME/.config/hypr/gpu-mode.state" ]]; then
  echo "igpu" > "$HOME/.config/hypr/gpu-mode.state"
fi

HYPR_LUA="$HOME/.config/hypr/hyprland.lua"
if [[ -f "$HYPR_LUA" ]]; then
  if ! grep -Fq 'require("hypr.gpu-mode")' "$HYPR_LUA"; then
    cp "$HYPR_LUA" "${HYPR_LUA}.bak.$(date +%s)"
    if grep -Fq 'require("hypr.autostart")' "$HYPR_LUA"; then
      sed -i '/require("hypr.autostart")/a require("hypr.gpu-mode")' "$HYPR_LUA"
    else
      printf '\nrequire("hypr.gpu-mode")\n' >> "$HYPR_LUA"
    fi
    echo "Added require(\"hypr.gpu-mode\") to $HYPR_LUA"
  fi
else
  echo "NOTE: $HYPR_LUA not found; add require(\"hypr.gpu-mode\") manually if using a custom Hyprland setup."
fi

if command -v hyprctl >/dev/null 2>&1 && [[ -n "${HYPRLAND_INSTANCE_SIGNATURE:-}" ]]; then
  echo "==> Validating Hyprland config..."
  hyprctl reload >/dev/null 2>&1 || true
  ERRORS=$(hyprctl configerrors 2>/dev/null || true)
  if [[ -n "$ERRORS" ]]; then
    echo "WARNING: hyprctl configerrors reported:"
    echo "$ERRORS"
  fi
fi

SHELL_JSON="$HOME/.config/omarchy/shell.json"
if (( DISABLE_IDLE_LOCK )) && [[ -f "$SHELL_JSON" ]] && command -v python3 >/dev/null 2>&1; then
  echo "==> Disabling idle.lock in $SHELL_JSON (prevents AMD HDMI DPMS wake black screen)..."
  cp "$SHELL_JSON" "${SHELL_JSON}.bak.$(date +%s)"
  python3 - "$SHELL_JSON" <<'PY'
import json, sys
path = sys.argv[1]
with open(path, "r", encoding="utf-8") as f:
    data = json.load(f)
data.setdefault("idle", {})["lock"] = 0
with open(path, "w", encoding="utf-8") as f:
    json.dump(data, f, indent=2)
    f.write("\n")
PY
fi

echo "==> Checking Thunderbolt enrollment for ASUS GC34X..."
if command -v boltctl >/dev/null 2>&1; then
  UUID=$(boltctl list 2>/dev/null | awk '
    /GC34X/ { found=1 }
    found && /uuid:/ { print $NF; exit }
  ' || true)
  if [[ -n "$UUID" ]]; then
    echo "Found ROG XG Mobile (GC34X) UUID=$UUID — enrolling with policy=auto..."
    boltctl enroll --policy auto "$UUID" || true
  else
    echo "ROG XG Mobile (GC34X) is not currently connected."
    echo "After rebooting with it plugged into a rear 80Gbps TB5 port, enroll it once with:"
    echo "  boltctl list"
    echo "  boltctl enroll --policy auto <uuid>"
  fi
fi

cat <<'EOF'

==> Installation complete!

Next steps:
  1. Plug the ROG XG Mobile into one of the MS-S1 Max's REAR 80Gbps USB4 v2 / TB5 ports.
  2. Reboot so the new kernel parameters (pcie_port_pm=off amd_iommu=on iommu=pt) take effect.
  3. After reboot, verify with:
       nvidia-smi
       gpu-mode status
EOF
