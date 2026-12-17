# Extends swanctl connections with esp_ping = yes for named children, bypassing
# the nixpkgs swanctl-params.nix type (which lacks esp_ping) via the includes
# escape hatch.  Mirrors swanctl-parser-iptfs.nix; both files can be imported
# together since they write different keys to the same children block.
{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.basevpn.strongswan.espPing;

  mkChildConf = child: ''
    ${child} {
      esp_ping = yes
    }
  '';

  mkConnConf = connName: children:
    pkgs.writeText "swanctl-esp-ping-${connName}.conf" ''
      connections {
        ${connName} {
          children {
            ${lib.concatMapStrings mkChildConf children}
          }
        }
      }
    '';
in {
  options.basevpn.strongswan.espPing = {
    connections = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = {};
      description = "Map of connection name to list of child names to enable esp_ping.";
      example = lib.literalExpression ''{ sun_moon = [ "net" ]; }'';
    };
  };

  config = lib.mkIf (cfg.connections != {}) {
    services.strongswan-swanctl.includes =
      lib.mapAttrsToList mkConnConf cfg.connections;
  };
}
