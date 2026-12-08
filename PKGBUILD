# Maintainer: solder3t <solder3t@users.noreply.github.com>

pkgname=android-studio
pkgver=2026.1.2.10
pkgrel=1
_codename=quail2
pkgdesc="The official IDE for Android development"
arch=('x86_64')
url="https://developer.android.com/studio"
license=('custom:Proprietary')
depends=(
    'alsa-lib'
    'fontconfig'
    'freetype2'
    'libx11'
    'libxext'
    'libxi'
    'libxrender'
    'libxtst'
    'ttf-liberation'
    'which'
)
optdepends=(
    'qemu-full: KVM hardware acceleration for Android Emulator'
    'libgl: Emulator OpenGL support'
    'libpulse: Emulator audio support'
)
options=('!strip' '!debug')
source=(
    "https://dl.google.com/dl/android/studio/ide-zips/${pkgver}/android-studio-${_codename}-linux.tar.gz"
    "android-studio.desktop"
)
sha256sums=('SKIP' 'SKIP')

package() {
    install -d "${pkgdir}/opt" "${pkgdir}/usr/bin" \
        "${pkgdir}/usr/share/applications" \
        "${pkgdir}/usr/share/icons/hicolor/128x128/apps" \
        "${pkgdir}/usr/share/pixmaps"

    cp -a "${srcdir}/android-studio" "${pkgdir}/opt/android-studio"
    echo "${pkgver}" > "${pkgdir}/opt/android-studio/version.txt"

    local launcher_bin="/opt/android-studio/bin/studio"
    if [[ -f "${pkgdir}/opt/android-studio/bin/studio" ]]; then
        chmod 755 "${pkgdir}/opt/android-studio/bin/studio"
    elif [[ -f "${pkgdir}/opt/android-studio/bin/studio.sh" ]]; then
        launcher_bin="/opt/android-studio/bin/studio.sh"
    fi
    [[ -f "${pkgdir}/opt/android-studio/bin/studio.sh" ]] && chmod 755 "${pkgdir}/opt/android-studio/bin/studio.sh"

    printf '#!/usr/bin/env sh\nexec %s "$@"\n' "${launcher_bin}" \
        > "${pkgdir}/usr/bin/android-studio"
    chmod 755 "${pkgdir}/usr/bin/android-studio"

    install -m 644 "${srcdir}/android-studio.desktop" \
        "${pkgdir}/usr/share/applications/android-studio.desktop"
    if [[ "${launcher_bin}" != "/opt/android-studio/bin/studio" ]]; then
        sed -i "s|/opt/android-studio/bin/studio|${launcher_bin}|g" \
            "${pkgdir}/usr/share/applications/android-studio.desktop"
    fi

    if [[ -f "${pkgdir}/opt/android-studio/bin/studio.png" ]]; then
        install -m 644 "${pkgdir}/opt/android-studio/bin/studio.png" \
            "${pkgdir}/usr/share/icons/hicolor/128x128/apps/android-studio.png"
        install -m 644 "${pkgdir}/opt/android-studio/bin/studio.png" \
            "${pkgdir}/usr/share/pixmaps/android-studio.png"
    fi

    if [[ -f "${pkgdir}/opt/android-studio/bin/studio.svg" ]]; then
        install -d "${pkgdir}/usr/share/icons/hicolor/scalable/apps"
        install -m 644 "${pkgdir}/opt/android-studio/bin/studio.svg" \
            "${pkgdir}/usr/share/icons/hicolor/scalable/apps/android-studio.svg"
    fi
}
