#!/usr/bin/env bash
# ---------------------------------------------------------------------------
#  Build upstream DFT-D4 (dftd4) with the GCC/gfortran toolchain and run its
#  test suite.
#
#  By default this script builds DFT-D4 v3.7.0 (the last 3.x API supported
#  natively by VASP 6.2 - 6.5.x). Everything is installed under
#  <repo>/install_gcc so it stays isolated from system or Intel builds.
#
#  Usage:
#    ./scripts/build_dftd4_gcc.sh [--fetch] [--src <dir>] [--skip-tests]
#
#  Key environment variables:
#    DFTD4_SRC        Path to unpacked dftd4 source directory
#    DFTD4_VERSION    Upstream release tag version without leading 'v' (default: 3.7.0)
#    BUILD_DIR        Meson build directory (default: <repo>/_build_gcc)
#    PREFIX           Install prefix (default: <repo>/install_gcc)
#    CC_BIN           C compiler (default: gcc)
#    FC_BIN           Fortran compiler (default: gfortran)
#    SYS_BLAS_LIBDIR  Directory containing system liblapack.so / libblas.so
#    OPENMP           Set to 'true' to enable OpenMP in GCC dftd4 (default: false)
#    SKIP_TESTS       Set to '1' to skip meson test (default: 0)
#    PYTEST_DEPS      Optional directory containing pytest for CLI tests
#
#  Why defaults differ from a plain `meson setup`:
#    * OpenMP is disabled by default. GPU VASP uses NVHPC `-mp` (libnvomp);
#      avoiding a second OpenMP runtime (libgomp) in the same process keeps
#      runtime behavior clean. D4 overhead is negligible relative to DFT.
#    * LIBRARY_PATH is unset during configure/build/install. When an NVHPC
#      module is loaded, LIBRARY_PATH exposes NVHPC's libblas.so ->
#      libblas_lp64.so.0, which can mix incompatible BLAS/LAPACK libraries.
# ---------------------------------------------------------------------------
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
dftd4_version="${DFTD4_VERSION:-3.7.0}"
src="${DFTD4_SRC:-}"
build="${BUILD_DIR:-$repo_root/_build_gcc}"
prefix="${PREFIX:-$repo_root/install_gcc}"
cc="${CC_BIN:-gcc}"
fc="${FC_BIN:-gfortran}"
openmp="${OPENMP:-false}"
skip_tests="${SKIP_TESTS:-0}"
pytest_deps="${PYTEST_DEPS:-$repo_root/.pytest-deps}"
fetch_src=0

usage() {
   cat <<EOF
Usage: $(basename "$0") [options]

Options:
  --fetch        Download upstream dftd4-\${DFTD4_VERSION}.tar.xz into third_party/
  --src <dir>    Path to an already unpacked dftd4 source directory
  --skip-tests   Skip running 'meson test'
  -h, --help     Show this help message and exit
EOF
}

while [[ $# -gt 0 ]]; do
   case "$1" in
      --fetch)
         fetch_src=1
         shift
         ;;
      --src)
         [[ $# -ge 2 ]] || { echo "error: --src requires a directory argument" >&2; exit 1; }
         src="$2"
         shift 2
         ;;
      --skip-tests)
         skip_tests=1
         shift
         ;;
      -h|--help)
         usage
         exit 0
         ;;
      *)
         echo "error: unknown option '$1'" >&2
         usage >&2
         exit 1
         ;;
   esac
done

for tool in meson ninja "$cc" "$fc" python3; do
   if ! command -v "$tool" >/dev/null 2>&1; then
      echo "error: required tool '$tool' not found in PATH" >&2
      exit 1
   fi
done

# --- locate or fetch upstream dftd4 source ---------------------------------
if [[ -z "$src" && "$fetch_src" -eq 1 ]]; then
   third_party="$repo_root/third_party"
   tarball="$third_party/dftd4-${dftd4_version}.tar.xz"
   url="https://github.com/dftd4/dftd4/releases/download/v${dftd4_version}/dftd4-${dftd4_version}.tar.xz"
   src="$third_party/dftd4-${dftd4_version}"
   mkdir -p "$third_party"
   if [[ ! -f "$src/meson.build" ]]; then
      echo "==> fetching $url"
      if command -v curl >/dev/null 2>&1; then
         curl -fL "$url" -o "$tarball"
      elif command -v wget >/dev/null 2>&1; then
         wget -O "$tarball" "$url"
      else
         echo "error: neither curl nor wget found; download $url manually" >&2
         exit 1
      fi
      echo "==> extracting $tarball"
      tar -xJf "$tarball" -C "$third_party"
   else
      echo "==> using existing source at $src"
   fi
fi

if [[ -z "$src" ]]; then
   for candidate in \
      "$repo_root/third_party/dftd4-${dftd4_version}" \
      "$repo_root/dftd4-${dftd4_version}" \
      "$repo_root"; do
      if [[ -f "$candidate/meson.build" ]]; then
         src="$candidate"
         break
      fi
   done
fi

if [[ -z "$src" || ! -f "$src/meson.build" ]]; then
   echo "error: could not locate dftd4 source tree (meson.build)." >&2
   echo "       Pass --fetch to download dftd4 v${dftd4_version}, or pass --src <dir> / DFTD4_SRC=<dir>." >&2
   exit 1
