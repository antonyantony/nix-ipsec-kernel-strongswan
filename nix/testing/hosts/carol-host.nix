# carol: sunMoonNet (192.168.0.0/24 / fec0::/16), no gateway, vlan 1.
# Single black interface facing moon; carries ESP (road-warrior).
{lib, ...}: let
  topology = import ./topology.nix;
in
  lib.recursiveUpdate
  (import ./single-end-host.nix {
    inherit lib;
    config = {
      eth1 = {
        ipv4 = {
          address = topology.hosts.carol.ipv4;
          inherit (topology.nets.sunMoonNet.ipv4) prefixLength;
        };
        ipv6 = {
          address = topology.hosts.carol.ipv6;
          inherit (topology.nets.sunMoonNet.ipv6) prefixLength;
        };
      };
      ifNames.eth1 = "black";
      vlan = [1];
    };
  })
  {
    imports = [./nft-firewall.nix];
    basevpn.firewall.nftFiles = [./nft/carol-black-moon.nft];
  }
