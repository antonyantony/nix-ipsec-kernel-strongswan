# Extends swanctl connections with mode = iptfs for named children, bypassing
# the nixpkgs swanctl-params.nix enum (which lacks iptfs) via the includes
# escape hatch: strongSwan's config parser does last-definition-wins on
# duplicate keys, so this snippet overrides the tunnel mode set by the
# typed NixOS options.
{
  config,
  pkgs,
  lib,
  modulesPath,
  ...
}: let
  cfg = config.basevpn.strongswan.iptfs;

  swanctlParamsText = builtins.readFile (
    modulesPath + "/services/networking/strongswan-swanctl/swanctl-params.nix"
  );
  iptfsUpstream = lib.hasInfix ''"iptfs"'' swanctlParamsText;

  mkChildConf = child: ''
    ${child} {
      mode = iptfs
    }
  '';

  mkConnConf = connName: children:
    pkgs.writeText "swanctl-iptfs-${connName}.conf" ''
      connections {
        ${connName} {
          children {
            ${lib.concatMapStrings mkChildConf children}
          }
        }
      }
    '';
in {
  options.basevpn.strongswan.iptfs = {
    connections = lib.mkOption {
      type = lib.types.attrsOf (lib.types.listOf lib.types.str);
      default = {};
      description = "Map of connection name to list of child names to run in iptfs mode.";
      example = lib.literalExpression ''{ sun_moon = [ "net" ]; }'';
    };
  };

  config = lib.mkIf (cfg.connections != {}) {
    assertions = [
      {
        assertion = !iptfsUpstream;
        message = "swanctl-parser-iptfs.nix is obsolete: \"iptfs\" is now in nixpkgs swanctl-params.nix mode enum. Remove this module.";
      }
    ];

    services.strongswan-swanctl.includes =
      lib.mapAttrsToList mkConnConf cfg.connections;
  };
}