fi
src="$(cd "$src" && pwd)"

# --- locate system netlib LAPACK/BLAS --------------------------------------
find_sys_blas_libdir() {
   local candidates=()
   if [[ -n "${SYS_BLAS_LIBDIR:-}" ]]; then
      candidates+=("$SYS_BLAS_LIBDIR")
   fi
   local pc_dir
   pc_dir="$(pkg-config --variable=libdir lapack 2>/dev/null || true)"
   if [[ -n "$pc_dir" ]]; then
      candidates+=("$pc_dir")
   fi
   candidates+=("/usr/lib/x86_64-linux-gnu" "/usr/lib64" "/usr/lib")
   local printed
   printed="$("$fc" -print-file-name=liblapack.so 2>/dev/null || true)"
   if [[ -n "$printed" && "$printed" != "liblapack.so" ]]; then
      candidates+=("$(dirname "$printed")")
   fi
   local d
   for d in "${candidates[@]}"; do
      if [[ -d "$d" && -e "$d/liblapack.so" && -e "$d/libblas.so" ]]; then
         (cd "$d" && pwd)
         return 0
      fi
   done
   return 1
}

if ! sys_libdir="$(find_sys_blas_libdir)"; then
   echo "error: could not locate system LAPACK/BLAS (liblapack.so and libblas.so)." >&2
   echo "       Install system LAPACK/BLAS dev packages or set SYS_BLAS_LIBDIR=<dir>." >&2
   exit 1
fi

echo "==> toolchain   : $("$cc" --version | head -1)"
echo "==>               $("$fc" --version | head -1)"
echo "==> source dir  : $src"
echo "==> build dir   : $build"
echo "==> prefix      : $prefix"
echo "==> OpenMP      : $openmp"
echo "==> BLAS/LAPACK : $sys_libdir"

setup_args=(--prefix="$prefix" -Ddefault_library=both -Dbuildtype=release
            -Dopenmp="$openmp")
if [[ -f "$build/meson-private/coredata.dat" ]]; then
   setup_args=(--wipe "${setup_args[@]}")
fi

# Prevent NVHPC's LIBRARY_PATH from leaking libblas_lp64.so.0 into the GCC link.
build_env=(env -u LIBRARY_PATH)

echo "==> meson setup"
"${build_env[@]}" CC="$cc" FC="$fc" meson setup "$build" "$src" "${setup_args[@]}"

echo "==> ninja"
"${build_env[@]}" ninja -C "$build"

if [[ "$skip_tests" -eq 0 ]]; then
   # Command-line tests use pytest; without it they are skipped, not failed.
   echo "==> meson test"
   if python3 -c 'import pytest' >/dev/null 2>&1; then
      meson test -C "$build" --print-errorlogs
   elif [[ -d "$pytest_deps" ]]; then
      echo "    (using pytest from $pytest_deps)"
      PYTHONPATH="$pytest_deps${PYTHONPATH:+:$PYTHONPATH}" \
         meson test -C "$build" --print-errorlogs
   else
      echo "    note: pytest is not available; CLI tests will be skipped."
      echo "          Optional: python3 -m pip install --target '$pytest_deps' pytest"
      meson test -C "$build" --print-errorlogs
   fi
else
   echo "==> skipping meson test (--skip-tests / SKIP_TESTS=1)"
fi

echo "==> meson install"
"${build_env[@]}" meson install -C "$build"

# Locate installed shared library portably (lib/x86_64-linux-gnu, lib64, or lib)
sofile="$(find "$prefix" -maxdepth 3 \( -path '*/lib/*' -o -path '*/lib64/*' \) -name 'libdftd4.so' 2>/dev/null | sort | head -1 || true)"
[[ -n "$sofile" ]] || { echo "error: libdftd4.so not found under $prefix" >&2; exit 1; }
resolved_so="$(readlink -f "$sofile" || echo "$sofile")"

echo "==> dependencies of $resolved_so"
deps="$(ldd "$resolved_so")"
echo "$deps" | sed 's/^/    /'
if echo "$deps" | grep -qE 'libnvf|libblas_lp64|libgomp\.so.*nvidia'; then
   echo "error: the GCC dftd4 library unexpectedly links against NVHPC runtime libraries:" >&2
   echo "$deps" | grep -E 'libnvf|libblas_lp64|libgomp\.so.*nvidia' >&2
   exit 1
fi

moddir="$(find "$prefix/include" -name 'dftd4.mod' 2>/dev/null | sort | head -1 || true)"
[[ -n "$moddir" ]] && moddir="$(dirname "$moddir")"

echo
echo "==> finished; GCC build of dftd4 is installed in:"
echo "      $prefix"
echo "    libraries        : $(find "$prefix" -maxdepth 3 \( -path '*/lib/*' -o -path '*/lib64/*' \) \( -name 'libdftd4.so' -o -name 'libdftd4.a' \) | sort | tr '\n' ' ')"
echo "    C header         : $prefix/include/dftd4.h"
echo "    gfortran modules : ${moddir:-not found}"
