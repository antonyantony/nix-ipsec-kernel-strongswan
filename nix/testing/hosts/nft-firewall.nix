# NixOS module: load an ordered list of .nft files as the complete nftables ruleset.
# Disables networking.firewall and takes full ownership of nftables.
#
# Extension:
#   - append files: define nftFiles in multiple modules (listOf concatenates)
#   - replace:      lib.mkForce [ ./new.nft ]
{
  config,
  lib,
  ...
}: {
  options.basevpn.firewall.nftFiles = lib.mkOption {
    type = lib.types.listOf lib.types.path;
    default = [];
    description = "Ordered list of .nft files concatenated into the nftables ruleset.";
  };

  config = lib.mkIf (config.basevpn.firewall.nftFiles != []) {
    networking.firewall.enable = false;
    networking.nftables.enable = true;
    networking.nftables.ruleset =
      lib.concatMapStrings builtins.readFile config.basevpn.firewall.nftFiles;
    # rt ipsec exists requires kernel IPsec support not in the Nix build sandbox.
    networking.nftables.preCheckRuleset = ''
      sed -i '/rt ipsec exists/d' ruleset.conf
    '';
    environment.shellAliases.check-counters = "nft list counters";
  };
}
