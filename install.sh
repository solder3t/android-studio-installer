#!/usr/bin/env bash

# Android Studio Linux Installer
# A secure, robust, and native installation script for Linux.
#
# Usage:
#   ./install.sh [options]
#
# Options:
#   --user                  Install to user space (~/.local) without requiring root privileges.
#   --package [rpm|deb|arch] Install via native OS package (GitHub Release or local build).
#   --build-pkg             Build the native OS package locally via build.sh (with --package).
#   --url <url>             Override the default download URL.
#   --dry-run               Run pre-flight checks and download the package but do not write any files.
#   --check-update          Check if an update is available for the installed version.
#   -y, --yes               Automatic yes to prompts (bypass confirmation).
#   --offline               Skip version check and use the bundled fallback version.
#   -h, --help              Show help message.

set -euo pipefail

# ANSI color codes for premium terminal output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[0;33m'
BLUE='\033[0;34m'
BOLD='\033[1m'
NC='\033[0m' # No Color

# ── Application Constants ────────────────────────────────────────────────────
APP_NAME_SHORT="android-studio"
APP_NAME_PRETTY="Android Studio"
BINARY_WRAPPER="studio"           # native launcher inside the extracted directory
APP_COMMENT="The official IDE for Android development"
WM_CLASS="jetbrains-studio"

# ── Bundled Fallback (used if the update feed is unreachable) ────────────────
FALLBACK_VERSION="2026.1.2.10"
FALLBACK_CODENAME="quail2"

# ── Runtime State ────────────────────────────────────────────────────────────
APP_VERSION=""      # resolved at runtime
APP_CODENAME=""     # resolved at runtime
DOWNLOAD_URL_X64="" # resolved at runtime

# ── Runtime State ────────────────────────────────────────────────────────────
INSTALL_SCOPE="system"
INSTALL_METHOD="auto" # auto | direct | package
PKG_FORMAT="auto"     # auto | rpm | deb | arch
BUILD_PKG=false
DOWNLOAD_URL=""
DRY_RUN=false
CHECK_UPDATE=false
AUTO_CONFIRM=false
OFFLINE=false
TEMP_DIR=""
BACKUP_APP_DIR=""
INSTALL_SUCCESSFUL=false
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" 2>/dev/null && pwd || true)"

# ── Privilege Helper ─────────────────────────────────────────────────────────
escalate_cmd() {
    if [[ "$INSTALL_SCOPE" == "system" && "${EUID:-$(id -u)}" -ne 0 ]]; then
        sudo "$@"
    else
        "$@"
    fi
}

# ── Help ─────────────────────────────────────────────────────────────────────
show_help() {
    cat <<EOF
Usage: $(basename "$0") [options]

Installs the latest stable ${APP_NAME_PRETTY} on Linux.
The latest version is resolved automatically from Google's update feed.

Options:
  --user                     Install to user space (~/.local) without requiring root/sudo.
  --package [rpm|deb|arch]   Install via native OS package instead of raw tarball extraction.
                             Downloads from GitHub Releases or builds locally if cloned.
  --pkg [rpm|deb|arch]       Alias for --package.
  --build-pkg                Force building the native package locally via build.sh.
  --url <url>                Override the download URL (skips version auto-detection).
  --offline                  Skip the version feed check; use the bundled fallback version.
  --dry-run                  Perform pre-flight checks and package download only. No files written.
  --check-update             Check if an update is available for the installed version.
  -y, --yes                  Automatic yes to prompts (bypass confirmation during upgrades).
  -h, --help                 Show this help message.
EOF
}

# ── Argument Parsing ─────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
    case "$1" in
        --user)
            INSTALL_SCOPE="user"
            [[ "$INSTALL_METHOD" == "auto" ]] && INSTALL_METHOD="direct"
            shift
            ;;
        --package=*|--pkg=*)
            INSTALL_METHOD="package"
            PKG_FORMAT="${1#*=}"
            case "$PKG_FORMAT" in
                rpm|deb|arch) ;;
                *)
                    echo -e "${RED}Error: Unsupported package format '${PKG_FORMAT}'. Choose rpm, deb, or arch.${NC}" >&2
                    exit 1
                    ;;
            esac
            shift
            ;;
        --package|--pkg)
            INSTALL_METHOD="package"
            case "${2:-}" in
                rpm|deb|arch)
                    PKG_FORMAT="$2"
                    shift 2
                    ;;
                *)
                    PKG_FORMAT="auto"
                    shift
                    ;;
            esac
            ;;
        --build-pkg)
            INSTALL_METHOD="package"
            BUILD_PKG=true
            shift
            ;;
        --url)
            if [[ -n "${2:-}" ]]; then
                DOWNLOAD_URL="$2"
                [[ "$INSTALL_METHOD" == "auto" ]] && INSTALL_METHOD="direct"
                shift 2
            else
                echo -e "${RED}Error: --url requires a value.${NC}" >&2
                exit 1
            fi
            ;;
        --dry-run)
            DRY_RUN=true
            shift
            ;;
        --check-update)
            CHECK_UPDATE=true
            shift
            ;;
        -y|--yes)
            AUTO_CONFIRM=true
            shift
            ;;
        --offline)
            OFFLINE=true
            shift
            ;;
        -h|--help)
            show_help
            exit 0
            ;;
        *)
            echo -e "${RED}Error: Unknown option '$1'${NC}" >&2
            show_help
            exit 1
            ;;
    esac
done

