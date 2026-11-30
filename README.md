# postmarketOS on the Samsung Galaxy M12 — Build & Install Guide

A from-zero, step-by-step walkthrough for building and flashing a
working postmarketOS install on the Samsung Galaxy M12 (SM-M127F,
Exynos 850 / 3830), running from the phone's **internal storage** (no SD
card), using the device port developed in this repository and its
companion:

- **[pmaports fork](https://github.com/DanteAnnetta03/pmaports)**,
  branch `samsung-m12-main` (kernel config and patches, device package,
  install docs): the device port itself. See its
  `device/testing/device-samsung-m12/README.md` for *why* every change
  was made, current status, known issues, and the outstanding TODOs
  (Docker, audio, no DRM/GPU/Wayland). This guide only covers *how* to go
  from a clean machine to a booted phone. (The older `samsung-m12` branch
  is the original July 2024 port and is kept as a backup.)
- **`pmbootstrap`, official release 3.11.1 or newer.** The old
  [`heimdall-dtbo` fork](https://github.com/DanteAnnetta03/pmbootstrap)
  this guide used to depend on is **obsolete**: it is based on
  `3.0.0_alpha` and fails against current Alpine edge
  (`var/run: Is a directory`), and one of its workarounds (ignoring apk's
  `1 error`) hides real failures. The official release already supports
  everything needed.

This guide assumes no prior state — a clean Linux machine, a Galaxy
M12 and a USB cable. An SD card is **not** needed anymore.

## About the platform note below

This guide was written and verified on:

```
Ubuntu 24.04.4 LTS, kernel 6.17, x86_64
Python 3.12, git 2.54
```

**This is informational, not a requirement.** Nothing here is
Ubuntu-specific except the exact package manager invocation
(`apt install ...`) in the dependency list — swap that for your
distro's equivalent (`dnf`, `pacman`, `zypper`, etc.) and everything
else applies the same way. pmbootstrap itself runs its actual build
inside an Alpine Linux chroot regardless of your host distro, so the
host OS only needs to provide the tools listed below, nothing more.

## Dependencies

### Host build tools

- `git`
- `python3` (3.9+; developed against 3.12)
- `sudo` access (pmbootstrap needs to create chroots, loop devices,
  and mount/unmount filesystems)
- A C/C++ toolchain + `libusb-1.0-0-dev` (or your distro's equivalent) —
  only needed to build `heimdall` and `odin4` from source, see below
- `parted`, `util-linux` (`losetup`, etc.) — pulled in by most base
  installs already; pmbootstrap itself will fail loudly and tell you
  what's missing if not
- `lz4` and `simg2img` (`android-sdk-libsparse-utils` on Debian/Ubuntu):
  `m12-pack.sh` needs `lz4`, and `simg2img` turns the sparse rootfs back
  into a raw image for `dd` in step 8

Debian/Ubuntu:
```sh
sudo apt install git python3 python3-pip build-essential libusb-1.0-0-dev \
    parted util-linux lz4 android-sdk-libsparse-utils
```

### Phone-communication tools

- **`heimdall` >= 2.2.2, built from source.** Distro-packaged builds
  (e.g. `2.0.2` on Debian/Ubuntu 24.04) fail with libusb errors talking
  to this specific device — build your own:
  ```sh
  git clone https://git.sr.ht/~grimler/Heimdall
  cd Heimdall
  # follow the project's own build instructions (CMake-based)
  ```
  Only `heimdall print-pit` is needed here.
- **Odin4** — Samsung's Linux flashing tool, used to write
  `boot.img`/`dtbo.img`/`vbmeta.img` to the phone's internal
  partitions. The build from `main` needs `g++-14`; set up its udev
  rules so it can see the device in Download Mode without `sudo`.
- **`avbtool.py` from AOSP**
  ([`platform/external/avb`](https://android.googlesource.com/platform/external/avb)),
  run as `python3 avbtool.py`. `m12-pack.sh` uses it to build a
  `vbmeta.img` with verification disabled (the kernel isn't signed with
  Samsung's keys). **Do not use `pip install avbtool`**: the PyPI package
  is a different tool, and the output flag is `--output`, not `-o`. If
  the script can't find `avbtool`, point it at the file with
  `AVBTOOL="python3 /path/to/avbtool.py"`.

## Step 1 — Get pmbootstrap

```sh
git clone https://gitlab.postmarketos.org/postmarketOS/pmbootstrap.git
cd pmbootstrap
git checkout 3.11.1      # or a newer release tag
```

Run it from this checkout as `python3 pmbootstrap.py ...`. (Both
pmbootstrap and pmaports moved to `gitlab.postmarketos.org`; the old
GitLab.com copies were frozen in 2024.)

## Step 2 — Get the pmaports fork with the M12 device port

The M12 device port isn't in official pmaports. Clone the fork where
pmbootstrap looks for pmaports by default, *before* `pmbootstrap init`,
so it uses this checkout instead of cloning the official one:

```sh
mkdir -p ~/.local/var/pmbootstrap/cache_git
git clone -b samsung-m12-main https://github.com/DanteAnnetta03/pmaports.git \
    ~/.local/var/pmbootstrap/cache_git/pmaports
```

(Alternatively keep it anywhere and pass `--aports <path>` to every
pmbootstrap command.) Optionally add the official postmarketOS repo as a
second remote to pull in upstream fixes later:
```sh
cd ~/.local/var/pmbootstrap/cache_git/pmaports
git remote add upstream https://gitlab.postmarketos.org/postmarketOS/pmaports.git
```

## Step 3 — Initialize pmbootstrap

From the `pmbootstrap` directory:
```sh
python3 pmbootstrap.py init
```
Answer the prompts: vendor `samsung`, codename `m12`, channel
`testing`. For the user interface prompt pick **none/console**, or an
X11 UI that doesn't need GPU acceleration: `sxmo-de-dwm` is the
recommended touch UI. Do not pick anything that requires GPU
acceleration or Wayland — this device's kernel has no DRM driver (see
the pmaports README's "Status" section).

If `pmbootstrap init` complains about the pmaports checkout (branch
mismatch, dirty tree, etc.), that means it's not picking up the fork
from step 2 — double check the path and that channel `testing` exists
on the checked-out branch.

## Step 4 — Build and export

```sh
python3 pmbootstrap.py install
python3 pmbootstrap.py export ~/m12-export
```
This builds `linux-samsung-m12`, `device-samsung-m12` and every package
the device APKBUILD depends on (kernel compile + full rootfs, it takes a
while). `export` collects, in `~/m12-export`:

- `boot.img` — kernel + initramfs in Android boot image format
- `dtbo.img` — device tree overlay
- `samsung-m12.img` — the rootfs, as an **Android sparse image** (the
  device port sets `deviceinfo_flash_sparse="true"`)

## Step 5 — Check the partition sizes

```sh
heimdall print-pit
```
Partition sizes are given in sectors (× 512 bytes) and **vary by
firmware region/revision** — don't assume round numbers from someone
else's output. `boot.img` from step 4 must fit within the `BOOT`
partition (**44 MiB** on the author's unit; `m12-pack.sh` checks this
for you). If it doesn't, see the pmaports README's "Why the kernel
config was changed" section — this port already strips the camera/ISP
driver stack and the unused touch firmware and uses `lzma` initfs
compression to make it fit; anything you add may need further trimming.

## Step 6 — Package the images for Odin4

```sh
scripts/m12-pack.sh ~/m12-export ~/m12-out
```
This script:

- verifies `boot.img` fits `BOOT` and that the rootfs really is a sparse
  image,
- builds a `vbmeta.img` with AVB verification disabled (`--flags 2`),
- writes `m12-boot.tar.md5` (`boot.img`→`BOOT`, `dtbo.img`→`DTBO`,
  `vbmeta.img`→`VBMETA_SYSTEM`), and
- writes `m12-userdata.tar.md5`, the rootfs as an LZ4-compressed sparse
  image (**not usable on the current bootloader**, see step 8).

**Gotcha** (already handled by the script): the md5sum line inside a
`.tar.md5` must reference the short relative filename, not an absolute
path, or Odin4 fails to parse the file and rejects it.

## Step 7 — Flash boot/dtbo/vbmeta with Odin4

1. Put the phone in Download Mode (typically: power off, then hold
   Volume Down + Volume Up while connecting the USB cable, confirm
   with Volume Up).
2. Check the archive without writing anything, then flash it:
   ```sh
   odin4 --check-only -a ~/m12-out/m12-boot.tar.md5
   odin4 -a ~/m12-out/m12-boot.tar.md5
   ```
   This writes `boot.img → BOOT`, `dtbo.img → DTBO`,
   `vbmeta.img → VBMETA_SYSTEM`.

Do **not** pass `m12-userdata.tar.md5` to Odin4, see the next step.

## Step 8 — Write the rootfs to internal storage

### Why not Odin4

Writing `USERDATA` through Download Mode fails with `BOOTLOADER_FAIL`
**whatever the size**: the full rootfs (590 MB as LZ4), a 1 MiB image
and even a 49 KB image all fail the same way, while an 8 MiB `dtbo.img`
to `DTBO` flashes fine. So this is not the "large USB transfers are
unreliable" problem an earlier version of this guide claimed (the
sparse/LZ4 image is much smaller than the old 1.7 GB raw one and fails
identically): the bootloader itself refuses to write that partition, and
the cause is still unknown. Details and logs are in the pmaports README,
"Installing to internal storage".

### What works: dd over USB mass storage from the initramfs

The postmarketOS initramfs can expose a block device over USB, which
skips the Download Mode protocol entirely.

1. After step 7, boot the phone. With no root filesystem to find, the
   initramfs stops in its debug shell (you can also force it with
   `pmos.debug-shell` on the kernel cmdline).
2. Expose `USERDATA` to your PC, either from that shell
   ```sh
   setup_usb_storage_configfs /dev/mmcblk0p38
   ```
   or by booting with `pmos.usb-storage=/dev/mmcblk0p38` on the cmdline.
   `/dev/mmcblk0p38` is `USERDATA` on the author's unit; confirm yours
   with `blkid` / the PIT first.
3. On the PC the phone appears as a disk. Convert the sparse image to a
   raw one and write it:
   ```sh
   lsblk   # identify the phone's disk node — double check this!
   simg2img ~/m12-export/samsung-m12.img samsung-m12.raw.img
   sudo dd if=samsung-m12.raw.img of=/dev/sdX bs=4M status=progress
   sync
   ```
   **This overwrites the whole device you point it at.** Confirm the
   node with `lsblk` before running `dd`: an unrelated disk will be
   silently destroyed if you get this wrong.
4. Reboot. The initramfs finds the root filesystem by its `pmOS_root`
   label on the internal partition.

The raw image is only as big as the filesystem pmbootstrap built (~2 GB).
Growing it to fill the ~110 GB partition is a separate step after boot
(`resize2fs /dev/mmcblk0p38`); that part is not tested or automated yet.

## Step 9 — First boot

1. Power on.
2. If the device reboots within a few seconds of reaching userspace
   in a loop, the `watchdog` service isn't running. Recent Alpine ships
   busybox's `watchdog` init script, which needs `WATCHDOG_DEV` set;
   the device package does this in its post-install script. If you've
   customized the package, check `/etc/conf.d/watchdog` and `rc-status`
   once you get any shell access.
3. Log in (default postmarketOS on-device setup wizard / SSH, per
   however you configured `pmbootstrap init`).

### Quick sanity checklist

- Boots without rebooting in a loop.
- The screen is in its native **portrait** orientation (rotation was
  removed on purpose, so touch UIs work without remapping coordinates).
- **The touchscreen responds.** Check which panel the unit has with
  `cat /proc/cmdline | tr ' ' '\n' | grep lcdtype` and
  `dmesg | grep -i -E "nvt|ili|tsp"`. Only the ILITEK ILI7806S panel
  (`lcdtype=0xAA7250`) is confirmed; Novatek panels are untested.
- `nmcli device` shows `wlan0` as `disconnected`/`connected`, not
  `unmanaged`.
- `loadkeys`/`consolefont` services show as started (`rc-status`).

If any of these fail, check the pmaports README's "Known issues" and
"Why the device package was changed" sections first — most boot-time
problems with this port have already been diagnosed there.

## Known limitations

- **No audio**: probing the `samsung-abox` PCMs panics the kernel, so
  WirePlumber's ALSA monitor has to be disabled.
- **No camera** (driver stack removed so `boot.img` fits in `BOOT`).
- **No GPU / DRM / Wayland**; X11 through `xf86-video-fbdev` only.
- **Docker** cannot create containers yet.
- Running a current XFCE/GTK desktop on the 4.19 kernel needs workarounds
  that are **not packaged yet**: a `bwrap` shim and a `master-of-seat`
  udev rule for `fb0`. The pmaports README ("Kernel 4.19 vs. current
  userspace") has the details and the kernel backports that are already
  part of the device port.

## What this guide does not cover

Desktop environment setup (window manager, shell, wallpaper, etc.) is
not device-specific once the device boots reliably — any generic
postmarketOS/Alpine guide applies from here on.
