{
  lib,
  pkgs,
}: let
  # protoMatch returns the nftables expression that matches the protocol:
  #   "esp"  → meta l4proto esp  (protocol 50, regular ESP)
  #   "eesp" → meta l4proto 49   (protocol 49, Extended ESP)
  # meta l4proto (unlike "ip protocol") matches both IPv4 and IPv6 packets.
  protoMatch = protocol:
    if protocol == "eesp"
    then "meta l4proto 49"
    else "meta l4proto esp";

  # ip6 addresses contain ":"; ip addresses don't.
  addrFamily = addr:
    if lib.hasInfix ":" addr
    then "ip6"
    else "ip";

  mkTableContent = protocol: flows: let
    counterDefs =
      lib.concatMapStrings ({name, ...}: ''
        counter ${name} {}
      '')
      flows;

    proto = protoMatch protocol;

    rules =
      lib.concatMapStrings ({
        name,
        srcIp,
        dstIp,
      }: ''
        ${proto} ${addrFamily srcIp} saddr ${srcIp} ${addrFamily dstIp} daddr ${dstIp} counter name ${name}
      '')
      flows;
  in ''
    ${counterDefs}
    chain ${protocol}-count-input {
      type filter hook input priority -1;
      ${rules}
      ${proto} accept
    }
    chain ${protocol}-count-output {
      type filter hook output priority -1;
      ${rules}
    }
  '';

  mkCounters = protocol: flows: {
    environment.systemPackages = [pkgs.nftables];
    networking.nftables = {
      enable = true;
      tables."${protocol}-counters" = {
        family = "inet";
        content = mkTableContent protocol flows;
      };
    };
  };

  # checkCounter: Python snippet asserting the named counter has seen at least
  # one packet.  Uses wait_until_succeeds so the tunnel can finish establishing.
  checkCounter = protocol: machine: name: ''
    ${machine}.wait_until_succeeds(
      "nft list counter inet ${protocol}-counters ${name} | grep 'packets [1-9]'", timeout=10
    )
  '';

  # checkBlackCounters: Python snippet asserting all security-critical counters
  # in the named black-interface inet table are zero.
  checkBlackCounters = machine: table: ''
    ${machine}.succeed(
      "nft list counter inet ${table} input-drop | grep 'packets 0 '"
    )
    ${machine}.succeed(
      "nft list counter inet ${table} output-drop | grep 'packets 0 '"
    )
    ${machine}.succeed(
      "nft list counter inet ${table} leak-out | grep 'packets 0 '"
    )
  '';
in {
  # flows = [ { name : string; srcIp : string; dstIp : string; } ]
  mkEspCounters = mkCounters "esp";
  mkEespCounters = mkCounters "eesp";

  # Interpolate into testScript: ${espLib.checkEspCounter "sun" "moon-to-sun"}
  checkEspCounter = checkCounter "esp";
  checkEespCounter = checkCounter "eesp";

  # Interpolate into testScript: ${espLib.checkBlackCounters "moon" "moon-black-sun"}
  inherit checkBlackCounters;
}
