{
  pkgs,
  kernelUrl,
  kernelRef ? null,
  strongSwanUrl ? null,
  strongSwanRef ? null,
  stableKernelUrl ? "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git",
  stableKernelRef ? "linux-7.3.y",
  ...
}: let
  nixosEvaluation = pkgs.nixos [
    ./configuration.nix
    ./packages/kernel/basevpn-kernel.nix
    ./packages/strongswan/basevpn-strongswan.nix
    ({lib, ...}: {
      basevpn.kernel =
        lib.optionalAttrs (kernelUrl != null) {url = kernelUrl;}
        // lib.optionalAttrs (kernelRef != null) {ref = kernelRef;};
      basevpn.strongswan =
        lib.optionalAttrs (strongSwanUrl != null) {url = strongSwanUrl;}
        // lib.optionalAttrs (strongSwanRef != null) {ref = strongSwanRef;};
    })
  ];

  allTests = import ./testing/tests/all-tests.nix {inherit pkgs kernelUrl kernelRef strongSwanUrl strongSwanRef stableKernelUrl stableKernelRef;};
in {
  packages = {
    inherit (nixosEvaluation.config.system.build) vm;
  };

  checks = {
    tests = allTests.tests;
    dev = allTests.dev;
    diag = (import ./testing/diag/all-diag.nix) // allTests.diag;
  };
}
