# MS-S1 Max + ROG XG Mobile (2025) RTX 5090 on Omarchy Linux

Reproducible setup, automation scripts, and Hyprland display-switching tools for running an **ASUS ROG XG Mobile (2025) RTX 5090 Laptop GPU (`GC34X`, PCI ID `10de:2c18`)** over **Thunderbolt 5 (80 Gb/s)** on a **Minisforum MS-S1 Max** (AMD Strix Halo / Radeon 8060S + Intel JHL9580 Barlow Ridge TB5) running **Omarchy Linux** (Arch + Hyprland + Limine UKI).

Tested on **Omarchy 4.5** / `linux-omarchy 7.2.15-4` / NVIDIA Open `615.78.08` / CUDA `13.4`:
* **Thunderbolt 5 link:** 80 Gb/s bidirectional (PCIe 4.0 x4)
* **Measured CUDA pinned transfer bandwidth:** **5.80 GB/s H2D** / **6.16 GB/s D2H**
* **VRAM & ReBAR:** 24,463 MiB VRAM with **16 GB Resizable BAR**

---

## Hardware & Cabling Prerequisites

1. **Use a REAR 80Gbps USB4 v2 / TB5 port on the MS-S1 Max.** The two rear ports are backed by the Intel JHL9580 Barlow Ridge Thunderbolt 5 controller; the front ports are 40Gbps AMD USB4.
2. **Connect the ROG XG Mobile directly** to the MS-S1 Max rather than daisy-chaining behind another TB5 dock so the RTX 5090 gets its own dedicated 32 GB PCIe MMIO bridge window and full bandwidth.
3. **BIOS settings:** Ensure **Above 4G Decoding**, **Resizable BAR**, and **USB4 / Thunderbolt PCIe Tunneling** are enabled.

---

## Quick Install

```bash
git clone https://github.com/Jabbslad/ms-s1-max-rog-xg-mobile-omarchy.git
cd ms-s1-max-rog-xg-mobile-omarchy
./install.sh
```

Options:
* `./install.sh --no-cuda` — skip installing the Arch `cuda` toolkit package.
* `./install.sh --skip-packages` — deploy only the configs and scripts.
* `./install.sh --keep-idle-lock` — leave Omarchy's `idle.lock` timeout unchanged (by default `install.sh` sets `idle.lock = 0` in `~/.config/omarchy/shell.json` to prevent AMD `amdgpu` HDMI 2.1 DPMS wake black screens on monitors like the Dell U4320Q).

Then **reboot** with the ROG XG Mobile plugged into a rear TB5 port. If it wasn't connected during `./install.sh`, enroll it once over Thunderbolt:
```bash
boltctl list
boltctl enroll --policy auto <device-uuid>
```

Verify everything came up:
```bash
nvidia-smi
gpu-mode status
```

To cleanly revert all configuration changes:
```bash
./uninstall.sh
```

---

## Daily Usage

### 1. Check status
```bash
gpu-mode status
```

### 2. Default `igpu` mode (recommended for everyday work + CUDA + offloaded gaming)
Your desktop stays on the AMD Radeon 8060S (MS-S1 Max HDMI-1), while the RTX 5090 is ready for:
* **CUDA / AI / LLM workloads (`llama.cpp`, PyTorch, etc.):** automatically detect the RTX 5090 with no extra flags.
* **Games / 3D apps via PRIME render offload** (without restarting your desktop):
  ```bash
  egpu-run <command>
  # Steam Launch Option: egpu-run %command%
  ```

### 3. Direct-display `egpu` mode (maximum gaming FPS)
Switches Hyprland to render directly on the RTX 5090 over the ROG XG Mobile's display output:
```bash
# Switch immediately (restarts SDDM — closes open GUI windows — and flips monitor input via DDC/CI)
gpu-mode egpu --apply

# Switch back to AMD iGPU
gpu-mode igpu --apply

# Or toggle between the two
gpu-mode toggle --apply

# Queue a switch for your next reboot/logout without closing current windows
gpu-mode egpu
gpu-mode igpu
```

> **Monitor DDC/CI settings:** `gpu-mode` defaults to `DELL U4320Q` with `HDMI-1` (`0x11`) for the MS-S1 Max and `0x1b` (USB-C / DP) for the ROG XG Mobile. Override with environment variables if needed:
> `GPU_MODE_MONITOR`, `GPU_MODE_IGPU_INPUT`, `GPU_MODE_EGPU_INPUT`.
> Tip: turn **Input Source → Auto Select: Off** in your monitor's OSD so plugging a cable never hijacks your active input.

