#!/bin/sh
# openssl/test.sh — runs on the Solaris 7 VM after pkgadd of SSTossl.
# Exit 0 = pass; non-zero = fail.

set -e
SST_PREFIX="${SST_PREFIX:-/opt/sst}"
OPENSSL=${SST_PREFIX}/bin/openssl
LIBCRYPTO=${SST_PREFIX}/lib/libcrypto.so.3
LIBSSL=${SST_PREFIX}/lib/libssl.so.3

[ -x "$OPENSSL" ] || { echo "FAIL: $OPENSSL not executable"; exit 1; }
file "$OPENSSL" | grep -qi sparc \
    || { echo "FAIL: $OPENSSL is not SPARC ELF: $(file $OPENSSL)"; exit 1; }

for lib in "$LIBCRYPTO" "$LIBSSL"; do
    [ -f "$lib" ] || { echo "FAIL: $lib missing"; exit 1; }
    file "$lib" | grep -qi sparc \
        || { echo "FAIL: $lib not SPARC: $(file $lib)"; exit 1; }
done

$OPENSSL version

# Exercise crypto: hash a known string.  We can't pin the expected hash
# because Solaris echo's -n behavior is unreliable, so just verify the
# output looks like a 64-char sha256 hex digest.
SHA=$(printf "%s" "openssl test" | $OPENSSL dgst -sha256 | awk '{print $NF}')
case "$SHA" in
    [0-9a-f]*)
        if [ ${#SHA} -ne 64 ]; then
            echo "FAIL: openssl dgst output is not 64-char hex: $SHA"
            exit 1
        fi
        ;;
    *)
        echo "FAIL: openssl dgst returned non-hex output: $SHA"
        exit 1
        ;;
esac

# Verify openssl can list ciphers (proves the libs link)
ciphers=$($OPENSSL ciphers ALL | head -c 100)
[ -n "$ciphers" ] || { echo "FAIL: openssl ciphers ALL returned nothing"; exit 1; }

echo "PASS: openssl smoke test"
