PKG_CODE="SSTossl"
VERSION="3.6.2"
URL="https://github.com/openssl/openssl/releases/download/openssl-${VERSION}/openssl-${VERSION}.tar.gz"
SHA256="aaf51a1fe064384f811daeaeb4ec4dce7340ec8bd893027eee676af31e83a04f"

build_openssl() {
    banner "Building: openssl ${VERSION}"
    local dest="${STAGING}/openssl"
    rm -rf "$dest" "${WORK}/openssl-${VERSION}"

    download "${URL}" "${SOURCES}/openssl-${VERSION}.tar.gz"
    cd "$WORK" && tar xf "${SOURCES}/openssl-${VERSION}.tar.gz"
    cd "${WORK}/openssl-${VERSION}"

    # ---- Apply TGCware patches for Solaris SPARC ----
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
    make -j"${NPROC}" build_libs > "${LOGS}/openssl-make.log" 2>&1 || {
        log "  WARNING: make build_libs returned non-zero, checking for usable libraries..."
    }
    # Build the openssl CLI tool (separate step to avoid parallel race)
    log "  Building openssl 3.x programs..."
    make -j"${NPROC}" build_programs >> "${LOGS}/openssl-make.log" 2>&1 || {
        log "  WARNING: make build_programs returned non-zero (CLI tool may not be available)"
    }
    # Verify shared libs were actually built (OpenSSL 3.x uses .so.3)
    if [ ! -f libcrypto.so.3 ]; then
        log "  BUILD FAILED: libcrypto.so.3 not produced"
        tail -40 "${LOGS}/openssl-make.log"
        return 1
    fi
    if [ ! -f libssl.so.3 ]; then
        log "  BUILD FAILED: libssl.so.3 not produced"
        tail -40 "${LOGS}/openssl-make.log"
        return 1
    fi
    log "  Shared libs built: libcrypto.so.3 + libssl.so.3"

    log "  Installing openssl 3.x libs+headers+binary..."
    mkdir -p "${dest}${PREFIX}/lib/pkgconfig" "${dest}${PREFIX}/include" \
             "${dest}${PREFIX}/etc/ssl" "${dest}${PREFIX}/bin" \
             "${dest}${PREFIX}/lib/engines-3" "${dest}${PREFIX}/lib/ossl-modules"
    cp -P libssl.so* libcrypto.so* libssl.a libcrypto.a "${dest}${PREFIX}/lib/" 2>/dev/null || true
    cp -rP engines/*.so "${dest}${PREFIX}/lib/engines-3/" 2>/dev/null || true
    cp -rP providers/*.so "${dest}${PREFIX}/lib/ossl-modules/" 2>/dev/null || true
    cp -r include/openssl "${dest}${PREFIX}/include/"
    cp libssl.pc libcrypto.pc openssl.pc "${dest}${PREFIX}/lib/pkgconfig/" 2>/dev/null || true
    # Install the default openssl.cnf config file (required for LOAD_CONFIG init)
    cp apps/openssl.cnf "${dest}${PREFIX}/etc/ssl/openssl.cnf" 2>/dev/null || true
    cp apps/ct_log_list.cnf "${dest}${PREFIX}/etc/ssl/ct_log_list.cnf" 2>/dev/null || true
    # Install the openssl CLI tool
    if [ -f apps/openssl ]; then
        cp apps/openssl "${dest}${PREFIX}/bin/openssl"
        log "  Installed openssl binary"
    else
        log "  WARNING: openssl binary not built (CLI tool only, libs are fine)"
    fi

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
