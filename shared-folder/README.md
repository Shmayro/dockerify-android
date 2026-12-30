# Shared folder: kernel modules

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
