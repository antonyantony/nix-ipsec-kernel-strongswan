# IKEv2 Extended ESP (eesp) net-to-net test, based on:
# /home/a/git/strongswan/testing/tests/ikev2-eesp/net2net-psk
#
# Same as net-2-net-ipv4.nix, but IKE and the tunnel run over IPv6.
# alice and bob are connected via net-2-net gateways moon and sun.
# Authentication is PSK. eesp (protocol 49) with ESN is negotiated.
# Counters verify tunnel traffic in both directions after alice pings bob.
# alice/bob get an explicit IPv6 gateway here (the shared alice-host.nix and
# bob-host.nix omit it, see net-2-net-esp-ping-ipv6.nix).
#
# Addressing follows the strongSwan testing topology:
#
#   alice                      moon                        sun                      bob
#    eth1-------vlan_2-------eth1  eth2-------vlan_1------eth1  eth2-------vlan_3------eth1
#   fec1::10/16      fec1::1/16   fec0::1/16        fec0::2/16  fec2::1/16       fec2::10/16
{
  lib,
  pkgs,
  ...
}: let
  testConf = import ../../hosts/testing-conf.nix;
  topology = import ../../hosts/topology.nix;
  espLib = import ../../hosts/esp-counter-lib.nix {inherit lib pkgs;};

  alice = import ../../hosts/single-end-host.nix {
    inherit lib;
    config = {
      eth1 = {
        ipv4 = {
          address = topology.hosts.alice.ipv4;
          inherit (topology.nets.aliceNet.ipv4) prefixLength;
          gateway = topology.hosts.moon1.ipv4;
        };
        ipv6 = {
          address = topology.hosts.alice.ipv6;
          inherit (topology.nets.aliceNet.ipv6) prefixLength;
          gateway = topology.hosts.moon1.ipv6;
        };
      };
      vlan = [2];
    };
  };
  bob = import ../../hosts/single-end-host.nix {
    inherit lib;
    config = {
      eth1 = {
        ipv4 = {
          address = topology.hosts.bob.ipv4;
          inherit (topology.nets.bobNet.ipv4) prefixLength;
          gateway = topology.hosts.sun1.ipv4;
        };
        ipv6 = {
          address = topology.hosts.bob.ipv6;
          inherit (topology.nets.bobNet.ipv6) prefixLength;
          gateway = topology.hosts.sun1.ipv6;
        };
      };
      vlan = [3];
    };
  };

  aliceNet = topology.cidr topology.nets.aliceNet.ipv6;
  bobNet = topology.cidr topology.nets.bobNet.ipv6;
  sunIp = topology.hosts.sun.ipv6;
  moonIp = topology.hosts.moon.ipv6;

  eesp_proposals = ["aes256gcm16-esn64"];
  proposals = ["aes256gcm16-prfsha256-x25519"];
  version = 2;
  secret = "0sFpZAZqEN6Ti9sqt4ZP5EWcqx";

  eespFlows = [
    {
      name = "moon-to-sun";
      srcIp = moonIp;
      dstIp = sunIp;
    }
    {
      name = "sun-to-moon";
      srcIp = sunIp;
      dstIp = moonIp;
    }
  ];
in {
  name = "IKEv2 eesp net-2-net IPv6";
  defaults = {
    imports = [
      ../../../packages/kernel/basevpn-kernel.nix
      ../../../packages/strongswan/basevpn-strongswan.nix
      ../../../packages/strongswan/swanctl-parser-eesp.nix
    ];
  };
  nodes = {
    inherit alice bob;

    moon = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      moonHost = (import ../../hosts/moon-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate moonHost (lib.recursiveUpdate (espLib.mkEespCounters eespFlows) {
        boot.kernel.sysctl."net.core.xfrm_larval_drop" = 0;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections.sun_moon = {
              local_addrs = [moonIp];
              remote_addrs = [sunIp];
              local.main = {
                auth = "psk";
                id = moonIp;
              };
              remote.main = {
                auth = "psk";
                id = sunIp;
              };
              children.net = {
                local_ts = [aliceNet];
                remote_ts = [bobNet];
              };
              inherit version;
              inherit proposals;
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
        basevpn.strongswan.eesp.connections.sun_moon.net = eesp_proposals;
      });

    sun = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      sunHost = (import ../../hosts/sun-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate sunHost (lib.recursiveUpdate (espLib.mkEespCounters eespFlows) {
        boot.kernel.sysctl."net.core.xfrm_larval_drop" = 0;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections.sun_moon = {
              local_addrs = [sunIp];
              remote_addrs = [moonIp];
              local.main = {
                auth = "psk";
                id = sunIp;
              };
              remote.main = {
                auth = "psk";
                id = moonIp;
              };
              children.net = {
                local_ts = [bobNet];
                remote_ts = [aliceNet];
              };
              inherit version;
              inherit proposals;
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
        basevpn.strongswan.eesp.connections.sun_moon.net = eesp_proposals;
      });
  };
  testScript =
    testConf.preamble
    + ''
      start_all()

      for machine in [alice, moon, sun, bob]:
        machine.wait_for_unit("network-online.target", timeout=TIMEOUT_UNIT)

      for machine in [moon, sun]:
        machine.wait_for_unit("strongswan-swanctl.service", timeout=TIMEOUT_UNIT)

      moon.wait_until_succeeds("swanctl --initiate --child net 2>&1", timeout=TIMEOUT_SA)

      wait_for_sa(sun, "sun_moon")
      wait_for_sa(moon, "sun_moon")

      alice.wait_until_succeeds("ping -W 5 -c 1 -6 bob", timeout=TIMEOUT_PING)

      ${espLib.checkEespCounter "sun" "moon-to-sun"}
      ${espLib.checkEespCounter "sun" "sun-to-moon"}
      ${espLib.checkEespCounter "moon" "sun-to-moon"}
      ${espLib.checkEespCounter "moon" "moon-to-sun"}

      ${espLib.checkBlackCounters "moon" "moon-black-sun"}
      ${espLib.checkBlackCounters "sun" "sun-black-moon"}
    '';
}
