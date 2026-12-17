# Test per_cpu_sas = encap (RFC 9611) while the per-CPU CREATE_CHILD_SA is held.
# Same scenario as upstream-tests/ikev2/per-cpu-child-sa-delayed.
#
# Every CREATE_CHILD_SA (IKE exchange type 36) is dropped by nft on sun
# (hosts/nft/sun-drop-create-child-sa.nft), in both directions, so the
# per-CPU acquires stay pending. Pings are pinned with taskset and sent from
# moon's own tunnel address to bob.
#
# While the acquires are pending:
# - the first ping is lost while the IKE_SA comes up.
# - the first packet on CPU 1 and a second packet on CPU 1 (acquire already
#   pending) arrive at bob via the fallback SA.
# - pings from CPU 2 arrive at bob with 0% loss.
# - no child SA bound to a CPU exists.
#
# Then the drop is removed and the IKE retransmission completes:
# - the per-CPU SA for CPU 1 appears on moon and sun.
# - CPU 2 had no acquire of its own while CPU 1's was pending. Its next ping
#   must arrive and start an acquire, and CPU 2 gets its own SA.
#
# Needs SMP (runSmpTest) so the pings can be pinned to CPUs other than 0.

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
  name = "IKEv2 per-cpu-sas=encap CREATE_CHILD_SA delayed net-2-net IPv4";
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

      def dump_state():
        for m in [moon, sun]:
          print(f"=== {m.name} ===")
          print(m.succeed("swanctl --list-sas; ip xfrm state; grep -vP '\\t0$' /proc/net/xfrm_stat || true"))
        print("=== sun ike-drop ===")
        print(sun.succeed("nft list  counters"))

      def pcpu_sas(m, cpu):
        return m.execute(f"swanctl --list-sas --raw 2>/dev/null | grep -q 'cpu={cpu}'")[0] == 0

      with subtest("first ping triggers the IKE_SA"):
        # Lost: the acquire drops it on moon (XfrmOutNoStates), nothing is sent in clear.
        moon.execute("ping -c 2 -W 1 -I ${moon1Ip} ${bobIp}")
        for m in [moon, sun]:
          m.wait_until_succeeds(
            "swanctl --list-sas | grep -q 'sun_moon.*ESTABLISHED'", timeout=TIMEOUT_SA
          )

      with subtest("first and second packet on CPU 1 use the fallback SA"):
        moon.succeed("taskset -c 1 ping -c 1 -W 2 -I ${moon1Ip} ${bobIp}")
        # acquire for CPU 1 is pending now, this packet must not be dropped
        moon.succeed("taskset -c 1 ping -c 1 -W 2 -I ${moon1Ip} ${bobIp}")

      with subtest("CPU 2 pings over the fallback SA while CPU 1's acquire is pending"):
        ok = moon.execute("taskset -c 2 ping -f -c 8 -W 9 -I ${moon1Ip} ${bobIp} | grep -q ' 0% packet loss'")[0] == 0
        dump_state()
        assert ok, "pings from CPU 2 lost packets"

      with subtest("no per-CPU SA exists while CREATE_CHILD_SA is held"):
        for m in [moon, sun]:
          for cpu in range(4):
            assert not pcpu_sas(m, cpu), f"{m.name}: per-CPU SA for cpu {cpu} exists"
        sun.succeed("nft list counter inet ike-drop dropped | grep -q 'packets [1-9]'")

      with subtest("release CREATE_CHILD_SA, per-CPU SA for CPU 1 is created"):
        sun.succeed("nft delete table inet ike-drop")
        # IKE retransmission, first retry after ~4s
        for m in [moon, sun]:
          m.wait_until_succeeds("swanctl --list-sas --raw 2>/dev/null | grep -q 'cpu=1'", timeout=60)

      with subtest("CPU 2 gets its own SA after its next packet"):
        moon.succeed("taskset -c 2 ping -c 1 -W 2 -I ${moon1Ip} ${bobIp}")
        moon.wait_until_succeeds("swanctl --list-sas --raw 2>/dev/null | grep -q 'cpu=2'", timeout=60)
        dump_state()
    '';
}
