#!/usr/bin/env bash
set -euo pipefail

# Minimal clean Debian Bookworm (arm64) image for the Xiaomi Redmi 9A / 9C family
# (blossom / angelican / dandelion, MT6762 / MT6765).
#
# Included: Debian minbase, systemd-networkd, wpa_supplicant, OpenSSH, serial
# console, kernel repack (in CI), firmware, wmt-pyloader for Wi-Fi, rootfs
# resize on first boot.
# Not included: battery scripts, CPU/ZRAM tuning, UFW, Cockpit, Tailscale,
# Podman, earlyoom, custom sysctl, additional services or packages.

DEBIAN_SUITE="${DEBIAN_SUITE:-bookworm}"
MIRROR="${MIRROR:-http://deb.debian.org/debian}"
SECURITY_MIRROR="${SECURITY_MIRROR:-http://security.debian.org/debian-security}"
ARCH="arm64"
IMG_NAME="debian-blossom.img"
IMG_SIZE_MB="${IMG_SIZE_MB:-3072}"
MOUNT_DIR="/mnt/debian-blossom"
TARGET_HOSTNAME="${TARGET_HOSTNAME:-debian-blossom}"
ROOT_PASS="${ROOT_PASS:-debian}"
EXTRA_PACKAGES="${EXTRA_PACKAGES:-}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OVERLAY_DIR="${SCRIPT_DIR}/rootfs"

if [[ $EUID -ne 0 ]]; then
    echo "Error: run this script as root (sudo) for debootstrap and mount."
    exit 1
fi

required_cmds=(debootstrap mkfs.ext4)
if [[ "$(uname -m)" != "aarch64" ]]; then
    required_cmds+=(qemu-aarch64-static)
fi
for cmd in "${required_cmds[@]}"; do
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Error: missing required tool '$cmd'."
        exit 1
    fi
done
if [[ ! -d "$OVERLAY_DIR" ]]; then
    echo "Error: overlay directory not found: $OVERLAY_DIR"
    exit 1
fi

echo "[1/7] Creating empty image ${IMG_NAME} (${IMG_SIZE_MB} MB)..."
truncate -s "${IMG_SIZE_MB}M" "$IMG_NAME"
mkfs.ext4 -F -L rootfs "$IMG_NAME"

mkdir -p "$MOUNT_DIR"
mount -o loop "$IMG_NAME" "$MOUNT_DIR"

cleanup() {
    echo "Unmounting ${MOUNT_DIR}..."
    umount -lf "$MOUNT_DIR/dev/pts" 2>/dev/null || true
    umount -lf "$MOUNT_DIR/dev" 2>/dev/null || true
    umount -lf "$MOUNT_DIR/proc" 2>/dev/null || true
    umount -lf "$MOUNT_DIR/sys" 2>/dev/null || true
    umount -lf "$MOUNT_DIR" 2>/dev/null || true
}
trap cleanup EXIT

echo "[2/7] Running debootstrap --variant=minbase (${DEBIAN_SUITE} / ${ARCH})..."
if [[ "$(uname -m)" == "aarch64" ]]; then
    debootstrap --arch="$ARCH" --variant=minbase "$DEBIAN_SUITE" "$MOUNT_DIR" "$MIRROR"
else
    debootstrap --arch="$ARCH" --variant=minbase --foreign "$DEBIAN_SUITE" "$MOUNT_DIR" "$MIRROR"
    cp /usr/bin/qemu-aarch64-static "$MOUNT_DIR/usr/bin/"
    chroot "$MOUNT_DIR" /debootstrap/debootstrap --second-stage
fi

echo "[3/7] Installing Debian base packages..."
mount --bind /dev "$MOUNT_DIR/dev"
mount --bind /dev/pts "$MOUNT_DIR/dev/pts"
mount -t proc /proc "$MOUNT_DIR/proc"
mount -t sysfs /sys "$MOUNT_DIR/sys"

