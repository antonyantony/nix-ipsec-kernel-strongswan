# basevpn NixOS testing — architecture

## Overview

This suite is for developing the IPsec userspace (strongSwan) and the kernel
together. Each test boots a small VM topology (alice, moon, sun, bob, ...) with
a kernel and a strongSwan built from any git url and ref, so a change on both
sides can be tried in one run.

Goals:

- Run quick IPsec tests against the upstream kernel trees `ipsec.git` `master`
  and `ipsec-next.git` `master`.
- Run tests interactively during development: boot the VMs, log in, change
  things and re-run steps by hand.
- Run the same tests against a stable kernel, on both peers or on one of them
  (mixed kernels), to check compatibility between kernel versions.

Supported features:

- **Kernel and strongSwan from git, upstream and stable kernel targets,
  mixed kernels.** See "Test registry" below for the wrappers, targets and
  arguments.
- **Interactive runs.** `nix-build -A <test>.driverInteractive` gives a
  `nixos-test-driver` Python REPL (`start_all()`, `moon.execute(...)`).
- **Debugger support** (`hosts/kernel-debug.nix`, enabled by `driverInteractive`
  and the `checks.diag.*` builds, only on the nodes a test defines):
  - GDB stub on a unix socket per host
    (`$TMPDIR/<host>-nix-debug.gdb`), with KASLR disabled, full DWARF debug
    info and the kernel GDB scripts (`lx-dmesg`, `lx-ps`, ...).
  - An extra serial console (`ttyS1`) on a unix socket with root auto-login.
  - SSH to the VMs on forwarded ports (see "Test registry" below).
  - Debug tools inside the VM: gdb, bpftrace, tcpdump, strace, binutils,
    iproute2, vim.
  - `kgdb`, `kgdb-moon` and `kgdb-sun` helpers in `.envrc` build the node's
    `kernel.dev` and start gdb on its `vmlinux`.
- **Features under test.** EESP, MUSE (`per_cpu_sas = muse`), per-CPU SAs
  (`per_cpu_sas = encap`) with CPU-pinned traffic, IPTFS, esp-ping and an XDP
  per-CPU SA redirect.
- **Pinned bug reproductions** under `checks.diag.*`.

## Directory layout

