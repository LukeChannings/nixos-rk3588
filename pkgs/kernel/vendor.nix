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
  fetchFromGitHub,
  linuxManualConfig,
  ubootTools,
  ...
}: let
  modDirVersion = "6.12.81";
in
  (linuxManualConfig {
    inherit modDirVersion;
    version = "${modDirVersion}-armbian";
    extraMeta.branch = "rk-6.12-rkr1.1";

    src = fetchFromGitHub {
      owner = "armbian";
      repo = "linux-rockchip";
      rev = "b12c798c418b6696686d0c2de76d49a017a2c4fa";
      hash = "sha256-e6VHfvBhR8/vEVkieKIkclluHKQ6m5IF5QeDqFgfkLk=";
    };

    # Newer uapi headers (as glibc ships them) type arm64's struct
    # fpsimd_context with __u128, which tools/include/linux/types.h shadows
    # without defining, so tools/bpf/resolve_btfids fails to build. Still the
    # case on 6.12.
    #
    # The libbpf C23 patch (kernelPatches.libbpf_C23_compat) this used to carry
    # is gone: 6.12's libbpf already takes strchr()'s result as a const char *.
    kernelPatches = [
      {
        name = "tools-u128";
        patch = ./tools-u128.patch;
      }
    ];

    # Steps to regenerate the kernel config file
    #  1. Seed from Armbian's migration of the Rockchip BSP config to this branch (their `vendor-next` family):
    #     https://github.com/armbian/build/blob/main/config/kernel/linux-rk35xx-vendor-next.config
    #  2. Re-apply our own deltas on top: CONFIG_DEBUG_INFO_BTF=y, CONFIG_EROFS_FS=y (system.etc.overlay),
    #     CONFIG_KSM=y (microvm.nix), CONFIG_TCG_TIS_SPI=m (SPI TPM on the Compute Blade) and the AIC8800 wifi/bt options.
    #  3. Reconcile against the pinned source with `make ARCH=arm64 olddefconfig` (with the nixpkgs toolchain and
    #     pahole on PATH, so the compiler/pahole-dependent symbols resolve) and commit the resulting .config
    #     as ./rk35xx_vendor_config.
    #  4. Run `pkgs/kernel/config-to-nix.py rk35xx_vendor_config > pkgs/kernel/rk35xx_vendor_config.nix`.
    #
    configfile = ./rk35xx_vendor_config;
    config = import ./rk35xx_vendor_config.nix;
  }).overrideAttrs (old: {
    name = "k"; # dodge uboot length limits
    nativeBuildInputs = old.nativeBuildInputs ++ [ubootTools];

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
