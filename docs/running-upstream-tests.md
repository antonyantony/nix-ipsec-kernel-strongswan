# Running upstream strongSwan tests from Nix

Plan for running the tests in `strongswan/testing/tests/` (surveyed:
`ikev2/*`, 157 tests) unmodified, through the NixOS test framework.

## Short answer

The upstream test directories can stay as they are. No `.nix` file is needed
per test. One generic wrapper reads a test directory and builds the NixOS test
from it. The attribute list in `all-tests.nix` is generated with
`builtins.readDir`, so a new upstream test shows up with no change here.

A per-test `.nix` file is only needed for a test that needs something extra
(a skip, an extra package, a kernel option). Those go in one override table,
keyed by test name.

## What an upstream test is

Each test directory holds:

| File | Content |
|---|---|
| `test.conf` | `VIRTHOSTS` (VMs needed), `TCPDUMPHOSTS`, `IPSECHOSTS`, `SWANCTL=1` |
| `hosts/<h>/etc/...` | per-host config overlay, mostly `swanctl/swanctl.conf` and `strongswan.conf` |
| `pretest.dat` | `host::command` lines, run before the test |
| `evaltest.dat` | `host::command::regex::YES\|NO` lines, regex must (not) match |
| `posttest.dat` | `host::command` cleanup, run after |
| `description.txt` | text only |

`testing/do-tests` runs these on UML/KVM guests that share an image built by
`make-testing`. The common files (`iptables.rules`, `strongswan.conf.testing`,
`expect-connection`, the `*.strongswan.org` names, certificates) live in
`testing/hosts/default`, not in the test directory.

## Survey of `tests/ikev2` (157 tests)

- All 157 use swanctl (`SWANCTL=1`). None use `ipsec.conf`.
- Host sets (5 patterns cover 129 of 157):

  | VIRTHOSTS | tests |
  |---|---|
  | `alice moon carol winnetou dave` | 49 |
  | `alice moon winnetou sun bob` | 36 |
  | `moon carol winnetou` | 22 |
  | `alice carol moon` | 13 |
  | `alice venus moon winnetou sun bob` | 9 |
  | others | 28 |

  `topology.nix` and the `*-host.nix` modules already have all nine hosts and
  the upstream addressing.
- Commands used in the `.dat` files, by count: `swanctl` 952, `systemctl`
  770, `cat` 641, `iptables-restore` 614, `tcpdump` 484, `expect-connection`
  401, `ping` 264, `iptables` 123, `ip` 75, `ipsec` 50, `taskset` 42.
- `TCPDUMPHOSTS` is set on moon in 75 tests and on sun in 28; 23 tests have
  none.
- 25 tests carry their own `etc/swanctl/x509` material. Most others rely on
  certificates built into the base image.
- About 41 tests touch something not covered by a basic driver: `freeradius`,
  SQL, LDAP, DHCP, `ipsec pool`/`whitelist`, `ifup`/`ifdown`, `ssh`,
  `conntrack`, `killall`, `set-cpu-affinity`, `wget`, `traceroute`,
  `/usr/local/libexec/ipsec/*`. (Rough grep count, not a precise list.)

## Design

```
nix/testing/upstream/
  default.nix        # runUpstreamTest { suite, name }  ->  NixOS test
  discover.nix       # readDir over strongswan/testing/tests/<suite>
  driver.py          # parses *.dat, runs them against the machines
  overrides.nix      # per-test skips / extra packages / kernel options
  certs.nix          # derivation: runs build-certs with our pki
```

1. **Discovery.** `discover.nix` lists directories under
   `${strongswanSrc}/testing/tests/<suite>/` that contain `test.conf`. It
   returns `upstream.<suite>.<name> = runUpstreamTest {...}`, exposed under
   `checks.upstream.*`. The source is a flake input pointing at the
   strongSwan tree, so tests and daemon version stay in step.
2. **Nodes.** Parse `VIRTHOSTS` (a shell assignment; read with a regex in Nix)
   and instantiate the matching `*-host.nix` modules. This replaces the
   hand-written `nodes` block.
3. **Config.** Do not translate `swanctl.conf` into the NixOS option set, and
   do not copy files at run time. The package is built with
   `--sysconfdir=/etc` (`strongswan.nix`), and the NixOS module provides
   `/etc/swanctl/swanctl.conf` and `/etc/strongswan.conf` as plain
   `environment.etc` entries. At eval time, list
   `tests/<suite>/<name>/hosts/<h>/etc/` recursively with `builtins.readDir`
   and set `environment.etc."<relpath>".source = lib.mkForce <path>` for each
   file. This covers `swanctl.conf`, `strongswan.conf` and any per-test
   `x509/`, `rsa/` directories. A host in `test.conf` with no `hosts/<h>`
   directory gets no overrides.
   - The upstream `strongswan.conf` replaces ours as a whole, including the
     `load_modular` plugin block and the `include /etc/strongswan.d/*.conf`
     in `basevpn-strongswan.nix`. The plugins named in its `load =` lines must
     be built in (see open question 5).
   - Upstream pretests start the daemon themselves, so set
     `systemd.services.strongswan-swanctl.wantedBy = lib.mkForce []`. The
     driver maps `strongswan` to that unit. The module's `ExecStartPost`
     (`swanctl --load-all`) matches what upstream does on start.
   - Pretest lines like `rm rsa/* x509/*` act on symlinks into the store;
     `rm` on a symlink works.
