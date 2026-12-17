# Shared test configuration: the Python preamble (TIMEOUT_* constants and
# helper functions from testlib.py such as wait_for_sa, check_sas, check_certs).
#
# Usage:
#   let testConf = import ../hosts/testing-conf.nix; in {
#     testScript = ''
#       ${testConf.preamble}
#       machine.wait_for_unit("foo.service", timeout=TIMEOUT_UNIT)
#     '';
#   }
{
  # TIMEOUT_* constants and helpers all live in testlib.py
  preamble = builtins.readFile ./testlib.py;
}