echo -e "${BLUE}${BOLD}=== Android Studio Linux Installer ===${NC}"

# Validate option combinations
if [[ "$INSTALL_METHOD" == "package" && "$INSTALL_SCOPE" == "user" ]]; then
    echo -e "${RED}Error: --package installs a system-wide OS package and cannot be combined with --user.${NC}" >&2
    exit 1
fi
if [[ "$INSTALL_METHOD" == "package" && -n "$DOWNLOAD_URL" ]]; then
    echo -e "${RED}Error: --url overrides the archive URL for direct installs and cannot be combined with --package.${NC}" >&2
    exit 1
fi

# ── Native Package Helpers ───────────────────────────────────────────────────
detect_pkg_format() {
    local os_ids=""
    if [[ -r /etc/os-release ]]; then
        os_ids=$(grep -E '^(ID|ID_LIKE)=' /etc/os-release | cut -d= -f2- | tr -d '"' | tr '[:upper:]' '[:lower:]' | tr '\n' ' ')
    fi
    if [[ "$os_ids" =~ (fedora|rhel|centos|rocky|almalinux|nobara|bazzite) ]] && command -v dnf &>/dev/null; then
        echo "rpm"
    elif [[ "$os_ids" =~ (debian|ubuntu|linuxmint|pop|elementary|zorin|kali) ]] && command -v apt-get &>/dev/null; then
        echo "deb"
    elif [[ "$os_ids" =~ (arch|manjaro|endeavouros|cachyos|garuda) ]] && command -v pacman &>/dev/null; then
        echo "arch"
    elif command -v dnf &>/dev/null; then
        echo "rpm"
    elif command -v apt-get &>/dev/null; then
        echo "deb"
    elif command -v pacman &>/dev/null; then
        echo "arch"
    fi
}

is_pkg_managed() {
    local fmt="$1"
    case "$fmt" in
        rpm)
            command -v rpm &>/dev/null && rpm -q "$APP_NAME_SHORT" &>/dev/null
            ;;
        deb)
            command -v dpkg-query &>/dev/null && \
                dpkg-query -W -f='${Status}' "$APP_NAME_SHORT" 2>/dev/null | grep -q 'install ok installed'
            ;;
        arch)
            command -v pacman &>/dev/null && pacman -Qi "$APP_NAME_SHORT" &>/dev/null
            ;;
        *)
            return 1
            ;;
    esac
}