```
nix/
├── packages/
│   ├── kernel/
│   │   ├── basevpn-kernel.nix       # NixOS module: basevpn.kernel options
│   │   └── kernel.nix               # kernel package derivation (builds from git)
│   └── strongswan/
│       ├── basevpn-strongswan.nix   # NixOS module: basevpn.strongswan options + plugin config
│       ├── basevpn-strongswan-testing.nix # basevpn.strongswan.testCerts: install the test CA/certs
│       ├── strongswan.nix           # strongSwan package derivation (builds from git)
│       ├── swanctl-parser-eesp.nix  # NixOS module: basevpn.strongswan.eesp.connections
│       ├── swanctl-parser-iptfs.nix # NixOS module: basevpn.strongswan.iptfs options
│       ├── swanctl-parser-esp-ping.nix # esp-ping plugin swanctl options
│       └── swanctl-parser-muse.nix  # per_cpu_sas = muse (not yet in nixpkgs enum)
│   └── xdp-tools/
│       └── xdp-tools.nix            # xdp-tools (xdp-bench) for the XDP test
└── testing/
    ├── certs/
    │   └── testing-certs.nix        # derivation: strongSwan test CA + host certs/keys
    ├── hosts/
    │   ├── topology.nix             # single source of truth: all IPs and network prefixes
    │   ├── end-host-lib.nix         # mkEndHost, mkInterfaceNetwork, extraHosts
    │   ├── single-end-host.nix      # single-NIC host template (alice/bob/carol side)
    │   ├── dual-end-host.nix        # dual-NIC gateway template (moon/sun)
    │   ├── triple-end-host.nix      # triple-NIC gateway template
    │   ├── esp-counter-lib.nix      # nftables ESP/EESP counter helpers
    │   ├── testing-conf.nix         # Python preamble for every testScript (= testlib.py)
    │   ├── testlib.py               # shared Python helpers: TIMEOUT_*, wait_for_sa, check_sas, check_certs
    │   ├── nft-firewall.nix         # basevpn.firewall.nftFiles module
    │   ├── nft/                     # shared .nft files (incl. *-udp-epheremal.nft)
    │   ├── kernel-debug.nix         # gdb stub, serial console, per-host SSH port (key added if ~/.ssh/id_ed25519.pub exists)
    │   ├── alice-host.nix           # concrete host configs
    │   ├── bob-host.nix
    │   ├── carol-host.nix
    │   ├── dave-host.nix
    │   ├── venus-host.nix
    │   ├── winnetou-host.nix
    │   ├── moon-host.nix
    │   └── sun-host.nix
    └── tests/
        ├── all-tests.nix            # stable test registry (checks.tests, checks.dev, checks.diag)
        ├── dev-tests.nix            # development tests (checks.dev) + the SMP/MUSE/XDP wrappers
        ├── ipv4-01.nix         # roadwarrior PSK, IPv4
        ├── ipv6-01.nix         # roadwarrior PSK, IPv6
        ├── rw-cert.nix         # roadwarriors carol+dave, RSA certificates (port of ikev2/rw-cert)
        ├── ipv4-03-net-2-net.nix # with nft counters
        ├── ipv4-03-net-2-net-iptfs.nix
        ├── moon-swanctl.nix         # swanctl smoke test single host moon
        ├── net-2-net-esp-ping-ipv{4,6}.nix # ESP ping (WIP, diag only)
        ├── per-cpu-sas-encap.nix    # per_cpu_sas = encap, taskset ping per CPU
        ├── per-cpu-sas-no-child-sas.nix # per-CPU CREATE_CHILD_SA dropped (nft), fallback SA carries traffic
        ├── per-cpu-child-sa-delayed.nix # per-CPU CREATE_CHILD_SA delayed, fallback SA carries traffic
        ├── per-cpu-acquire-other-cpu.nix # acquire for another CPU pending, fallback SA still used
        ├── per-cpu-wildcard-fallback.nix # wildcard-source fallback SA while an acquire is pending
        ├── per-cpu-sas-encap-xdp.nix # per-CPU SA + XDP (xdp-bench)
        ├── ikev2-eesp/
        │   ├── net-2-net-ipv4.nix   # EESPv0 net-2-net
        │   └── net-2-net-ipv6.nix   # EESPv0 net-2-net, IPv6
        └── ikev2-muse/
            └── net-2-net-ipv4.nix   # MUSE net-2-net, ephemeral source ports
    ├── upstream-tests/              # tests in upstream strongSwan format (ikev2/per-cpu-child-sa-delayed)
    └── diag/
        ├── all-diag.nix             # diag registry (checks.diag.*)
        ├── esp-ping.nix             # esp-ping diag + `espping` helper
        └── iptfs-kernel-splat*.{nix,md} # pinned bug repro + gdb notes
```

## Layers

### 1. Package layer (`nix/packages/`)

NixOS modules that build a custom kernel and strongSwan from a git URL + ref/rev.
Tests import these via `defaults.imports` so every node inherits the custom
binaries without per-node boilerplate.

Key options:

| Option | Default |
|---|---|
| `basevpn.kernel.url` | ipsec.git (klassert) |
| `basevpn.kernel.ref` | `master` |
| `basevpn.kernel.rev` | null (tracks ref HEAD) |
| `basevpn.kernel.extraStructuredConfig` | `{}` |
| `basevpn.strongswan.url` | github strongswan/strongswan |
| `basevpn.strongswan.ref` | `master` |
| `basevpn.strongswan.rev` | null |
| `basevpn.strongswan.extraPlugins` | `[]` — plugins to build (`--enable-<name>`) and load on top of the common set |
| `basevpn.strongswan.testCerts` | `false` — install the test CA and host certs under `/etc/swanctl` (see below) |

