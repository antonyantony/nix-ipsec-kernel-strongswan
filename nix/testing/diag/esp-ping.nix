# ESP-ping diagnostics: pins kernel, strongswan, iproute2, and busybox to the
# local git branches under active development. Shared by both the IPv4 and
# IPv6 net-2-net esp-ping tests (nix/testing/tests/net-2-net-esp-ping-ipv{4,6}.nix)
# -- only the test file differs; everything else (pins, debug tooling,
# package overrides) is identical.
#
# kernel:     esp-ping-iptfs
# strongswan: esp-ping-aggfrag
# iproute2:   b4/esp-ping
# busybox:    esp-ping-aggfrag
# nixpkgs:    nixos-26.05
# status: active development
{testFile}: let
  pinnedPkgs =
    import (builtins.fetchTarball {
      url = "https://github.com/NixOS/nixpkgs/archive/bd0ff2d3eac24699c3664d5966b9ef36f388e2ca.tar.gz";
      sha256 = "0i4ymrwz6aanx3byjnignx13sdrdp1v1llgg81jn3mjz5q89ik5b";
    }) {
      overlays = [
        (import ../../../utils/ccache-wrapper.nix)
      ];
    };
  # DBG2-level "net" logging so esp-ping's per-request log line shows up;
  # stderr is what systemd/journald captures for strongswan-swanctl.
  espPingDebugLog = {
    environment.etc."strongswan.d/esp-ping-debug.conf".text = ''
      charon {
        filelog {
          stderr {
            default = 1
            net = 2
          }
        }
      }
    '';
  };

  # `espping [ping-opts]`: with exactly one SA pair up, auto-picks -E (this
  # host's outbound SA's SPI) and -R (the inbound SA's SPI, i.e. what the
  # peer should reply on) and pings the outbound SA's dst. Exits with a
  # clear error if more than one peer/SA pair is up.
  #
  # A real installed binary (not a shell alias/function) so it's usable
  # both interactively and from testScript's machine.succeed("espping").
  #
  # Parses the regular (non -o) "ip xfrm state" block format and keys off
  # its explicit "dir out"/"dir in" line rather than the -o (oneline) form
  # or inferring direction by matching src against local addresses: the -o
  # formatter is a plausible weak spot on the WIP b4/esp-ping iproute2
  # branch (may not print every new iptfs/esp-ping field in oneline mode),
  # and "dir" is authoritative straight from the kernel either way.
  #
  # Family-agnostic: -4/-6 is picked from whether the peer address
  # contains a ":", so this works for either the IPv4 or IPv6 test's SA
  # pair without the caller specifying anything.
  espPingTool = {pkgs, ...}: {
    environment.systemPackages = [
      (pkgs.writeShellScriptBin "espping" ''
        result=$(ip xfrm state | awk '
          /^src / { n++; dst = $4 }
          $1 == "proto" && $2 == "esp" { spi = $4 }
          $1 == "dir" && $2 == "out" { out_spi = spi; peer = dst }
          $1 == "dir" && $2 == "in"  { in_spi = spi }
          END {
            if (n != 2 || out_spi == "" || in_spi == "" || peer == "") {
              exit 1
            }
            print out_spi, in_spi, peer
          }
        ')

        if [ -z "$result" ]; then
        	echo "espping: expected exactly 2 ESP SAs with a clear in/out pair; pass -E/-R manually" >&2
        	exit 1
        fi

        read -r out_spi in_spi peer <<< "$result"

        family=-4
        case "$peer" in
        	*:*) family=-6 ;;
        esac

        echo "espping: $family -E $out_spi -R $in_spi -> $peer" >&2
        busybox ping "$family" -E "$out_spi" -R "$in_spi" "$@" "$peer"
      '')
    ];
  };
in
  pinnedPkgs.testers.runNixOSTest {
    imports = [testFile];
    nodes.moon = {
      imports = [../hosts/kernel-debug.nix espPingDebugLog espPingTool];
    };
    nodes.sun = {
      imports = [../hosts/kernel-debug.nix espPingDebugLog espPingTool];
    };

    defaults.basevpn.kernel = {
      url = "/home/a/git/linux";
      ref = "esp-ping-iptfs";
    };
    defaults.basevpn.strongswan = {
      url = "/home/a/git/strongswan";
      ref = "esp-ping-aggfrag";
    };

    # iproute2 with esp-ping support and busybox with FEATURE_ESP_PING.
    # Use systemPackages (not an overlay) so only the user-facing "ip" binary
    # changes; packages that build-depend on iproute2 (systemd → glib → GTK)
    # keep the stock nixpkgs iproute2 and are not rebuilt on rev bumps.
    defaults.environment.systemPackages = [
      (pinnedPkgs.iproute2.overrideAttrs (_: {
        version = "git";
        src = builtins.fetchGit {
          url = "/home/a/git/iproute2";
          ref = "b4/esp-ping";
          rev = "84613d410864b5c64c8c55fcdb240cfc366efed2";
          shallow = true;
        };
      }))
      ((pinnedPkgs.busybox.override {
          extraConfig = "CONFIG_FEATURE_ESP_PING=y\n";
        }).overrideAttrs (_: {
          version = "git";
          src = builtins.fetchGit {
            url = "/home/a/git/busybox";
            ref = "esp-ping-aggfrag";
            rev = "5032db8354fadd8d60e8b4a5c954b691ca56d031";
            shallow = true;
          };
          patches = [];
        }))
    ];
  }
