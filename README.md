# NixOS Testing

## Run

### Run all tests

```
nix-build
nix-build -A checks.tests
```

### Run a specific test

```
nix-build -A checks.tests.ipv4-01
```

### Run debug -- driverInteractive

```
nix-build -A checks.tests.ipv4-01.driverInteractive
./result/bin/nixos-test-driver
```

Then in the Python REPL:

```python
start_all()
# wait for services to come up
print(carol.execute("ping -W 1 -4 -f -c 1 alice"))
```

### Run the tests against upstream kernel trees

The stock tests can also be run against the
upstream kernel trees.

```
# https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec.git branch master
nix-build -A checks.tests.ipsec-git

# https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec-next.git branch master
nix-build -A checks.tests.ipsec-next-git
```

These will also run "Mixed kernels: sun on a stable kernel" (see below).

A single test from one of these targets:

```
nix-build -A checks.tests.ipsec-next-git.ipv4-01
```

### Mixed kernels: sun on a stable kernel

`nix-build -A checks.tests.ipsec-git` and `-A checks.tests.ipsec-next-git`
also run these (as `ipsec-git.sun-stable` and `ipsec-next-git.sun-stable`).
They can be run on their own as well. Same as above, but `sun` runs a stable kernel while the other nodes use the
ipsec / ipsec-next kernel. Tests without a `sun` node are unchanged.

```
nix-build -A checks.tests.ipsec-git-sun-stable
nix-build -A checks.tests.ipsec-next-git-sun-stable
```

The stable kernel defaults to
`https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git` branch
`linux-7.3.y`. Override with:

```
nix-build -A checks.tests.ipsec-git-sun-stable \
  --argstr stableKernelUrl https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git \
  --argstr stableKernelRef linux-6.12.y
```

How it works:

- `runTestKernelSunStable` (in `nix/testing/tests/all-tests.nix`) sets the
  kernel for all nodes, then overrides `nodes.sun.basevpn.kernel` with the
  stable url/ref, only if the test defines a `sun` node.
- The stock tests are listed once (`stockTests`) and applied to each
  runner, so only the kernel differs between targets.
- `ipsec-git` and `ipsec-next-git` carry a nested `sun-stable` set with
  `recurseForDerivations`, so building them also builds the mixed-kernel
  variant. Plain `nix-build` does not recurse into them.

### Run development tests

Tests that are to new features or bugs  (EESP, MUSE, per-CPU SAs) are under
`checks.dev` and are not built by plain `nix-build`:

```
nix-build -A checks.dev
nix-build -A checks.dev.per-cpu-sas-encap
```

## Use ccache for kernel builds

To use `ccache` the directory `/nix/var/cache/ccache` has to be created:

    sudo mkdir -m0770 /nix/var/cache/ccache
    sudo chown root:nixbld /nix/var/cache/ccache

and added to the file `/etc/nix/nix.conf`:

    extra-sandbox-paths = /nix/var/cache/ccache

If the directory does not exist or has the wrong permission, the use of
`ccache` will be disabled automatically.
