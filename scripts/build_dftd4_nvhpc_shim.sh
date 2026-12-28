#!/usr/bin/env bash
# ---------------------------------------------------------------------------
#  Build the NVHPC (nvfortran) shim for the GCC/gfortran built dftd4 library.
#
#  The shim provides the `dftd4` Fortran module (compiled with nvfortran) that
#  GPU VASP uses when compiled with `-DDFTD4`. All numerical work is forwarded
#  to the GCC/gfortran build of dftd4 through its plain C API, while functional
#  damping-parameter lookup goes through a tiny gfortran bridge function.
#
#  Outputs (installed under <repo>/shim_install by default):
#     include/dftd4.mod        module file for nvfortran (use with -I)
#     lib/libdftd4shim.a       NVHPC shim object archive (use with -ldftd4shim)
#     lib/libdftd4bridge.so    self-contained gfortran bridge bundling the
#                              complete static GCC libdftd4.a (-ldftd4bridge)
#
#  Usage:
#    ./scripts/build_dftd4_nvhpc_shim.sh
#
#  Key environment variables:
#    DFTD4_PREFIX     Install prefix from build_dftd4_gcc.sh (default: <repo>/install_gcc)
#    BUILD_DIR        Scratch build directory (default: <repo>/_build_shim)
#    PREFIX           Shim install prefix (default: <repo>/shim_install)
#    CC_GCC           GCC C compiler (default: gcc)
#    FC_GCC           GCC Fortran compiler (default: gfortran)
#    FC_NVHPC         NVHPC Fortran compiler (default: nvfortran)
#    FFLAGS_EXTRA     Compiler flags for bridge and shim (default: "-O2 -g")
#    SYS_BLAS_LIBDIR  Directory containing system liblapack.so / libblas.so
# ---------------------------------------------------------------------------
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
build="${BUILD_DIR:-$repo_root/_build_shim}"
prefix="${PREFIX:-$repo_root/shim_install}"
dftd4_prefix="${DFTD4_PREFIX:-$repo_root/install_gcc}"
cc_gcc="${CC_GCC:-gcc}"
fc_gcc="${FC_GCC:-gfortran}"
fc_nvhpc="${FC_NVHPC:-nvfortran}"
fflags="${FFLAGS_EXTRA:--O2 -g}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
   cat <<EOF
Usage: $(basename "$0")

Builds the NVHPC (nvfortran) shim against an existing GCC/gfortran build of
dftd4 produced by scripts/build_dftd4_gcc.sh. Override paths/compilers with
DFTD4_PREFIX, PREFIX, BUILD_DIR, CC_GCC, FC_GCC, FC_NVHPC, FFLAGS_EXTRA, or
SYS_BLAS_LIBDIR.
EOF
   exit 0
fi

for tool in "$cc_gcc" "$fc_gcc" "$fc_nvhpc" ar; do
   if ! command -v "$tool" >/dev/null 2>&1; then
      echo "error: required tool '$tool' not found in PATH" >&2
      exit 1
   fi
done

# --- locate the GCC build of dftd4 (portable across lib / lib64) -----------
libfile="$(find "$dftd4_prefix" -maxdepth 3 \( -path '*/lib/*' -o -path '*/lib64/*' \) -name 'libdftd4.so' 2>/dev/null | sort | head -1 || true)"
if [[ -z "$libfile" ]]; then
   echo "error: no shared libdftd4.so found under $dftd4_prefix" >&2
   echo "       run scripts/build_dftd4_gcc.sh first" >&2
   exit 1
fi

staticlib="$(find "$dftd4_prefix" -maxdepth 3 \( -path '*/lib/*' -o -path '*/lib64/*' \) -name 'libdftd4.a' 2>/dev/null | sort | head -1 || true)"
if [[ -z "$staticlib" ]]; then
   echo "error: no static libdftd4.a found under $dftd4_prefix" >&2
   echo "       ensure build_dftd4_gcc.sh used -Ddefault_library=both" >&2
   exit 1
