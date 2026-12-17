# This strongswan-swanctl test is based on:
# https://www.strongswan.org/testing/testresults/ipv6/net2net-ikev2/index.html
#
# Net-to-net gateway pair (moon/sun) connecting alice's and bob's IPv6 networks.
# Authentication is PSK with IPv6 addresses. After the tunnel is up, alice
# pings bob.
#
# Addressing follows the strongSwan testing topology:
#
#   alice                      moon                        sun                      bob
#    eth1-------vlan_2-------eth1  eth2-------vlan_1------eth1  eth2-------vlan_3------eth1
#   fec1::10/16      fec1::1/16   fec0::1/16        fec0::2/16  fec2::1/16       fec2::10/16
#
# See the NixOS manual for how to run this test:
# https://nixos.org/nixos/manual/index.html#sec-running-nixos-tests-interactively
{lib, ...}: let
  testConf = import ../hosts/testing-conf.nix;
  topology = import ../hosts/topology.nix;
  # alice and bob need IPv6 gateways for this test; the shared host files
  # omit them to avoid IPv6 being preferred over IPv4 in the IPv4 tests.
  alice = import ../hosts/single-end-host.nix {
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
  bob = import ../hosts/single-end-host.nix {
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
  moonIp = topology.hosts.moon.ipv6;
  sunIp = topology.hosts.sun.ipv6;

  version = 2;
  secret = "0sFpZAZqEN6Ti9sqt4ZP5EWcqx";
  esp_proposals = ["aes128gcm128-x25519"];
  proposals = ["aes128gcm128-prfsha256-x25519"];
in {
  name = "IPsec test net-2-net IPv6";
  defaults = {
    networking.firewall.enable = lib.mkDefault true;
    networking.nftables.enable = true;
    imports = [
      ../../packages/kernel/basevpn-kernel.nix
      ../../packages/strongswan/basevpn-strongswan.nix
    ];
  };
  nodes = {
    inherit alice bob;

    moon = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      moonHost = (import ../hosts/moon-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate moonHost {
        boot.kernel.sysctl."net.core.xfrm_larval_drop" = 0;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections.moon_sun = {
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
                inherit esp_proposals;
              };
              inherit version;
              inherit proposals;
            };
            secrets.ike.sun = {
              id.main = sunIp;
              inherit secret;
            };
            secrets.ike.moon = {
              id.main = moonIp;
              inherit secret;
            };
          };
        };
      };

    sun = {config, ...}: let
      strongswan = config.services.strongswan-swanctl.package;
      sunHost = (import ../hosts/sun-host.nix) {inherit lib;};
    in
      lib.recursiveUpdate sunHost {
        boot.kernel.sysctl."net.core.xfrm_larval_drop" = 0;
        environment.systemPackages = [strongswan];
        services.strongswan-swanctl = {
          enable = true;
          swanctl = {
            connections.moon_sun = {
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
                inherit esp_proposals;
              };
              inherit version;
              inherit proposals;
            };
            secrets.ike.sun = {
              id.main = sunIp;
              inherit secret;
            };
            secrets.ike.moon = {
              id.main = moonIp;
              inherit secret;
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

      for machine in [moon, sun]:
        machine.wait_for_unit("strongswan-swanctl.service", timeout=TIMEOUT_UNIT)

      moon.wait_until_succeeds("swanctl --initiate --child net 2>&1", timeout=TIMEOUT_SA)

      wait_for_sa(moon, "moon_sun")
      wait_for_sa(sun, "moon_sun")

      alice.wait_until_succeeds("ping -W 6 -w 4 -6 -c 1 bob", timeout=TIMEOUT_PING)
    '';
}
