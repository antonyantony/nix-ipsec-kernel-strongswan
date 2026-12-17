# Extends swanctl children with eesp_proposals for named children, bypassing
# the nixpkgs swanctl-params.nix typed options (which lack eesp_proposals) via
# the includes escape hatch: strongSwan's config parser does
# last-definition-wins on duplicate keys, so this snippet injects
# eesp_proposals alongside the child SA config written by the NixOS module.
{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.basevpn.strongswan.eesp;

  mkChildConf = childName: props: ''
    ${childName} {
      eesp_proposals = ${lib.concatStringsSep ", " props}
    }
  '';

  mkConnConf = connName: children:
    pkgs.writeText "swanctl-eesp-${connName}.conf" ''
      connections {
        ${connName} {
          children {
            ${lib.concatStrings (lib.mapAttrsToList mkChildConf children)}
          }
        }
      }
    '';
in {
  options.basevpn.strongswan.eesp = {
    connections = lib.mkOption {
      type = lib.types.attrsOf (lib.types.attrsOf (lib.types.listOf lib.types.str));
      default = {};
      description = "Map of connection name to child name to eesp_proposals list.";
      example = lib.literalExpression ''{ sun_moon.net = [ "aes256gcm16-esn64" ]; }'';
    };
  };

  config = lib.mkMerge [
    {
      # EESPv0 SN transform values use the provisional private-use range (≥1024);
      # accept_private_algs lets charon negotiate them without rejecting the SA.
      environment.etc."strongswan.d/charon-eesp.conf".text = ''
        charon-systemd {
          accept_private_algs = yes
        }
      '';
    }
    (lib.mkIf (cfg.connections != {}) {
      services.strongswan-swanctl.includes =
        lib.mapAttrsToList mkConnConf cfg.connections;
    })
  ];
}
