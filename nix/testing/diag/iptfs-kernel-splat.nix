# Kernel splat in xfrm_output_resume during IPTFS tunnel setup on moon.
# RIP: xfrm_state_mtu / xfrm_output_resume
#
# kernel:     40f0b1047918539f0b0f795ac65e35336b4c2c78  klassert/ipsec.git testing (7.1.0-rc7)
# strongswan: 5973ff8e41deef4e015e1138a2de688acedf6f75  master (6.0.7)
# nixpkgs:    bd0ff2d3eac24699c3664d5966b9ef36f388e2ca  nixos-26.05
# status: open
let
  pinnedPkgs = import (builtins.fetchTarball {
    url = "https://github.com/NixOS/nixpkgs/archive/bd0ff2d3eac24699c3664d5966b9ef36f388e2ca.tar.gz";
    sha256 = "0i4ymrwz6aanx3byjnignx13sdrdp1v1llgg81jn3mjz5q89ik5b";
  }) {overlays = [(import ../../../utils/ccache-wrapper.nix)];};
in
  pinnedPkgs.testers.runNixOSTest {
    imports = [../tests/ipv4-03-net-2-net-iptfs.nix];
    defaults.imports = [../hosts/nft-firewall.nix];
    nodes.moon = {
      imports = [../hosts/kernel-debug.nix];
      basevpn.firewall.nftFiles = [
        ../hosts/nft/moon-black-sun.nft
        ../hosts/nft/moon-red-alice-bob.nft
      ];
    };
    nodes.sun = {
      basevpn.firewall.nftFiles = [
        ../hosts/nft/sun-black-moon.nft
        ../hosts/nft/sun-red-bob-alice.nft
      ];
    };
    defaults.basevpn.kernel = {
      url = "https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec.git";
      ref = "testing";
      rev = "40f0b1047918539f0b0f795ac65e35336b4c2c78";
    };
    defaults.basevpn.strongswan = {
      url = "https://github.com/strongswan/strongswan.git";
      ref = "master";
      rev = "5973ff8e41deef4e015e1138a2de688acedf6f75";
    };
  }
