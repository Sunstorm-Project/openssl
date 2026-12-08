#!/bin/sh
set -eu
prefix=${SST_PREFIX:-/opt/sst}
openssl=$prefix/bin/openssl
"$openssl" version
digest=`echo abc | "$openssl" dgst -sha256`
case "$digest" in
    *' edeaaff3f1774ad2888673770c6d64097e391bc362d7d6fb34982ddf0efd18cb') ;;
    *) echo 'Unexpected SHA-256 digest' >&2; exit 1 ;;
esac
bytes=`"$openssl" rand 32 | /usr/bin/wc -c`
test "$bytes" -eq 32
ciphers=`"$openssl" ciphers`
test -n "$ciphers"
echo 'OpenSSL digest, entropy and cipher checks passed'
