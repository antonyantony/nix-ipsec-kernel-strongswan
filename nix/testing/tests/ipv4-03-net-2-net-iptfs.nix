# This strongswan-swanctl test is based on:
# https://www.strongswan.org/testing/testresults/swanctl/rw-psk-ipv4/index.html
# https://github.com/strongswan/strongswan/tree/master/testing/tests/swanctl/rw-psk-ipv4
#
# alice and bob are connected via net-2-net gateways moon and sun using IP-TFS.
# Authentication is pre-shared keys with IPv4 addresses.
# ESP counters verify tunnel traffic in both directions after alice pings bob.
#
# Addressing follows the strongSwan testing topology
# (https://github.com/strongswan/strongswan/tree/master/testing):
#
#   alice                      moon                        sun                      bob
#    eth1-------vlan_2-------eth1  eth2-------vlan_1------eth1  eth2-------vlan_3------eth1
#   10.1.0.10/16     10.1.0.1/16  192.168.0.1/24    192.168.0.2/24  10.2.0.1/16    10.2.0.10/16
#
# See the NixOS manual for how to run this test:
# https://nixos.org/nixos/manual/index.html#sec-running-nixos-tests-interactively
{
  lib,
  pkgs,
  ...
}: let
  testConf = import ../hosts/testing-conf.nix;
  topology = import ../hosts/topology.nix;
  espLib = import ../hosts/esp-counter-lib.nix {inherit lib pkgs;};
  alice = (import ../hosts/alice-host.nix) {inherit lib;};
  bob = (import ../hosts/bob-host.nix) {inherit lib;};

  # Shared VPN settings:
  aliceNet = topology.cidr topology.nets.aliceNet.ipv4;
  bobNet = topology.cidr topology.nets.bobNet.ipv4;
  sunIp = topology.hosts.sun.ipv4;
  moonIp = topology.hosts.moon.ipv4;

  espFlows = [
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

  version = 2;
  secret = "0sFpZAZqEN6Ti9sqt4ZP5EWcqx";
  esp_proposals = ["aes128gcm128-x25519"];
  proposals = ["aes128gcm128-prfsha256-x25519"];
in {
  name = "IPsec test net-2-net iptfs";
  defaults = {
    imports = [
      ../../packages/kernel/basevpn-kernel.nix
      ../../packages/strongswan/basevpn-strongswan.nix
      ../../packages/strongswan/swanctl-parser-iptfs.nix
    ];
  };
  nodes = {
    inherit alice;

    moon = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      moonHost = (import ../hosts/moon-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate moonHost (lib.recursiveUpdate (espLib.mkEspCounters espFlows) {
        environment.systemPackages = [strongswan];
        basevpn.strongswan.iptfs.connections.sun_moon = ["net"];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections = {
              sun_moon = {
                local_addrs = [moonIp];
                remote_addrs = [sunIp];
                local.main.auth = "psk";
                remote.main.auth = "psk";
                children.net = {
                  local_ts = [aliceNet];
                  remote_ts = [bobNet];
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
      });

    sun = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      sunHost = (import ../hosts/sun-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate sunHost (lib.recursiveUpdate (espLib.mkEspCounters espFlows) {
        environment.systemPackages = [strongswan];
        basevpn.strongswan.iptfs.connections.sun_moon = ["net"];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections = {
              sun_moon = {
                local_addrs = [sunIp];
                remote_addrs = [moonIp];
                local.main.auth = "psk";
                remote.main.auth = "psk";
                children.net = {
                  local_ts = [bobNet];
                  remote_ts = [aliceNet];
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
      });

    inherit bob;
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

      alice.wait_until_succeeds("ping -W 5 -c 1 bob", timeout=TIMEOUT_SA)

      ${espLib.checkEspCounter "sun" "moon-to-sun"}
      ${espLib.checkEspCounter "sun" "sun-to-moon"}
      ${espLib.checkEspCounter "moon" "sun-to-moon"}
      ${espLib.checkEspCounter "moon" "moon-to-sun"}
    '';
}
