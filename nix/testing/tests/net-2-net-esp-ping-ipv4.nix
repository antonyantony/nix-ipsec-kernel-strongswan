# Net-to-net IPTFS test with ESP ping enabled.
#
# Like ipv4-03-net-2-net-iptfs.nix but negotiates USE_ESP_PING notify so both
# sides install SAs with XFRM_SA_XFLAG_ESP_PING (bit 2 of extra_flags).
#
# After SA setup the test verifies:
#   - ICMP ping alice → bob through the IPTFS tunnel
#   - Both moon and sun xfrm SAs carry extra-flag 0x4 (esp-ping)
#   - Plain ESP ping (SPI 7/8) moon → sun (kernel auto-responds; requires
#     busybox with FEATURE_ESP_PING in the runtime environment)
#   - ESP counters confirm tunnel traffic
#
#   alice                      moon                        sun                      bob
#    eth1-------vlan_2-------eth1  eth2-------vlan_1------eth1  eth2-------vlan_3------eth1
#   10.1.0.10/16     10.1.0.1/16  192.168.0.1/24    192.168.0.2/24  10.2.0.1/16    10.2.0.10/16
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
  name = "IPsec test net-2-net iptfs esp-ping";
  defaults = {
    imports = [
      ../../packages/kernel/basevpn-kernel.nix
      ../../packages/strongswan/basevpn-strongswan.nix
      ../../packages/strongswan/swanctl-parser-iptfs.nix
      ../../packages/strongswan/swanctl-parser-esp-ping.nix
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
        basevpn.strongswan.espPing.connections.sun_moon = ["net"];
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
        basevpn.strongswan.espPing.connections.sun_moon = ["net"];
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

      # Catches the plugin being configured to load (charon.plugins.esp-ping
      # in strongswan.conf) but silently missing from the build (e.g. a
      # missing --enable-esp-ping configure flag) -- charon skips plugins
      # it can't find rather than failing to start, so this would otherwise
      # only surface much later as a mysterious ping timeout.
      for machine in [moon, sun]:
        machine.wait_for_unit("strongswan-swanctl.service", timeout=TIMEOUT_UNIT)
        machine.succeed(
          "journalctl -u strongswan-swanctl | grep -q 'loaded plugins:.* esp-ping'"
        )

      # Plain ESP ping (SPI 7/8, no SA needed) -- kernel auto-responds.
      # Runs before the tunnel comes up since it needs no SA at all.
      moon.succeed("busybox ping -e -c 3 -W 5 ${sunIp}")

      moon.wait_until_succeeds("swanctl --initiate --child net 2>&1", timeout=TIMEOUT_SA)

      wait_for_sa(sun, "sun_moon")
      wait_for_sa(moon, "sun_moon")

      # Verify XFRM_SA_XFLAG_ESP_PING (bit 2 = 0x4) on both gateways.
      moon.succeed("ip xfrm state | grep -q 'esp-ping'")
      sun.succeed("ip xfrm state | grep -q 'esp-ping'")

      # ESP ping over the just-negotiated SA (as opposed to the SPI 7/8
      # plain ping above, which needs no SA at all).
      moon.succeed("espping -c 3 -W 5", timeout=TIMEOUT_PING)
      sun.succeed("espping -c 3 -W 5", timeout=TIMEOUT_PING)

      alice.wait_until_succeeds("ping -W 5 -c 1 bob", timeout=TIMEOUT_SA)

      ${espLib.checkEspCounter "sun" "moon-to-sun"}
      ${espLib.checkEspCounter "sun" "sun-to-moon"}
      ${espLib.checkEspCounter "moon" "sun-to-moon"}
      ${espLib.checkEspCounter "moon" "moon-to-sun"}
    '';
}
