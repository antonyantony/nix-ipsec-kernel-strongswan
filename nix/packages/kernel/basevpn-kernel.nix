{
  config,
  pkgs,
  lib,
  ...
}: let
  cfg = config.basevpn.kernel;

  basevpn-kernel = pkgs.callPackage ./kernel.nix {
    stdenv = pkgs.ccacheStdenv;
    kernelUrl = cfg.url;
    kernelRef = cfg.ref;
    kernelRev = cfg.rev;
    kernelConfigFile = cfg.configFile;
    inherit (cfg) extraStructuredConfig;
  };
in {
  options.basevpn.kernel = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
    };
    url = lib.mkOption {
      type = lib.types.str;
      default = "https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec.git";
    };
    ref = lib.mkOption {
      type = lib.types.str;
      default = "testing";
    };
    rev = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
    };
    configFile = lib.mkOption {
      type = lib.types.nullOr lib.types.path;
      default = null;
      description = "Path to a .config file. When set it is used as the base kernel config instead of defconfig.";
    };
    extraStructuredConfig = lib.mkOption {
      type = lib.types.attrs;
      default = {};
      description = "Extra structured kernel config merged on top of the base kernel config.";
    };
  };

  config = lib.mkIf cfg.enable {
    boot.kernelPackages = pkgs.linuxPackagesFor basevpn-kernel;
    boot.initrd.includeDefaultModules = false;
  };
}
