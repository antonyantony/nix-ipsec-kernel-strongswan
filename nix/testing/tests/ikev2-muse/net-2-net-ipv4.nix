# MUSE (draft-antony-ipsecme-muse, "Multiple UDP Source ports for ESP in UDP
# Encapsulation") net-to-net test, based on the existing per-CPU CHILD_SA
# test at /home/a/git/strongswan/testing/tests/ikev2/per-cpu-sas-encap, but
# lightweight: only enough to establish the per-resource CHILD_SAs and prove
# their Ephemeral Source Port actually took effect, not the full rekey
# exercise the original test covers.
#
# per_cpu_sas = encap is a native, already-upstream swanctl option: each
# node distributes traffic across its own (cores - 1) CPUs (one handles the
# Fallback SA), each with its own randomized, unnegotiated per-CPU source
# port. per_cpu_sas = muse is the new value this test exercises (set via
# swanctl-parser-muse.nix, since it isn't in nixpkgs' own per_cpu_sas enum
# yet): negotiated in IKE_AUTH, whichever side locally initiates a given
# per-resource CREATE_CHILD_SA picks a real Ephemeral Source Port and sends
# it from there; the other side learns the port from the packet itself.
# Both sides then install that per-resource CHILD_SA's SAs with an
# asymmetric, non-4500 port on exactly one side of each direction (see
# child_sa.c's install_internal() -- initiator's own port differs from its
# usual 4500, responder keeps 4500 for its own side). Since moon and sun
# each independently initiate their own local per-CPU flows, which side
# ends up as initiator (and so gets the Ephemeral Source Port) for any
# given per-resource CHILD_SA isn't deterministic.
#
# alice pinging bob triggers moon's trap policy (acquire), which creates
# the per-resource CHILD_SAs alongside the always-on Fallback SA.
#
#   alice                      moon                        sun                      bob
#    eth1-------vlan_2-------eth1  eth2-------vlan_1------eth1  eth2-------vlan_3------eth1
#   10.1.0.10/16     10.1.0.1/16  192.168.0.1/24    192.168.0.2/24  10.2.0.1/16    10.2.0.10/16
{
  lib,
  pkgs,
  ...
}: let
  testConf = import ../../hosts/testing-conf.nix;
  topology = import ../../hosts/topology.nix;
  alice = (import ../../hosts/alice-host.nix) {inherit lib;};
  bob = (import ../../hosts/bob-host.nix) {inherit lib;};

  aliceNet = topology.cidr topology.nets.aliceNet.ipv4;
  bobNet = topology.cidr topology.nets.bobNet.ipv4;
  sunIp = topology.hosts.sun.ipv4;
  moonIp = topology.hosts.moon.ipv4;

  version = 2;
  secret = "0sFpZAZqEN6Ti9sqt4ZP5EWcqx";
  esp_proposals = ["aes128gcm128-x25519"];
  proposals = ["aes128gcm128-prfsha256-x25519"];
