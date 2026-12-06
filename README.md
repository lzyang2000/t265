# T265: an offline build of librealsense v2.53.1

Everything needed to build the Intel RealSense T265's driver on a PC or an ARM board with no internet and no sudo.
Intel dropped the T265 after librealsense v2.53.1 and took its firmware server down, so a plain build of that release
no longer works. This repo keeps the source, the firmware and the fixes in one place.

## Install

```bash
bash install.sh          # build into ~/twist2/t265, make a venv with numpy, run the checks
bash install.sh check    # the checks alone
```

- `T265_ROOT` (default `~/twist2/t265`) is where everything goes. Nothing is written outside it.
- `PYTHON` (default `/usr/bin/python3`) is the Python the module is built for. It needs its headers (`python3-dev`).
- `JOBS` (default: half the cores) sets the build's parallelism.
- Needs `cmake`, `make`, `g++`, `git` and `xz`. On a PC the build takes a few minutes; on a Jetson, longer.

Then:

```bash
export LD_LIBRARY_PATH=~/twist2/t265/install/lib PYTHONPATH=~/twist2/t265/install/python
~/twist2/t265/venv/bin/python -c "import pyrealsense2 as rs; print(rs.stream.pose)"
~/twist2/t265/install/bin/rs-enumerate-devices -s
```

On an x86 PC with Python 3.11 or older, `pip install pyrealsense2==2.53.1.4623` is a shortcut that needs no build.
It has the firmware built in.

## On a robot with no internet

The build needs nothing from the network. Do it by hand from a machine that has this repo:

```bash
# on the workstation
rsync -a --exclude .git ./ ROBOT:twist2/t265_src/

# on the robot
bash ~/twist2/t265_src/install.sh
```

What the robot must already have, since the script installs nothing system-wide: `cmake`, `make`, `g++`, `git`, `xz`
and the Python headers (`python3-dev`). Both Jetsons we used had them.

numpy is the one thing not in this repo. The venv sees the system's packages, so a robot whose system Python has
numpy needs nothing more. If it has none, copy a numpy wheel for the robot's Python and CPU into a folder there and
pass it: `WHEELS=~/twist2/wheels bash install.sh` (installed with `--no-index`, so the network is never tried).

If the checks say the T265's USB node is not writable, the udev rule needs sudo once:

```bash
sudo cp ~/twist2/t265_src/99-t265.rules /etc/udev/rules.d/
sudo udevadm control --reload-rules && sudo udevadm trigger
```

Then unplug the T265, plug it back in and run `bash ~/twist2/t265_src/install.sh check`.

## What is in here

| Path | What |
|---|---|
| `vendor/librealsense-v2.53.1.tar.xz` | the upstream source at tag v2.53.1 (commit 23b0904), unchanged |
| `vendor/pybind11.bundle` | pybind11 at v2.6.2 and v2.11.1, as a git bundle |
| `vendor/libusb.bundle` | the libusb commit librealsense pins (2a7372d), as a git bundle |
| `fw/target-0.2.0.951.mvcmd` | the T265's firmware, sha1 `c3940ccb...`, the one librealsense v2.53.1 pins |
| `99-t265.rules` | the udev rule, for a machine where the T265's USB node is not writable |
| `install.sh` | unpacks, applies the fixes, builds, checks |
| `SHA256SUMS` | checksums of the files above; `install.sh` verifies them |

## The fixes `install.sh` applies, and why

1. **The firmware comes from this repo.** The T265 has no firmware of its own: librealsense uploads it at every
   power-up, from a copy built into the library. The build used to download that copy from
   `librealsense.intel.com`, which is gone. The script turns the build's internet check on by hand, keeps only the
   T265's firmware in the list of files to fetch, and points the fetch at the local folder
   (`REALSENSE_FIRMWARE_URL=file://...`).
2. **pybind11 and libusb come from this repo.** The build clones both from GitHub. A robot with no DNS cannot, so the
   script makes local mirrors from the two bundles and points the build at them.
3. **pybind11 v2.11.1 for Python 3.12 and later.** The pinned v2.6.2 does not compile against Python 3.12. Older
   Pythons keep v2.6.2.
4. **A missing `#include <iostream>`** in `wrappers/python/pyrs_device.cpp`, which newer compilers refuse.
5. **The Python module installs under `T265_ROOT`.** By default it goes to the system's site-packages, which fails
   without sudo and stops the install half way (`PYTHON_INSTALL_DIR`).

Where each was found: fixes 1, 3 and 4 on a Jetson Thor with Python 3.12; fixes 2 and 5 on a Jetson Orin NX with
Python 3.8 and no DNS. Both of those builds were made by hand with these same edits before this script existed. The
script itself has been run end to end on an x86 PC (Ubuntu 22.04, Python 3.10).

## Using the T265

- Before its firmware upload the T265 lists in `lsusb` as `03e7:2150` (a Movidius boot loader). After the first
  process opens it, it comes back as `8087:0b37`.
- After the host reboots, the upload can fail with "Error booting T265" until the T265 is unplugged and plugged back
  in.
- It wants a USB 3 port with solid power. On a loaded hub it can drop off the bus and come back as a new device; a
  reader has to open it again.
- Open the pose sensor through the pipeline's own device. A sensor taken from a second `rs.context()` leaves the
  pipeline with "No device connected".
- For a pose feed, turn `enable_pose_jumping` and `enable_relocalization` off: they make the pose jump.
- The T265's fused orientation is off in tilt by about a degree and creeps. Take tilt from an IMU you trust; use the
  T265 for position.

## Licences

librealsense is Intel's, under Apache 2.0 (the licence is inside the archive). pybind11 is BSD, libusb is LGPL 2.1.
The firmware file is Intel's binary, taken from Intel's own librealsense 2.50 build, where it is embedded.
