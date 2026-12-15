# debian-blossom

Минимальный **чистый Debian Bookworm (`arm64`)** для Xiaomi Redmi 9A / 9C family (`blossom`, `angelican`, `angelica`, `angelicain`, `dandelion`, `cattail`; MT6762 / MT6765).

Репозиторий содержит только базовую систему и минимальную аппаратную обвязку для загрузки и сети:
- Debian `minbase` (без документации, локали только `en`/`ru`);
- ядро из [Faird1/kernel_xiaomi_blossom_linux](https://github.com/Faird1/kernel_xiaomi_blossom_linux) (перепаковка `boot.img` с systemd-init);
- `firmware` и `wmt-pyloader` из Alpican 4.1 (Wi-Fi);
- `systemd-networkd`, `wpa_supplicant`, `iw`, `rfkill`, `wireless-regdb`;
- `openssh-server`;
- последовательные консоли `ttyGS0` (USB) и `ttyS0`;
- `wifi-connect` — маленький помощник для подключения к Wi-Fi (не хранит пароль открытым текстом);
- авто-расширение корневого раздела при первом запуске (`resize-rootfs.service`);
- уникальные SSH host-ключи генерируются при первом запуске (`ssh-host-keys.service`), `machine-id` не зашит в образ.

Чего здесь **нет** (это личные доработки, они лежат в приватном `Faird1/debiani`):
- charge-limit / battery-guard / cpu-freq-policy / battery CLI;
- ZRAM, earlyoom, sysctl-тюнинга и hardening;
- UFW, Cockpit, Tailscale, Podman, unattended-upgrades;
- дополнительных пакетов и сервисов.

Ядро и образ не запускались на реальном устройстве после этой сборки — проверка ограничена CI-сборкой, `debugfs`-валидацией и контрольными суммами. Прошивка стирает `userdata`; перед ней сделай бэкап разделов и держи под рукой `mtkclient` / SP Flash Tool.

---

## Установка

1. Скачай архив `debian-blossom-bookworm-arm64-*.tar.gz` и `SHA256SUMS.txt` из [Releases](https://github.com/Faird1/debian-blossom/releases).
2. Установи `fastboot` (`sudo apt install -y android-sdk-platform-tools`), проверь `sha256sum -c SHA256SUMS.txt`, распакуй архив и перейди в `debian-blossom/`.
3. Переведи телефон в **Fastboot** (**Громкость Вниз + Питание**), подключи по USB и запусти:
   ```sh
   ./install.sh --i-understand-risk-of-brick
   ```
   Скрипт проверит `SHA256SUMS` файлов и `fastboot getvar product` (допустимые продукты: `blossom angelican angelica angelicain dandelion cattail`), предложит выбор LK и логотипа, прошьёт `vbmeta`, `userdata`, `boot`, при необходимости `lk`/`logo` и включит автозапуск от розетки.

## Первый вход

1. Подключись по USB-кабелю через последовательную консоль:
   ```sh
   sudo screen /dev/ttyACM0 115200
   ```
   Логин: `root`, пароль: `debian` — **смени сразу**: `passwd`.
2. SSH по умолчанию использует стандартный конфиг Debian (`PermitRootLogin prohibit-password` — вход root только по ключу). Добавь ключ из консоли:
   ```sh
   mkdir -p /root/.ssh && chmod 700 /root/.ssh
   echo "ssh-ed25519 AAAA... you@host" >> /root/.ssh/authorized_keys
   chmod 600 /root/.ssh/authorized_keys
   ```
3. Wi-Fi:
   ```sh
   wifi-connect "ИМЯ_СЕТИ" "ПАРОЛЬ" NO
   ```
   Третий аргумент (код страны) необязателен. После этого `ip -4 addr show wlan0` покажет адрес.

## Сборка

Локально (нужны `debootstrap`, `qemu-user-static` на x86_64, `e2fsprogs`, `python3` — для `make-logo.py`/`repack-boot.py`):

```sh
sudo IMG_SIZE_MB=3072 ./build-rootfs.sh
```

Переменные: `DEBIAN_SUITE` (по умолчанию `bookworm`), `TARGET_HOSTNAME`, `ROOT_PASS`, `EXTRA_PACKAGES`.

CI (GitHub Actions) собирает образ на каждый push/PR; релиз публикуется только из `main`. Workflow скачивает закреплённый Alpican 4.1 (SHA-256 проверяется), закреплённый релиз ядра (`KERNEL_PINNED_TAG` в workflow, можно переопределить через `kernel_tag` при ручном запуске; `SHA256SUMS` ядра проверяется), перепаковывает `boot.img`, проверяет ключевые файлы в образе через `debugfs`, собирает `logo_debian.bin` и упаковывает архив с `SHA256SUMS` и `BUILD-INFO.txt`.