install_native_package() {
    local fmt="$1"
    local pm_cmd=""
    local asset_regex=""

    case "$fmt" in
        rpm)
            pm_cmd="dnf"
            asset_regex='\.x86_64\.rpm$'
            ;;
        deb)
            pm_cmd="apt-get"
            asset_regex='\.deb$'
            ;;
        arch)
            pm_cmd="pacman"
            asset_regex='\.pkg\.tar\.zst$'
            ;;
        *)
            echo -e "${RED}Error: Unsupported package format '$fmt'.${NC}" >&2
            exit 1
            ;;
    esac

    if ! command -v "$pm_cmd" &>/dev/null; then
        echo -e "${RED}Error: Package manager '${pm_cmd}' is required for '${fmt}' packages but was not found.${NC}" >&2
        exit 1
    fi

    local pkg_file=""
    local built_dir="$TEMP_DIR/built"

    # Try downloading prebuilt package from GitHub Releases unless --build-pkg or --offline is set
    if [[ "$BUILD_PKG" == "false" && "$OFFLINE" == "false" ]]; then
        local api_url="https://api.github.com/repos/solder3t/android-studio-installer/releases/latest"
        echo -e "${YELLOW}Checking GitHub Releases for prebuilt ${fmt} package...${NC}"
        local release_json=""
        release_json=$(curl -fsSL --max-time 10 "$api_url" 2>/dev/null) || true

        if [[ -n "$release_json" ]]; then
            local release_tag pkg_url sums_url
            release_tag=$(echo "$release_json" | grep -oP '"tag_name"\s*:\s*"\K[^"]+' | head -1 || true)
            pkg_url=$(echo "$release_json" | grep -oP '"browser_download_url"\s*:\s*"\K[^"]+' | grep -E "$asset_regex" | head -1 || true)
            sums_url=$(echo "$release_json" | grep -oP '"browser_download_url"\s*:\s*"\K[^"]+' | grep -E '/SHA256SUMS\.txt$' | head -1 || true)

            if [[ -n "$pkg_url" ]]; then
                local pkg_name
                pkg_name=$(basename "$pkg_url")
                echo -e "${BLUE}Found release ${BOLD}${release_tag:-latest}${NC}${BLUE}: ${pkg_name}${NC}"

                if [[ -n "$release_tag" && "$release_tag" != "v${APP_VERSION}" ]]; then
                    echo -e "${YELLOW}Note: Latest GitHub Release is ${release_tag}, while upstream feed resolved v${APP_VERSION}.${NC}"
                fi

                echo -e "${YELLOW}Downloading ${pkg_name}...${NC}"
                if curl -fL --progress-bar -o "$TEMP_DIR/$pkg_name" "$pkg_url"; then
                    pkg_file="$TEMP_DIR/$pkg_name"
                    if [[ -n "$sums_url" ]] && command -v sha256sum &>/dev/null; then
                        if curl -fsSL --max-time 10 -o "$TEMP_DIR/SHA256SUMS.txt" "$sums_url" 2>/dev/null; then
                            local sum_line
                            sum_line=$(awk -v f="$pkg_name" '$2 == f {print; exit}' "$TEMP_DIR/SHA256SUMS.txt" || true)
                            if [[ -n "$sum_line" ]]; then
                                echo -e "${YELLOW}Verifying SHA256 checksum...${NC}"
                                (cd "$TEMP_DIR" && printf '%s\n' "$sum_line" | sha256sum -c -)
                                echo -e "${GREEN}✓ Checksum verified.${NC}"
                            fi
                        fi
                    fi
                else
                    echo -e "${YELLOW}Warning: Failed to download release package. Checking local build fallback...${NC}"
                    pkg_file=""
                fi
            fi
        fi
    fi

    # Fallback: build locally via build.sh when running from a cloned repository
    if [[ -z "$pkg_file" ]]; then
        if [[ -n "$SCRIPT_DIR" && -f "$SCRIPT_DIR/build.sh" ]]; then
            echo -e "${YELLOW}Building ${fmt} package locally via build.sh...${NC}"
            mkdir -p "$built_dir"
            if [[ "$fmt" == "arch" && "${EUID:-$(id -u)}" -eq 0 ]]; then
                if [[ -n "${SUDO_USER:-}" ]]; then
                    chown -R "$SUDO_USER" "$built_dir"
                    su -s /bin/bash "$SUDO_USER" -c \
                        "cd $(printf '%q' "$SCRIPT_DIR") && OUTDIR=$(printf '%q' "$built_dir") RESOLVED_VERSION=$(printf '%q' "$APP_VERSION") RESOLVED_CODENAME=$(printf '%q' "$APP_CODENAME") ./build.sh arch"
                else
                    echo -e "${RED}Error: makepkg cannot run as root. Re-run without sudo (sudo is requested only for pacman -U).${NC}" >&2
                    exit 1
                fi
            else
                (
                    cd "$SCRIPT_DIR"
                    OUTDIR="$built_dir" \
                    RESOLVED_VERSION="$APP_VERSION" \
                    RESOLVED_CODENAME="$APP_CODENAME" \
                    ./build.sh "$fmt"
                )
            fi
            pkg_file=$(find "$built_dir" -type f | grep -E "$asset_regex" | head -1 || true)
            if [[ -z "$pkg_file" || ! -f "$pkg_file" ]]; then
                echo -e "${RED}Error: Local package build completed but no matching '${fmt}' package was found in ${built_dir}.${NC}" >&2
                exit 1
            fi
        else
            echo -e "${RED}Error: No prebuilt '${fmt}' package found on GitHub Releases and local build.sh is unavailable.${NC}" >&2
            echo -e "${YELLOW}Hint: Run without --package for direct tarball installation, or clone the repo and run ./install.sh --package.${NC}" >&2
            exit 1
        fi
    fi

    if [[ "$DRY_RUN" == "true" ]]; then
        echo -e "${BLUE}[DRY RUN] Native package ready: ${pkg_file}${NC}"
        echo -e "${BLUE}[DRY RUN] Would install using ${pm_cmd}.${NC}"
        echo -e "${GREEN}✓ Dry-run completed successfully.${NC}"
        exit 0
    fi

    # Clean up unmanaged tarball install to avoid file conflicts or PATH shadowing
    if ! is_pkg_managed "$fmt"; then
        if [[ -d /opt/android-studio || -e /usr/local/bin/android-studio ]]; then
            echo -e "${YELLOW}Cleaning up previous non-package installation before installing native package...${NC}"
            escalate_cmd rm -rf \
                /opt/android-studio \
                /usr/local/bin/android-studio \
                /usr/share/applications/android-studio.desktop \
                /usr/share/pixmaps/android-studio.png \
                /usr/share/icons/hicolor/128x128/apps/android-studio.png \
                /usr/share/icons/hicolor/scalable/apps/android-studio.svg
        fi
    fi

    # Ensure _apt / non-root package sandbox readers can access the package file
    chmod 755 "$TEMP_DIR"
    chmod 644 "$pkg_file"
    [[ -d "$built_dir" ]] && chmod -R a+rX "$built_dir"

    echo -e "${YELLOW}Installing ${APP_NAME_PRETTY} via ${pm_cmd}...${NC}"
    case "$fmt" in
        rpm)
            if [[ "$AUTO_CONFIRM" == "true" || ! -t 0 ]]; then
                escalate_cmd dnf install -y "$pkg_file"
            else
                escalate_cmd dnf install "$pkg_file"
            fi
            ;;
        deb)
            if [[ "$AUTO_CONFIRM" == "true" || ! -t 0 ]]; then
                escalate_cmd apt-get install -y "$pkg_file"
            else
                escalate_cmd apt-get install "$pkg_file"
            fi
            ;;
        arch)
            if [[ "$AUTO_CONFIRM" == "true" || ! -t 0 ]]; then
                escalate_cmd pacman -U --noconfirm "$pkg_file"
            else
                escalate_cmd pacman -U "$pkg_file"
            fi
            ;;
    esac

    INSTALL_SUCCESSFUL=true
    echo -e "\n${GREEN}${BOLD}✓ ${APP_NAME_PRETTY} installed via native ${fmt} package!${NC}"
    echo -e "You can launch the application via:"
    echo -e "  * Terminal command:   ${BOLD}android-studio${NC}"
    echo -e "  * Application menu:   ${BOLD}${APP_NAME_PRETTY}${NC}"
    echo ""
    echo -e "${YELLOW}${BOLD}📝 First-run tip:${NC}"
    echo -e "  On first launch, Android Studio will guide you through SDK setup."
    echo -e "  Set your SDK location to: ${BOLD}\$HOME/Android/Sdk${NC}"
    exit 0
}

