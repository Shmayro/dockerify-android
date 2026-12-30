# Shared folder

How to use it is in the [main README](../README.md#-shared-folder).

## Good to know

- Everything is done on the server as the owner of the folder, so the folder can stay private (`chmod 700`). If the folder does not exist, Docker creates it as root: create it yourself first.
- For a read-only folder, use `./shared:/shared:ro`.
- Large files run at about 40 MB/s. Thousands of small files are slower than on the internal storage.
- Apps cannot be installed in it, and `chmod`, `chown` and symlinks do not work from Android.
- Do not open the same database in Android and on the server at once: file locks are not shared.
- If the folder is itself a network share, changes made by other machines reach the gallery only at the next start.
- To stop sharing, remove the volume line. `docker exec dockerify-android adb shell rmdir /data/media/0/Shared` removes the empty folder left in Android.

## Moving from an SD card

An SD card is a disk image with a fixed size that the server cannot read. The shared folder uses the free space of the server, and you see its files directly. With both configured, find the card's name and copy its files:

```bash
docker exec dockerify-android adb shell ls /storage
docker exec dockerify-android adb shell cp -rp /storage/1A2B-3C4D/. /sdcard/Shared/
```

Check the files in `./shared` before you remove the SD card.

## How it works

`diod`, a small 9p file server, runs in the container. Android mounts it with two kernel modules, and `shared-folder.sh` keeps the mount alive and tells Android about changes made on the server. While a folder is shared, Android's media provider gets a few extra SELinux rights; SELinux stays on.

Android 11 has no file system that can show a folder of the server, and the emulator has none to offer. Its kernel accepts modules, so the image brings two: `9pnet.ko` and `9p.ko`, the standard 9p network file system of Linux, switched off in Android's kernel.

| File | What it is |
| --- | --- |
| `modules/` | The two modules, with their checksums |
| `kernel/build.sh` | Builds them: exact kernel commit, compiler and options |
| `kernel/9p-android.patch` | Our changes to the kernel source, with the reasons |
| `kernel/config.gz` | The options of the running Android kernel (`/proc/config.gz`) |
| `kernel/LICENSE` | GPL-2.0, the licence of the modules, the patch and the kernel |

## Building them again

From the root of the repository (needs about 8 GB of disk):

```bash
docker run --rm --platform linux/amd64 -v "$PWD/shared-folder:/shared-folder" ubuntu:24.04 bash /shared-folder/kernel/build.sh
```

The script compares the result with `modules/SHA256SUMS`. `build.sh` names the exact Ubuntu image that was used.

## When the Android image changes

The modules are made for the kernel that `build.sh` names (compare with `adb shell uname -r`). Another kernel refuses them if one of the functions they use has changed. In that case, change `KERNEL_COMMIT` and `KERNEL_LOCALVERSION` in `build.sh`, replace `config.gz`, delete `modules/SHA256SUMS` and build. The compiler to use is in `adb shell cat /proc/version`.

## Licences

The source of the modules is the kernel commit named in `kernel/build.sh` plus the patch (GPL-2.0). The image also contains `diod` (GPL-2.0, from Ubuntu) and `magiskpolicy` (GPL-3.0, from [Magisk](https://github.com/topjohnwu/Magisk)).
