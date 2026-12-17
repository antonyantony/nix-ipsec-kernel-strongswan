# Test for upstream per_cpu_sas = encap (RFC 9611). Modeled on
# strongswan test ikev2/per-cpu-sas-encap. Pings from
# moon's own tunnel address (10.1.0.1, PH_IP_MOON1), taskset-pinned per CPU.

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
  name = "IKEv2 per-cpu-sas=encap net-2-net IPv4";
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

      # First (untasked) ping triggers moon's trap policy and creates the
      # Fallback SA -- matches upstream pretest.dat exactly ("this packet
      # is lost", since the acquire hasn't finished installing the SA
      # before this specific packet is sent).
      moon.execute("ping -c 1 -W 1 -I ${moon1Ip} ${bobIp}")

      wait_for_sa(moon, "sun_moon")
      wait_for_sa(sun, "sun_moon")

      for cpu in range(4):
        moon.succeed(f"taskset -c {cpu} ping -c 2 -W 5 -I ${moon1Ip} ${bobIp}")

      moon.wait_until_succeeds(
        "[ $(swanctl --list-sas --raw 2>/dev/null | grep -o 'name=net ' | wc -l) -ge 2 ]",
        timeout=TIMEOUT_SA,
      )
      moon.succeed(
        "swanctl --list-sas --raw 2>/dev/null | grep -q 'per-cpu-sas=yes'"
      )

      print(moon.succeed("swanctl --list-sas --raw"))
      print(moon.succeed("ip xfrm state"))
    '';
}