# ── Architecture Check ───────────────────────────────────────────────────────
ARCH=$(uname -m)
if [[ "$ARCH" != "x86_64" ]]; then
    echo -e "${RED}Error: Android Studio Linux builds are only available for x86_64.\n       Detected architecture: ${ARCH}${NC}" >&2
    exit 1
fi

# ── Version Auto-Detection ──────────────────────────────────────────────────
# Derives the download slug from the update feed version string, then probes
# Google's CDN to find the correct numeric version (which the feed omits).
# Falls back to FALLBACK_VERSION/FALLBACK_CODENAME if the feed is unreachable.
resolve_latest_version() {
    local feed_url="https://dl.google.com/android/studio/patches/updates.xml"
    local base_dl="https://dl.google.com/dl/android/studio/ide-zips"

    echo -e "${YELLOW}Checking for the latest stable release...${NC}"

    # Fetch the update XML; timeout quickly so we don't stall the install
    local xml
    xml=$(curl -fsSL --max-time 8 "$feed_url" 2>/dev/null) || true

    if [[ -z "$xml" ]]; then
        echo -e "${YELLOW}Warning: Update feed unreachable. Using bundled fallback v${FALLBACK_VERSION}.${NC}"
        APP_VERSION="$FALLBACK_VERSION"
        APP_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    # Extract the first <build version="..."> inside the release channel
    # The release channel has status="release"; it appears before beta/canary
    local ver_string
    ver_string=$(echo "$xml" | grep -A1 'status="release"' | grep -oP '(?<=version=")[^"]+' | head -1 || true)

    if [[ -z "$ver_string" ]]; then
        echo -e "${YELLOW}Warning: Could not parse update feed. Using bundled fallback v${FALLBACK_VERSION}.${NC}"
        APP_VERSION="$FALLBACK_VERSION"
        APP_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    # Derive base version (e.g. "Quail 1 | 2026.1.1 Patch 2" -> "2026.1.1")
    local base_ver
    base_ver=$(echo "$ver_string" | grep -oP '\d{4}\.\d+\.\d+' || true)

    if [[ -z "$base_ver" ]]; then
        echo -e "${YELLOW}Warning: Could not parse base version from '${ver_string}'. Using bundled fallback v${FALLBACK_VERSION}.${NC}"
        APP_VERSION="$FALLBACK_VERSION"
        APP_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    # Derive codename slug:
    #   "Quail 1 | 2026.1.1"          -> "quail1"
    #   "Quail 1 | 2026.1.1 Patch 2"  -> "quail1-patch2"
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

    echo -e "${BLUE}Latest stable: ${BOLD}${ver_string}${NC}"
    echo -e "${BLUE}Codename slug: ${BOLD}${slug}${NC}"

    # Probe the CDN to find the correct numeric version.
    # The feed omits this number so we scan downward from a ceiling.
    # We start from FALLBACK_VERSION's last segment + a small buffer.
    local base_prefix major_ver patch_floor probe_ver found_ver=""
    major_ver=$(echo "$base_ver" | cut -d. -f1-3)   # e.g. 2026.1.1
    patch_floor=$(echo "$FALLBACK_VERSION" | grep -oP '\d+$' || echo "1") # last segment of fallback, e.g. 10
    local ceiling=$(( patch_floor + 30 ))

    echo -e "${YELLOW}Probing CDN for version number (this is fast)...${NC}"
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
        echo -e "${YELLOW}Warning: Could not locate download for '${slug}'. Using bundled fallback v${FALLBACK_VERSION}.${NC}"
        APP_VERSION="$FALLBACK_VERSION"
        APP_CODENAME="$FALLBACK_CODENAME"
        return
    fi

    APP_VERSION="$found_ver"
    APP_CODENAME="$slug"
    echo -e "${GREEN}✓ Resolved: Android Studio ${APP_VERSION} (${APP_CODENAME})${NC}"
}

# Resolve version unless --url was given (user supplied their own) or --offline
if [[ -z "$DOWNLOAD_URL" && "$OFFLINE" == "false" ]]; then
    resolve_latest_version
else
    # Use fallback values for offline/url-override mode
    APP_VERSION="$FALLBACK_VERSION"
    APP_CODENAME="$FALLBACK_CODENAME"
    [[ "$OFFLINE" == "true" ]] && echo -e "${YELLOW}Offline mode: using bundled fallback v${APP_VERSION}.${NC}"
fi

DOWNLOAD_URL_X64="https://dl.google.com/dl/android/studio/ide-zips/${APP_VERSION}/android-studio-${APP_CODENAME}-linux.tar.gz"

# Set download URL if not overridden by --url
[[ -z "$DOWNLOAD_URL" ]] && DOWNLOAD_URL="$DOWNLOAD_URL_X64"

echo -e "${BLUE}Version:       ${BOLD}${APP_VERSION}${NC}"
echo -e "${BLUE}Architecture:  ${BOLD}${ARCH}${NC}"
echo -e "${BLUE}Install scope: ${BOLD}${INSTALL_SCOPE}${NC}"

