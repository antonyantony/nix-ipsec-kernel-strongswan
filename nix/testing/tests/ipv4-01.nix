# This strongswan-swanctl test is based on:
# https://www.strongswan.org/testing/testresults/swanctl/rw-psk-ipv4/index.html
# https://github.com/strongswan/strongswan/tree/master/testing/tests/swanctl/rw-psk-ipv4
#
# Roadwarrior carol connects to gateway moon using PSK and IPv4 addresses.
# After the tunnel is up, carol pings alice (behind moon) and ESP counters
# verify that traffic flows through the tunnel in both directions.
#
# Addressing follows the strongSwan testing topology:
#
#   alice                      moon                        carol
#    eth1-------vlan_2-------eth1  eth2-------vlan_1------eth1
#   10.1.0.10/16     10.1.0.1/16  192.168.0.1/24    192.168.0.100/24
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

  aliceNet = topology.cidr topology.nets.aliceNet.ipv4;
  moonIp = topology.hosts.moon.ipv4;
  carolIp = topology.hosts.carol.ipv4;

  espFlows = [
    {
      name = "carol-to-moon";
      srcIp = carolIp;
      dstIp = moonIp;
    }
    {
      name = "moon-to-carol";
      srcIp = moonIp;
      dstIp = carolIp;
    }
  ];

  version = 2;
  secret = "0sFpZAZqEN6Ti9sqt4ZP5EWcqx";
  esp_proposals = ["aes128gcm128-x25519"];
  proposals = ["aes128gcm128-prfsha256-x25519"];
in {
  name = "IPsec test rw-psk-ipv4";
  defaults = {
    networking.firewall.enable = lib.mkDefault true;
    networking.nftables.enable = true;
    imports = [
      ../../packages/kernel/basevpn-kernel.nix
      ../../packages/strongswan/basevpn-strongswan.nix
    ];
  };
  nodes = {
    inherit alice;

    carol = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      carolHost = (import ../hosts/carol-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate carolHost (lib.recursiveUpdate (espLib.mkEspCounters espFlows) {
        boot.kernel.sysctl."net.core.xfrm_larval_drop" = 0;
        boot.kernel.sysctl."net.ipv4.conf.all.rp_filter" = 0;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections.home = {
              local_addrs = [carolIp];
              remote_addrs = [moonIp];
              local.main = {
                auth = "psk";
                id = carolIp;
              };
              remote.main = {
                auth = "psk";
                id = moonIp;
              };
              children.home = {
                remote_ts = [aliceNet];
                inherit esp_proposals;
              };
              inherit version;
              inherit proposals;
            };
            secrets.ike.moon = {
              id.main = moonIp;
              inherit secret;
            };
          };
        };
      });

    moon = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      moonHost = (import ../hosts/moon-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate moonHost (lib.recursiveUpdate (espLib.mkEspCounters espFlows) {
        boot.kernel.sysctl."net.core.xfrm_larval_drop" = 0;
        boot.kernel.sysctl."net.ipv4.conf.all.rp_filter" = 0;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections.rw = {
              local_addrs = [moonIp];
              local.main.auth = "psk";
              remote.main.auth = "psk";
              children.net = {
                local_ts = [aliceNet];
                inherit esp_proposals;
              };
              inherit version;
              inherit proposals;
            };
            secrets.ike.carol = {
              id.main = carolIp;
              inherit secret;
            };
          };
        };
      });
  };
  testScript =
    testConf.preamble
    + ''
      start_all()

      for machine in [alice, moon, carol]:
        machine.wait_for_unit("network-online.target", timeout=TIMEOUT_UNIT)

      for machine in [carol, moon]:
        machine.wait_for_unit("strongswan-swanctl.service", timeout=TIMEOUT_UNIT)

      carol.succeed("swanctl --initiate --child home --ike home 2>&1")

      wait_for_sa(carol, "home")
      wait_for_sa(moon, "rw")

      carol.wait_until_succeeds("ping -W 5 -c 1 alice", timeout=TIMEOUT_PING)

      ${espLib.checkEspCounter "carol" "carol-to-moon"}
      ${espLib.checkEspCounter "carol" "moon-to-carol"}
      ${espLib.checkEspCounter "moon" "carol-to-moon"}
      ${espLib.checkEspCounter "moon" "moon-to-carol"}
    '';
}
