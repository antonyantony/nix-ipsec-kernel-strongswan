# Work-in-progress / development tests, exposed as checks.tests.dev.* (and
# checks.diag.* for the debug variants). withDebugDriver comes from all-tests.nix.
{
  pkgs,
  withDebugDriver,
  kernelUrl,
  kernelRef,
  strongSwanUrl,
  strongSwanRef,
}: let
  runEespTest = withDebugDriver {
    defaults.basevpn.kernel = {
      url =
        if kernelUrl != null
        then kernelUrl
        else "git://git.kernel.org/pub/scm/linux/kernel/git/klassert/linux-stk.git";
      ref =
        if kernelRef != null
        then kernelRef
        else "ipsec-next-eesp-v7";
      extraStructuredConfig = with pkgs.lib.kernel; {
        INET_EESP = option yes;
        INET6_EESP = option yes;
        XFRM_EESP = option yes;
      };
    };
    defaults.basevpn.strongswan = {
      url = "https://github.com/antonyantony/strongswan";
      ref = "eesp-ikev2-v00";
    };
  };

  # MUSE (draft-antony-ipsecme-muse) needs the same kernel/strongSwan
  # source as runTest's default, but with SMP enabled: the shared kernel
  # package builds from `tinyconfig` (kernel.nix), which disables
  # CONFIG_SMP entirely -- no test before this one needed more than one
  # CPU, so nothing turned it on. Overridden here (not in kernel.nix)
  # since it's MUSE-specific; every other test keeps the smaller
  # single-CPU kernel.
  runMuseTest = withDebugDriver {
    defaults.basevpn.kernel =
      pkgs.lib.optionalAttrs (kernelUrl != null) {url = kernelUrl;}
      // pkgs.lib.optionalAttrs (kernelRef != null) {ref = kernelRef;}
      // {
        extraStructuredConfig = with pkgs.lib.kernel; {
          SMP = option yes;
          NR_CPUS = freeform "8";
        };
      };
    defaults.basevpn.strongswan = {
      url = "/home/a/git/strongswan";
      ref = "ikev2-muse-20270730";
    };
  };

  runSmpTest = withDebugDriver {
    defaults.basevpn.kernel =
      pkgs.lib.optionalAttrs (kernelUrl != null) {url = kernelUrl;}
      // pkgs.lib.optionalAttrs (kernelRef != null) {ref = kernelRef;}
      // {
        extraStructuredConfig = with pkgs.lib.kernel; {
          SMP = option yes;
          NR_CPUS = freeform "8";
        };
      };
    defaults.basevpn.strongswan =
      pkgs.lib.optionalAttrs (strongSwanUrl != null) {url = strongSwanUrl;}
      // pkgs.lib.optionalAttrs (strongSwanRef != null) {ref = strongSwanRef;};
  };

  # Pins the kernel to the local xdp_xfrm_state_pcpu work-in-progress branch
  # (not pushed anywhere), for the cpumap_xfrm_spi test below.
  runXdpTest = withDebugDriver {
    defaults.basevpn.kernel = {
      url = "/home/a/git/linux";
      ref = "xdp-state-direction-20260718";
      extraStructuredConfig = with pkgs.lib.kernel; {
        SMP = option yes;
        NR_CPUS = freeform "8";
        # xdp-bench needs the bpf() syscall and bpffs; our new kfunc
        # (bpf_xdp_get_xfrm_state_pcpu) needs BTF to resolve by name.
        # DEBUG_INFO_BTF sits under the "Debug information" choice, which
        # is invisible without DEBUG_KERNEL; DEBUG_INFO itself has no
        # prompt and is only set via DEBUG_INFO_DWARF5's `select`.
        BPF = option yes;
        BPF_SYSCALL = option yes;
        BPF_JIT = option yes;
        BPF_JIT_DEFAULT_ON = option yes;
        # xdp-bench's own stats framework attaches tp_btf/raw-tracepoint
        # programs (xdp_cpumap_kthread, xdp_redirect_err); those need
        # BPF_EVENTS, which needs KPROBE_EVENTS + PERF_EVENTS. KPROBE_EVENTS
        # lives under `if FTRACE`, whose "default y if DEBUG_KERNEL" isn't
        # applied reliably by the fragment merge, so set it explicitly.
        FTRACE = option yes;
        KPROBES = option yes;
        KPROBE_EVENTS = option yes;
        PERF_EVENTS = option yes;
        DEBUG_KERNEL = option yes;
        DEBUG_INFO_DWARF5 = option yes;
        DEBUG_INFO_BTF = option yes;
      };
    };
    defaults.basevpn.strongswan =
      pkgs.lib.optionalAttrs (strongSwanUrl != null) {url = strongSwanUrl;}
      // pkgs.lib.optionalAttrs (strongSwanRef != null) {ref = strongSwanRef;};
  };
in {
  tests = {
    ikev2-eesp-net-2-net-ipv4 = runEespTest ./ikev2-eesp/net-2-net-ipv4.nix;
    ikev2-eesp-net-2-net-ipv6 = runEespTest ./ikev2-eesp/net-2-net-ipv6.nix;
    muse = {
      recurseForDerivations = true;
      net-2-net-ipv4 = runMuseTest ./ikev2-muse/net-2-net-ipv4.nix;
    };
    per-cpu-sas-encap = runSmpTest ./per-cpu-sas-encap.nix;
    per-cpu-sas-no-child-sas = runSmpTest ./per-cpu-sas-no-child-sas.nix;
    per-cpu-child-sa-delayed = runSmpTest ./per-cpu-child-sa-delayed.nix;
    per-cpu-acquire-other-cpu = runSmpTest ./per-cpu-acquire-other-cpu.nix;
    per-cpu-wildcard-fallback = runSmpTest ./per-cpu-wildcard-fallback.nix;
    per-cpu-sas-encap-xdp = runXdpTest ./per-cpu-sas-encap-xdp.nix;
  };

  # SSH-on-moon variant of the same test, exposed as checks.diag.ikev2-eesp.net-2-net-ipv4.
  diag.ikev2-eesp.net-2-net-ipv4 = (runEespTest ./ikev2-eesp/net-2-net-ipv4.nix).debug;
  diag.ikev2-eesp.net-2-net-ipv6 = (runEespTest ./ikev2-eesp/net-2-net-ipv6.nix).debug;
  diag.muse.net-2-net-ipv4 = (runMuseTest ./ikev2-muse/net-2-net-ipv4.nix).debug;
  diag.per-cpu-sas-encap = (runSmpTest ./per-cpu-sas-encap.nix).debug;
  diag.per-cpu-sas-no-child-sas = (runSmpTest ./per-cpu-sas-no-child-sas.nix).debug;
  diag.per-cpu-child-sa-delayed = (runSmpTest ./per-cpu-child-sa-delayed.nix).debug;
  diag.per-cpu-acquire-other-cpu = (runSmpTest ./per-cpu-acquire-other-cpu.nix).debug;
  diag.per-cpu-wildcard-fallback = (runSmpTest ./per-cpu-wildcard-fallback.nix).debug;
}