# ── Path Definitions ─────────────────────────────────────────────────────────
if [[ "$INSTALL_SCOPE" == "system" ]]; then
    TARGET_PARENT_DIR="/opt"
    TARGET_APP_DIR="/opt/android-studio"
    TARGET_BIN_PATH="/usr/local/bin/android-studio"
    DESKTOP_ENTRY_DIR="/usr/share/applications"
    DESKTOP_ENTRY_PATH="${DESKTOP_ENTRY_DIR}/android-studio.desktop"
    ICON_TARGET_DIR="/usr/share/pixmaps"
    ICON_HICOLOR_DIR="/usr/share/icons/hicolor"
else
    TARGET_PARENT_DIR="$HOME/.local/share"
    TARGET_APP_DIR="$HOME/.local/share/android-studio"
    TARGET_BIN_PATH="$HOME/.local/bin/android-studio"
    DESKTOP_ENTRY_DIR="$HOME/.local/share/applications"
    DESKTOP_ENTRY_PATH="${DESKTOP_ENTRY_DIR}/android-studio.desktop"
    ICON_TARGET_DIR="$HOME/.local/share/pixmaps"
    ICON_HICOLOR_DIR="$HOME/.local/share/icons/hicolor"
fi

# ── Version Detection (Upgrade / Reinstall) ──────────────────────────────────
CURRENT_VERSION="none"
if [[ -f "$TARGET_APP_DIR/version.txt" ]]; then
    CURRENT_VERSION=$(cat "$TARGET_APP_DIR/version.txt" 2>/dev/null || echo "unknown")
elif [[ -d "$TARGET_APP_DIR" || -L "$TARGET_BIN_PATH" ]]; then
    CURRENT_VERSION="legacy"
fi

# Check for updates
if [[ "$CHECK_UPDATE" == "true" ]]; then
    if [[ "$CURRENT_VERSION" == "none" ]]; then
        echo -e "${YELLOW}${APP_NAME_PRETTY} is not currently installed in ${INSTALL_SCOPE} scope.${NC}"
        exit 0
    elif [[ "$CURRENT_VERSION" == "$APP_VERSION" ]]; then
        echo -e "${GREEN}${APP_NAME_PRETTY} is up to date (v${CURRENT_VERSION}).${NC}"
        exit 0
    else
        echo -e "${BLUE}An update is available for ${APP_NAME_PRETTY}!${NC}"
        echo -e "Installed version: ${YELLOW}v${CURRENT_VERSION}${NC}"
        echo -e "Latest version:    ${GREEN}v${APP_VERSION}${NC}"
        echo -e "\nRun without ${BOLD}--check-update${NC} to install it."
        exit 0
    fi
fi

# Offer native package vs direct install interactively when no method was forced
if [[ "$INSTALL_METHOD" == "auto" ]]; then
    DETECTED_PKG_FORMAT=$(detect_pkg_format)
    if [[ -n "$DETECTED_PKG_FORMAT" && "$AUTO_CONFIRM" == "false" && "$DRY_RUN" == "false" && "$OFFLINE" == "false" && -t 0 ]]; then
        echo -e "\n${BOLD}Choose installation method:${NC}"
        echo -e "  ${BOLD}1)${NC} Direct tarball install (default — fast, supports --user)"
        echo -e "  ${BOLD}2)${NC} Native OS package (${DETECTED_PKG_FORMAT} — managed by system package manager)"
        echo -ne "Select [1/2]: "
        read -r METHOD_CHOICE
        case "${METHOD_CHOICE:-1}" in
            2|pkg|package)
                INSTALL_METHOD="package"
                PKG_FORMAT="$DETECTED_PKG_FORMAT"
                ;;
            *)
                INSTALL_METHOD="direct"
                ;;
        esac
    else
        INSTALL_METHOD="direct"
    fi
fi

if [[ "$INSTALL_METHOD" == "package" ]]; then
    if [[ "$PKG_FORMAT" == "auto" ]]; then
        PKG_FORMAT=$(detect_pkg_format)
    fi
    if [[ -z "$PKG_FORMAT" ]]; then
        echo -e "${RED}Error: Could not auto-detect a supported package manager (dnf, apt-get, or pacman).${NC}" >&2
        echo -e "${YELLOW}Hint: Specify '--package <rpm|deb|arch>' or run without --package for direct install.${NC}" >&2
        exit 1
    fi
    echo -e "${BLUE}Install mode:  ${BOLD}native package (${PKG_FORMAT})${NC}"
fi

if [[ "$CURRENT_VERSION" != "none" ]]; then
    if [[ "$CURRENT_VERSION" == "legacy" ]]; then
        echo -e "${GREEN}Upgrade Notice: Existing installation detected. Upgrading to v${APP_VERSION}...${NC}"
    elif [[ "$CURRENT_VERSION" == "$APP_VERSION" ]]; then
        echo -e "${YELLOW}Notice: ${APP_NAME_PRETTY} v${CURRENT_VERSION} is already installed. Reinstalling...${NC}"
    else
        echo -e "${GREEN}Upgrade Notice: Upgrading from v${CURRENT_VERSION} to v${APP_VERSION}...${NC}"
    fi

    if [[ "$AUTO_CONFIRM" == "false" && "$DRY_RUN" == "false" ]]; then
        if [[ ! -t 0 ]]; then
            echo -e "${YELLOW}Warning: Non-interactive terminal detected. Proceeding automatically...${NC}"
        else
            echo -ne "\nDo you want to proceed? [Y/n]: "
            read -r CONFIRM
            CONFIRM=$(echo "${CONFIRM:-y}" | tr '[:upper:]' '[:lower:]')
            if [[ "$CONFIRM" != "y" && "$CONFIRM" != "yes" ]]; then
                echo -e "${RED}Installation aborted by user.${NC}"
                exit 0
            fi
        fi
    fi
