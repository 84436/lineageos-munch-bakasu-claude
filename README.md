# xiaomi-munch kernel: LineageOS 23.2 + BakaSU (manual hooks)

Stock LineageOS kernel for POCO F4 / Redmi K40S (`munch`), unchanged except for BakaSU integrated with manual hooks.

## Latest build

`builds/lineage-23.2-20261221-bakasu-v1.0.0-5a0e8dd6/BUILD-INFO.txt`: sources, versions and sha256 of the
`Image` and `boot-lineage-23.2-20261221-munch-bakasu-v1.0.0-5a0e8dd6.img` built on 2026-12-22 (the images are not stored here).

```sh
fastboot flash boot boot-lineage-23.2-20261221-munch-bakasu-v1.0.0-5a0e8dd6.img
```
Undo: flash the stock `boot.img` from the URL in `BUILD-INFO.txt`. Recovery lives in `vendor_boot` and is not touched.
Manager: the arm64 APK (not `-wear`) from the BakaSU v1.0.0 release: https://github.com/Baka-SU/BakaSU/releases/tag/v1.0.0.
The manager's UAPI version must equal the kernel's (7), or it runs in limited mode ("Manager update required").
Older managers, including the nightly used with the v4.2.0-rc3 builds (UAPI 6), run in limited mode on this kernel.

## Rebuild after a LineageOS update

Each update replaces `boot`, so rebuild for every new build.

```sh
./build.sh                         # newest LineageOS build
./build.sh 20261221                # a given LineageOS build date
BAKASU_REF=main ./build.sh         # another BakaSU tag, branch or commit (default: v1.0.0)
./build.sh --config                # download, patch, configure and check, without compiling
./build.sh --fetch                 # download only
```
Needs Linux x86_64, about 15 GB free and 16 GB RAM. `setup.sh` (Ubuntu, as root) installs the packages and
downloads everything to `/opt/munch`, about 2.5 minutes. The compile took about 10 minutes on 4 cores with the original script.

Downloads and the kernel tree go to `/opt/munch` if it exists, else `./work` (override with `WORK=`).
They are kept between runs, so later builds download and compile only what changed.

`build.sh` is a rewrite (2026-12-24) of a script that was lost when this repo was split off. All steps except the
compile itself were checked: with the published 20261221 `Image` it reproduces the published boot image bit for bit.

1. Reads the build from download.lineageos.org, downloads its `boot.img` (sha256 checked) and `build-manifest.xml`.
2. Takes the kernel, AOSP clang and mkbootimg revisions from the manifest.
3. Reads the version string and clang version from the stock kernel, downloads that exact AOSP clang.
4. Checks out the kernel at that commit, adds BakaSU, applies `patches/bakasu-manual-hooks-4.19.patch`.
5. Adds `configs/ksu.config`, pins `.scmversion`, and stops if the kernel release or the config (outside KSU options) differs from stock.
6. Builds `Image`, checks the version string and that every hook is called, repacks the stock `boot.img`.
7. Writes everything to `out/lineage-<ver>-<date>-bakasu-<bakasu version>/`.

Then copy `BUILD-INFO.txt` to `builds/<same name>/`, update "Latest build" above, and commit.

## If build.sh stops

| Message | Fix |
|---|---|
| hook patch no longer applies | LineageOS changed a hooked file. Redo the hooks by hand (https://bakasu.org/guide/manual-integrate.html), then save them with the `git diff` command it prints. |
| `You lost <hook> hook` / `<x> is incompatible hook` | BakaSU changed its hook rules. Check https://bakasu.org/guide/manual-integrate.html and update the patch. |
| config differs from the stock kernel | A device config fragment changed. Check the list in the device repos' `BoardConfig*.mk` (`TARGET_KERNEL_CONFIG`) and update `FRAGMENTS` in `build.sh`. |
| kernel release differs from stock | The version string scheme changed. Compare with the stock kernel's `Linux version` string. |

## Files
- `build.sh`: the rebuild script.
- `setup.sh`: prepares a fresh machine; the cloud environment runs it before a session starts.
- `patches/bakasu-manual-hooks-4.19.patch`: the manual hooks (`fs/exec.c`, `fs/open.c`, `fs/stat.c`, `kernel/reboot.c`).
- `configs/ksu.config`: config fragment that enables BakaSU with manual hooks.
- `builds/`: build records (`BUILD-INFO.txt`).
