PKG_CODE="SSTossl"
VERSION="3.5.10"
URL="https://github.com/openssl/openssl/releases/download/openssl-${VERSION}/openssl-${VERSION}.tar.gz"
SHA256="809c73022dfbda5dc7c6c6908cb838d59cbbace61c02f4e6b5cbf0b3c456ca03"

build_openssl() {
    banner "Building: openssl ${VERSION}"
    local dest="${STAGING}/openssl"
    rm -rf "$dest" "${WORK}/openssl-${VERSION}"

    download "${URL}" "${SOURCES}/openssl-${VERSION}.tar.gz" || return 1
    verify_sha256 "${SOURCES}/openssl-${VERSION}.tar.gz" "${SHA256}" || return 1
    cd "$WORK" && tar xf "${SOURCES}/openssl-${VERSION}.tar.gz"
    cd "${WORK}/openssl-${VERSION}"

    # ---- Apply Solaris SPARC compatibility patches ----
    log "  Applying Solaris patches..."

    # Patch 0001: Fix getaddrinfo fallback (allow port 0 for tests)
    sed -i 's/&& portnum > 0 && portnum < 65536/\&\& portnum >= 0 \&\& portnum < 65536/' \
        crypto/bio/bio_addr.c

    # Patch 0002 (REMOVED): The <atomic.h> → <sys/atomic.h> sed dance is
    # no longer needed.  libsolcompat provides override/atomic.h at
    # the sysroot, patched by libsolcompat install-headers.
    # It includes <sys/atomic.h> and re-exports the Solaris 10+
    # convenience wrappers (atomic_cas_ptr, atomic_swap_ptr, etc.)
    # that OpenSSL 3.x expects.

    # Patch 0007: Don't enable SPARCv9 DES asm on v8 target
    for f in crypto/evp/e_des.c crypto/evp/e_des3.c include/crypto/des_platform.h; do
        if [ -f "$f" ]; then
            sed -i 's/(defined(__sparc) || defined(__sparc__))/(((defined(__sparc) || defined(__sparc__)) \&\& defined(__sparc_v9__)))/' "$f"
        fi
    done

    # OpenSSL uses its own Configure system (not autoconf)
    # Unset CC so --cross-compile-prefix works correctly
    local saved_cc="${CC}"
    unset CC

    log "  Configuring openssl 3.x..."
    ./Configure solaris-sparcv8-gcc \
        --prefix="${PREFIX}" \
        --libdir=lib \
        --openssldir="${PREFIX}/etc/ssl" \
        --cross-compile-prefix="${CROSS_PREFIX}/bin/${TARGET}-" \
        --with-rand-seed=devrandom,egd \
        shared \
        enable-egd \
        no-async \
        no-asm \
        no-tests \
        no-dgram \
        no-dtls \
        zlib \
        --sysroot="${SYSROOT}" \
        -Wno-incompatible-pointer-types \
        -Wno-implicit-function-declaration \
        -I"${SYSROOT}${PREFIX}/include" \
        -L"${SYSROOT}${PREFIX}/lib" \
        -L"${SYSROOT}/usr/lib" \
        -R${PREFIX}/lib \
        -Wl,-rpath-link,"${CROSS_PREFIX}/sparc-sun-solaris2.7/lib" \
        -Wl,-rpath-link,"${SYSROOT}/usr/lib" \
        -lsolcompat -lpthread -lnsl -lsocket \
        > "${LOGS}/openssl-configure.log" 2>&1 \
    || {
        log "  CONFIGURE FAILED"
        tail -30 "${LOGS}/openssl-configure.log"
        return 1
    }

    # Restore CC
    CC="${saved_cc}"

    # Fix linker map flag: OpenSSL Configure generates Solaris ld syntax (-M)
    # but our cross-toolchain uses GNU ld which needs --version-script
    sed -i 's/-Wl,-M,/-Wl,--version-script,/g' Makefile

    # Set explicit PATH to find cross-tools
    export PATH="${CROSS_PREFIX}/bin:${PATH}"

    log "  Building openssl 3.x libraries..."
    logged_make "${LOGS}/openssl-make.log" -j"${NPROC}" build_libs
    log "  Building openssl 3.x programs..."
    logged_make "${LOGS}/openssl-programs.log" -j"${NPROC}" build_programs

    # Install-generated exporters use the configured target prefix. Raw
    # build-tree .pc files describe /opt/work and must never reach packages.
    # Upstream: Configurations/unix-Makefile.tmpl install_sw/install_ssldirs.
    log "  Installing openssl software and configuration..."
    logged_make "${LOGS}/openssl-install.log" install_sw install_ssldirs DESTDIR="${dest}"
    chmod 0700 "${dest}${PREFIX}/etc/ssl/private"
    for required in lib/libcrypto.so.3 lib/libssl.so.3 bin/openssl \
                    lib/pkgconfig/libcrypto.pc lib/pkgconfig/libssl.pc \
                    lib/pkgconfig/openssl.pc include/openssl/ssl.h \
                    etc/ssl/openssl.cnf; do
        [ -s "${dest}${PREFIX}/${required}" ] || die "OpenSSL install missing ${required}"
    done
    for pc in libcrypto libssl openssl; do
        grep -Fx "prefix=${PREFIX}" "${dest}${PREFIX}/lib/pkgconfig/${pc}.pc" \
            >/dev/null || die "OpenSSL installed ${pc}.pc has incorrect target prefix"
    done

    unset PATH
    export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:${CROSS_PREFIX}/bin"

    # Clean old OpenSSL 1.1.x libs from sysroot before staging new 3.x libs
    rm -f "${SYSROOT}${PREFIX}/lib"/libssl.so* "${SYSROOT}${PREFIX}/lib"/libcrypto.so* \
          "${SYSROOT}${PREFIX}/lib"/libssl.a "${SYSROOT}${PREFIX}/lib"/libcrypto.a 2>/dev/null || true

    # Stage for downstream (libs, headers, pkg-config)
    cp -rP "${dest}${PREFIX}/lib"/libssl.* "${dest}${PREFIX}/lib"/libcrypto.* \
        "${SYSROOT}${PREFIX}/lib/" 2>/dev/null || true
    cp -r "${dest}${PREFIX}/include"/openssl "${SYSROOT}${PREFIX}/include/" 2>/dev/null || true
    mkdir -p "${SYSROOT}${PREFIX}/lib/pkgconfig"
    cp "${dest}${PREFIX}/lib/pkgconfig"/*.pc \
        "${SYSROOT}${PREFIX}/lib/pkgconfig/" 2>/dev/null || true

    # Verify sysroot now has 3.x libs
    if [ -f "${SYSROOT}${PREFIX}/lib/libssl.so.3" ]; then
        log "  Sysroot updated with OpenSSL 3.x libs"
    else
        log "  WARNING: Sysroot still missing libssl.so.3!"
    fi

    pkg_staging "${PKG_CODE}" "${VERSION}" "${dest}" "${PACKAGES_DIR}/openssl"
}