### 2. Topology layer (`hosts/topology.nix`)

Single source of truth for all host IPs and network prefixes.
Mirrors the strongSwan testing topology.

```
sunMoonNet  192.168.0.0/24  fec0::/16   backbone: moon, sun, carol, dave, winnetou
aliceNet    10.1.0.0/16     fec1::/16   behind moon (alice, venus)
bobNet      10.2.0.0/16     fec2::/16   behind sun  (bob)
```

```
moon    192.168.0.1  / fec0::1    moon1  10.1.0.1 / fec1::1  (aliceNet-facing)
sun     192.168.0.2  / fec0::2    sun1   10.2.0.1 / fec2::1  (bobNet-facing)
alice   10.1.0.10    / fec1::10
bob     10.2.0.10    / fec2::10
carol   192.168.0.100 / fec0::10
```

IPs never appear as literals in host or test files — they always come from
`topology.hosts.*` or `topology.nets.*`. `topology.cidr net` renders
`{ address; prefixLength; }` as a CIDR string.

### 3. Host template layer

Three parameterized templates; concrete host files call them with topology values.

| Template | NICs | Used by |
|---|---|---|
| `single-end-host.nix` | 1 (eth1) | alice, bob, carol, dave, venus |
| `dual-end-host.nix` | 2 (eth1, eth2) | moon, sun |
| `triple-end-host.nix` | 3 | (future) |

`end-host-lib.nix` underpins all templates:
- `mkEndHost` — builds the full NixOS network config from an interfaces attrset
- Injects a static `/etc/hosts` for the entire topology into every node
- Handles interface renames via `systemd.network.links`
- Enables IP forwarding on gateway hosts

#### Interface naming convention

The NixOS test framework assigns kernel names `eth1`, `eth2`, … based on vlan
ordering. These are renamed at boot to semantic names:

- **`red`** — LAN-facing / cleartext side (aliceNet / bobNet)
- **`black`** — WAN-facing / ESP side (sunMoonNet, between gateways)

| Host | black | red |
|---|---|---|
| moon | eth1 (sunMoonNet, 192.168.0.1) | eth2 (aliceNet, 10.1.0.1) |
| sun  | eth1 (sunMoonNet, 192.168.0.2) | eth2 (bobNet, 10.2.0.1) |

Single-NIC hosts (alice, bob, carol) have only `red`.

### 4. Library layer

#### `esp-counter-lib.nix`

Provides nftables counter injection and test-script assertions for ESP and EESP.

```
mkEspCounters  flows  →  NixOS config fragment (nftables table + input/output chains)
mkEespCounters flows  →  same, for protocol 49 (EESP)

checkEspCounter  machine name  →  Python snippet asserting counter > 0
checkEespCounter machine name  →  same, for EESP

checkBlackCounters machine table →  Python snippet asserting leak counters are zero
```

`flows` is a list of `{ name; srcIp; dstIp; }`. Each flow gets a named nftables
counter in a per-protocol table (`esp-counters` or `eesp-counters`). Input and
output chains at priority −1 match packets by source/destination IP and increment
the counter before the main ruleset runs.

**What the counter tracks:** every ESP or EESP packet crossing the gateway in
either direction. A non-zero count after the ping proves the tunnel carried
encrypted traffic; a zero count reveals a misconfigured SA or routing problem.

**Reading a counter by hand:**

```
nft list counter ip eesp-counters moon-to-sun
```

Output:
```
table ip eesp-counters {
    counter moon-to-sun {
        packets 4 bytes 672
    }
}
```

**Matching packet count in a test script** — `checkEespCounter` generates this
Python snippet, which waits until the named counter shows at least one packet:

```python
sun.wait_until_succeeds(
    "nft list counter ip eesp-counters moon-to-sun | grep 'packets [1-9]'",
    timeout=10
)
```

