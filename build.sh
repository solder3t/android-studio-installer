#!/usr/bin/env bash
set -euo pipefail

# ANSI color codes
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m' # No Color

FALLBACK_VERSION="2026.1.2.10"
FALLBACK_CODENAME="quail2"

RESOLVED_VERSION="${RESOLVED_VERSION:-}"
RESOLVED_CODENAME="${RESOLVED_CODENAME:-}"
OUTDIR="${OUTDIR:-$HOME/rpkg}"
STAGE_DIR=""
PRINT_VERSION=false

cleanup() {
    if [[ -n "${STAGE_DIR:-}" && -d "$STAGE_DIR" ]]; then
        rm -rf "$STAGE_DIR"
    fi
}
trap cleanup EXIT INT TERM

# ── Version Auto-Detection ──────────────────────────────────────────────────
resolve_latest_version() {
    local feed_url="https://dl.google.com/android/studio/patches/updates.xml"
    local base_dl="https://dl.google.com/dl/android/studio/ide-zips"

    echo -e "${YELLOW}Checking updates feed for latest version...${NC}"

    local xml
    xml=$(curl -fsSL --max-time 8 "$feed_url" 2>/dev/null) || true

    if [[ -z "$xml" ]]; then
        echo -e "${YELLOW}Warning: Feed unreachable. Using fallback v${FALLBACK_VERSION}.${NC}"
        RESOLVED_VERSION="$FALLBACK_VERSION"
        RESOLVED_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    local ver_string
    ver_string=$(echo "$xml" | grep -A1 'status="release"' | grep -oP '(?<=version=")[^"]+' | head -1 || true)

    if [[ -z "$ver_string" ]]; then
        echo -e "${YELLOW}Warning: Could not parse feed. Using fallback v${FALLBACK_VERSION}.${NC}"
        RESOLVED_VERSION="$FALLBACK_VERSION"
        RESOLVED_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    local base_ver
    base_ver=$(echo "$ver_string" | grep -oP '\d{4}\.\d+\.\d+' || true)

    if [[ -z "$base_ver" ]]; then
        echo -e "${YELLOW}Warning: Could not parse base version. Using fallback v${FALLBACK_VERSION}.${NC}"
        RESOLVED_VERSION="$FALLBACK_VERSION"
        RESOLVED_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    local codename_raw
    codename_raw=$(echo "$ver_string" | sed -E 's/ \| [0-9].*//' | tr '[:upper:]' '[:lower:]' | tr -d ' ')
    local patch_raw
    patch_raw=$(echo "$ver_string" | grep -oiP 'Patch \d+' | tr '[:upper:]' '[:lower:]' | tr -d ' ' || true)

    local slug
    if [[ -n "$patch_raw" ]]; then
        slug="${codename_raw}-${patch_raw}"
    else
        slug="${codename_raw}"
    fi

    local major_ver patch_floor probe_ver found_ver=""
    major_ver=$(echo "$base_ver" | cut -d. -f1-3)
    patch_floor=$(echo "$FALLBACK_VERSION" | grep -oP '\d+$' || echo "1")
    local ceiling=$(( patch_floor + 30 ))

    echo -e "${YELLOW}Probing CDN for exact version...${NC}"
    for (( n=ceiling; n>=1; n-- )); do
        probe_ver="${major_ver}.${n}"
        local probe_url="${base_dl}/${probe_ver}/android-studio-${slug}-linux.tar.gz"
        local code
        code=$(curl -sI --max-time 4 "$probe_url" -o /dev/null -w "%{http_code}" 2>/dev/null) || true
        if [[ "$code" == "200" ]]; then
            found_ver="$probe_ver"
            break
        fi
    done

    if [[ -z "$found_ver" ]]; then
        echo -e "${YELLOW}Warning: CDN check failed. Using fallback v${FALLBACK_VERSION}.${NC}"
        RESOLVED_VERSION="$FALLBACK_VERSION"
        RESOLVED_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    RESOLVED_VERSION="$found_ver"
    RESOLVED_CODENAME="$slug"
}

