# NixOS module: attach to VMs for kernel debugging.
# Sockets are named after the hostname to avoid collisions when multiple VMs run.
#
# Extra serial console (ttyS1) → unix socket on host:
#   screen $TMPDIR/<hostname>-nix-serial.sock
#   socat - unix-connect:$TMPDIR/<hostname>-nix-serial.sock
#
# GDB stub via unix socket:
#   gdb $(nix-build -A <target>.nodes.<hostname>.boot.kernelPackages.kernel.dev)/vmlinux
#   (gdb) target remote $TMPDIR/<hostname>-nix-debug.gdb
#
# $TMPDIR is set by the nixos-test-driver to the per-run machine state dir
# (e.g. /run/user/1111/vm-state-moon), which is cleaned up between runs.
#
# Kernel GDB scripts (lx-dmesg, lx-ps etc):
#   (gdb) set auto-load safe-path <kernel.dev>/lib/modules/*/build/scripts/gdb
#
# SSH (if basevpn.debug.sshPort is set):
#   ssh -p <sshPort> root@localhost
#   Convention: moon=2022, sun=2023, alice=2024, bob=2025
{
  config,
  lib,
  pkgs,
  ...
}: {
  options.basevpn.debug.sshPort = lib.mkOption {
    type = lib.types.nullOr lib.types.port;
    default =
      {
        moon = 2022;
        sun = 2023;
        alice = 2024;
        bob = 2025;
      }
      .${config.networking.hostName} or null;
    description = ''
      Host port forwarded to guest SSH (port 22). null disables SSH.
      Defaults per hostname per the convention above (moon=2022, sun=2023,
      alice=2024, bob=2025); hosts outside that set default to null (no
      SSH) unless set explicitly. Override explicitly to disable SSH for
      one of the four, or to use a different port.
    '';
    example = 2022;
  };

  config = let
    inherit (config.basevpn.debug) sshPort;
  in {
    # Disable KASLR so GDB symbol addresses match runtime addresses.
    boot.kernelParams = ["nokaslr"];

    # Full debug info + GDB scripts (lx-dmesg, lx-ps, etc.)
    basevpn.kernel.extraStructuredConfig = with lib.kernel; {
      DEBUG_INFO = yes;
      DEBUG_INFO_DWARF_TOOLCHAIN_DEFAULT = yes;
      DEBUG_INFO_REDUCED = no;
      GDB_SCRIPTS = option yes;
    };

    # GDB stub (unix socket) + extra serial console (unix socket), named by hostname
    virtualisation.qemu.options = [
      "-gdb"
      "unix:$TMPDIR/${config.networking.hostName}-nix-debug.gdb,server=on,wait=off"
      "-serial"
      "unix:$TMPDIR/${config.networking.hostName}-nix-serial.sock,server,nowait"
    ];

    virtualisation.forwardPorts = lib.mkIf (sshPort != null) [
      {
        from = "host";
        host.port = sshPort;
        guest.port = 22;
      }
    ];

    # The QEMU user network NIC (eth0) isn't renamed/addressed by
    # end-host-lib.nix, but that module does ship a "05-eth0" networkd file
    # for it (IPv6AcceptRA = false, to avoid colliding with sunMoonNet's
    # fec0::/16 -- see end-host-lib.nix). DHCP must be enabled too when SSH
    # port forwarding is wanted (QEMU assigns 10.0.2.15 via its built-in
    # DHCP). Contribute to the *same* "05-eth0" key rather than a separate
    # file: systemd-networkd applies only the alphanumerically-first
    # matching .network file per interface, not a merge of all matches, so
    # two competing files here would silently drop one or the other.
    systemd.network.networks."05-eth0" = lib.mkIf (sshPort != null) {
      matchConfig.Name = "eth0";
      networkConfig.DHCP = "ipv4";
    };

    # Auto-login root on extra serial console (ttyS1 in VM)
    systemd.services."serial-getty@ttyS1" = {
      enable = true;
      wantedBy = ["multi-user.target"];
      serviceConfig.ExecStart = lib.mkForce "${pkgs.util-linux}/sbin/agetty --autologin root ttyS1 115200 vt100";
    };

    # SSH access when a port is configured
    services.openssh = lib.mkIf (sshPort != null) {
      enable = true;
      settings.PermitRootLogin = "yes";
      settings.PermitEmptyPasswords = "yes";
    };

    users.users.root = lib.mkIf (sshPort != null) {
      hashedPassword = lib.mkForce "";
      hashedPasswordFile = lib.mkForce null;
      # Only added when the key exists on the evaluating machine.
      openssh.authorizedKeys.keyFiles =
        lib.optional (builtins.pathExists "/home/a/.ssh/id_ed25519.pub")
        "/home/a/.ssh/id_ed25519.pub";
    };

    # Debug tools inside VM
    environment.systemPackages = with pkgs; [
      binutils
      bpftrace
      gdb
      iproute2
      tcpdump
      strace
      vim
    ];
  };
}
