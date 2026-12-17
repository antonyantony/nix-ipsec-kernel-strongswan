# IPTFS Kernel Splat Debug

## Bug

Kernel splat in `xfrm_state_mtu` / `xfrm_output_resume` during IPTFS tunnel
setup on moon when forwarding the first packet.

Call trace:
```
xfrm_bundle_create+0x45b
xfrm_resolve_and_create_bundle
xfrm_lookup_with_ifid
__xfrm_route_forward
ip_forward
```

Pinned at:
- kernel:     `40f0b104`  klassert/ipsec.git testing (7.1.0-rc7)
- strongswan: `5973ff8e`  master (6.0.7)
- nixpkgs:    `bd0ff2d3`  nixos-26.05

## Reproduce

```bash
nix-build -A checks.diag.iptfs-kernel-splat
```

## Interactive Debug Session

### 1. Build the driver

```bash
nix-build -A checks.diag.iptfs-kernel-splat.driverInteractive
```

### 2. Start the VMs

```bash
./result/bin/nixos-test-driver
```

This drops into a Python REPL. Start all VMs:

```python
start_all()
for m in [alice, moon, sun, bob]:
    m.wait_for_unit("network-online.target")
```

### 3. Connect to moon's serial console (new terminal)

QEMU creates a unix socket per VM based on hostname:

```bash
screen /run/moon-nix-serial.sock
# or: socat - unix-connect:/run/moon-nix-serial.sock
```

This gives a root login on moon's ttyS1.

### 4. Attach GDB (new terminal)

Get vmlinux from the pinned kernel build:

```bash
KDEV=$(nix-build -A checks.diag.iptfs-kernel-splat.nodes.moon.boot.kernelPackages.kernel.dev --no-out-link)
gdb $KDEV/vmlinux
```

Connect to moon's GDB stub:

```gdb
(gdb) target remote /run/moon-nix-debug.gdb
(gdb) set auto-load safe-path $KDEV/lib/modules/*/build/scripts/gdb
(gdb) source $KDEV/lib/modules/*/build/scripts/gdb/vmlinux-gdb.py
(gdb) lx-dmesg
```

Set a breakpoint before the crash:

```gdb
(gdb) break xfrm_state_mtu
(gdb) break xfrm_bundle_create
(gdb) continue
```

#### Querying pinned versions

All pinned commits are readable from the nix expression without building:

```bash
# Kernel
nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.kernel.url
nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.kernel.ref
nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.kernel.rev

# StrongSwan
nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.strongswan.url
nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.strongswan.rev

# nixpkgs revision used by this test
nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.system.nixos.revision

# Kernel .config (builds if not cached)
nix-build -A checks.diag.iptfs-kernel-splat.nodes.moon.boot.kernelPackages.kernel.configfile --no-out-link
```

Wrapped as a shell function to dump all pins at once:

```bash
basevpn-diag-pins() {
  local t=checks.diag.iptfs-kernel-splat
  local n=nodes.moon
  echo "kernel:"
  echo "  url: $(nix eval --raw -f . ${t}.${n}.basevpn.kernel.url)"
  echo "  ref: $(nix eval --raw -f . ${t}.${n}.basevpn.kernel.ref)"
  echo "  rev: $(nix eval --raw -f . ${t}.${n}.basevpn.kernel.rev)"
  echo "strongswan:"
  echo "  url: $(nix eval --raw -f . ${t}.${n}.basevpn.strongswan.url)"
  echo "  rev: $(nix eval --raw -f . ${t}.${n}.basevpn.strongswan.rev)"
  echo "nixpkgs:"
  echo "  rev: $(nix eval --raw -f . ${t}.${n}.system.nixos.revision)"
  echo "configfile:"
  echo "  $(nix-build -A ${t}.${n}.boot.kernelPackages.kernel.configfile --no-out-link)"
}
```

#### Fixing missing kernel source

GDB warns about missing source because the kernel was compiled in a nix sandbox:

```
warning: 2666    ../net/xfrm/xfrm_policy.c: No such file or directory
```

**Why `set substitute-path` seems to fail (nix-specific):**

Nix builds the kernel with `O=/build/source/build` (build dir inside the source
tree). DWARF records:

```
DW_AT_comp_dir  = /build/source/build
DW_AT_name      = ../net/xfrm/xfrm_policy.c   (relative)
```

GDB combines them: `/build/source/build/../net/xfrm/xfrm_policy.c`.
It cannot normalize this (`realpath` fails — the sandbox path is gone), so after
`set substitute-path /build/source ~/git/linux` the path becomes:

```
~/git/linux/build/../net/xfrm/xfrm_policy.c
```

The OS must traverse `build/` to resolve `..`, but a plain kernel checkout has no
`build/` directory. Open fails with ENOENT.

**Fix: create an empty `build/` placeholder** so the OS can traverse it:

```bash
KURL=$(nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.kernel.url)
KREV=$(nix eval --raw -f . checks.diag.iptfs-kernel-splat.nodes.moon.basevpn.kernel.rev)
git clone "$KURL" ~/git/linux
git -C ~/git/linux checkout "$KREV"
mkdir -p ~/git/linux/build        # ← required: lets OS traverse build/..
```

Set `$KLINUX` before launching GDB (`.gdbinit` applies the substitution before
connecting to the target so the path cache is never populated with failures):

```bash
KLINUX=~/git/linux KDEV=... gdb $KDEV/vmlinux
```

### 5. Trigger the splat (Python REPL)

```python
moon.execute("swanctl --initiate --child net --ike sun_moon 2>&1 || true")
moon.wait_until_succeeds("swanctl --list-sas 2>&1 | grep -q ESTABLISHED", timeout=60)
alice.execute("ping -4 -c 1 10.2.0.10")
```

The splat fires on the first forwarded packet hitting `xfrm_bundle_create`.

### 6. Other VMs

Each VM has its own sockets:
- `screen /run/sun-nix-serial.sock`
- `target remote /run/sun-nix-debug.gdb`

## Hypothesis

`xfrm_state_mtu` hits a `BUG()` (ud2) when called for an IPTFS XFRM state
during bundle creation. IPTFS MTU computation likely returns 0 or NULL for
`x->type->get_mtu`, or the IPTFS type does not properly implement the MTU
callback expected by `xfrm_bundle_create`.

Check `net/xfrm/xfrm_policy.c:xfrm_bundle_create` and
`net/xfrm/xfrm_iptfs.c` for the IPTFS type's `get_mtu` implementation.
