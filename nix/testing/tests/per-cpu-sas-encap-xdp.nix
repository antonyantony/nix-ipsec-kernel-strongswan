# xdp-bench's cpumap_xfrm_spi program attaches on moon's and sun's
# "black" (IPsec/ESP) interface, steering inbound ESP by SPI to the
# CPU the matching SA was installed for. Verifies the redirect actually
# happens (XDP_REDIRECT count > 0 in xdp-bench's own stats) without
# breaking connectivity.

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

  xdpTools = pkgs.callPackage ../../packages/xdp-tools/xdp-tools.nix {
    xdpToolsUrl = "/home/a/git/xdp-tools";
    xdpToolsRef = "xfrm-antony-20260818";
  };

  xdpBenchAttach = iface: log:
    "nohup xdp-bench redirect-cpu --program-mode spi -Q -s -v --cpu-all --stats ${iface} "
    + "> ${log} 2>&1 < /dev/null & pid=$!; disown; echo $pid";
in {
  name = "IKEv2 per-cpu-sas=yes net-2-net IPv4 with xdp cpumap_xfrm_spi";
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
        environment.systemPackages = [strongswan xdpTools];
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
                  start_action = "trap";
                  per_cpu_sas = "yes";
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
        environment.systemPackages = [strongswan xdpTools];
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
                  start_action = "trap";
                  per_cpu_sas = "yes";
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

      # Attach cpumap_xfrm_spi on each side's WAN-facing interface, so
      # inbound ESP arriving there gets SPI-steered before the pings below
      # generate it.
      moon_xdp_pid = moon.succeed('${xdpBenchAttach "black" "/tmp/xdp-bench-moon.log"}').strip()
      sun_xdp_pid = sun.succeed('${xdpBenchAttach "black" "/tmp/xdp-bench-sun.log"}').strip()
      moon.wait_until_succeeds("ip link show black | grep -q xdp", timeout=TIMEOUT_SA)
      sun.wait_until_succeeds("ip link show black | grep -q xdp", timeout=TIMEOUT_SA)

      for cpu in range(4):
        moon.succeed(f"taskset -c {cpu} ping -c 2 -W 5 -I ${moon1Ip} ${bobIp}")

      # The per-CPU child SAs are only installed lazily, in response to the
      # tasksetted pings above.
      moon.wait_until_succeeds(
        "[ $(swanctl --list-sas --raw 2>/dev/null | grep -o 'name=net ' | wc -l) -ge 2 ]",
        timeout=TIMEOUT_SA,
      )
      moon.succeed(
        "swanctl --list-sas --raw 2>/dev/null | grep -q 'per-cpu-sas=yes'"
      )

      # -Q suppresses the periodic stats line, but xdp-bench still totals
      # redirects internally and prints a final "Packets redirected" summary
      # on SIGTERM. Kill the backgrounded process now that traffic has run
      # through it, and require that total to be nonzero.
      moon.succeed(f"kill -TERM {moon_xdp_pid}")
      sun.succeed(f"kill -TERM {sun_xdp_pid}")
      moon.wait_until_succeeds(
        "grep -qE 'Packets redirected[[:space:]]*:[[:space:]]*[0-9,]*[1-9]' /tmp/xdp-bench-moon.log",
        timeout=TIMEOUT_SA,
      )
      sun.wait_until_succeeds(
        "grep -qE 'Packets redirected[[:space:]]*:[[:space:]]*[0-9,]*[1-9]' /tmp/xdp-bench-sun.log",
        timeout=TIMEOUT_SA,
      )

      print(moon.succeed("swanctl --list-sas --raw"))
      print(moon.succeed("ip xfrm state"))
      print(moon.succeed("cat /tmp/xdp-bench-moon.log"))
      print(sun.succeed("cat /tmp/xdp-bench-sun.log"))
    '';
}
