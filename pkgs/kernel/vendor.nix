# args of buildLinux:
#   https://github.com/NixOS/nixpkgs/blob/nixos-unstable/pkgs/os-specific/linux/kernel/generic.nix
# Note that this method will use the deconfig in source tree,
# commbined the common configuration defined in pkgs/os-specific/linux/kernel/common-config.nix, which is suitable for a NixOS system.
# but it't not suitable for embedded systems, so we comment it out.
# ================================================================
# If you already have a generated configuration file, you can build a kernel that uses it with pkgs.linuxManualConfig
# The difference between deconfig and the generated configuration file is that the generated configuration file is more complete,
#
{
  lib,
  fetchFromGitHub,
  linuxManualConfig,
  ubootTools,
  ...
}: let
  modDirVersion = "6.12.123";

  # Backports of mainline CVE fixes no 6.12.y release carries yet, one per
  # file, each naming its CVE in the commit message. Drop a file once a stable
  # merge brings the fix.
  cvePatches = lib.pipe (builtins.readDir ./cve) [
    (lib.filterAttrs (name: type: type == "regular" && lib.hasSuffix ".patch" name))
    builtins.attrNames
    (map (name: {
      name = lib.removeSuffix ".patch" name;
      patch = ./cve + "/${name}";
    }))
  ];
in
  (linuxManualConfig {
    inherit modDirVersion;
    version = "${modDirVersion}-armbian";
    extraMeta.branch = "rk-6.12-rkr1.1-stable";

    # Armbian's rk-6.12-rkr1.1 with linux-stable merged on top: the branch
    # rk-6.12-rkr1.1-stable of our fork, whose merge commit records every
    # conflict resolution. Armbian stopped the branch at 6.12.81.
    src = fetchFromGitHub {
      owner = "LukeChannings";
      repo = "linux-rockchip";
      rev = "efd80d17c94d73ebef8f9914e914254e9b2ffaa1";
      hash = "sha256-I9GyhDw3YiZ5DjAgEzSRdlizWBxAt5lrnkv/7ynNxTY=";
    };

    # Newer uapi headers (as glibc ships them) type arm64's struct
    # fpsimd_context with __u128, which tools/include/linux/types.h shadows
    # without defining, so tools/bpf/resolve_btfids fails to build. Still the
    # case on 6.12.
    #
    # The libbpf C23 patch (kernelPatches.libbpf_C23_compat) this used to carry
    # is gone: 6.12's libbpf already takes strchr()'s result as a const char *.
    kernelPatches =
      [
        {
          name = "tools-u128";
          patch = ./tools-u128.patch;
        }
      ]
      ++ cvePatches;

    # Steps to regenerate the kernel config file
    #  1. Seed from Armbian's migration of the Rockchip BSP config to this branch (their `vendor-next` family):
    #     https://github.com/armbian/build/blob/main/config/kernel/linux-rk35xx-vendor-next.config
    #  2. Re-apply our own deltas on top: CONFIG_DEBUG_INFO_BTF=y, CONFIG_EROFS_FS=y (system.etc.overlay),
    #     CONFIG_KSM=y (microvm.nix), CONFIG_TCG_TIS_SPI=m (SPI TPM on the Compute Blade), the AIC8800 wifi/bt
    #     options, and CONFIG_MODULE_ALLOW_BTF_MISMATCH=y (see below).
    #  3. Reconcile against the pinned source with `make ARCH=arm64 olddefconfig` (with the nixpkgs toolchain and
    #     pahole on PATH, e.g. an aarch64-linux derivation whose nativeBuildInputs are this kernel's plus
    #     `pahole` — the BTF/PAHOLE Kconfig symbols only exist when pahole is detectable) and commit the
    #     resulting .config as ./rk35xx_vendor_config.
    #
    # MODULE_ALLOW_BTF_MISMATCH must stay =y. This vendor kernel's base BTF carries two `task_struct`-sized
    # candidates, so out-of-tree modules built with distilled base BTF (spl/zfs) fail BTF validation at load
    # with -22 — which is FATAL when this option is n (its default), leaving the initrd unable to load zfs and
    # the board unbootable (#5). With =y the module loads without its BTF; the kernel's own BTF (Beyla) and
    # in-tree module BTF are unaffected. The preBuild assertion below keeps the option from regressing silently
    # on the next regeneration.
    #  4. Run `pkgs/kernel/config-to-nix.py rk35xx_vendor_config > pkgs/kernel/rk35xx_vendor_config.nix`.
    #
    configfile = ./rk35xx_vendor_config;
    config = import ./rk35xx_vendor_config.nix;
  }).overrideAttrs (old: {
    name = "k"; # dodge uboot length limits
    nativeBuildInputs = old.nativeBuildInputs ++ [ubootTools];

    # The configured tree, not the committed file, is what the kernel is built
    # from; assert on it so no future config regeneration can quietly ship a
    # kernel that rejects spl/zfs again (#5).
    preBuild =
      (old.preBuild or "")
      + ''
        grep -q '^CONFIG_MODULE_ALLOW_BTF_MISMATCH=y' "$buildRoot/.config" || {
          echo "CONFIG_MODULE_ALLOW_BTF_MISMATCH=y missing from $buildRoot/.config: out-of-tree module BTF" >&2
          echo "validation failures (spl/zfs, see issue #5) would be fatal at boot. Refusing to build." >&2
          exit 1
        }
      '';

    # NOTE: on this branch the rk3588 device tree binds the Valhall driver
    # (CONFIG_MALI_VALHALL, `arm,mali-valhall`), which embeds the firmware as a
    # C array and needs no such fix. The sed below only matters if
    # CONFIG_MALI_BIFROST is enabled again, and is harmless otherwise.
    #
    # The hacky mali code tries to include a binary blob by a relative path,
    # which works only when your src dir is the same as build dir. It breaks with
    # Nix'es reproducible builds where these are cleanly separated. We patch the
    # path to point be absolute. Not sure if this is a clean solution, but it
    # seems to work.
    postPatch =
      ''
        sed -i "drivers/gpu/arm/bifrost/csf/mali_kbase_csf_firmware.c" \
          -e "s:drivers/gpu/arm/bifrost/mali_csffw.bin:$src/drivers/gpu/arm/bifrost/mali_csffw.bin:"

        # Since 6.12 kbuild, building out of tree (as Nix does) makes $(src)
        # absolute, so the vendor drivers' `-I$(srctree)/$(src)/...` becomes
        # `-I/build/source//build/source/...` and their private headers are
        # not found (rknpu, aic8800, bcmdhd). Armbian builds in tree, where
        # $(src) is relative, and never noticed. Drop the redundant
        # $(srctree)/ prefix; the Mali Kbuilds already cope with an absolute
        # $(src) and are skipped.
        grep -rlE '\$\(srctree\)/\$\((src|BCMDHD_ROOT)\)' --include=Makefile --include=Kbuild drivers \
          | xargs sed -i -E '/patsubst/!s#\$\(srctree\)/\$\((src|BCMDHD_ROOT)\)#$(\1)#g'
      ''
      + "\n"
      + old.postPatch;
  })
