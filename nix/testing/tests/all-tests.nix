{
  pkgs,
  kernelUrl,
  kernelRef ? null,
  strongSwanUrl ? null,
  strongSwanRef ? null,
  stableKernelUrl ? "https://git.kernel.org/pub/scm/linux/kernel/git/stable/linux.git",
  stableKernelRef ? "linux-7.3.y",
}: let
  # Build a test normally, but replace .driverInteractive with a debug-enabled
  # variant so that `nix-build -A checks.tests.foo.driverInteractive` includes
  # SSH + GDB on every node the test actually has, while the normal
  # `nix-build -A checks.tests.foo` does not. The debug-enabled build itself
  # is also kept (as .debug) so it can be exposed directly under checks.diag
  # for tests that want SSH without going through driverInteractive.
  #
  # Which nodes exist varies per test (ipv4-01 has no moon/sun at all;
  # moon-swanctl has no sun; MUSE has all four) -- rather than hardcoding a
  # per-test host list (which silently instantiates extra, half-configured
  # VMs for tests that don't have them), peek at `extra`'s own `nodes`
  # attribute names and enable the debug overlay for exactly those.
  # nix/testing/hosts/testlib.py as an importable module (and, via a .pth hook,
  # its __all__ names as builtins), so the helpers are also available in the
  # interactive driver console, where the testScript preamble has not run yet.
  testlibModule = {
    extraPythonPackages = ps: [
      (ps.buildPythonPackage {
        pname = "testlib";
        version = "0";
        format = "other";
        dontUnpack = true;
        # The .pth line runs when the driver adds this site dir: it puts the
        # helpers in builtins so the console can call check_certs() directly.
        installPhase = ''
          install -D ${../hosts/testlib.py} $out/${ps.python.sitePackages}/testlib.py
          echo 'import builtins, testlib; [setattr(builtins, n, getattr(testlib, n)) for n in testlib.__all__]' \
            > $out/${ps.python.sitePackages}/testlib.pth
        '';
      })
    ];
  };

  withDebugDriver = base: extra: let
    extraEvaluated = import extra {inherit pkgs; lib = pkgs.lib;};
    hostNames = builtins.attrNames (extraEvaluated.nodes or {});
    debugOverlay = {
      nodes = pkgs.lib.genAttrs hostNames (name: {
        imports = [../hosts/kernel-debug.nix];
      });
    };
    normal = pkgs.testers.runNixOSTest ({imports = [extra testlibModule];} // base);
    debug = pkgs.testers.runNixOSTest ({imports = [extra debugOverlay testlibModule];} // base);
  in
    normal // {inherit (debug) driverInteractive; inherit debug;};

  # Same as runTest, but with the kernel pinned to a given url/ref, ignoring
  # kernelUrl/kernelRef.
  runTestKernel = url: ref:
    withDebugDriver {
      defaults.basevpn.kernel = {inherit url ref;};
      defaults.basevpn.strongswan =
        pkgs.lib.optionalAttrs (strongSwanUrl != null) {url = strongSwanUrl;}
        // pkgs.lib.optionalAttrs (strongSwanRef != null) {ref = strongSwanRef;};
    };

  # Mixed-kernel variant: every node runs url/ref except `sun`, which runs a
  # different (stable) kernel. Tests without a sun node (ipv4-01,
  # moon-swanctl) are left alone -- the override is only added when the test
  # defines sun, otherwise it would create a stray sun VM.
  runTestKernelSunStable = url: ref: sunUrl: sunRef: extra: let
    extraEvaluated = import extra {inherit pkgs; lib = pkgs.lib;};
    hasSun = extraEvaluated.nodes ? sun;
  in
    withDebugDriver ({
        defaults.basevpn.kernel = {inherit url ref;};
        defaults.basevpn.strongswan =
          pkgs.lib.optionalAttrs (strongSwanUrl != null) {url = strongSwanUrl;}
          // pkgs.lib.optionalAttrs (strongSwanRef != null) {ref = strongSwanRef;};
      }
      // pkgs.lib.optionalAttrs hasSun {
        nodes.sun.basevpn.kernel = {
          url = pkgs.lib.mkForce sunUrl;
          ref = pkgs.lib.mkForce sunRef;
        };
      })
    extra;

  runTest = withDebugDriver {
    defaults.basevpn.kernel =
      pkgs.lib.optionalAttrs (kernelUrl != null) {url = kernelUrl;}
      // pkgs.lib.optionalAttrs (kernelRef != null) {ref = kernelRef;};
    defaults.basevpn.strongswan =
      pkgs.lib.optionalAttrs (strongSwanUrl != null) {url = strongSwanUrl;}
      // pkgs.lib.optionalAttrs (strongSwanRef != null) {ref = strongSwanRef;};
  };

  # The stable tests that only need a stock kernel, run against whichever
  # runner is passed in.
  stockTests = run: {
    ipv4-01 = run ./ipv4-01.nix;
    ipv6-01 = run ./ipv6-01.nix;
    ipv4-03-net-2-net = run ./ipv4-03-net-2-net.nix;
    ipv4-03-net-2-net-iptfs = run ./ipv4-03-net-2-net-iptfs.nix;
    moon-swanctl = run ./moon-swanctl.nix;
    rw-cert = run ./rw-cert.nix;
  };

  runIpsecGit = runTestKernel "https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec.git" "master";
  runIpsecNextGit = runTestKernel "https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec-next.git" "master";

  # Stable kernel for the `sun` peer in the *-sun-stable targets
  # (--argstr stableKernelUrl / stableKernelRef).
  sunStableUrl = stableKernelUrl;
  sunStableRef = stableKernelRef;
  runIpsecGitSunStable = runTestKernelSunStable "https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec.git" "master" sunStableUrl sunStableRef;
  runIpsecNextGitSunStable = runTestKernelSunStable "https://git.kernel.org/pub/scm/linux/kernel/git/klassert/ipsec-next.git" "master" sunStableUrl sunStableRef;
  ipsecGitSunStable = stockTests runIpsecGitSunStable // {recurseForDerivations = true;};
  ipsecNextGitSunStable = stockTests runIpsecNextGitSunStable // {recurseForDerivations = true;};

  devTests = import ./dev-tests.nix {inherit pkgs withDebugDriver kernelUrl kernelRef strongSwanUrl strongSwanRef;};
in {
  tests =
    stockTests runTest
    // {
      # net-2-net-esp-ping-ipv4 = runEspPingTest ./net-2-net-esp-ping-ipv4.nix; # WIP: kernel not storing XFRM_SA_XFLAG_ESP_PING

      # Extra targets: the stock tests against upstream kernel trees. Not
      # recursed from checks.tests, so plain nix-build skips them; run with
      # nix-build -A checks.tests.ipsec-git (or ipsec-next-git). Each also
      # builds its nested sun-stable set (recurseForDerivations).
      ipsec-git = stockTests runIpsecGit // {sun-stable = ipsecGitSunStable;};
      ipsec-next-git = stockTests runIpsecNextGit // {sun-stable = ipsecNextGitSunStable;};
      # Same, but sun runs a stable kernel (--argstr stableKernelUrl / stableKernelRef).
      # Also runnable on its own.
      ipsec-git-sun-stable = stockTests runIpsecGitSunStable;
      ipsec-next-git-sun-stable = stockTests runIpsecNextGitSunStable;
    };

  # Work-in-progress tests: exposed as checks.dev, not built by plain nix-build.
  dev = devTests.tests;

  inherit (devTests) diag;
}