# ── Build RPM ───────────────────────────────────────────────────────────────
build_rpm() {
    local version="$1"
    local slug="$2"

    echo -e "\n${BLUE}${BOLD}=== Building RPM Package ===${NC}"

    for tool in spectool rpkg; do
        if ! command -v "$tool" &>/dev/null; then
            echo -e "${RED}Error: Required packaging utility '${tool}' is missing.${NC}" >&2
            echo -e "Please install it: ${BLUE}sudo dnf install -y ${tool}${NC}" >&2
            exit 1
        fi
    done

    # Ensure spec file is aligned with current version
    sed -i "s/^Version:.*/Version:        ${version}/" android-studio.spec
    sed -i "s|android-studio-.*-linux.tar.gz|android-studio-${slug}-linux.tar.gz|g" android-studio.spec

    echo "Downloading sources..."
    spectool -gS android-studio.spec

    echo "Building RPM package..."
    rpkg local --outdir "$OUTDIR" --spec android-studio.spec

    echo -e "${GREEN}✓ RPM package built successfully in ${OUTDIR}${NC}"
}

# ── Build DEB ───────────────────────────────────────────────────────────────
build_deb() {
    local version="$1"
    local slug="$2"
    local dl_url="$3"

    echo -e "\n${BLUE}${BOLD}=== Building DEB Package ===${NC}"

    if ! command -v dpkg-deb &>/dev/null; then
        echo -e "${RED}Error: Required utility 'dpkg-deb' is missing.${NC}" >&2
        echo -e "Please install it: ${BLUE}sudo dnf install -y dpkg${NC} (or apt install dpkg)" >&2
        exit 1
    fi

    STAGE_DIR=$(mktemp -d -t android-studio-deb-XXXXXX)

    local install_dir="$STAGE_DIR/opt/android-studio"
    local bin_dir="$STAGE_DIR/usr/bin"
    local desktop_dir="$STAGE_DIR/usr/share/applications"
    local pixmap_dir="$STAGE_DIR/usr/share/pixmaps"
    local hicolor_128_dir="$STAGE_DIR/usr/share/icons/hicolor/128x128/apps"
    local hicolor_svg_dir="$STAGE_DIR/usr/share/icons/hicolor/scalable/apps"
    local control_dir="$STAGE_DIR/DEBIAN"

    mkdir -p "$install_dir" "$bin_dir" "$desktop_dir" "$pixmap_dir" "$hicolor_128_dir" "$control_dir"

    local tarball_name="android-studio-${slug}-linux.tar.gz"
    local tarball_path=""

    if [[ -f "$tarball_name" ]]; then
        echo "Using existing local package: $tarball_name"
        tarball_path="$tarball_name"
    else
        tarball_path="$STAGE_DIR/$tarball_name"
        echo "Downloading Android Studio package..."
        curl -fL --progress-bar -o "${tarball_path}.part" "$dl_url"
        mv "${tarball_path}.part" "$tarball_path"
    fi

    echo "Extracting to staging area..."
    tar -xzf "$tarball_path" -C "$STAGE_DIR/opt"

    if [[ ! -d "$install_dir" ]]; then
        local ext_dir
        ext_dir=$(find "$STAGE_DIR/opt" -maxdepth 1 -mindepth 1 -type d | head -n 1)
        if [[ -n "$ext_dir" ]]; then
            mv "$ext_dir" "$install_dir"
        else
            echo -e "${RED}Error: Extraction failed.${NC}" >&2
            exit 1
        fi
    fi

    echo "$version" > "$install_dir/version.txt"

    local launcher_bin="/opt/android-studio/bin/studio"
    if [[ -f "$install_dir/bin/studio" ]]; then
        chmod 755 "$install_dir/bin/studio"
    elif [[ -f "$install_dir/bin/studio.sh" ]]; then
        launcher_bin="/opt/android-studio/bin/studio.sh"
    else
        echo -e "${RED}Error: Neither bin/studio nor bin/studio.sh found in extracted archive.${NC}" >&2
        exit 1
    fi
    [[ -f "$install_dir/bin/studio.sh" ]] && chmod 755 "$install_dir/bin/studio.sh"

    echo "Creating launcher wrapper (${launcher_bin})..."
    cat > "$bin_dir/android-studio" <<WRAPPER
#!/usr/bin/env sh
exec ${launcher_bin} "\$@"
WRAPPER
    chmod 755 "$bin_dir/android-studio"

    echo "Configuring desktop integration..."
    if [[ -f "android-studio.desktop" ]]; then
        cp "android-studio.desktop" "$desktop_dir/android-studio.desktop"
        if [[ "$launcher_bin" != "/opt/android-studio/bin/studio" ]]; then
            sed -i "s|/opt/android-studio/bin/studio|${launcher_bin}|g" "$desktop_dir/android-studio.desktop"
        fi
    else
        cat > "$desktop_dir/android-studio.desktop" <<DESKTOP
[Desktop Entry]
Version=1.0
Type=Application
Name=Android Studio
Comment=The official IDE for Android development
GenericName=IDE
Exec=${launcher_bin} %f
Icon=android-studio
Terminal=false
Categories=Development;IDE;
StartupNotify=true
StartupWMClass=jetbrains-studio
Actions=new-project;

[Desktop Action new-project]
Name=New Project
Exec=${launcher_bin}
Icon=android-studio
DESKTOP
    fi
    chmod 644 "$desktop_dir/android-studio.desktop"

    # Extract icons
    local icon_src=""
    for candidate in \
        "$install_dir/bin/studio.png" \
        "$install_dir/bin/studio_128.png"; do
        if [[ -f "$candidate" ]]; then
            icon_src="$candidate"
            break
        fi
    done
    if [[ -n "$icon_src" ]]; then
        cp "$icon_src" "$pixmap_dir/android-studio.png"
        cp "$icon_src" "$hicolor_128_dir/android-studio.png"
        chmod 644 "$pixmap_dir/android-studio.png" "$hicolor_128_dir/android-studio.png"
    fi
    if [[ -f "$install_dir/bin/studio.svg" ]]; then
        mkdir -p "$hicolor_svg_dir"
        cp "$install_dir/bin/studio.svg" "$hicolor_svg_dir/android-studio.svg"
        chmod 644 "$hicolor_svg_dir/android-studio.svg"
    fi

    local installed_kb
    installed_kb=$(du -sk "$STAGE_DIR/opt" "$STAGE_DIR/usr" | awk '{sum += $1} END {print sum}')

    echo "Writing package control and maintainer scripts..."
    cat > "$control_dir/control" <<CONTROL
Package: android-studio
Version: ${version}-1
Section: devel
Priority: optional
Architecture: amd64
Installed-Size: ${installed_kb}
Maintainer: solder3t <solder3t@users.noreply.github.com>
Description: The official IDE for Android development
 Android Studio is the official integrated development environment (IDE)
 for Android app development, based on IntelliJ IDEA. It provides a
 fast, feature-rich environment for building apps for every Android device.
 Repackaged precompiled upstream binaries.
Depends: fonts-liberation, libx11-6, libxext6, libxrender1, libxtst6, libxi6, libfreetype6, libfontconfig1, tar, gzip
CONTROL
    chmod 644 "$control_dir/control"

    cat > "$control_dir/postinst" <<'POSTINST'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
POSTINST
    chmod 755 "$control_dir/postinst"

    cat > "$control_dir/postrm" <<'POSTRM'
#!/bin/sh
set -e
command -v update-desktop-database >/dev/null 2>&1 && update-desktop-database /usr/share/applications >/dev/null 2>&1 || true
command -v gtk-update-icon-cache >/dev/null 2>&1 && gtk-update-icon-cache -f -t /usr/share/icons/hicolor >/dev/null 2>&1 || true
POSTRM
    chmod 755 "$control_dir/postrm"

    echo "Building Debian package..."
    local deb_name="android-studio_${version}-1_amd64.deb"
    local -a dpkg_flags=()
    if dpkg-deb --help 2>/dev/null | grep -q -- '--root-owner-group'; then
        dpkg_flags+=(--root-owner-group)
    fi
    dpkg-deb "${dpkg_flags[@]}" --build "$STAGE_DIR" "$OUTDIR/$deb_name"

    rm -rf "$STAGE_DIR"
    STAGE_DIR=""
    echo -e "${GREEN}✓ Debian package built successfully: $OUTDIR/$deb_name${NC}"
}

