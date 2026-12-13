# OpenRGB / GPU RGB on `arch-tower`

Notes on getting Gigabyte Radeon RX 9070 Gaming OC RGB working under
Linux via OpenRGB.

**Status (2026-12-13): works.** Stock Arch `openrgb` 1.1 detects and
controls the GPU. No `openrgb-git`, no patches.

## Hardware

- Host: `arch-tower` (Arch, kernel 7.3.8-arch1-1)
- Motherboard: MSI MAG B850 TOMAHAWK MAX WIFI (MS-7E62)
- GPU: **Gigabyte Radeon RX 9070 GAMING OC** (Navi 48)
  - PCI IDs: vendor `1002` / device `7550` / subsys `1458:2425`
- RAM: 2× DDR5 modules (RGB)

## Setup

`ansible/playbook/install-openrgb.yml` installs `openrgb` + `i2c-tools`.
That is the whole setup. Nothing custom in `/etc`.

The package brings what is needed:

- `/usr/lib/modules-load.d/openrgb.conf` — loads `i2c-dev` (userspace
  SMBus) at boot. The GPU's own I2C buses surface through `i2c-dev`, so
  no GPU-specific module needed.
- `/usr/lib/udev/rules.d/60-openrgb.rules` — `TAG+="uaccess"` on
  `i2c-*` so the seat user can talk SMBus without `sudo` or `i2c`
  group membership.
- `i2c-piix4` (AMD chipset SMBus) is autoloaded by the kernel through
  its PCI alias for the chipset (`1022:790B`).

This repo used to carry its own copies of both files under
`linux/etc/`. Removed 2026-12-13: they duplicated the package, and the
modules file had the same name as the package's, so it masked it.
Checked after a reboot without them: both modules loaded, `buro` has
`rw` ACL on `/dev/i2c-10`, GPU and motherboard both listed.

What this gets you on `arch-tower`:

- 20 I2C buses exposed (chipset SMBus + AMDGPU SMU/DM/AUX/OEM buses
  for both the discrete RX 9070 and the Ryzen iGPU).
- Non-root R/W on `/dev/i2c-*` via `uaccess` ACL.
- OpenRGB devices:
  - **Gigabyte Radeon RX 9070 GAMING OC** ✅ (since `openrgb` 1.1)
  - **MSI Mystic Light** (motherboard, USB HID) ✅

## GPU: what OpenRGB 1.1 reports

```
0: Gigabyte Radeon RX 9070 GAMING OC
  Type:           GPU
  Description:    Gigabyte RGB Fusion 2 Blackwell GPU Device
  Location:       I2C: AMDGPU DM i2c OEM bus (/dev/i2c-10), address 0x75
  Modes: [Static] Direct Pulse Flash 'Double Flash' 'Color Cycle' Wave Gradient 'Color Shift' Dazzle
  Zones: 'Right fan' 'Left fan' 'Center fan' Side
```

Verified: `openrgb -d 0 -m static -c FF0000` turns the card red.

The colour survives a reboot: set to red, rebooted on 2026-12-13, still
red afterwards (checked by eye). So no profile or login hook is needed.
A full power-off (PSU off) was not tried.

Open point:

- DDR5 RGB: the RAM is not in the 1.1 device list. Seen twice now,
  before and after the 2026-12-13 reboot: only the GPU and the
  motherboard are listed. (It did appear as SPD slots under the old
  git build.) Not looked into.

Quick check after a reboot or a package update:

```bash
lsmod | grep -E '^i2c_(dev|piix4)'
getfacl /dev/i2c-10 | grep buro
openrgb -ld
```

Expect both `i2c_dev` and `i2c_piix4`, a `user:buro:rw-` line, and the
GPU in the device list.

## History: why it didn't work before

Kept so nobody repeats the dead ends.

1. **`openrgb` 1.0rc2 (Arch stable, 2026-05-29)** — no driver for
   Navi 48 at all.
2. **`openrgb-git` v0.9.1953 / v0.9.1963 (2026-05-29 → 06-08)** — had
   the "Gigabyte RGB Fusion2 GPU" driver, which probes address `0x73`
   on `/dev/i2c-10`:
   ```
   [Gigabyte RGB Fusion2 GPU] at address 0x73 invalid.
     Expected 0xAB [0x*] but received: 0x00 0x00 0x00 0x00
   ```
   Nothing answers at `0x73` on this card. Removed on 2026-06-08.
3. **Manual poking** — `i2cdetect -y 10` shows exactly one address on
   the OEM bus: `0x75`. Hand-written Fusion 2 packets (and Fusion v1
   single-byte sequences) sent to `0x75` were ACKed but had no visible
   effect; reads returned `Input/output error`.

The conclusion at the time was that `0x75` was the AMDGPU's own SMBus
endpoint and the LEDs were driven over a non-I2C path. **That was
wrong.** `0x75` *is* the RGB controller; it just speaks a different
protocol from classic Fusion 2. OpenRGB 1.1 ships a separate
"RGB Fusion 2 Blackwell GPU" driver that targets `0x75` with the right
protocol. The 1.1 log still shows the old `0x73` probe failing first,
then the second detector registering the card — that is expected.

Lesson: the right address answering but ignoring writes means "wrong
protocol", not "wrong device".

## Useful commands

```bash
# list devices (short / detailed)
openrgb -l
openrgb -ld

# set the GPU to a static colour
openrgb -d 0 -m static -c FF0000

# one zone only (0=Right fan, 1=Left fan, 2=Center fan, 3=Side)
openrgb -d 0 -z 3 -m static -c 00AAFF

# verbose detection (kill any running instance first)
pkill -x openrgb; sleep 1
openrgb --list-devices -vv --loglevel 6 2>&1 | less

# list i2c buses / scan the GPU OEM bus
i2cdetect -l
i2cdetect -y 10                 # default mode: quick + read-byte
i2cdetect -y -q 10              # quick only (safer for unknown chips)

# bus capabilities (what protocols the adapter supports)
i2cdetect -F 10
```

## Appendix: classic Fusion 2 GPU protocol (NOT used by this card)

Decoded from OpenRGB source during the earlier attempt. This is the
`0x73` protocol for older Gigabyte cards; the RX 9070 GAMING OC uses
the Blackwell variant at `0x75` instead. Reference only. All packets
are 8-byte I2C block writes.

| Cmd  | Purpose             | Payload (bytes 1..7)                                          |
|------|---------------------|---------------------------------------------------------------|
| 0x88 | Set zone mode       | `mode, speed, brightness, mystery, zone+1, 0, 0`              |
| 0x40 | Set zone color      | `R, G, B, zone+1, 0, 0, 0` (zones 3, 4)                       |
| 0xB0 | Set Left+Mid color  | `mode, R0, G0, B0, R1, G1, B1` (zones 0, 1)                   |
| 0xB1 | Set Right color     | `mode, R, G, B, 0, 0, 0` (zone 2)                             |
| 0xAA | SaveConfig → NVRAM  | all zeros                                                     |

Modes: `01`=static, `02`=breathing, `03`=cycle, `04`=flash,
`05`=gradient, `06`=shift, `07`=wave, `08`=dual-flash, `0B`=tricolor.
Speed: `0x00` slow → `0x05` fast. Brightness: `0x00`–`0x63`.
