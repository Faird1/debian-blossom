# debian-blossom

Minimal, **clean Debian Bookworm (`arm64`)** image builder for the Xiaomi Redmi 9A / 9C family (`blossom`, `angelican`, `angelica`, `angelicain`, `dandelion`, `cattail`; MT6762 / MT6765).

This repository contains only the base system and minimal hardware plumbing for booting and networking:
- Debian `minbase` (documentation excluded; `en`/`ru` locales kept);
- kernel from [Faird1/kernel_xiaomi_blossom_linux](https://github.com/Faird1/kernel_xiaomi_blossom_linux) (`boot.img` repacked with `systemd` init);
- `firmware` and `wmt-pyloader` from Alpican 4.1 (Wi-Fi);
- `systemd-networkd`, `wpa_supplicant`, `iw`, `rfkill`, `wireless-regdb`;
- `openssh-server`;
- serial consoles `ttyGS0` (USB) and `ttyS0`;
- `wifi-connect` — a small helper to connect to Wi-Fi (does not store the password in plaintext);
- automatic root partition expansion on first boot (`resize-rootfs.service`);
- unique SSH host keys generated on first boot (`ssh-host-keys.service`), with no baked-in `machine-id`.

This repository is intentionally minimal: only the base Debian system and essential hardware support for boot and networking. Extra services and packages (battery scripts, ZRAM/sysctl tuning, UFW, Cockpit, Tailscale, Podman, earlyoom, etc.) are not included.

The kernel and image have not been booted on real hardware after this build — verification is limited to CI builds, `debugfs` validation, and checksums. Flashing wipes `userdata`; back up your partitions beforehand and keep `mtkclient` / SP Flash Tool on hand.

---

## Installation

1. Download `debian-blossom-bookworm-arm64-*.tar.gz` and `SHA256SUMS.txt` from [Releases](https://github.com/Faird1/debian-blossom/releases).
2. Install `fastboot` (`sudo apt install -y android-sdk-platform-tools`), verify with `sha256sum -c SHA256SUMS.txt`, extract the archive, and `cd` into `debian-blossom/`.
3. Boot the phone into **Fastboot** (**Volume Down + Power**), connect it over USB, and run:
   ```sh
   ./install.sh --i-understand-risk-of-brick
   ```
   The script verifies `SHA256SUMS` and `fastboot getvar product` (supported products: `blossom angelican angelica angelicain dandelion cattail`), prompts for LK bootloader and boot logo options, flashes `vbmeta`, `userdata`, `boot` (and optionally `lk`/`logo`), and enables auto-boot on charger power.

## First login

1. Connect over USB via the serial console:
   ```sh
   sudo screen /dev/ttyACM0 115200
   ```
   Username: `root`, password: `debian` — **change it immediately** with `passwd`.
2. SSH uses the standard Debian configuration by default (`PermitRootLogin prohibit-password` — key-based root login only). Add your public key from the serial console:
   ```sh
   mkdir -p /root/.ssh && chmod 700 /root/.ssh
   echo "ssh-ed25519 AAAA... you@host" >> /root/.ssh/authorized_keys
   chmod 600 /root/.ssh/authorized_keys
   ```
3. Wi-Fi:
   ```sh
   wifi-connect "SSID" "PASSWORD" US
   ```
   The third argument (two-letter ISO country code, e.g. `US`) is optional. After connecting, `ip -4 addr show wlan0` will show the assigned IP address.

## Building

Locally (requires `debootstrap`, `qemu-user-static` on x86_64, `e2fsprogs`, and `python3` for `make-logo.py`/`repack-boot.py`):

```sh
sudo IMG_SIZE_MB=3072 ./build-rootfs.sh
```

Environment variables: `DEBIAN_SUITE` (default: `bookworm`), `TARGET_HOSTNAME`, `ROOT_PASS`, `EXTRA_PACKAGES`.

CI (GitHub Actions) builds the image on every push/PR; releases are published only from `main`. The workflow downloads a pinned Alpican 4.1 archive (SHA-256 verified) and a pinned kernel release (`KERNEL_PINNED_TAG` in the workflow, overridable via `kernel_tag` on manual dispatch; kernel `SHA256SUMS` verified), repacks `boot.img`, validates key files inside the rootfs via `debugfs`, builds `logo_debian.bin`, and packages the archive with `SHA256SUMS` and `BUILD-INFO.txt`.
