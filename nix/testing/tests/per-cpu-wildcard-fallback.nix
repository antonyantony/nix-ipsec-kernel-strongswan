# Test that a wildcard-source fallback SA carries traffic while a per-CPU
# acquire of the same CPU is pending (xfrm_state_find() wildcard walk).
#
# moon has a static ESP state with source 0.0.0.0 (the fallback, no CPU) and
# the same reqid as the per_cpu_sas = encap policy. CREATE_CHILD_SA is dropped
# on sun, so the acquire for CPU 0 stays pending.
# - the first packet from CPU 0 finds the fallback, creates the acquire and is dropped.
# - the next packets from CPU 0 see the pending acquire in the exact-source
#   walk. They must still find the wildcard-source fallback SA and use it.
#
# Fails without "look for a wildcard source SA while an acquire is pending".
# Needs SMP (runSmpTest) so the pings can be pinned.

{
  lib,
  pkgs,
  ...
}: let
  testConf = import ../hosts/testing-conf.nix;
  topology = import ../hosts/topology.nix;
  bobHost = (import ../hosts/bob-host.nix) {inherit lib;};

  aliceNet = topology.cidr topology.nets.aliceNet.ipv4;
  bobNet = topology.cidr topology.nets.bobNet.ipv4;
  sunIp = topology.hosts.sun.ipv4;
  moonIp = topology.hosts.moon.ipv4;
  moon1Ip = topology.hosts.moon1.ipv4;
  bobIp = topology.hosts.bob.ipv4;

  version = 2;
  secret = "0sFpZAZqEN6Ti9sqt4ZP5EWcqx";
  esp_proposals = ["aes128gcm128-x25519"];
  proposals = ["aes128gcm128-prfsha256-x25519"];