# ── Build Arch Linux Package ────────────────────────────────────────────────
build_arch() {
    local version="$1"
    local slug="$2"

    echo -e "\n${BLUE}${BOLD}=== Building Arch Package ===${NC}"

    if ! command -v makepkg &>/dev/null; then
        echo -e "${RED}Error: Required packaging utility 'makepkg' is missing.${NC}" >&2
        echo -e "Please install it: ${BLUE}sudo pacman -S --needed base-devel${NC}" >&2
        exit 1
    fi

    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        echo -e "${RED}Error: makepkg cannot be run as root. Run './build.sh arch' as a non-root user.${NC}" >&2
        exit 1
    fi

    if [[ ! -f "PKGBUILD" ]]; then
        echo -e "${RED}Error: PKGBUILD not found in current directory.${NC}" >&2
        exit 1
    fi

    # Ensure PKGBUILD is aligned with current version
    sed -i "s/^pkgver=.*/pkgver=${version}/" PKGBUILD
    sed -i "s/^_codename=.*/_codename=${slug}/" PKGBUILD

    local -a makepkg_flags=(-f --noconfirm)
    if [[ "${CI:-false}" == "true" || "${MAKEPKG_NODEPS:-false}" == "true" ]]; then
        makepkg_flags+=(-d)
    else
        makepkg_flags+=(-s)
    fi

    echo "Building Arch package..."
    PKGDEST="$OUTDIR" makepkg "${makepkg_flags[@]}"

    echo -e "${GREEN}✓ Arch package built successfully in ${OUTDIR}${NC}"
}

