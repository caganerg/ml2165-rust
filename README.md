# ml2165-rust

A CUPS raster filter for the Samsung ML-2165 monochrome laser printer, written
in Rust.

The filter, `rastertospl-rust`, converts the CUPS raster stream
(`RaSt`/`RaS2`/`RaS3`) into the printer's native **SPL2 / QPDL v3** format. The
protocol implementation follows the source of the
[OpenPrinting SpliX](https://github.com/OpenPrinting/splix) driver and has been
tested on real hardware.

> [!NOTE]
> **Status: complete.** All 90 unit tests pass, and the page geometry has been
> verified by measuring printed calibration pages. No further development is
> planned; bug reports and pull requests are still welcome.

## Contents

- [Supported hardware](#supported-hardware)
- [Requirements](#requirements)
- [Installation](#installation)
- [Manual installation](#manual-installation)
- [Print options](#print-options)
- [Uninstallation](#uninstallation)
- [Testing](#testing)
- [Project structure](#project-structure)
- [License](#license)

## Supported hardware

| Model   | Connection | Status        |
| ------- | ---------- | ------------- |
| ML-2165 | USB        | Supported     |
| ML-2165 | Network    | Not supported |

No other models are supported.

## Requirements

**To build**

- Rust toolchain 1.97.1 or newer (set as `rust-version` in `Cargo.toml`)
- `git`, and a clone of this repository: package timestamps come from the last
  commit
- Debian: `dpkg-deb`, `readelf`, `gzip` (included in a standard install)
- Fedora: `rpm-build`, `binutils`

**To run**

- CUPS (`lpadmin`, `lpinfo`, `cupstestppd`)
- The printer, switched on and connected over USB

| Platform              | Build | Run |
| --------------------- | :---: | :-: |
| Debian 14             |  Yes  | Yes |
| Debian 13 (trixie)    |  No   | Yes |
| Fedora                |  Yes  | Yes |

Packages built on Debian 14 install and run on Debian 13.

## Installation

The recommended way to install is with a package. It places the filter and PPD
where CUPS expects them, makes the driver selectable by model name, and can be
removed with the package manager.

Run all steps from the repository root as your normal user. Only the commands
that start with `sudo` need root. **Do not run the whole sequence as root.**

### Step 1: Check repository permissions

The package installs the filter binary as root, and CUPS runs it for every
print job. Before building, confirm that nobody else can modify the source.

```sh
namei -l .
find . -path ./target -prune -o -perm /022 -print
```

- Every directory in `namei` output must be owned by you or by root, and must
  not be group- or world-writable. Sticky directories such as `/tmp` are
  acceptable.
- The `find` command must print nothing.

### Step 2: Build the package

**Debian (amd64)**

```sh
packaging/build-deb.sh
# Output: dist/ml2165-rust_<version>-<revision>_amd64.deb
```

**Fedora (x86_64 or aarch64)**

```sh
sudo dnf install rpm-build binutils
packaging/build-rpm.sh
# Output: dist/ml2165-rust-<version>-<release>.<dist>.<arch>.rpm
```

Please read the build script before running it. Each script runs the tests,
builds the release binary and creates the package. It stops with an error if:

- the versions in `Cargo.toml`, the PPD and `packaging/debian/changelog` do not
  match (the changelog is the single source of the version), or
- (Debian) the binary needs a newer glibc or `libgcc_s` than the package
  declares. For the RPM, `rpmbuild` reads these requirements from the binary.

Builds are reproducible: the same commit and toolchain produce a byte-identical
package. The script prints the file list and SHA-256 when it finishes.

<details>
<summary><strong>Cross-building for Debian arm64</strong></summary>

On an amd64 Debian machine, install the arm64 standard library and cross
linker, then pass `arm64` to the build script:

```sh
sudo dpkg --add-architecture arm64
sudo apt update
sudo apt install libstd-rust-dev:arm64 gcc-aarch64-linux-gnu
packaging/build-deb.sh arm64
# Output: dist/ml2165-rust_<version>-<revision>_arm64.deb
```

Use Debian's own `rustc`; the official Rust tarballs do not work with
`libstd-rust-dev`. To also run the tests under emulation, install `qemu-user`:

```sh
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_LINKER=aarch64-linux-gnu-gcc \
CARGO_TARGET_AARCH64_UNKNOWN_LINUX_GNU_RUNNER="qemu-aarch64 -L /usr/aarch64-linux-gnu" \
    cargo test --release --target aarch64-unknown-linux-gnu
```

Copy the resulting `.deb` to the arm64 machine and continue with step 3.

</details>

### Step 3: Install the package

```sh
# Debian
sudo apt install ./dist/ml2165-rust_1.2.1-1_amd64.deb

# Fedora
sudo dnf install ./dist/ml2165-rust-1.2.1-1.fc45.x86_64.rpm
```

On Debian, use `apt install` rather than `dpkg -i` so that missing dependencies
are installed automatically.

The package installs:

| File                                            | Purpose     |
| ----------------------------------------------- | ----------- |
| `/usr/lib/cups/filter/rastertospl-rust`         | Filter      |
| `/usr/share/ppd/ml2165-rust/samsung-ml2165.ppd` | Driver PPD  |

It does not create a print queue. That is done in step 5.

### Step 4: Find the device URI

```sh
lpinfo -v
```

Copy the URI of your printer from the output and store it in a variable. Always
keep it in quotes, because it contains shell special characters.

```sh
DEVICE_URI="usb://Samsung/ML-2165%20Series?serial=Z1A2B3C4D5"
```

> [!IMPORTANT]
> Select the URI yourself; do not rely on auto-detection. Any USB device can
> report itself as a Samsung ML-2165, so choosing the correct line manually
> prevents documents from being sent to the wrong device.

### Step 5: Create the print queue

```sh
lpinfo -m | grep -i ml-2165
sudo lpadmin -p ML2165_Rust -E -v "$DEVICE_URI" -m ml2165-rust/samsung-ml2165.ppd
```

`ML2165_Rust` is the queue name. You can choose another name using letters,
digits, `_`, `.` and `-`.

Print a test page:

```sh
lp -d ML2165_Rust file.pdf
```

You can also add the printer through the CUPS web interface
(<http://localhost:631>) or your desktop's printer settings. The driver is
listed as **Samsung ML-2165 Series, Rust SPL2 Driver**.

## Manual installation

Use this method only if a package is not available for your system, or while
developing the filter. Files installed this way are not tracked by the package
manager and must be removed by hand.

Complete [step 1](#step-1-check-repository-permissions) and
[step 4](#step-4-find-the-device-uri) above first.

```sh
cargo build --release
sudo install -m 755 -o root -g root \
    target/release/rastertospl-rust /usr/lib/cups/filter/rastertospl-rust
cupstestppd ppd/samsung-ml2165.ppd
sudo lpadmin -p ML2165_Rust -E -v "$DEVICE_URI" -P ppd/samsung-ml2165.ppd
```

- Use `install` instead of `cp` so the filter is owned by root and cannot be
  replaced by other users.
- Run `cupstestppd` after installing the binary; it checks that the filter
  exists.
- `-P` copies the PPD into `/etc/cups/ppd/`, so the queue keeps working if the
  repository is moved.

## Print options

In addition to page size and resolution, the driver supports two options:

| Option      | Values                                                                                                         | Default |
| ----------- | -------------------------------------------------------------------------------------------------------------- | ------- |
| `InputSlot` | `Auto` (cassette), `Manual` (manual feed)                                                                      | `Auto`  |
| `MediaType` | `OFF`, `NORMAL`, `THICK`, `THIN`, `BOND`, `OHP`, `CARD`, `LABEL`, `USED`, `COLOR`, `ENV`, `COTTON`, `RECYCLED`, `ARCHIVE` | `OFF`   |

```sh
lp -d ML2165_Rust -o InputSlot=Manual -o MediaType=ENV envelope.pdf
lpoptions -d ML2165_Rust -l    # list all options
```

`MediaType` sets the printer's fuser temperature and feed speed. Set it when
printing on envelopes, labels or card stock. `OFF` uses the printer's own
setting. The values are sent to the printer unchanged, which is why they are in
upper case.

**Supported page geometry.** The filter only accepts the paper sizes in the PPD
(portrait or landscape) and the resolutions 300×300, 600×600, 1200×600 and
1200×1200 DPI. Other jobs fail with an error in `/var/log/cups/error_log`
instead of printing incorrectly. Filter messages are in Turkish.

**Job size limits.** The filter has no job length limit. To set one, use CUPS
quotas:

```sh
sudo lpadmin -p ML2165_Rust -o job-page-limit=500 -o job-quota-period=86400
```

> [!IMPORTANT]
> **Upgrading from an earlier version.** Re-run the `lpadmin` command from
> step 5 to load the current PPD. Older PPDs used paper type names such as
> `Plain` and offered a "Tray 1" source; these are no longer valid. Reset any
> saved defaults that use them.

## Uninstallation

**1. Remove the print queue.**

```sh
lpstat -p                    # list queue names
sudo lpadmin -x ML2165_Rust
```

**2. Check that no other queue uses the filter.**

```sh
sudo grep -rlsF rastertospl-rust /etc/cups/ppd/
```

If this prints any files, other queues still depend on the filter. Do not
remove it, or their jobs will fail.

**3. Remove the filter.**

```sh
sudo apt remove ml2165-rust                          # Debian
sudo dnf remove ml2165-rust                          # Fedora
sudo rm -f /usr/lib/cups/filter/rastertospl-rust     # Manual installation
```

## Testing

```sh
cargo test
```

The 90 unit tests cover:

- the CUPS raster parser (v1, v2, v3, both byte orders)
- page header validation and memory limits
- the SPL2/QPDL record layout and band placement
- Algo 0x11 compression
- PJL field sanitisation
- job cancellation

Some tests use values measured from real `cupsfilter` output. When extending
them, keep the values measured rather than calculated.

To test against the CUPS toolchain manually:

```sh
cargo build --release
/usr/sbin/cupsfilter -p ppd/samsung-ml2165.ppd -m application/vnd.cups-raster -- doc.pdf > test.raster
./target/release/rastertospl-rust 101 testuser Test 1 "" test.raster > out.spl
```

A valid `out.spl` starts with `\x1b%-12345X@PJL`, contains
`@PJL ENTER LANGUAGE = QPDL`, and ends with `\t\x1b%-12345X`.

## Project structure

| Path                     | Description                                             |
| ------------------------ | ------------------------------------------------------- |
| `src/main.rs`            | Filter entry point, argument parsing, page and band loop |
| `src/raster.rs`          | CUPS raster header parser                               |
| `src/spl.rs`             | SPL2/QPDL protocol and Algo 0x11 compression            |
| `src/cancel.rs`          | Job cancellation (SIGTERM) handling                     |
| `ppd/samsung-ml2165.ppd` | CUPS PPD file                                           |
| `packaging/build-deb.sh` | Debian package build script                             |
| `packaging/build-rpm.sh` | Fedora package build script                             |
| `packaging/debian/`      | Debian metadata; `changelog` sets the version           |
| `packaging/fedora/`      | RPM spec template                                       |

## License

Licensed under the GNU General Public License, version 2 only. See
[LICENSE](LICENSE).

This project is derived from OpenPrinting SpliX, which is also licensed under
GPLv2.
