# NixOS Testing Plan: Upstream strongSwan + Linux Kernel

## Overview

This project tests upstream strongSwan and Linux kernel builds using NixOS virtual machine tests
(`pkgs.testers.runNixOSTest`). Tests spin up isolated VMs from the strongSwan reference topology
(moon, carol, alice, sun, bob, …) with custom kernel and strongSwan builds fetched from upstream
git refs.

## What Is Tested

- IKEv2 tunnel establishment (PSK, certificates)
- IPv4 and IPv6 roadwarrior and net-to-net scenarios
- iptables-based firewall rules inserted via strongSwan's `_updown` script
- Custom kernel builds with IPsec options enabled

## Known Limitation: Firewall Rules Require Reboot

NixOS applies networking and firewall configuration at **boot time**. This means that changing
firewall-related options in a NixOS module (e.g. `networking.firewall.enable`,
`networking.firewall.extraCommands`) takes effect only after a reboot of the VM.

### The Problem

Some test scenarios depend on the order in which the firewall is active:

- A host that **starts without a firewall** and then **enables it** mid-scenario cannot be
  represented by simply changing `networking.firewall.enable = true` and running
  `nixos-rebuild switch` — the new ruleset won't be applied until the host reboots.
- Similarly, initial firewall rules set via `extraCommands` are applied by the
  `firewall.service` unit at boot; dynamic additions (e.g. via strongSwan's updown script)
  happen at runtime, but the baseline state is frozen at boot.

### Impact

| Scenario | Affected? |
|---|---|
| Host starts with firewall disabled, later enables it | Yes — requires reboot |
| Host starts with firewall enabled, updown adds ESP rules | No — updown runs at runtime |
| Changing `allowedUDPPorts` on a running host | Yes — requires reboot |
| Inserting/flushing iptables rules manually at runtime | No — works without reboot |

### Workarounds

1. **Design tests around the boot-time state.** Define the final firewall configuration from the
   start and do not rely on toggling it mid-test. The current tests follow this approach.

2. **Use runtime iptables commands in the test script.** For scenarios that genuinely need a
   firewall state change, issue `machine.succeed("iptables ...")` directly from the Python test
   script instead of changing NixOS options.

3. **Split into separate test VMs.** If a scenario requires both "firewall off" and "firewall on"
   phases, model them as two distinct nodes or two separate test cases rather than one node that
   transitions.

4. **Reboot the VM in the test script.** NixOS tests support `machine.reboot()`. A configuration
   switch followed by a reboot can simulate the scenario, at the cost of longer test runtime.

## Running the Tests

```bash
# Run all tests with upstream sources
nix-build -A checks.x86_64-linux \
  --arg kernelUrl '"https://git.kernel.org/pub/scm/linux/kernel/git/torvalds/linux.git"' \
  --arg kernelRef '"master"'

# Run a single test interactively
nix-build -A checks.x86_64-linux.test-ipv4-01 && ./result/bin/nixos-test-driver
```

## Test Topology Reference

Mirrors the upstream strongSwan testing topology:

```
aliceNet (10.1.0.0/16)         sunMoonNet (192.168.0.0/24)      bobNet (10.2.0.0/16)
  alice (10.1.0.10) --- moon (192.168.0.1/10.1.0.1) --- sun (192.168.0.2/10.2.0.1) --- bob (10.2.0.10)
  venus (10.1.0.20)      |                                  |
                       carol (192.168.0.100)              dave (192.168.0.200)
                       winnetou (192.168.0.150)
```