else
    echo -e "${GREEN}New installation: Installing ${APP_NAME_PRETTY} v${APP_VERSION}...${NC}"
fi

# ── Pre-flight: Required Utilities ───────────────────────────────────────────
echo -e "${YELLOW}Verifying system utilities...${NC}"
for util in curl tar sed df awk; do
    if ! command -v "$util" &>/dev/null; then
        echo -e "${RED}Error: Required command '$util' is missing.${NC}" >&2
        exit 1
    fi
done
# update-desktop-database is optional — present on most distros but not all (e.g. NixOS)
if ! command -v update-desktop-database &>/dev/null; then
    echo -e "${YELLOW}Warning: 'update-desktop-database' not found. Desktop entry may not register immediately.${NC}"
fi
echo -e "${GREEN}✓ All core utilities verified.${NC}"

# ── Pre-flight: Disk Space ───────────────────────────────────────────────────
echo -e "${YELLOW}Verifying available disk space...${NC}"
CHECK_PATH="$TARGET_PARENT_DIR"
while [[ ! -d "$CHECK_PATH" ]]; do
    CHECK_PATH=$(dirname "$CHECK_PATH")
done

AVAILABLE_KB=$(df -Pk "$CHECK_PATH" | tail -1 | awk '{print $4}')
# Android Studio is ~1.5 GB; require at least 2 GB headroom
if [[ -n "$AVAILABLE_KB" && "$AVAILABLE_KB" -lt 2097152 ]]; then
    echo -e "${RED}Error: Insufficient disk space in target partition ($CHECK_PATH).${NC}" >&2
    echo -e "${RED}Available: $((AVAILABLE_KB / 1024))MB, Required: ~2000MB headroom.${NC}" >&2
    exit 1
fi
echo -e "${GREEN}✓ Disk space verification passed ($((AVAILABLE_KB / 1024))MB available).${NC}"

# ── Cleanup / Rollback Trap ──────────────────────────────────────────────────
cleanup() {
    if [[ "${INSTALL_SUCCESSFUL}" == "false" && -n "${BACKUP_APP_DIR:-}" && -d "$BACKUP_APP_DIR" ]]; then
        echo -e "\n${RED}Installation interrupted or failed. Rolling back to previous state...${NC}"
        if [[ -d "${TARGET_APP_DIR:-}" ]]; then
            escalate_cmd rm -rf "$TARGET_APP_DIR"
        fi
        escalate_cmd mv "$BACKUP_APP_DIR" "$TARGET_APP_DIR"
        echo -e "${GREEN}✓ Rollback completed successfully.${NC}"
    fi

    if [[ -n "${TEMP_DIR:-}" && -d "$TEMP_DIR" ]]; then
        echo -e "${YELLOW}Cleaning up temporary directory: $TEMP_DIR${NC}"
        rm -rf "$TEMP_DIR"
    fi
}
trap cleanup EXIT INT TERM

# ── Secure Temporary Directory ───────────────────────────────────────────────
TEMP_DIR=$(mktemp -d -t android-studio-install-XXXXXX)
TEMP_ARCHIVE="$TEMP_DIR/android-studio.tar.gz"

if [[ "$INSTALL_METHOD" == "package" ]]; then
    install_native_package "$PKG_FORMAT"
fi

# ── Download ─────────────────────────────────────────────────────────────────
echo -e "${YELLOW}Downloading ${APP_NAME_PRETTY} package...${NC}"
if [[ "$DRY_RUN" == "true" ]]; then
    echo -e "${BLUE}[DRY RUN] Would download from: $DOWNLOAD_URL${NC}"
fi

HTTP_CODE=$(curl -L --progress-bar -w "%{http_code}" -o "$TEMP_ARCHIVE" "$DOWNLOAD_URL") || HTTP_CODE="000"
if [[ "$HTTP_CODE" -ne 200 ]]; then
    echo -e "${RED}Error: Download failed with HTTP status code $HTTP_CODE${NC}" >&2
    echo -e "${RED}URL tried: $DOWNLOAD_URL${NC}" >&2
    echo -e "${YELLOW}Hint: Visit https://developer.android.com/studio to get the latest download URL" \
            "and pass it via --url.${NC}" >&2
    exit 1
fi
echo -e "${GREEN}✓ Downloaded successfully.${NC}"

# ── Retrieve Icon ────────────────────────────────────────────────────────────
echo -e "${YELLOW}Retrieving application icon...${NC}"
LOCAL_ICON="$(dirname "$0")/android-studio.png"
if [[ -f "$LOCAL_ICON" ]]; then
    echo -e "${GREEN}✓ Found local icon file.${NC}"
    cp "$LOCAL_ICON" "$TEMP_DIR/android-studio.png"
else
    # Fall back to the icon bundled inside the archive (extracted later)
    echo -e "${YELLOW}No local icon found. Will extract icon from the package archive.${NC}"
fi

# ── Dry-run Exit ─────────────────────────────────────────────────────────────
if [[ "$DRY_RUN" == "true" ]]; then
    echo -e "${BLUE}[DRY RUN] Would extract files and configure launcher paths.${NC}"
    echo -e "${GREEN}✓ Dry-run completed successfully. Environment and download verified.${NC}"
    exit 0
fi

