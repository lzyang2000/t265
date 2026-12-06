#!/usr/bin/env bash
# librealsense v2.53.1 (the last release that drives the Intel T265) built in user space from the files in this repo,
# with no internet: the source, the T265's firmware and the two third-party sources the build fetches are all here.
# Works on x86_64 and aarch64 (Jetson). No sudo, nothing outside T265_ROOT.
#
#   bash install.sh           the build, a venv with numpy, then the checks
#   bash install.sh check     the checks alone (not while another process holds the T265)
#
# T265_ROOT (default ~/twist2/t265) is where everything goes: librealsense/ (the source with the local fixes),
# mirrors/, fw/, build/, install/ and venv/. PYTHON (default /usr/bin/python3) picks the Python the module is built
# for; it needs its headers (python3-dev). JOBS (default: half the cores) sets the build's parallelism.
# WHEELS=<folder>: where numpy's wheel is, for a Python without numpy (installed with --no-index).
#
# Use it afterwards with:
#   export LD_LIBRARY_PATH=$T265_ROOT/install/lib PYTHONPATH=$T265_ROOT/install/python
#   $T265_ROOT/venv/bin/python -c "import pyrealsense2"        $T265_ROOT/install/bin/rs-enumerate-devices -s
#
# README.md says why each fix below is there.
set -euo pipefail
trap 'echo "install.sh stopped at line $LINENO"' ERR
HERE=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
T265_ROOT=${T265_ROOT:-$HOME/twist2/t265}
PYTHON=${PYTHON:-/usr/bin/python3}
JOBS=${JOBS:-$(($(nproc) / 2))}
VERSION=v2.53.1
FW=$T265_ROOT/fw/Releases/TM2/FW/target/0.2.0.951/target-0.2.0.951.mvcmd
FW_SHA1=c3940ccbb0e3045603e4aceaa2d73427f96e24bc  # common/fw/CMakeLists.txt's T26X_FW_SHA1 at v2.53.1
RUN="env LD_LIBRARY_PATH=$T265_ROOT/install/lib PYTHONPATH=$T265_ROOT/install/python $T265_ROOT/venv/bin/python"

