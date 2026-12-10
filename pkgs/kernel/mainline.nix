# Mainline Linux kernel from nixpkgs.
#
# This is the standard upstream kernel, not the Armbian vendor fork.
#
# PINNED TO 7.3, the newest series OpenZFS 2.4.5 supports. nixpkgs' base
# profile enables ZFS, so a kernel OpenZFS does not support (its kernel module
# is marked broken) fails every mainline configuration at evaluation. Not
# linuxPackages_latest: that moves to 7.4 on a routine lock bump, ahead of
# OpenZFS.
#
# To move the pin once a ZFS release supports a newer series:
#   1. bump linuxPackages_7_3 here,
#   2. re-check `mainlineBoards` in flake.nix against that kernel's
#      arch/arm64/boot/dts/rockchip.
#
# Board support status for RK3588/RK3588S in mainline:
#   https://gitlab.collabora.com/hardware-enablement/rockchip-3588/notes-for-rockchip-3588/-/blob/main/mainline-status.md
#
# Only boards with an upstream device tree can use this kernel; see
# `mainlineBoards` in flake.nix for the list and how it was determined.
#
# Unlike pkgs/kernel/vendor.nix this does not shorten the derivation name,
# so the store paths written into extlinux.conf stay long. If U-Boot ever
# rejects them, override the kernel's `name` the way vendor.nix does.
#
# Usage: pass this file as the kernelPackage specialArg in your flake:
#   specialArgs.rk3588.kernelPackage = pkgs.callPackage ./pkgs/kernel/mainline.nix {};
{linuxPackages_7_3, ...}:
linuxPackages_7_3.kernel