The regex `packets [1-9]` matches any non-zero packet count. To assert an exact
count or compare two counters, extract the number with `awk`:

```python
# assert at least N packets
sun.succeed(
    "nft list counter ip eesp-counters moon-to-sun"
    " | awk '/packets/{if ($2 >= 4) exit 0; else exit 1}'"
)

# compare inbound and outbound counts are equal (bidirectional symmetry)
sun.succeed(
    "test $(nft list counter ip eesp-counters moon-to-sun | awk '/packets/{print $2}')"
    " -eq $(nft list counter ip eesp-counters sun-to-moon | awk '/packets/{print $2}')"
)
```

**Black-interface leak counters** — `checkBlackCounters` asserts that
`input-drop`, `output-drop`, and `leak-out` counters remain at zero, verifying
no cleartext traffic escaped the encrypted tunnel.

#### `testlib.py` (Python helpers)

`testing-conf.nix` exports `preamble`, which is the contents of `testlib.py`;
every `testScript` starts with `${testConf.preamble}`. It defines the timeout
constants (`TIMEOUT_UNIT`, `TIMEOUT_SA`, `TIMEOUT_PING`, `TIMEOUT_CMD`) and
shared helpers, so tests do not carry their own copies:

| Helper | Purpose |
|---|---|
| `wait_for_sa(machine, conn)` | wait until an IKE SA matching `conn` is ESTABLISHED |
| `check_sas(machine, pattern)` | regex (`re.S`) match on `swanctl --list-sas --raw`, as upstream `evaltest.dat` |
| `check_certs(machine, own)` | test CA and `own` cert loaded, issuer is the test CA, nothing expired |