check() {
  echo "--- checks"
  $RUN -c "import numpy, pyrealsense2 as rs; print('pyrealsense2', rs.__file__, '| pose stream', rs.stream.pose, '| numpy', numpy.__version__)"
  # a T265 still in its boot loader (03e7:2150) gets its firmware here and comes back as 8087:0b37
  $RUN -c "import pyrealsense2 as rs; print('librealsense sees:', [d.get_info(rs.camera_info.name) + ' ' + d.get_info(rs.camera_info.serial_number) for d in rs.context().query_devices()] or 'no device')"
  found=0 denied=0
  for d in /sys/bus/usb/devices/*; do
    [ -f "$d/idVendor" ] || continue
    id=$(cat "$d/idVendor"):$(cat "$d/idProduct")
    [ "$id" = 8087:0b37 ] || [ "$id" = 03e7:2150 ] || continue
    found=1
    node=/dev/bus/usb/$(printf %03d "$(cat "$d/busnum")")/$(printf %03d "$(cat "$d/devnum")")
    if [ -r "$node" ] && [ -w "$node" ]; then
      echo "T265 $id at $node: readable and writable by $(id -un)"
    else
      echo "T265 $id at $node: NOT readable and writable by $(id -un) ($(stat -c '%A %U:%G' "$node"))"
      denied=1
    fi
  done
  ((found)) || echo "no T265 on USB (it lists as 03e7:2150 until librealsense uploads its firmware, then as 8087:0b37)"
  if ((denied)); then
    echo "librealsense opens the T265 through libusb, so its two USB ids need a udev rule (needs sudo, not done here):"
    echo "  sudo cp $HERE/99-t265.rules /etc/udev/rules.d/ && sudo udevadm control --reload-rules && sudo udevadm trigger"
    echo "then unplug and replug the T265 and run: bash $0 check"
    return 1
  fi
}

if [ "${1:-}" = check ]; then
  check
  exit
fi
[ -z "${1:-}" ] || { sed -n '2,18p' "$0"; exit 2; }

missing=()
for c in cmake make g++ git xz; do command -v $c > /dev/null || missing+=("$c"); done
"$PYTHON" -c "import os, sysconfig, sys; sys.exit(not os.path.exists(os.path.join(sysconfig.get_paths()['include'], 'Python.h')))" \
  || missing+=("the headers of $PYTHON (python3-dev)")
if ((${#missing[@]})); then
  echo "missing: ${missing[*]}. With sudo (not done here): sudo apt install cmake build-essential git xz-utils python3-dev"
  exit 1
fi
(cd "$HERE" && sha256sum --quiet -c SHA256SUMS) || { echo "a file of this repo does not match SHA256SUMS"; exit 1; }
[ ! -e "$T265_ROOT/librealsense" ] || { echo "$T265_ROOT/librealsense exists: remove $T265_ROOT (or pick another T265_ROOT) to build again"; exit 1; }

mkdir -p "$T265_ROOT/mirrors" "$(dirname "$FW")"
cd "$T265_ROOT"
tar -xJf "$HERE/vendor/librealsense-$VERSION.tar.xz"
for name in pybind11 libusb; do
  [ -d mirrors/$name.git ] || git clone -q --bare "$HERE/vendor/$name.bundle" mirrors/$name.git
done
cp "$HERE/fw/target-0.2.0.951.mvcmd" "$FW"
echo "$FW_SHA1  $FW" | sha1sum --quiet -c

# The local fixes (README.md). Each is checked right after it is made.
src=librealsense
# 1. Intel's firmware server is gone: no internet check, and only the T265's firmware, from $T265_ROOT/fw
printf '%s\n' "# local change (install.sh): librealsense.intel.com is gone; the T265's firmware comes from a local folder" \
  "set(INTERNET_CONNECTION ON)" > $src/CMake/connectivity_check.cmake
sed -i '/^target_binary(/{/T26X/!d}' $src/common/fw/CMakeLists.txt
[ "$(grep -c '^target_binary(' $src/common/fw/CMakeLists.txt)" = 1 ]
# 2. the two sources the build clones come from the mirrors here, not from GitHub
sed -i "s|https://github.com/pybind/pybind11.git|file://$T265_ROOT/mirrors/pybind11.git|" $src/third-party/pybind11/CMakeLists.txt
sed -i "s|https://github.com/ev-mp/libusb.git|file://$T265_ROOT/mirrors/libusb.git|" $src/CMake/external_libusb.cmake
grep -q "file://$T265_ROOT/mirrors/pybind11.git" $src/third-party/pybind11/CMakeLists.txt
grep -q "file://$T265_ROOT/mirrors/libusb.git" $src/CMake/external_libusb.cmake
# 3. the pinned pybind11 (v2.6.2) does not build against Python 3.12 and later: v2.11.1 there
if "$PYTHON" -c "import sys; sys.exit(sys.version_info < (3, 12))"; then
  sed -i 's|GIT_TAG "8de7772cc72daca8e947b79b83fea46214931604" # v2.6.2|GIT_TAG "v2.11.1" # local change: v2.6.2 does not build against Python 3.12|' \
    $src/third-party/pybind11/CMakeLists.txt
  grep -q 'GIT_TAG "v2.11.1"' $src/third-party/pybind11/CMakeLists.txt
fi
# 4. a missing include that newer compilers refuse (std::cerr in the Python wrapper)
sed -i '0,/#include/s//#include <iostream>  \/\/ local change: std::cerr below\n#include/' $src/wrappers/python/pyrs_device.cpp
grep -q '#include <iostream>  // local change' $src/wrappers/python/pyrs_device.cpp

# 5. PYTHON_INSTALL_DIR: the default is the system's site-packages, which a build without sudo cannot write
nice -n 19 cmake -S $src -B build -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX="$T265_ROOT/install" \
  -DBUILD_PYTHON_BINDINGS=ON -DPYTHON_EXECUTABLE="$PYTHON" -DPYTHON_INSTALL_DIR="$T265_ROOT/install/python" \
  -DFORCE_RSUSB_BACKEND=ON -DBUILD_WITH_TM2=ON -DBUILD_WITH_CUDA=OFF -DBUILD_EXAMPLES=OFF \
  -DBUILD_GRAPHICAL_EXAMPLES=OFF -DBUILD_TOOLS=ON -DBUILD_UNIT_TESTS=OFF -DCHECK_FOR_UPDATES=OFF \
  -DREALSENSE_FIRMWARE_URL="file://$T265_ROOT/fw" > cmake.log 2>&1 \
  || { tail -30 cmake.log; echo "cmake failed: $T265_ROOT/cmake.log"; exit 1; }
echo "building librealsense $VERSION with $JOBS jobs (log: $T265_ROOT/build.log) ..."
nice -n 19 cmake --build build -j "$JOBS" > build.log 2>&1 \
  || { grep -m 10 -i "error" build.log; echo "build failed: $T265_ROOT/build.log"; exit 1; }
cmake --install build > install.log 2>&1 || { tail -15 install.log; echo "install failed: $T265_ROOT/install.log"; exit 1; }

# a venv on the same Python for the scripts that read the T265; numpy from the system's packages if it has one
if [ ! -x venv/bin/python ]; then
  if command -v uv > /dev/null; then uv venv -q --python "$PYTHON" --system-site-packages venv
  else "$PYTHON" -m venv --system-site-packages venv; fi
fi
# no network is tried: numpy comes from the system's packages, else from the wheels in WHEELS
venv/bin/python -c "import numpy" 2> /dev/null || {
  [ -n "${WHEELS:-}" ] || { echo "no numpy for $PYTHON: copy a numpy wheel for it into a folder and run WHEELS=<folder> bash $0 (README.md)"; exit 1; }
  if command -v uv > /dev/null; then uv pip install -q --python venv/bin/python --no-index --find-links "$WHEELS" numpy
  else venv/bin/python -m pip install -q --no-index --find-links "$WHEELS" numpy; fi
}
du -sh "$T265_ROOT" | cut -f1 | sed "s|^|$T265_ROOT: |"
check
