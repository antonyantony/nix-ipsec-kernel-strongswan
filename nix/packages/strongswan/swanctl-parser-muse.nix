# Sets per_cpu_sas = muse for named children, bypassing the nixpkgs
# swanctl-params.nix type (mkEnumParam [ "yes" "no" "encap" ], which
# doesn't know about the "muse" value strongSwan's own per_cpu_sas parser
# added -- see vici_config.c's parse_opt_cpus) via the includes escape
# hatch. Mirrors swanctl-parser-esp-ping.nix. Do NOT also set
# per_cpu_sas via the native services.strongswan-swanctl.swanctl option
# on the same child -- swanctl.conf merges same-named sections from
# includes, so a native "encap" and an included "muse" for the same
# child would fight over the same key.
{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.basevpn.strongswan.udpMultiport;

  mkChildConf = child: ''
    ${child} {
      per_cpu_sas = muse
    }
  '';

  mkConnConf = connName: children:
    pkgs.writeText "swanctl-udp-multiport-${connName}.conf" ''
      connections {
        ${connName} {
          children {
            ${lib.concatMapStrings mkChildConf children}
          }
        }
      }
    '';
in {
  options.basevpn.strongswan.udpMultiport = {
    connections = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = {};
      description = "Map of connection name to list of child names to set per_cpu_sas = muse on.";
      example = lib.literalExpression ''{ sun_moon = [ "net" ]; }'';
    };
  };

  config = lib.mkIf (cfg.connections != {}) {
    services.strongswan-swanctl.includes =
      lib.mapAttrsToList mkConnConf cfg.connections;
  };
}