`machine.succeed()` has no timeout by default, so the helpers pass an explicit
one (`TIMEOUT_CMD`). Test scripts must not re-import `re` (already in the
preamble; the driver's linter rejects the redefinition).

The same file is also installed as the Python module `testlib` through
`extraPythonPackages` (`testlibModule` in `all-tests.nix`), with a `.pth` hook
that puts the names in `testlib.__all__` into builtins. In
`.driverInteractive` the console therefore has `check_certs(moon, "...")`
available before `test_script()` has run. To add a helper: define it in
`testlib.py` and add its name to `__all__`.

#### nftables firewall module

`hosts/nft-firewall.nix` — a NixOS module providing `basevpn.firewall.nftFiles`, a `listOf path` option.
At build time the files are concatenated (via `builtins.readFile`) into
`networking.nftables.ruleset`.

Naming convention for shared `.nft` files under `hosts/nft/`:

```
<hostname>-<interface>-<peer-info>.nft
e.g.  moon-black-sun.nft        # black iface: ESP-only, leak counters
      moon-red-alice-bob.nft    # red iface: ICMP errors + cleartext forward
```

Additive files `*-udp-epheremal.nft` (moon/sun) allow randomized UDP source
ports to the specific peer's black address. They are needed by
`per_cpu_sas = encap|muse`, which randomizes outbound source ports. They
redeclare the base chain header, so nft merges rules in load order.

Extension model: because `nftFiles` uses `types.listOf`, definitions in multiple
NixOS modules are **concatenated** automatically. Use `lib.mkForce` to replace the
list entirely from a test.

### 5. Test layer (`tests/`)

Each test is a NixOS test module passed to `pkgs.testers.runNixOSTest`:

- `name` — human-readable test name
- `defaults` — config applied to all nodes (imports package modules, enables nftables)
- `nodes` — attrset of NixOS configs; host files are imported and extended
- `testScript` — Python script driving the VMs

Node composition uses `lib.recursiveUpdate`. A move to `imports`-based
composition is planned, which will allow `nftFiles` list concatenation to work
naturally across host and test definitions.

### 6. Test registry (`tests/all-tests.nix`, `tests/dev-tests.nix`)

All wrappers go through `withDebugDriver`, which also builds a `debug`
variant / `driverInteractive` with `kernel-debug.nix` enabled on exactly the
nodes the test defines (SSH ports: moon=2022, sun=2023, alice=2024, bob=2025).
The SSH authorized key (`~/.ssh/id_ed25519.pub`) is added only if that file
exists on the evaluating machine.

Wrappers differentiate how the kernel and strongSwan are sourced:

- **`runTest`** — standard test; kernel/strongSwan URL and ref come from
  `default.nix` arguments (`kernelUrl`, `kernelRef`, `strongSwanUrl`,
  `strongSwanRef`), otherwise from the `basevpn` module defaults
  (`klassert/ipsec.git` `testing`, `strongswan/strongswan` `master`)
- **`runTestKernel url ref`** — like `runTest` but with the kernel pinned,
  ignoring `kernelUrl`/`kernelRef`; used for the `ipsec-git` and
  `ipsec-next-git` targets
- **`runTestKernelSunStable url ref sunUrl sunRef`** — like `runTestKernel`,
  but the `sun` node runs a different (stable) kernel. The override is added
  only when the test defines a `sun` node, so tests without one are
  unchanged. `sunUrl`/`sunRef` come from the `stableKernelUrl` /
  `stableKernelRef` arguments (default `stable/linux.git`, `linux-7.3.y`);
  used for the `*-sun-stable` targets
- **`runEespTest`** (in `dev-tests.nix`) — EESP-specific; uses hardcoded EESP kernel/strongSwan
  branches and enables additional kernel config (`INET_EESP`, `XFRM_EESP`, …)
- **`runSmpTest`** (in `dev-tests.nix`) — like `runTest` but with `SMP` and 8
  max CPUs (the base tinyconfig kernel is single-CPU); used by the `per-cpu-*`
  tests
- **`runMuseTest`** (in `dev-tests.nix`) — `runSmpTest` plus the local
  `ikev2-muse` strongSwan branch
- **`runXdpTest`** (in `dev-tests.nix`) — local XDP
  per-CPU-SA kernel branch with BPF/BTF enabled

Attribute groups (`ipsec-git` and `ipsec-next-git` carry
`recurseForDerivations` on their nested `sun-stable` set, so building them
also builds the mixed-kernel variant; `checks.tests` itself does not recurse
into them):

| Attribute | Contents | Built by plain `nix-build` |
|---|---|---|
| `checks.tests.*` | the stock tests | yes |
| `checks.tests.ipsec-git.*` | the stock tests on `klassert/ipsec.git` `master`, plus `ipsec-git.sun-stable.*` | no |
| `checks.tests.ipsec-next-git.*` | the stock tests on `klassert/ipsec-next.git` `master`, plus `ipsec-next-git.sun-stable.*` | no |
| `checks.tests.ipsec-git-sun-stable.*`, `checks.tests.ipsec-next-git-sun-stable.*` | the same tests with `sun` on the stable kernel (`stableKernelUrl`/`stableKernelRef`); also nested above | no |
| `checks.dev.*` | EESP, MUSE, `per-cpu-*` and XDP tests | no |
| `checks.diag.*` | debug variants and bug repros | no |

Arguments of `default.nix` (also passed through `outputs.nix` to
`all-tests.nix`): `kernelUrl`, `kernelRef`, `strongSwanUrl`, `strongSwanRef`,
`stableKernelUrl`, `stableKernelRef`. Use `--argstr`, e.g.

```bash
nix-build -A checks.tests.ipsec-git-sun-stable \
  --argstr stableKernelRef linux-6.12.y
```

## Key design decisions

**topology.nix as single source of truth** — IPs and prefix lengths appear once;
every host and test reads from it. Renaming or renumbering a host is a one-line
change.

**Host files return plain NixOS attrsets** — concrete host files (e.g.
`alice-host.nix`) are called functions that return attrsets, not NixOS modules.
This keeps them simple to compose via `lib.recursiveUpdate` in tests, at the cost
of list merging (lists are replaced, not appended).

**Counter verification as a correctness signal** — a zero ESP counter after a
successful ping means traffic bypassed the tunnel, which is a test failure.
Planned leak counters on the black interface follow the same model but assert
zero: cleartext aliceNet/bobNet traffic appearing on the WAN interface is a
security regression.

**Per-protocol nftables tables** — counter tables are named by protocol
(`esp-counters`, `eesp-counters`) so multiple protocols can coexist in one node
without chain name conflicts.

---

## Certificate-based authentication testing

Most tests use PSK; `rw-cert` (port of upstream `ikev2/rw-cert`) uses RSA
certificates. Each node needs the CA, its own certificate and key:

```
/etc/swanctl/x509ca/strongswanCert.pem   # root CA certificate
/etc/swanctl/x509/<host>Cert.pem         # host end-entity certificate
/etc/swanctl/rsa/<host>Key.pem           # host private key
```

### Generation: `testing/certs/testing-certs.nix`

strongSwan's own harness generates all certs with `testing/scripts/build-certs-chroot`
(the files are gitignored upstream, so nothing is committed here either). The
derivation copies `testing/` from the strongSwan source the nodes run
(`basevpn.strongswan`), runs that script unprivileged (no chroot/NBD) and
outputs the resulting `hosts/*/etc/...` and `tests/*/hosts/...` trees.

- **`pki`** — the suite's strongSwan is built with `--disable-defaults` and ships
  no `pki`; the derivation builds one from the same source with the default
  plugin set (+ `ml`), so generation matches the tested version.
- **Pinned date** — the script is run under `faketime` at `fakeDate`
  (default `2026-12-01 00:00:00`), so the output is stable and cached; the
  end-entity certs are valid for 8 years from that date. Because the date is
  pinned, Nix never regenerates them: when `fakeDate` gets too old the certs
  expire while the output still looks valid. `check_certs` catches this (swanctl
  flags expired validity) — bump `fakeDate` then.
- **Read-only store** — the script writes into its tree, so it runs on a
  writable copy inside the build.

### Installation: `basevpn.strongswan.testCerts`

Set `basevpn.strongswan.testCerts = true` in the test's `defaults`
(`basevpn-strongswan-testing.nix`, imported by `basevpn-strongswan.nix`). All
nodes get the **same** merged tree (every host's cert and key plus the CA)
under `/etc/swanctl/{x509,x509ca,rsa}`, linked from the Nix store. The option
defaults to `false`, so other tests pay nothing for it. It also sets
`basevpn.strongswan.extraPlugins` to the certificate plugins (`x509 pem pkcs1
pkcs7 pkcs8 pubkey constraints revocation sshkey dnskey`) — they are neither
built nor loaded in the default `--disable-defaults` configuration, so tests
without `testCerts` keep the same strongSwan build.

The service loads the files on start (`swanctl --load-all`); a connection
refers to them by file name (`certs = ["moonCert.pem"]`). The generated keys are
unencrypted, so no `secrets` entry is needed (upstream's passphrase applies only
to the pkcs8 variants under `tests/*/hosts`).

### Not done

- The per-test cert sets under `tests/*/hosts` (pkcs8 keys, stale CRLs, …) are
  generated but not installed; tests that need them must copy them in.
- Upstream's `hosts/default` files and the per-test `hosts/<h>/etc` overlay are
  not applied (see `running-upstream-tests.md`).

---

## Pinning versions for reproducibility

### Why pin

`basevpn.kernel.rev` and `basevpn.strongswan.rev` default to `null`, which
means the test always fetches the latest commit on the configured branch.
This is good for CI (catches regressions) but bad for bug reproduction — a
bug may be fixed upstream before it is investigated.

### What to pin

Three things fully determine a test run:

| Item | Where set |
|---|---|
| nixpkgs | `nix/sources.json` (pinned by niv for all tests) |
| kernel | `basevpn.kernel.{ url, ref, rev }` |
| strongSwan | `basevpn.strongswan.{ url, ref, rev }` |
| basevpn code | git commit of this repo |

### Finding the current revs

Run from the repo root while the branch is checked out:

```bash
basevpn_revs() {
  local target="${1:-checks.tests.ipv4-03-net-2-net}"
  echo "=== $target ==="
  # nixpkgs from sources.json (already pinned)
  python3 -c "
import json, re
with open('nix/sources.json') as f:
    d = json.load(f)
url = d['nixpkgs']['url']
m = re.search(r'/archive/([0-9a-f]+)\.tar\.gz', url)
print('  nixpkgs:', m.group(1) if m else url, ' (nix/sources.json)')
"
  # kernel and strongswan from live fetchGit
  nix-instantiate --eval --strict -E "
let t = (import ./default.nix {}).${target}.nodes.moon.basevpn;
    kSrc  = builtins.fetchGit { url = t.kernel.url;     ref = t.kernel.ref; };
    ssSrc = builtins.fetchGit { url = t.strongswan.url; ref = t.strongswan.ref; };
in {
  kernel     = { url = t.kernel.url;     ref = t.kernel.ref;     rev = kSrc.rev; };
  strongswan = { url = t.strongswan.url; ref = t.strongswan.ref; rev = ssSrc.rev; };
}
" 2>/dev/null
}

# Usage:
basevpn_revs checks.tests.ipv4-03-net-2-net-iptfs
```

### Diagnostics (`checks.diag.*`)

Besides pinned bug repros, `diag/` also exposes interactive diagnostics for
tests not yet in `checks.tests` (e.g. `esp-ping`, WIP: kernel does not yet store
`XFRM_SA_XFLAG_ESP_PING`) and `.driverInteractive` builds of the regular tests
(`nix-build -A checks.diag.<test>`).

### Bug tests — fully pinned

Bug reproduction tests live in `nix/testing/diag/` and pin **all three**
versions so the test is permanently reproducible regardless of upstream changes.

Each bug file is self-contained:

```nix
# nix/testing/diag/<name>.nix
# <short description>
# kernel:     <rev>  <url> <ref> (<version>)
# strongswan: <rev>  <url> <ref> (<version>)
# nixpkgs:    <rev>  (nixos-XX.YY)
# status: open | fixed | upstream-fixed
let
  pinnedPkgs = import (builtins.fetchTarball {
    url    = "https://github.com/NixOS/nixpkgs/archive/<nixpkgs-rev>.tar.gz";
    sha256 = "<sha256>";
  }) { overlays = [ (import ../../../utils/ccache-wrapper.nix) ]; };
in
  pinnedPkgs.testers.runNixOSTest {
    imports = [ ../tests/<test>.nix ];
    defaults.basevpn.kernel    = { url = "..."; ref = "..."; rev = "<rev>"; };
    defaults.basevpn.strongswan = { url = "..."; ref = "..."; rev = "<rev>"; };
  }
```

The bug registry is `nix/testing/diag/all-diag.nix` — a flat attrset,
no arguments needed since each file is fully self-contained:

```nix
{
  iptfs-kernel-splat = import ./iptfs-kernel-splat.nix;
}
```

Exposed under `checks.diag.*` via `nix/outputs.nix`:

```nix
allTests = import ./testing/tests/all-tests.nix { ... };
checks = {
  tests = allTests.tests;
  dev   = allTests.dev;
  diag  = (import ./testing/diag/all-diag.nix) // allTests.diag;
};
```

Run a bug:
```bash
nix-build -A checks.diag.iptfs-kernel-splat
```

Run a test against a specific kernel to check if the bug is fixed:
```bash
nix-build -A checks.tests.ipv4-03-net-2-net-iptfs \
  --argstr kernelUrl "https://git.kernel.org/.../ipsec-next.git" \
  --argstr kernelRef "master"
```

### Status lifecycle

- `open` — bug confirmed, not fixed upstream
- `fixed` — fixed in the pinned versions; file kept as regression guard
- `upstream-fixed` — fix merged upstream; safe to remove when ref advances past it