### 4. Hot-plugging caveats
* **Boot plugged in** or **boot unplugged → plug in once**: works automatically (udev triggers `rog-xg-mobile-rebar.service` on plug-in).
* **Repeated unplug/re-plug within the same boot**: once `nvidia` is loaded in kernel memory, a second plug-in tries to probe the 5090 before BAR1 is resized, causing `BAR1 is 0M`. Reboot between dock/undock cycles if you need to re-attach.
* **Before unplugging while running**: switch to `igpu` mode and close any apps using the 5090 (`nvidia-smi` should show no processes). Never pull the TB5 cable while Hyprland is driving the display on the 5090.

---

## Why Every File Exists (Root Causes Solved)

| File | Problem it solves |
| --- | --- |
| `system/etc/limine-entry-tool.d/egpu.conf` | **`pcie_port_pm=off`** prevents Strix Halo from suspending Barlow Ridge PCIe bridges into `D3hot` (which hides the 5090 and causes the XG Mobile's internal USB hub to reset every ~18s). **`pcie_aspm=off`** and **`thunderbolt.clx=0`** prevent PCIe ASPM L1 / TB5 high-speed lane low-power transitions from triggering `Xid 79: GPU has fallen off the bus` on idle/wake. **`amd_iommu=on iommu=pt`** puts the 5090 in `identity` passthrough mode (fixing `AMD-Vi: IO_PAGE_FAULT` / `kbusVerifyBar2_GB202: MMUTest BAR2 readback returned garbage 0xffffffff`) while keeping AMD-Vi active for the Strix Halo XDNA 2 NPU and sleep states. |
| `system/etc/modprobe.d/nvidia.conf` | Enables `nvidia_drm modeset=1`, disables NVIDIA Runtime D3 power gating (`NVreg_DynamicPowerManagement=0x00`) to prevent idle `Xid 79` disconnects over TB5, and prevents `udev` from probing `nvidia` before BAR1 is resized. |
| `system/usr/local/bin/rog-xg-mobile-init` | Minisforum's BIOS gives each rear TB5 port exactly **32.00 GB** of 64-bit prefetchable MMIO, while the RTX 5090 asks for **32 GB (BAR1) + 32 MB (BAR3) = 32.03 GB**—overflowing by 32 MB. This script verifies PCIe Extended Cap `0x0015` (Physical Resizable BAR) at `0x134`, steps BAR1 from 32 GB (`0x0f`) → **16 GB (`0x0e`)** via `setpci`, re-enumerates the host TB5 downstream port (`67:03.0` / `67:01.0`) so it reclaims its 32 GB window, and loads the `nvidia` open modules. |
| `system/etc/systemd/system/rog-xg-mobile-rebar.service` | Runs `rog-xg-mobile-init` on boot (after `bolt.service`, before `display-manager.service`) and can be re-triggered after boot (no `RemainAfterExit=yes`). |
| `system/etc/systemd/system/ollama.service.d/egpu.conf` | Orders `ollama.service` after `rog-xg-mobile-rebar.service` so Ollama never discovers 0 GPUs at boot, and enables Flash Attention + `q8_0` KV cache (`OLLAMA_CONTEXT_LENGTH=16384`) so 24–30B models stay 100% in VRAM without triggering TB5 UVM `Xid 32` / `0x60` errors. |
| `system/etc/udev/rules.d/91-rog-xg-mobile-hotplug.rules` | Automatically triggers `rog-xg-mobile-rebar.service` if the XG Mobile is plugged in after booting unplugged. |
| `system/etc/udev/rules.d/90-dri-gpu-symlinks.rules` | Creates stable, **colon-free** symlinks `/dev/dri/amd-igpu` and `/dev/dri/nvidia-egpu`. Hyprland/Aquamarine splits `AQ_DRM_DEVICES` on `:`, so `/dev/dri/by-path/pci-0000:...` paths crash Hyprland on login. |
| `user/config/hypr/gpu-mode.lua` | Sets `AQ_DRM_DEVICES` from `~/.config/hypr/gpu-mode.state`, automatically falls back to AMD iGPU if booted unplugged, and restores `LIBVA_DRIVER_NAME=radeonsi` / `__GLX_VENDOR_LIBRARY_NAME=mesa` in `igpu` mode (preventing Omarchy's `default/hypr/nvidia.lua` from breaking Chromium video playback when the 5090 has `boot_vga=1`). |
| `user/local/bin/gpu-mode` & `gpu-mode-apply-helper` | Switches modes safely using a standalone script via `systemd-run` (avoiding systemd `${var}` expansion in inline `bash -c` and never forcing DRM connectors `off`). Switches Dell U4320Q input over every matching I2C bus **after** SDDM starts outputting a live signal on the target GPU. |
| `user/local/bin/egpu-run` | PRIME render offload wrapper (`__NV_PRIME_RENDER_OFFLOAD=1`, `__VK_LAYER_NV_optimus=NVIDIA_only`, `__GLX_VENDOR_LIBRARY_NAME=nvidia`). |

---

## Recovery & Troubleshooting

* **Screen stays black after idle / DPMS-off over HDMI:** AMD Strix Halo `amdgpu` HDMI 2.1 FRL can fail to re-sync with monitors like the Dell U4320Q after DPMS-off. `./install.sh` sets `"idle": { "lock": 0 }` in `~/.config/omarchy/shell.json` (which keeps the screensaver while preventing automatic DPMS-off), or switch the MS-S1 Max connection to USB-C → DisplayPort.
* **BIOS keeps booting into Windows instead of Limine (dual-NVMe setup):** AMI's `FIXED BOOT ORDER` groups all NVMe drives under one `NVME:` slot and overrides `efibootmgr`. In BIOS go to **Setup → Boot**, scroll down past `Boot Option #4` into **`UEFI NVMe Drive BBS Priorities`**, set **Limine** as `Boot Option #1`, and Save & Exit (`systemctl reboot --firmware-setup` jumps straight to BIOS).
* **Screen stays black after switching modes:** No DRM connector is ever forced `off`, so simply press your monitor's input button to select HDMI-1 or the XG Mobile input.
* **Hyprland fails to start:** Drop to a TTY (`Ctrl + Alt + F3`), check `~/.cache/hyprland/hyprlandCrashReport*.txt`, or run `./uninstall.sh`.
* **Early boot issue:** At the **Limine** boot menu, select **Snapshots** to boot a pre-change Snapper snapshot, or press `e` on Omarchy to edit kernel parameters for a single boot.
* **Verify live initialization logs:**
  ```bash
  journalctl -b -u rog-xg-mobile-rebar.service
  journalctl -b -k | grep -iE 'nvidia|nvrm|AMD-Vi|96:00'
  ```

---

## Power Behavior & Potential Improvements

While idle, the RTX 5090 automatically drops to **`P8`** (**~9.4 W**, 180 MHz core, 405 MHz VRAM, PCIe Gen 1, ~48°C). True 0 W `D3cold` sleep is intentionally disabled (`NVreg_DynamicPowerManagement=0x00`, `nvidia-smi -pm 1`) because external TB5 eGPUs lack ACPI `_PR3` power-rail hooks on Linux and any `D3cold` power-cycle resets BAR1 back to 32 GB (causing `Xid 79` / `BAR1 is 0M` on wake).

### Potential future improvements
* **Per-link ASPM instead of global `pcie_aspm=off`:** Currently `pcie_aspm=off` disables PCIe ASPM across the entire MS-S1 Max (NVMe SSDs, Wi-Fi 7, dual 10GbE NICs). Removing global `pcie_aspm=off` from Limine and instead writing `0` to `/sys/bus/pci/devices/<dev>/link/l1_aspm` **only** on the Barlow Ridge TB5 + RTX 5090 links inside `rog-xg-mobile-init` would let the rest of the MS-S1 Max enter deeper idle/package C-states while keeping the eGPU link stable.
* **True 0 W when unused for long stretches:** Because hot-plugging brings the 5090 online automatically in ~3s without rebooting, keeping the XG Mobile unplugged (or on a switched/smart power strip) when not gaming or running local LLMs gives 0 W draw with minimal friction.
* **USB-C → DisplayPort for MS-S1 Max iGPU output:** Switching the MS-S1 Max's display connection from HDMI 2.1 to USB-C → DisplayPort avoids the AMD `amdgpu` HDMI 2.1 FRL DPMS wake issue on the Dell U4320Q, allowing Omarchy's automatic `idle.lock` / DPMS-off to be re-enabled safely.

