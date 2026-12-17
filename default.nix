{
  kernelUrl ? null,
  kernelRef ? null,
  strongSwanUrl ? null,
  strongSwanRef ? null,
  # Kernel for the `sun` peer in checks.tests.*-sun-stable.
  stableKernelUrl ? "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git",
  stableKernelRef ? "linux-7.3.y",
}: let
  sources = import ./nix/sources.nix {};
  pkgs = import sources.nixpkgs {
    overlays = [
      (import ./utils/ccache-wrapper.nix)
    ];
  };

  outputs = import ./nix/outputs.nix {
    inherit pkgs kernelUrl kernelRef strongSwanUrl strongSwanRef stableKernelUrl stableKernelRef;
  };
in
  outputs.checks.tests
  // {
    checks =
      outputs.checks.tests
      // {
        inherit (outputs.checks) tests dev diag;
      };
    inherit (outputs) packages;
  }
