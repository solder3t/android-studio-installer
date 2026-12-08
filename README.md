# Android Studio Linux Installer

Native installation and packaging utility for running **Android Studio** on Linux.

This project supports installation via a direct shell script (`install.sh`), prebuilt packages from [GitHub Releases](https://github.com/solder3t/android-studio-installer/releases), or locally built native packages (`.rpm`, `.deb`, and Arch `.pkg.tar.zst`).

---

## 🛠️ Method A: Direct Script Installation

The easiest way to install Android Studio is by running the installer directly. Works on any `glibc`-based Linux distro (Fedora, Debian/Ubuntu, Arch, openSUSE, etc.).

### Usage

**One-liner (No clone required):**
```bash
bash <(curl -fsSL https://raw.githubusercontent.com/solder3t/android-studio-installer/main/install.sh)
```

**Using the website shortcut (recommended):**
```bash
curl -fsSL https://solder3t.github.io/android-studio-installer | sh
```

**Local script:**
```bash
./install.sh [options]
```

> When run interactively on Fedora, Debian/Ubuntu, or Arch without `--user`/`-y`, `install.sh` also lets you choose between **Direct tarball install** (default) and **Native OS package** (`.rpm` / `.deb` / `.pkg.tar.zst`).

### Command-Line Arguments
| Option | Argument | Description |
| :--- | :--- | :--- |
| `--user` | *None* | Install to user space (`~/.local`) without requiring root/sudo. |
| `--package`, `--pkg` | `[rpm\|deb\|arch]` | Install via native OS package (downloads from GitHub Releases or builds locally via `build.sh`). Auto-detects distro if format is omitted. |
| `--build-pkg` | *None* | Force building the native package locally via `build.sh` instead of fetching a GitHub Release. |
| `--url` | `<url>` | Override the download URL (skips version auto-detection). |
| `--offline` | *None* | Skip the version feed check; use the bundled fallback version. |
| `--dry-run` | *None* | Perform validation checks and download the package without writing any files. |
| `--check-update` | *None* | Check if an update is available for the currently installed version without downloading. |
| `-y, --yes` | *None* | Automatically accept prompts during upgrades or reinstallations. |
| `-h, --help` | *None* | Display usage guide and exit. |

### Installation Paths & Scope
Depending on the install scope (system-wide vs. user-local):

*   **System-Wide (Default, requires `sudo`)**:
    *   **Installation Directory**: `/opt/android-studio`
    *   **Launcher Wrapper**: `/usr/local/bin/android-studio` (invokes native `bin/studio`)
    *   **Desktop Launcher**: `/usr/share/applications/android-studio.desktop` (launches `bin/studio` directly)
    *   **Icons**: `/usr/share/pixmaps/android-studio.png` & `/usr/share/icons/hicolor/*/apps/android-studio.*`
*   **User-Local (`--user`, passwordless)**:
    *   **Installation Directory**: `~/.local/share/android-studio`
    *   **Launcher Wrapper**: `~/.local/bin/android-studio` (invokes native `bin/studio`)
    *   **Desktop Launcher**: `~/.local/share/applications/android-studio.desktop` (launches `bin/studio` directly)
    *   **Icons**: `~/.local/share/pixmaps/android-studio.png` & `~/.local/share/icons/hicolor/*/apps/android-studio.*`

*Note: If `~/.local/bin` is not in your `$PATH` during a user-local installation, the installer will display the shell configuration commands needed to add it.*

---

## 📦 Method B: Prebuilt Releases & Local Packaging (RPM, DEB & Arch)

### Option 1: Download Prebuilt Packages

Prebuilt `.deb` (Debian/Ubuntu), `.rpm` (Fedora/RHEL), and `.pkg.tar.zst` (Arch Linux) packages—along with `SHA256SUMS.txt`—can be downloaded from [GitHub Releases](https://github.com/solder3t/android-studio-installer/releases) or generated via [`.github/workflows/release.yml`](.github/workflows/release.yml):

- **Automatic**: Publishing a GitHub Release automatically builds `.deb`, `.rpm`, and `.pkg.tar.zst` packages and attaches them (plus `SHA256SUMS.txt`) as release assets.
- **Manual (`workflow_dispatch`)**: Trigger **Actions → Release Packages → Run workflow** to build all three package formats as workflow artifacts, with options to publish directly to the **Releases** tab (`publish_release`), specify a `tag_name` (defaults to `v<VERSION>`), override `version`/`codename`, or mark the release as `draft` or `prerelease`.

### Option 2: Build Locally

You can also build a native `.rpm` (Fedora/RHEL), `.deb` (Debian/Ubuntu), or `.pkg.tar.zst` (Arch Linux) package locally using the unified `build.sh` script.

### 1. Install Build Prerequisites

*   **For RPM (Fedora/RHEL)**:
    ```bash
    sudo dnf install -y spectool rpkg tar gzip
    ```
*   **For DEB (Debian/Ubuntu/Fedora)**:
    Ensure `dpkg-deb` is installed. On Fedora:
    ```bash
    sudo dnf install -y dpkg
    ```
*   **For Arch Linux (`.pkg.tar.zst`)**:
    ```bash
    sudo pacman -S --needed base-devel
    ```

### 2. Build the Package

The `build.sh` script auto-detects your platform packaging tool by default, but you can explicitly specify the format:

```bash
./build.sh          # Auto-detects based on system utilities
./build.sh rpm      # Builds RPM package only
./build.sh deb      # Builds Debian package only
./build.sh arch     # Builds Arch Linux package only
./build.sh all      # Builds RPM, DEB, and Arch packages
```

Output packages will be generated in `~/rpkg/` (or the directory defined by `$OUTDIR`).

### 3. Install the Package

*   **Fedora/RHEL (RPM)**:
    ```bash
    sudo dnf install ~/rpkg/x86_64/android-studio-*.rpm
    ```
*   **Debian/Ubuntu (DEB)**:
    ```bash
    sudo apt install ~/rpkg/android-studio_*.deb
    ```
*   **Arch Linux (`.pkg.tar.zst`)**:
    ```bash
    sudo pacman -U ~/rpkg/android-studio-*.pkg.tar.zst
    ```

---

## 🚀 Running Android Studio

| Method | Command |
| :--- | :--- |
| Terminal (script install) | `android-studio` |
| Terminal (package install) | `android-studio` |
| Application Menu | Search for **Android Studio** |

> Both the desktop entry and the `android-studio` CLI wrapper use Android Studio's native `bin/studio` launcher (with automatic fallback to `bin/studio.sh` only for older archives), avoiding shell-launcher overhead and startup warnings.

### First Launch

On first launch, Android Studio will guide you through:
1. **Android SDK Installation** — choose your SDK location (default: `~/Android/Sdk`)
2. **Component Downloads** — platform tools, build tools, emulator images
3. **UI Theme & Settings** — light/dark theme, keymap, plugins

---

## 🔄 Upgrading

Simply re-run the installer. It will detect the existing installation, prompt for confirmation, and replace it atomically with a safe backup/rollback in case of failure.

```bash
./install.sh --check-update # check if a new version is available without installing
./install.sh                # interactive — detects existing version and asks to confirm
./install.sh -y             # non-interactive — auto-accepts the upgrade
```

To upgrade to a specific release:
```bash
./install.sh --url https://dl.google.com/dl/android/studio/ide-zips/<VERSION>/android-studio-<CODENAME>-linux.tar.gz
```

---

## 🧹 Uninstallation

### Script-Based Uninstallation
```bash
./uninstall.sh             # removes both system-wide and user-local installs
./uninstall.sh --user      # removes user-local install only
```

> **Note:** The Android SDK (`~/Android/Sdk`) and local configuration (`~/.android`) are **not** removed automatically. To clean them up:
> ```bash
> rm -rf ~/Android/Sdk ~/.android
> ```

### Package-Based Uninstallation
*   **Fedora/RHEL (RPM)**:
    ```bash
    sudo dnf remove android-studio
    ```
*   **Debian/Ubuntu (DEB)**:
    ```bash
    sudo apt remove android-studio
    ```
*   **Arch Linux**:
    ```bash
    sudo pacman -R android-studio
    ```

---

## 📋 System Requirements

| Requirement | Minimum |
| :--- | :--- |
| **OS** | Any modern `glibc`-based Linux distro |
| **Architecture** | x86_64 only (Android Studio has no official Linux ARM64 build) |
| **RAM** | 8 GB (16 GB recommended) |
| **Disk** | 8 GB free (for IDE + SDK + one emulator image) |
| **Java** | Bundled JDK — no system JDK required |
| **Display** | 1280×800 minimum resolution |

### Distro Compatibility

| Distro | `install.sh` | Packaging (`build.sh`) |
| :--- | :--- | :--- |
| Fedora / RHEL / CentOS | ✅ Full | ✅ RPM Package |
| Debian / Ubuntu / Mint | ✅ Full | ✅ DEB Package |
| Arch / Manjaro | ✅ Full | ✅ Arch Package (`PKGBUILD`) |
| openSUSE | ✅ Full | ❌ Not packaged (use `install.sh`) |
| NixOS | ⚠️ Desktop entry may not register | ❌ Not packaged (use `install.sh`) |

---

## ⚙️ Additional Tips

### KVM hardware acceleration (emulator)
```bash
# Fedora / RHEL
sudo dnf install -y qemu-kvm

# Debian / Ubuntu
sudo apt install -y qemu-kvm

# Arch
sudo pacman -S qemu-base

sudo usermod -aG kvm $USER
# Log out and back in for the group change to take effect
```

### Missing SDK dependencies (if the emulator crashes)
```bash
# Fedora / RHEL
sudo dnf install -y libglu1-mesa libpulse libGL

# Debian / Ubuntu
sudo apt install -y libglu1-mesa libpulse0 libgl1
```

---

## 📄 License

This project (the installer utility) is licensed under the MIT License. See the [LICENSE](LICENSE) file for details.

> **Note**: The upstream Android Studio binaries packaged and downloaded by this utility are proprietary and subject to the [Android Studio Terms of Service](https://developer.android.com/studio/terms) and any applicable end-user license agreements.