4. **Interpreter.** `driver.py` reads the three `.dat` files and dispatches
   each line to its machine:
   - pretest/posttest: `machine.succeed`/`execute`;
   - evaltest: run the command, compare with the regex, honour `YES`/`NO`;
   - `PH_IP_*` placeholders substituted from `topology.nix`;
   - `systemctl <verb> strongswan` mapped to `strongswan-swanctl.service`;
   - `expect-connection` shipped from `hosts/default/usr/local/bin`;
   - tcpdump started on `TCPDUMPHOSTS` before pretest, with `host::tcpdump`
     lines reading its output file, as `do-tests` does.
5. **Result.** Test fails on the first unmet `YES`/`NO`, printing the line,
   the command output and the regex. The per-test console log is kept as an
   output of the test derivation.

## What is possible and what is not

| Item | Verdict |
|---|---|
| Leave tests untouched | Yes. Read them by path from the strongSwan source. |
| One nix file per test | Not needed. Generated attribute per directory. |
| Run `do-tests` itself | No. It needs the UML/KVM guest images, ssh and `make-testing`. Replace it with `driver.py`. |
| Reuse `hosts/*/etc` | Yes, linked verbatim into `/etc` via `environment.etc` (no Nix parsing, no run-time copy). |
| Reuse `*.dat` | Yes, interpreted verbatim. |
| Firewall rules | Conflict, see open question 1. |
| Certificates | Needs `certs.nix`, see open question 2. |
| Tests needing radius/SQL/LDAP/DHCP | Skipped at first; each needs an extra service. |

## Open questions to settle first

1. **Firewall.** Upstream tests set rules with `iptables-restore <
   /etc/iptables.rules` and use `iptables`-based `updown`. The Nix hosts use
   an nft firewall from `nftFiles`. Options: (a) upstream mode disables the
   nft firewall and runs `iptables-nft`; (b) keep nft and skip the
   `iptables-restore` lines. Recommendation: (a), because the tests assume
   their own rules and `updown iptables` must work.
2. **Certificates.** Base-image certs come from `scripts/build-certs`, not the
   repository. Add `certs.nix` that runs it with the pki tool from our
   strongswan build and installs the result under `hosts/<h>/etc/swanctl`.
   Check how `build-certs` is invoked before relying on this.
3. **`/etc/strongswan.conf` and `/etc/swanctl`.** Checked in the source: the
   package uses `--sysconfdir=/etc` and the NixOS module installs both files
   through `environment.etc`, so `lib.mkForce` overrides work. Not yet tried
   in a build.
4. **Kernel config.** `basevpn-kernel` is a tiny config. Algorithm tests
   (`ikev2-algs`, etc.) need crypto modules that may be missing, so some tests
   will fail for kernel reasons. Use `overrides.nix` to list the options each
   needs, or build one wider kernel for the upstream suite.
5. **strongswan build.** Upstream `build-strongswan` enables many plugins and
   `leak-detective`. Check that our package has the plugins the `load =` lines
   in the `strongswan.conf` files ask for (`openssl`, `curl`, `revocation`,
   `kernel-netlink`, `updown`, `vici`).
6. **Cost.** One VM test per upstream test is simplest and isolated, but 157
   tests with up to 6 VMs each is slow. Run in CI by suite or by a filter,
   not as one `checks` build.

## Rollout

1. Driver plus one test: `ikev2/net2net-psk` (alice, moon, winnetou, sun, bob).
   Keep the hand-written `ipv4-03-net-2-net.nix` to compare.
2. Add `certs.nix`, then run `ikev2/rw-cert` (carol, dave, moon).
3. Enable discovery for all of `ikev2`; start with an allow-list of tests that
   pass, then widen it. Record failures with a reason in `overrides.nix`.
4. Add the skip categories one at a time (radius, then SQL, and so on).
5. Extend to the other suites (`ikev1`, `ipv6`, `route-based`, ...), which use
   the same file layout.
6. Add our own tests (per-CPU SAs, EESP, MUSE) as directories in the same
   upstream format, so the same driver runs them.

## Not verified

This plan comes from reading `do-tests` and the test files. Nothing has been
built or run, and the claims about how our strongswan package and the
`*-host.nix` modules behave are assumptions marked in the open questions.
