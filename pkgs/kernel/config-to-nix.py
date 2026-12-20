#!/usr/bin/env python3
"""Render a kernel .config as the Nix attrset linuxManualConfig consults.

usage: config-to-nix.py rk35xx_vendor_config > rk35xx_vendor_config.nix

Every CONFIG_X=value line becomes `CONFIG_X = "value";` (quotes stripped from
string values). `# CONFIG_X is not set` lines and comments are dropped, which
is what nixpkgs' own readConfig does too: an absent attribute is "not set".
"""
import re
import sys


def esc(v):
    return v.replace("\\", "\\\\").replace('"', '\\"').replace("${", "\\${")


print("{")
for line in open(sys.argv[1]):
    m = re.match(r"(CONFIG_\w+)=(.*)$", line.rstrip("\n"))
    if not m:
        continue
    name, value = m.groups()
    if len(value) >= 2 and value[0] == value[-1] == '"':
        value = value[1:-1]
    print(f'  {name} = "{esc(value)}";')
print("}")