# Minimal image: skip docs/man/info and all locales except en and ru.
mkdir -p "$MOUNT_DIR/etc/dpkg/dpkg.cfg.d"
cat << 'EOF' > "$MOUNT_DIR/etc/dpkg/dpkg.cfg.d/01_nodoc"
path-exclude=/usr/share/doc/*
path-exclude=/usr/share/man/*
path-exclude=/usr/share/info/*
path-exclude=/usr/share/locale/*
path-include=/usr/share/locale/en*
path-include=/usr/share/locale/ru*
EOF

cat << EOF > "$MOUNT_DIR/etc/apt/sources.list"
deb ${MIRROR} ${DEBIAN_SUITE} main contrib non-free non-free-firmware
deb ${MIRROR} ${DEBIAN_SUITE}-updates main contrib non-free non-free-firmware
deb ${SECURITY_MIRROR} ${DEBIAN_SUITE}-security main contrib non-free non-free-firmware
EOF

echo "$TARGET_HOSTNAME" > "$MOUNT_DIR/etc/hostname"
cat << EOF > "$MOUNT_DIR/etc/hosts"
127.0.0.1 localhost
127.0.1.1 ${TARGET_HOSTNAME}
EOF

cat << 'EOF' > "$MOUNT_DIR/etc/fstab"
/dev/mmcblk0p41  /  ext4  errors=remount-ro  0  1
EOF

cp -L /etc/resolv.conf "$MOUNT_DIR/etc/resolv.conf"
printf '#!/bin/sh\nexit 101\n' > "$MOUNT_DIR/usr/sbin/policy-rc.d"
chmod +x "$MOUNT_DIR/usr/sbin/policy-rc.d"

chroot "$MOUNT_DIR" /bin/bash -c "
  set -e
  export DEBIAN_FRONTEND=noninteractive
  apt-get update
  apt-get install -y --no-install-recommends \
    systemd systemd-sysv systemd-resolved systemd-timesyncd dbus udev \
    openssh-server python3 e2fsprogs util-linux \
    wpasupplicant iw rfkill iproute2 iputils-ping wireless-regdb \
    ${EXTRA_PACKAGES}

  apt-get clean
  rm -rf /var/lib/apt/lists/* /var/cache/apt/* \
         /usr/share/doc/* /usr/share/man/* /usr/share/info/*
  find /usr/share/locale -mindepth 1 -maxdepth 1 ! -name 'en*' ! -name 'ru*' -exec rm -rf {} + 2>/dev/null || true

  echo 'root:${ROOT_PASS}' | chpasswd
"

echo "[4/7] Installing minimal overlay..."
cp -a "$OVERLAY_DIR/." "$MOUNT_DIR/"
chmod 755 "$MOUNT_DIR/usr/local/sbin/wifi-connect"

# Do not ship a shared SSH host key or machine-id in the image.
rm -f "$MOUNT_DIR"/etc/ssh/ssh_host_*
mkdir -p "$MOUNT_DIR/etc"
: > "$MOUNT_DIR/etc/machine-id"

echo "[5/7] Installing firmware, wmt-pyloader and optionally kernel modules..."
if [[ -d "${SCRIPT_DIR}/firmware" ]]; then
    mkdir -p "$MOUNT_DIR/lib/firmware"
    cp -a "${SCRIPT_DIR}/firmware/." "$MOUNT_DIR/lib/firmware/"
else
    echo "Warning: firmware/ not found, skipping."
fi

if [[ -d "${SCRIPT_DIR}/wmt-pyloader" ]]; then
    mkdir -p "$MOUNT_DIR/opt/wmt-pyloader" "$MOUNT_DIR/usr/local/sbin" "$MOUNT_DIR/etc/systemd/system"
    cp -a "${SCRIPT_DIR}/wmt-pyloader/." "$MOUNT_DIR/opt/wmt-pyloader/"

    cat << 'EOF' > "$MOUNT_DIR/usr/local/sbin/wmt-pyloader-start.sh"
#!/bin/sh
set -eu

rm -rf /vendor/firmware /system/etc/firmware
mkdir -p /vendor /system
ln -sT /lib/firmware /vendor/firmware
ln -sT /lib/firmware /system/etc/firmware

cd /opt/wmt-pyloader
/usr/bin/python3 src/wmt-pyloader.py &

i=0
while [ "$i" -lt 30 ]; do
  if ip link show wlan0 >/dev/null 2>&1; then
    exit 0
  fi
  sleep 0.5
  i=$((i + 1))
done

echo "Warning: wlan0 did not appear within timeout" >&2
exit 0
EOF
    chmod 755 "$MOUNT_DIR/usr/local/sbin/wmt-pyloader-start.sh"

    cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/wmt-pyloader.service"
[Unit]
Description=MediaTek WMT Pyloader (WiFi firmware loader)
DefaultDependencies=no
After=local-fs.target systemd-udevd.service
Before=network-pre.target wpa_supplicant@wlan0.service systemd-networkd.service
Wants=network-pre.target

[Service]
Type=forking
RemainAfterExit=yes
ExecStart=/usr/local/sbin/wmt-pyloader-start.sh

[Install]
WantedBy=multi-user.target
EOF
else
    echo "Warning: wmt-pyloader/ not found, skipping."
fi

if [[ -d "${SCRIPT_DIR}/modules" ]]; then
    mkdir -p "$MOUNT_DIR/lib/modules"
    cp -a "${SCRIPT_DIR}/modules/." "$MOUNT_DIR/lib/modules/"
fi

echo "[6/7] Configuring services..."
cat << 'EOF' > "$MOUNT_DIR/etc/systemd/system/resize-rootfs.service"
[Unit]
Description=Resize rootfs partition on first boot
After=local-fs.target
ConditionPathExists=!/etc/.rootfs-resized

[Service]
Type=oneshot
ExecStart=/bin/sh -c '/sbin/resize2fs /dev/mmcblk0p41 && touch /etc/.rootfs-resized'

[Install]
WantedBy=multi-user.target
EOF

ENABLE_UNITS="ssh-host-keys.service ssh systemd-networkd systemd-resolved systemd-timesyncd \
serial-getty@ttyGS0.service serial-getty@ttyS0.service resize-rootfs.service"
if [[ -f "$MOUNT_DIR/etc/systemd/system/wmt-pyloader.service" ]]; then
    ENABLE_UNITS="$ENABLE_UNITS wmt-pyloader.service"
fi

chroot "$MOUNT_DIR" /bin/bash -c "
  set -e
  systemctl enable $ENABLE_UNITS
  systemctl disable systemd-networkd-wait-online.service || true
  systemctl mask systemd-networkd-wait-online.service
"

rm -f "$MOUNT_DIR/usr/sbin/policy-rc.d"
rm -f "$MOUNT_DIR/usr/bin/qemu-aarch64-static"
rm -f "$MOUNT_DIR/etc/resolv.conf"
ln -sf /run/systemd/resolve/stub-resolv.conf "$MOUNT_DIR/etc/resolv.conf"

echo "[7/7] Done. Image: ${IMG_NAME}"
