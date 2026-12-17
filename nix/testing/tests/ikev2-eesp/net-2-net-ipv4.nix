# IKEv2 Extended ESP (eesp) net-to-net test, based on:
# /home/a/git/strongswan/testing/tests/ikev2-eesp/net2net-psk
#
# alice and bob are connected via net-2-net gateways moon and sun.
# Authentication is PSK. eesp (protocol 49) with ESN is negotiated.
# Counters verify tunnel traffic in both directions after alice pings bob.
#
# Addressing follows the strongSwan testing topology:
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
  espLib = import ../../hosts/esp-counter-lib.nix {inherit lib pkgs;};
  alice = (import ../../hosts/alice-host.nix) {inherit lib;};
  bob = (import ../../hosts/bob-host.nix) {inherit lib;};

  aliceNet = topology.cidr topology.nets.aliceNet.ipv4;
  bobNet = topology.cidr topology.nets.bobNet.ipv4;
  sunIp = topology.hosts.sun.ipv4;
  moonIp = topology.hosts.moon.ipv4;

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
  name = "IKEv2 eesp net-2-net IPv4";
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

      alice.wait_until_succeeds("ping -c 1 bob", timeout=TIMEOUT_PING)

      ${espLib.checkEespCounter "sun" "moon-to-sun"}
      ${espLib.checkEespCounter "sun" "sun-to-moon"}
      ${espLib.checkEespCounter "moon" "sun-to-moon"}
      ${espLib.checkEespCounter "moon" "moon-to-sun"}

      ${espLib.checkBlackCounters "moon" "moon-black-sun"}
      ${espLib.checkBlackCounters "sun" "sun-black-moon"}
    '';
}
