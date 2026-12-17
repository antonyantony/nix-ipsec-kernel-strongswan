{
  pkgs,
  lib,
  xdpToolsUrl,
  xdpToolsRef,
  xdpToolsRev ? null,
}:
pkgs.xdp-tools.overrideAttrs (old: {
  src = builtins.fetchGit ({
      url = xdpToolsUrl;
      ref = xdpToolsRef;
    }
    // lib.optionalAttrs (xdpToolsRev != null) {rev = xdpToolsRev;});
  # nixpkgs' musl.patch targets the released v1.6.3 tree; it doesn't apply
  # to an arbitrary local branch.
  patches = [];
  env =
    old.env
    // {
      # xdp_redirect_cpumap.bpf.c includes glibc's <string.h>. Under
      # `clang -target bpf`, __x86_64__ isn't defined, so glibc's
      # bits/wordsize.h falls through to its 32-bit branch and pulls in
      # gnu/stubs-32.h, which this sandbox's glibc doesn't ship (no
      # multilib). Defining __x86_64__/__LP64__ keeps it on the 64-bit
      # path instead.
      BPF_CFLAGS = old.env.BPF_CFLAGS + " -D__x86_64__ -D__LP64__";
    };
})