fi

modfile="$(find "$dftd4_prefix/include" -name 'dftd4.mod' 2>/dev/null | sort | head -1 || true)"
if [[ -z "$modfile" ]]; then
   echo "error: no dftd4.mod found under $dftd4_prefix/include" >&2
   exit 1
fi
moddir="$(dirname "$modfile")"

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
   printed="$("$fc_gcc" -print-file-name=liblapack.so 2>/dev/null || true)"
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
   echo "       Set SYS_BLAS_LIBDIR=<dir>." >&2
   exit 1
fi

# Detect if the GCC dftd4 build was compiled with OpenMP (libgomp)
extra_link_flags=()
resolved_so="$(readlink -f "$libfile" || echo "$libfile")"
if ldd "$resolved_so" | grep -q 'libgomp'; then
   echo "==> detected OpenMP (libgomp) in GCC dftd4; adding -fopenmp to bridge link"
   extra_link_flags+=("-fopenmp")
fi

echo "==> dftd4 library : $libfile"
echo "==> dftd4 archive : $staticlib"
echo "==> dftd4 modules : $moddir"
echo "==> build dir     : $build"
echo "==> prefix        : $prefix"
echo "==> BLAS/LAPACK   : $sys_libdir"
echo "==> nvfortran     : $("$fc_nvhpc" --version | head -2 | tr '\n' ' ')"

mkdir -p "$build" "$prefix/lib" "$prefix/include"

# --- 1. gfortran bridge (compiled with gfortran, packs static libdftd4.a) --
# Unset LIBRARY_PATH so NVHPC's libblas_lp64.so.0 does not pollute the link.
build_env=(env -u LIBRARY_PATH)

echo "==> compiling the gfortran bridge"
# shellcheck disable=SC2086
"$fc_gcc" $fflags -fPIC -J"$build" -I"$moddir" -c \
   "$repo_root/src/dftd4_bridge.f90" -o "$build/dftd4_bridge.o"

echo "==> linking libdftd4bridge.so (bundles complete GCC libdftd4.a)"
"${build_env[@]}" "$fc_gcc" -shared -o "$prefix/lib/libdftd4bridge.so" \
   "$build/dftd4_bridge.o" \
   -Wl,--whole-archive "$staticlib" -Wl,--no-whole-archive \
   -L"$sys_libdir" -llapack -lblas -lgfortran -lm \
   "${extra_link_flags[@]}" \
   -Wl,--no-undefined -Wl,-soname,libdftd4bridge.so

# --- 2. NVHPC shim module (compiled with nvfortran) ------------------------
echo "==> compiling the nvfortran shim"
# shellcheck disable=SC2086
"$fc_nvhpc" $fflags -fPIC -module "$prefix/include" -c \
   "$repo_root/src/dftd4_shim.f90" -o "$build/dftd4_shim.o"
ar rcs "$prefix/lib/libdftd4shim.a" "$build/dftd4_shim.o"

echo
echo "==> finished; NVHPC shim is installed in:"
echo "      module file : $prefix/include/dftd4.mod"
echo "      shim lib    : $prefix/lib/libdftd4shim.a"
echo "      bridge lib  : $prefix/lib/libdftd4bridge.so (bundles libdftd4.a)"
echo
echo "    Add the following to your VASP makefile.include:"
echo "      DFTD4_SHIM_ROOT ?= $prefix"
echo "      CPP_OPTIONS     += -DDFTD4"
echo "      INCS            += -I\$(DFTD4_SHIM_ROOT)/include"
echo "      LLIBS           += -L\$(DFTD4_SHIM_ROOT)/lib -ldftd4shim -ldftd4bridge \\"
echo "                         -Wl,-rpath,\$(DFTD4_SHIM_ROOT)/lib"
echo
echo "    dependencies of libdftd4bridge.so:"
ldd "$prefix/lib/libdftd4bridge.so" | sed 's/^/      /'
