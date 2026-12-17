# Kernel GDB setup for NixOS test VM debugging.
#
# Set KDEV, KHOST before launching gdb, or use kgdb-nix-moon() from .envrc:
#   kgdb-nix-moon [derivation] [host]
#
# Manual setup:
#   export KDEV=$(nix-build -A checks.diag.esp-ping.nodes.moon.config.boot.kernelPackages.kernel.dev --no-out-link)
#   export KHOST=moon
#   gdb $KDEV/vmlinux

set auto-load safe-path /nix/store

python
import os, subprocess, sys

kdev  = os.environ.get('KDEV', '')
khost = os.environ.get('KHOST', 'moon')
uid   = os.getuid()

scripts_loaded = False
if kdev:
    # Derive vmlinux-gdb.py path from the Nix closure of KDEV rather than globbing.
    refs = subprocess.check_output(['nix-store', '-q', '--requisites', kdev],
                                   text=True).split()
    for ref in refs:
        candidate = os.path.join(ref, 'lib', 'modules')
        if not os.path.isdir(candidate):
            continue
        for ver in os.listdir(candidate):
            s = os.path.join(candidate, ver, 'build', 'scripts', 'gdb', 'vmlinux-gdb.py')
            if os.path.isfile(s):
                sys.path.insert(0, os.path.dirname(s))
                gdb.execute(f'source {s}')
                gdb.write(f'loaded kernel GDB scripts from {s}\n')
                scripts_loaded = True
else:
    gdb.write('warning: $KDEV not set — kernel GDB scripts (lx-dmesg etc) not loaded\n')

# nix/packages/kernel/kernel.nix names the src derivation "linux-src-clean";
# stdenv unpacks it under that name in /build, which is what ends up as
# DW_AT_comp_dir (not kernel.src's final /nix/store path).
gdb.execute('set substitute-path /build/linux-src-clean /home/a/git/linux')

gdb.execute(f'target remote /run/user/{uid}/vm-state-{khost}/{khost}-nix-debug.gdb')

if scripts_loaded:
    gdb.execute('lx-symbols')
end
