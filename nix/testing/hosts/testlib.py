# Python helpers shared by all test scripts. Appended to every testScript via
# testing-conf.nix (`preamble`); the functions are only defined, so tests that
# don't call them are unaffected. `machine` arguments are NixOS test machines.
import re

# Timeouts (seconds)
TIMEOUT_UNIT = 60   # systemd unit start (network-online.target)
TIMEOUT_SA = 60     # IKE SA establishment
TIMEOUT_PING = 20   # ping through tunnel
TIMEOUT_CMD = 30    # a single swanctl/ip query (machine.succeed has no timeout)

# names exposed in the interactive driver console without an import
__all__ = [
    "TIMEOUT_UNIT", "TIMEOUT_SA", "TIMEOUT_PING", "TIMEOUT_CMD",
    "wait_for_sa", "check_sas", "check_certs",
]


def wait_for_sa(machine, conn, timeout=TIMEOUT_SA):
    """Wait until an IKE SA matching `conn` is ESTABLISHED on `machine`."""
    return machine.wait_until_succeeds(
        f"swanctl --list-sas 2>&1 | grep -q '{conn}.*ESTABLISHED'",
        timeout=timeout,
    )


def check_sas(machine, pattern, timeout=TIMEOUT_CMD):
    """`swanctl --list-sas --raw` output on `machine` matches regex `pattern`.

    The regex is applied with re.S, as in upstream evaltest.dat (".*" spans
    lines). Returns the raw output.
    """
    out = machine.succeed("swanctl --list-sas --raw 2>/dev/null", timeout=timeout)
    assert re.search(pattern, out, re.S), \
        f"{machine.name}: no match for {pattern}\n{out}"
    return out


def check_certs(machine, own):
    """Test CA and `own` cert are loaded on `machine`; no cert is expired.

    Needs basevpn.strongswan.testCerts = true. `own` is the CN of the node's
    own certificate, e.g. "moon.strongswan.org" or "carol@strongswan.org".
    """
    out = machine.succeed("swanctl --list-certs 2>&1", timeout=TIMEOUT_CMD)
    print(out)
    assert f'CN={own}"' in out, f"{machine.name}: own cert {own} not loaded"
    assert 'CN=strongSwan Root CA"' in out, f"{machine.name}: CA not loaded"
    # every cert is issued by the test CA (the CA is its own issuer)
    issuers = re.findall(r'issuer:\s+"([^"]*)"', out)
    assert issuers and all("CN=strongSwan Root CA" in i for i in issuers), \
        f"{machine.name}: unexpected issuer(s) {issuers}"
    # swanctl marks each validity bound ", ok" unless expired / not yet valid
    bounds = re.findall(r"not (?:before|after)\s.*", out)
    assert bounds, f"{machine.name}: no validity information"
    for b in bounds:
        assert ", ok" in b, f"{machine.name}: bad validity: {b}"
    assert not re.search(r"expired|not yet valid", out), \
        f"{machine.name}: expired cert"
