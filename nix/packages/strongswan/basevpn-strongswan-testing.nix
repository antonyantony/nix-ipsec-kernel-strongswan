# Test CA and host certificates for basevpn.strongswan nodes.
#
# With basevpn.strongswan.testCerts = true, every node gets the same merged set
# of certs/keys (all hosts + the CA) under /etc/swanctl, generated from the
# testing/ tree of the strongSwan source the node runs (see
# ../../testing/certs/testing-certs.nix). Imported by basevpn-strongswan.nix.
{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.basevpn.strongswan;
  strongswan = config.services.strongswan-swanctl.package;
in {
  options.basevpn.strongswan.testCerts = lib.mkOption {
    type = lib.types.bool;
    default = false;
    description = ''
      Install the strongSwan test CA and host certificates/keys (generated
      from this strongSwan source's testing/ tree) under /etc/swanctl.
      Every node gets the same merged set.
    '';
  };

  config = lib.mkIf (cfg.enable && cfg.testCerts) {
    # plugins needed to parse and verify the certificates
    basevpn.strongswan.extraPlugins = [
      "x509"
      "pem"
      "pkcs1"
      "pkcs7"
      "pkcs8"
      "pubkey"
      "constraints"
      "revocation"
      "sshkey"
      "dnskey"
    ];

    environment.etc = let
      certs = pkgs.callPackage ../../testing/certs/testing-certs.nix {
        strongswan = pkgs.strongswan;
        strongswanSrc = strongswan.src;
      };
      swanctlDir = pkgs.runCommand "strongswan-testing-swanctl" {} ''
        mkdir -p $out
        for h in ${certs}/hosts/*/etc/swanctl; do cp -rn --no-preserve=mode $h/* $out/; done
      '';
    in {
      "swanctl/x509".source = "${swanctlDir}/x509";
      "swanctl/x509ca".source = "${swanctlDir}/x509ca";
      "swanctl/rsa".source = "${swanctlDir}/rsa";
    };
  };
}