in {
  name = "IKEv2 MUSE net-2-net IPv4";
  defaults = {
    imports = [
      ../../../packages/kernel/basevpn-kernel.nix
      ../../../packages/strongswan/basevpn-strongswan.nix
      ../../../packages/strongswan/swanctl-parser-muse.nix
    ];
  };
  nodes = {
    inherit alice bob;

    moon = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      moonHost = (import ../../hosts/moon-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate moonHost {
        basevpn.firewall.nftFiles = [
          ../../hosts/nft/moon-black-sun-udp-epheremal.nft
          ../../hosts/nft/moon-black-sun.nft
          ../../hosts/nft/moon-red-alice-bob.nft
        ];
        # 4 vCPUs so the per-CPU distribution logic actually has multiple
        # CPUs to distribute across (default test VMs are single-core).
        virtualisation.cores = 4;
        # basevpn-strongswan.nix loads both socket-default and
        # socket-dynamic for every test (shared plugin list). Only
        # socket-dynamic can send a control message from an arbitrary
        # local port (needed for the Ephemeral Source Port mechanism);
        # socket-default silently falls back to its fixed 4500 socket for
        # anything else. Disabling socket-default here (via the
        # /etc/strongswan.d/*.conf override basevpn-strongswan.nix already
        # documents) only affects this test's nodes.
        environment.etc."strongswan.d/muse-socket.conf".text = ''
          charon {
            plugins {
              socket-default {
                load = no
              }
            }
          }
        '';
        environment.systemPackages = [strongswan];
        basevpn.strongswan.udpMultiport.connections.sun_moon = ["net"];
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
      sunHost = (import ../../hosts/sun-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate sunHost {
        basevpn.firewall.nftFiles = [
          ../../hosts/nft/sun-black-moon-udp-epheremal.nft
          ../../hosts/nft/sun-black-moon.nft
          ../../hosts/nft/sun-red-bob-alice.nft
        ];
        virtualisation.cores = 4;
        # See moon's node config above: only socket-dynamic can send from
        # an arbitrary local port, so disable socket-default here too.
        environment.etc."strongswan.d/muse-socket.conf".text = ''
          charon {
            plugins {
              socket-default {
                load = no
              }
            }
          }
        '';
        environment.systemPackages = [strongswan];
        basevpn.strongswan.udpMultiport.connections.sun_moon = ["net"];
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

      for machine in [alice, moon, sun, bob]:
        machine.wait_for_unit("network-online.target", timeout=TIMEOUT_UNIT)

      # Catches udp_ephemeral_source_port being configured (swanctl.conf) but
      # rejected/ignored by a build that doesn't actually have the option
      # wired up -- would otherwise only surface later as "looks the same as
      # unnegotiated per_cpu_sas=encap".
      for machine in [moon, sun]:
        machine.wait_for_unit("strongswan-swanctl.service", timeout=TIMEOUT_UNIT)

      # Triggers moon's trap policy (acquire), creating the Fallback SA plus,
      # since both peers negotiated the extension, per-resource CHILD_SAs
      # with an Ephemeral Source Port. per_cpu_sas=encap distributes traffic
      # across the node's other CPUs (cores - 1, one CPU handles the
      # Fallback SA), and both moon and sun independently initiate their own
      # local per-CPU flows, so the exact per-resource count is symmetric
      # per node but not attributable to a single "acquire" 1:1.
      alice.wait_until_succeeds("ping -c 1 bob", timeout=TIMEOUT_PING)

      wait_for_sa(moon, "sun_moon")
      wait_for_sa(sun, "sun_moon")

      # At least two CHILD_SAs per side: the Fallback SA plus one or more
      # per-resource SAs, one per distinct (CPU, flow-hash) acquire that
      # actually fired. per_cpu_sas=encap distributes across the node's
      # other (cores - 1) CPUs, but alice's ping above may retry several
      # times before succeeding (each retry can land on a different vCPU
      # and trigger its own acquire), so the exact per-resource count isn't
      # deterministic run to run -- only that at least one exists is
      # asserted. swanctl --list-sas --raw puts one IKE_SA (with all its
      # nested child-sas) on a single line, so count occurrences within
      # that line rather than matching lines. The per-resource
      # CREATE_CHILD_SA exchanges land asynchronously after the IKE_SA
      # itself is ESTABLISHED, so this polls rather than checking once
      # immediately after wait_for_sa().
      for machine in [moon, sun]:
        machine.wait_until_succeeds(
          "[ $(swanctl --list-sas --raw 2>/dev/null | grep -o 'name=net ' | wc -l) -ge 2 ]",
          timeout=TIMEOUT_SA,
        )
        machine.succeed(
          "swanctl --list-sas --raw 2>/dev/null | grep -q 'per-cpu-sas=yes'"
        )

      # The actual feature under test. Note the pre-existing, unnegotiated
      # per_cpu_sas=encap mechanism *also* randomizes every SA's own
      # outbound source port, so nothing here uses a literal 4500/4500
      # pair -- checking for that would be testing the wrong thing. The
      # unambiguous, mechanism-specific signal is the destination port
      # instead: only this new code ever sets a non-4500 dport (the old
      # mechanism only ever randomizes sport, per child_sa.c's
      # install_internal()). There should be exactly 2 UDP-encap'd XFRM
      # states (in/out) per CHILD_SA -- both counts are read in the same
      # shell invocation (not as two separate polls) since a per-resource
      # CREATE_CHILD_SA can still land between them, and retried since a
      # later one can still be in flight when this first runs. At least
      # one state has a dport in the dynamic range -- whichever
      # per-resource CHILD_SAs this host ended up initiating (and so got
      # the Ephemeral Source Port for), be it the initiator's inbound bind
      # or the responder's outbound target. The exact count isn't asserted
      # since it depends on which side of each per-resource SA this host
      # initiated, which isn't deterministic across both peers
      # independently distributing their own local per-CPU flows.
      for machine in [moon, sun]:
        machine.wait_until_succeeds(
          "n=$(swanctl --list-sas --raw 2>/dev/null | grep -o 'name=net ' | wc -l); "
          "x=$(ip xfrm state | grep -c 'encap type espinudp'); "
          "[ \"$x\" -eq $((2 * n)) ]",
          timeout=TIMEOUT_SA,
        )
        machine.succeed(
          "[ $(ip xfrm state | grep 'encap type espinudp' | "
          "awk '{for (i=1;i<=NF;i++) if ($i==\"dport\" && $(i+1)+0>=49152) c++} "
          "END{print c+0}') -ge 1 ]"
        )
    '';
}
