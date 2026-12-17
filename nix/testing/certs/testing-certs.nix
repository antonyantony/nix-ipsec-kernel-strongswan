# strongSwan test CA + host certificates, generated once and shared by all
# hosts. Runs upstream testing/scripts/build-certs-chroot (the part of
# build-certs that needs no chroot/NBD) with the suite's own pki, at a pinned
# date so the output is stable: not-before = date - 2 days, EE lifetime 8 years.
{
  runCommand,
  strongswan,
  strongswanSrc ? strongswan.src,
  openssl,
  libfaketime,
  coreutils,
  gawk,
  gnused,
  util-linux,
  fakeDate ? "2026-12-01 00:00:00",
}: let
  # The suite's strongswan is built with --disable-defaults and ships no pki.
  # Build one from the same source with the default plugin set (+ ML-DSA).
  pki = strongswan.overrideAttrs (old: {
    src = strongswanSrc;
    configureFlags =
      (builtins.filter (f: f != "--disable-defaults") (old.configureFlags or []))
      ++ ["--enable-pki" "--enable-ml" "--enable-sha1" "--enable-sha2" "--enable-sha3" "--enable-md5" "--enable-hmac" "--enable-aes" "--enable-des" "--enable-rc2" "--enable-pkcs12" "--enable-gmp" "--enable-openssl"];
    doCheck = false;
  });
in
  runCommand "strongswan-testing-certs" {
  nativeBuildInputs = [pki openssl libfaketime coreutils gawk gnused util-linux];
} ''
  cp -r ${strongswanSrc}/testing testing
  chmod -R u+w testing
  patchShebangs testing/scripts
  cd testing
  export HOME=$TMPDIR
  touch $TMPDIR/strongswan.conf
  export STRONGSWAN_CONF=$TMPDIR/strongswan.conf
  faketime -f '@${fakeDate}' scripts/build-certs-chroot

  mkdir -p $out
  cp -r hosts $out/hosts
  cp -r tests $out/tests
''