# ── Extract & Install ────────────────────────────────────────────────────────
echo -e "${YELLOW}Extracting and installing binaries...${NC}"

# Back up existing installation
if [[ -d "$TARGET_APP_DIR" ]]; then
    BACKUP_APP_DIR="${TARGET_APP_DIR}.bak"
    echo -e "${YELLOW}Backing up existing installation to $BACKUP_APP_DIR...${NC}"
    if [[ -d "$BACKUP_APP_DIR" ]]; then
        escalate_cmd rm -rf "$BACKUP_APP_DIR"
    fi
    escalate_cmd mv "$TARGET_APP_DIR" "$BACKUP_APP_DIR"
fi

escalate_cmd mkdir -p "$TARGET_PARENT_DIR"

EXTRACT_TEMP="$TEMP_DIR/extract_temp"
mkdir -p "$EXTRACT_TEMP"
tar -xzf "$TEMP_ARCHIVE" -C "$EXTRACT_TEMP"

# Locate the extracted directory (android-studio)
EXTRACTED_DIR_NAME=""
for d in "$EXTRACT_TEMP"/*/; do
    if [[ -d "$d" ]]; then
        EXTRACTED_DIR_NAME=$(basename "$d")
        break
    fi
done

if [[ -z "$EXTRACTED_DIR_NAME" ]]; then
    echo -e "${RED}Error: Archive extraction failed or archive is empty.${NC}" >&2
    exit 1
fi
echo -e "${BLUE}Detected package folder: $EXTRACTED_DIR_NAME${NC}"

# Move to final destination
escalate_cmd mv "$EXTRACT_TEMP/$EXTRACTED_DIR_NAME" "$TARGET_APP_DIR"

# Write version metadata
echo "$APP_VERSION" | escalate_cmd tee "$TARGET_APP_DIR/version.txt" >/dev/null

# Prefer native binary launcher (bin/studio), fall back to legacy studio.sh for older builds
if [[ -f "$TARGET_APP_DIR/bin/studio" ]]; then
    BINARY_WRAPPER="studio"
elif [[ -f "$TARGET_APP_DIR/bin/studio.sh" ]]; then
    BINARY_WRAPPER="studio.sh"
    echo -e "${YELLOW}Notice: Native launcher 'bin/studio' not found; falling back to 'studio.sh'.${NC}"
else
    echo -e "${RED}Error: Extraction completed but neither 'bin/studio' nor 'bin/studio.sh' was found in" \
            "$TARGET_APP_DIR${NC}" >&2
    exit 1
fi
escalate_cmd chmod +x "$TARGET_APP_DIR/bin/$BINARY_WRAPPER"
[[ -f "$TARGET_APP_DIR/bin/studio.sh" ]] && escalate_cmd chmod +x "$TARGET_APP_DIR/bin/studio.sh"
TARGET_LAUNCH_PATH="${TARGET_APP_DIR}/bin/${BINARY_WRAPPER}"

# ── Commit ───────────────────────────────────────────────────────────────────
INSTALL_SUCCESSFUL=true
if [[ -n "$BACKUP_APP_DIR" && -d "$BACKUP_APP_DIR" ]]; then
    echo -e "${GREEN}✓ Verification passed. Removing installation backup...${NC}"
    escalate_cmd rm -rf "$BACKUP_APP_DIR"
fi

# ── Wrapper Script / Symlink ─────────────────────────────────────────────────
echo -e "${YELLOW}Configuring system command shortcuts...${NC}"
if [[ "$INSTALL_SCOPE" == "user" ]]; then
    mkdir -p "$(dirname "$TARGET_BIN_PATH")"
fi

# Create a thin wrapper so the binary name is "android-studio" in the shell
WRAPPER_SCRIPT="$TEMP_DIR/android-studio-wrapper"
cat >"$WRAPPER_SCRIPT" <<WRAPPER
#!/usr/bin/env sh
exec "${TARGET_LAUNCH_PATH}" "\$@"
WRAPPER
chmod +x "$WRAPPER_SCRIPT"

escalate_cmd rm -f "$TARGET_BIN_PATH"
escalate_cmd cp "$WRAPPER_SCRIPT" "$TARGET_BIN_PATH"
escalate_cmd chmod +x "$TARGET_BIN_PATH"

# ── Icon Installation ────────────────────────────────────────────────────────
echo -e "${YELLOW}Installing application icon...${NC}"
escalate_cmd mkdir -p "$ICON_TARGET_DIR" "$ICON_HICOLOR_DIR/128x128/apps"

# Try several common icon locations inside the extracted archive
ICON_SRC=""
for candidate in \
    "$TARGET_APP_DIR/bin/studio.png" \
    "$TARGET_APP_DIR/bin/studio_128.png" \
    "$TARGET_APP_DIR/plugins/android/resources/draw/studio.png"; do
    if [[ -f "$candidate" ]]; then
        ICON_SRC="$candidate"
        break
    fi
done

if [[ -n "$ICON_SRC" ]]; then
    escalate_cmd cp "$ICON_SRC" "$ICON_TARGET_DIR/android-studio.png"
    escalate_cmd cp "$ICON_SRC" "$ICON_HICOLOR_DIR/128x128/apps/android-studio.png"
    escalate_cmd chmod 644 "$ICON_TARGET_DIR/android-studio.png" "$ICON_HICOLOR_DIR/128x128/apps/android-studio.png"
    echo -e "${GREEN}✓ Icon installed from archive.${NC}"
elif [[ -f "$TEMP_DIR/android-studio.png" ]]; then
    escalate_cmd cp "$TEMP_DIR/android-studio.png" "$ICON_TARGET_DIR/android-studio.png"
    escalate_cmd cp "$TEMP_DIR/android-studio.png" "$ICON_HICOLOR_DIR/128x128/apps/android-studio.png"
    escalate_cmd chmod 644 "$ICON_TARGET_DIR/android-studio.png" "$ICON_HICOLOR_DIR/128x128/apps/android-studio.png"
    echo -e "${GREEN}✓ Icon installed from local copy.${NC}"
else
    echo -e "${YELLOW}Warning: Icon not found in archive. Skipping icon installation.${NC}"
    echo -e "${YELLOW}You can copy a PNG to ${ICON_TARGET_DIR}/android-studio.png manually.${NC}"
fi

if [[ -f "$TARGET_APP_DIR/bin/studio.svg" ]]; then
    escalate_cmd mkdir -p "$ICON_HICOLOR_DIR/scalable/apps"
    escalate_cmd cp "$TARGET_APP_DIR/bin/studio.svg" "$ICON_HICOLOR_DIR/scalable/apps/android-studio.svg"
    escalate_cmd chmod 644 "$ICON_HICOLOR_DIR/scalable/apps/android-studio.svg"
fi

# ── Desktop Entry ────────────────────────────────────────────────────────────
echo -e "${YELLOW}Generating Desktop integration entry...${NC}"
ICON_LOOKUP="android-studio"
case "$TARGET_LAUNCH_PATH" in
    *" "*) DESKTOP_EXEC="\"${TARGET_LAUNCH_PATH}\"" ;;
    *)     DESKTOP_EXEC="${TARGET_LAUNCH_PATH}" ;;
esac

TEMP_DESKTOP="$TEMP_DIR/android-studio.desktop"
cat >"$TEMP_DESKTOP" <<DESKTOP_EOF
[Desktop Entry]
Version=1.0
Type=Application
Name=${APP_NAME_PRETTY}
Comment=${APP_COMMENT}
GenericName=IDE
Exec=${DESKTOP_EXEC} %f
Icon=${ICON_LOOKUP}
Terminal=false
Categories=Development;IDE;
StartupNotify=true
StartupWMClass=${WM_CLASS}
Actions=new-project;

[Desktop Action new-project]
Name=New Project
Exec=${DESKTOP_EXEC}
Icon=${ICON_LOOKUP}
DESKTOP_EOF

escalate_cmd mkdir -p "$DESKTOP_ENTRY_DIR"
escalate_cmd cp "$TEMP_DESKTOP" "$DESKTOP_ENTRY_PATH"
escalate_cmd chmod 644 "$DESKTOP_ENTRY_PATH"

# ── SELinux Context Restore (Fedora) ─────────────────────────────────────────
if [[ "$INSTALL_SCOPE" == "system" ]] && command -v restorecon &>/dev/null; then
    echo -e "${YELLOW}Restoring SELinux contexts for $TARGET_APP_DIR...${NC}"
    escalate_cmd restorecon -R "$TARGET_APP_DIR" || true
fi

# ── Update Desktop Database & Icon Cache ─────────────────────────────────────
echo -e "${YELLOW}Updating desktop database...${NC}"
if command -v update-desktop-database &>/dev/null; then
    escalate_cmd update-desktop-database "$DESKTOP_ENTRY_DIR" || true
fi
if command -v gtk-update-icon-cache &>/dev/null; then
    escalate_cmd gtk-update-icon-cache -f -t "$ICON_HICOLOR_DIR" &>/dev/null || true
fi
escalate_cmd touch "$DESKTOP_ENTRY_PATH"

# ── Success ──────────────────────────────────────────────────────────────────
echo -e "${GREEN}${BOLD}✓ ${APP_NAME_PRETTY} ${APP_VERSION} successfully installed!${NC}"
echo -e "You can launch the application via:"
echo -e "  * Terminal command:   ${BOLD}android-studio${NC}"
echo -e "  * Application menu:   ${BOLD}${APP_NAME_PRETTY}${NC}"
echo ""
echo -e "${YELLOW}${BOLD}📝 First-run tip:${NC}"
echo -e "  On first launch, Android Studio will guide you through SDK setup."
echo -e "  Set your SDK location to: ${BOLD}\$HOME/Android/Sdk${NC}"

# ── PATH check for user installs ─────────────────────────────────────────────
if [[ "$INSTALL_SCOPE" == "user" ]]; then
    BIN_DIR=$(dirname "$TARGET_BIN_PATH")
    if [[ ":$PATH:" != *":$BIN_DIR:"* ]]; then
        SHELL_NAME=$(basename "${SHELL:-bash}")
        CONFIG_FILE="$HOME/.bashrc"
        [[ "$SHELL_NAME" == "zsh" ]] && CONFIG_FILE="$HOME/.zshrc"
        [[ "$SHELL_NAME" == "ksh" ]] && CONFIG_FILE="$HOME/.kshrc"

        echo -e "\n${YELLOW}${BOLD}⚠️  Shell Configuration Notice:${NC}"
        echo -e "  The local bin directory (${BOLD}${BIN_DIR}${NC}) is not in your \$PATH."
        echo -e "  To use the '${BOLD}android-studio${NC}' command, run:"
        echo -e "  ${BLUE}echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> ${CONFIG_FILE} && source ${CONFIG_FILE}${NC}"
    fi
fi