in {
  name = "IKEv2 per-cpu-sas=encap wildcard-source fallback SA net-2-net IPv4";
  defaults = {
    imports = [
      ../../packages/kernel/basevpn-kernel.nix
      ../../packages/strongswan/basevpn-strongswan.nix
    ];
  };
  nodes = {
    bob = {pkgs, ...}:
      lib.recursiveUpdate bobHost {
        environment.systemPackages = [pkgs.tcpdump];
      };

    moon = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      moonHost = (import ../hosts/moon-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate moonHost {
        basevpn.firewall.nftFiles = [
          ../hosts/nft/moon-black-sun-udp-epheremal.nft
          ../hosts/nft/moon-black-sun.nft
          ../hosts/nft/moon-red-alice-bob.nft
        ];
        virtualisation.cores = 4;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections = {
              sun_moon = {
                local_addrs = [moonIp];
                remote_addrs = [sunIp];
                local.main.auth = "psk";
                remote.main.auth = "psk";
                encap = true;
                children.net = {
                  local_ts = [aliceNet];
                  remote_ts = [bobNet];
                  start_action = "trap";
                  per_cpu_sas = "encap";
                  reqid = 7;
                  inherit esp_proposals;
                };
                inherit version;
                inherit proposals;
              };
            };
            secrets = {
              ike.sun = {
                id.main = sunIp;
                inherit secret;
              };
              ike.moon = {
                id.main = moonIp;
                inherit secret;
              };
            };
          };
        };
      };

    sun = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      sunHost = (import ../hosts/sun-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate sunHost {
        basevpn.firewall.nftFiles = [
          ../hosts/nft/sun-black-moon-udp-epheremal.nft
          ../hosts/nft/sun-black-moon.nft
          ../hosts/nft/sun-red-bob-alice.nft
          ../hosts/nft/sun-drop-create-child-sa.nft
        ];
        virtualisation.cores = 4;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections = {
              sun_moon = {
                local_addrs = [sunIp];
                remote_addrs = [moonIp];
                local.main.auth = "psk";
                remote.main.auth = "psk";
                encap = true;
                children.net = {
                  local_ts = [bobNet];
                  remote_ts = [aliceNet];
                  start_action = "trap";
                  per_cpu_sas = "encap";
                  reqid = 7;
                  inherit esp_proposals;
                };
                inherit version;
                inherit proposals;
              };
            };
            secrets = {
              ike.sun = {
                id.main = sunIp;
                inherit secret;
              };
              ike.moon = {
                id.main = moonIp;
                inherit secret;
              };
            };
          };
        };
      };
  };

  testScript =
    testConf.preamble
    + ''

      start_all()

      for machine in [moon, sun, bob]:
        machine.wait_for_unit("network-online.target", timeout=TIMEOUT_UNIT)

      for machine in [moon, sun]:
        machine.wait_for_unit("strongswan-swanctl.service", timeout=TIMEOUT_UNIT)

      def larvals(m):
        return int(m.succeed("ip xfrm state | grep -c 'spi 0x00000000' || true").strip())

      # packets sent with the static wildcard-source SA (spi 0x1000)
      def fallback_packets():
        out = moon.succeed("ip -s xfrm state")
        block = re.search(r"spi 0x00001000.*?(?=\nsrc |\Z)", out, re.S)
        assert block is not None, "static fallback SA missing"
        found = re.search(r"(\d+)\(bytes\), (\d+)\(packets\)", block.group(0))
        assert found is not None, f"no counters in: {block.group(0)}"
        return int(found.group(2))

      with subtest("hold CREATE_CHILD_SA, bring up IKE_SA and the fallback SA"):
        sun.succeed("nft -f ${../hosts/nft/sun-drop-create-child-sa.nft}")
        # One packet only, on CPU 1: it triggers the IKE_SA and no per-CPU acquire.
        moon.execute("taskset -c 1 ping -c 1 -W 1 -I ${moon1Ip} ${bobIp}")
        for m in [moon, sun]:
          m.wait_until_succeeds("swanctl --list-sas | grep -q 'sun_moon.*ESTABLISHED'", timeout=TIMEOUT_SA)
        moon.wait_until_succeeds("taskset -c 1 ping -c 1 -W 1 -I ${moon1Ip} ${bobIp}", timeout=30)

      with subtest("replace the fallback SA by one with a wildcard source"):
        # The policy keeps its CPU-acquire flag, only the state changes.
        print(moon.succeed("ip xfrm state; ip xfrm policy | grep -A3 'dir out'"))
        moon.succeed("ip xfrm state flush proto esp")
        moon.succeed(
          "ip xfrm state add src 0.0.0.0 dst ${sunIp} proto esp spi 0x1000 reqid 7 mode tunnel "
          "aead 'rfc4106(gcm(aes))' 0x00112233445566778899aabbccddeeff00112233 128 "
          "sel src 0.0.0.0/0 dst 0.0.0.0/0"
        )

      with subtest("first packet from CPU 0 starts the acquire"):
        moon.execute("taskset -c 0 ping -c 1 -W 1 -I ${moon1Ip} ${bobIp}")
        moon.wait_until_succeeds("test \"$(ip xfrm state | grep -c 'spi 0x00000000')\" -ge 1", timeout=30)
        print(f"larvals: {larvals(moon)}")

      with subtest("further packets from CPU 0 use the wildcard-source fallback SA"):
        before = fallback_packets()
        print(moon.succeed("uname -r -v"))
        # A different TOS per packet: the flow cache would otherwise reuse the
        # bundle of the first packet and xfrm_state_find() is not called again.
        for tos in [4, 8, 12, 16, 20]:
          moon.execute(f"taskset -c 0 ping -c 1 -W 1 -Q {tos} -I ${moon1Ip} ${bobIp}")
        after = fallback_packets()
        print(f"fallback SA packets: {before} -> {after}, larvals: {larvals(moon)}")
        print(moon.succeed("ip -s xfrm state; ip xfrm policy; grep -vP '\\t0$' /proc/net/xfrm_stat || true"))
        assert after - before >= 5, f"wildcard-source fallback SA carried {after - before} packets, expected 5"
    '';
}