# ── Main Entrypoint ──────────────────────────────────────────────────────────
# Parse package format target
TARGET=""
if [[ $# -gt 0 ]]; then
    case "$1" in
        rpm)    TARGET="rpm" ;;
        deb)    TARGET="deb" ;;
        arch)   TARGET="arch" ;;
        all)    TARGET="all" ;;
        --print-version)
            PRINT_VERSION=true
            ;;
        -h|--help)
            echo "Usage: $(basename "$0") [rpm | deb | arch | all | --print-version]"
            exit 0
            ;;
        *)
            echo -e "${RED}Error: Unknown target '$1'. Choose 'rpm', 'deb', 'arch', or 'all'.${NC}" >&2
            exit 1
            ;;
    esac
fi

if [[ "$PRINT_VERSION" == "true" ]]; then
    if [[ -z "$RESOLVED_VERSION" || -z "$RESOLVED_CODENAME" ]]; then
        resolve_latest_version >&2
    fi
    echo "version=${RESOLVED_VERSION}"
    echo "codename=${RESOLVED_CODENAME}"
    exit 0
fi

mkdir -p "$OUTDIR"

# Auto-detect target format based on packaging tools if not specified
if [[ -z "$TARGET" ]]; then
    if command -v rpkg &>/dev/null && command -v spectool &>/dev/null; then
        TARGET="rpm"
    elif command -v dpkg-deb &>/dev/null; then
        TARGET="deb"
    elif command -v makepkg &>/dev/null; then
        TARGET="arch"
    else
        # Default fallback depending on host command existence
        if command -v dnf &>/dev/null; then
            TARGET="rpm"
        elif command -v pacman &>/dev/null; then
            TARGET="arch"
        else
            TARGET="deb"
        fi
    fi
    echo -e "${YELLOW}Auto-detected target format: ${BOLD}${TARGET}${NC}"
fi

if [[ -z "$RESOLVED_VERSION" || -z "$RESOLVED_CODENAME" ]]; then
    resolve_latest_version
fi
DL_URL="https://dl.google.com/dl/android/studio/ide-zips/${RESOLVED_VERSION}/android-studio-${RESOLVED_CODENAME}-linux.tar.gz"

echo -e "${BLUE}Resolved version: ${BOLD}${RESOLVED_VERSION} (${RESOLVED_CODENAME})${NC}"

if [[ "$TARGET" == "rpm" || "$TARGET" == "all" ]]; then
    build_rpm "$RESOLVED_VERSION" "$RESOLVED_CODENAME"
fi

if [[ "$TARGET" == "deb" || "$TARGET" == "all" ]]; then
    build_deb "$RESOLVED_VERSION" "$RESOLVED_CODENAME" "$DL_URL"
fi

if [[ "$TARGET" == "arch" || "$TARGET" == "all" ]]; then
    build_arch "$RESOLVED_VERSION" "$RESOLVED_CODENAME"
fi
