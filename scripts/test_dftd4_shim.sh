#!/usr/bin/env bash
# ---------------------------------------------------------------------------
#  Verify the NVHPC shim for the GCC/gfortran built dftd4 library.
#
#  Five checks are performed:
#   1. nvfortran shim (compiled & linked with VASP-like flags) vs. a gcc
#      reference program calling the plain C API -> verifies exact forwarding.
#   2. Both results vs. the GCC dftd4 command-line executable (`dftd4`) ->
#      independent geometry/parameter/dispersion code path.
#   3. Repeated-call memory stability test (default: 20000 calls) -> verifies
#      no per-call RSS leak via /proc/self/statm.
#   4. Standalone runtime check with `env -u LD_LIBRARY_PATH` -> confirms
#      the binary relies solely on libdftd4bridge.so (no foreign libdftd4).
#   5. VASP API surface & compiler-flag check (`-Mbackslash -Mlarge_arrays
#      -fast`). If VASP_SUBDFTD4 points to a local VASP src/subdftd4.F, the
#      exact `use dftd4, only:` symbols are extracted automatically; otherwise
#      the canonical 10 symbols used by VASP 6.2 - 6.5.x are verified.
#
#  Usage:
#    ./scripts/test_dftd4_shim.sh
#
#  Key environment variables:
#    DFTD4_PREFIX   Install prefix from build_dftd4_gcc.sh (default: <repo>/install_gcc)
#    PREFIX         Shim install prefix (default: <repo>/shim_install)
#    BUILD_DIR      Build directory (default: <repo>/_build_shim)
#    FC_NVHPC       NVHPC Fortran compiler (default: nvfortran)
#    CC_GCC         GCC C compiler (default: gcc)
#    TOLERANCE      Max absolute difference threshold (default: 1.0e-10)
#    LEAK_ITERS     Number of calls for leak check (default: 20000)
#    VASP_SUBDFTD4  Optional path to VASP's src/subdftd4.F
# ---------------------------------------------------------------------------
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
build="${BUILD_DIR:-$repo_root/_build_shim}"
check="$build/check"
shim_prefix="${PREFIX:-$repo_root/shim_install}"
dftd4_prefix="${DFTD4_PREFIX:-$repo_root/install_gcc}"
fc_nvhpc="${FC_NVHPC:-nvfortran}"
cc_gcc="${CC_GCC:-gcc}"
tolerance="${TOLERANCE:-1.0e-10}"
leak_iters="${LEAK_ITERS:-20000}"

if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then
   cat <<EOF
Usage: $(basename "$0")

Runs 5 automated verification checks against the built NVHPC DFT-D4 shim.
Override settings with DFTD4_PREFIX, PREFIX, BUILD_DIR, FC_NVHPC, CC_GCC,
TOLERANCE, LEAK_ITERS, or VASP_SUBDFTD4.
EOF
   exit 0
fi

fail() { echo "FAILED: $*" >&2; exit 1; }

libfile="$(find "$dftd4_prefix" -maxdepth 3 \( -path '*/lib/*' -o -path '*/lib64/*' \) -name 'libdftd4.so' 2>/dev/null | sort | head -1 || true)"
[[ -n "$libfile" ]] || fail "no shared libdftd4.so found under $dftd4_prefix; run scripts/build_dftd4_gcc.sh first"
libdir="$(cd "$(dirname "$libfile")" && pwd)"
[[ -f "$shim_prefix/lib/libdftd4shim.a" ]] || fail "libdftd4shim.a not found under $shim_prefix/lib; run scripts/build_dftd4_nvhpc_shim.sh first"
[[ -f "$shim_prefix/lib/libdftd4bridge.so" ]] || fail "libdftd4bridge.so not found under $shim_prefix/lib; run scripts/build_dftd4_nvhpc_shim.sh first"
[[ -x "$dftd4_prefix/bin/dftd4" ]] || fail "dftd4 CLI not found at $dftd4_prefix/bin/dftd4"

rm -rf "$check"
mkdir -p "$check/mod"
cd "$check"

# --- 1. build test programs ------------------------------------------------
echo "==> compiling gcc reference (plain C API)"
"$cc_gcc" -O2 -I"$dftd4_prefix/include" "$repo_root/tests/test_dftd4_capi.c" \
   -L"$libdir" -ldftd4 -Wl,-rpath,"$libdir" -o test_dftd4_capi

echo "==> compiling nvfortran test (shim module + VASP link flags)"
"$fc_nvhpc" -O2 -module "$check/mod" \
   -I"$shim_prefix/include" "$repo_root/tests/test_dftd4_shim.f90" \
   -L"$shim_prefix/lib" -ldftd4shim -ldftd4bridge \
   -Wl,-rpath,"$shim_prefix/lib" -o test_dftd4_shim

echo "==> compiling repeated-call memory leak test"
"$fc_nvhpc" -O2 -module "$check/mod" \
   -I"$shim_prefix/include" "$repo_root/tests/test_dftd4_leak.f90" \
   -L"$shim_prefix/lib" -ldftd4shim -ldftd4bridge \
   -Wl,-rpath,"$shim_prefix/lib" -o test_dftd4_leak

echo
echo "==> running tests"
./test_dftd4_shim check
echo
# Ensure the reference C program resolves the GCC libdftd4.so, even if
# LD_LIBRARY_PATH contains another dftd4 build (e.g. Intel/MKL).
LD_LIBRARY_PATH="$libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" ./test_dftd4_capi check
echo

echo "==> checking standalone execution without LD_LIBRARY_PATH"
env -u LD_LIBRARY_PATH ./test_dftd4_shim standalone >/dev/null \
   || fail "the shim binary failed to run without LD_LIBRARY_PATH"
name="$(env -u LD_LIBRARY_PATH ldd ./test_dftd4_shim | awk '/dftd4/ { print $1 }' | head -1)"
[[ "$name" == "libdftd4bridge.so" ]] \
   || fail "unexpected runtime dependency of the test binary: ${name:-none}"
echo "    runtime dependency: $name (own bridge, no foreign libdftd4)"
echo

# --- 2. compare shim (nvfortran) vs C API (gcc) ----------------------------
compare() {
   local reference="$1" candidate="$2" tol="$3" label="$4"
   awk -v tol="$tol" -v label="$label" '
      NR == FNR {
         fields[FNR] = NF
         for (i = 2; i <= NF; i++) ref[FNR, i] = $i
         next
      }
      {
         if (NF != fields[FNR]) {
            printf("FAILED: %s: field count differs in line %d\n", label, FNR) > "/dev/stderr"
            exit 2
         }
         for (i = 2; i <= NF; i++) {
            d = ref[FNR, i] - $i
            if (d < 0) d = -d
            if (d > max) { max = d; where = $1 }
         }
      }
      END {
         if (NR == 0) { printf("FAILED: %s: no data\n", label) > "/dev/stderr"; exit 2 }
         if (max == 0) where = "identical"
         printf("    %s: max |difference| = %.3e (%s)\n", label, max, where)
         if (max > tol) {
            printf("FAILED: %s: difference %.3e exceeds tolerance %.3e\n", label, max, tol) > "/dev/stderr"
            exit 1
         }
      }' "$reference" "$candidate"
}

echo "==> comparing shim against plain C API"
compare check_capi.dat check_shim.dat "$tolerance" "nvfortran shim vs gcc C API" \
   || fail "shim results differ from C API results"

# --- 3. compare against the GCC dftd4 CLI ----------------------------------
echo
echo "==> comparing against dftd4 command-line interface"
for case in cluster periodic; do
   cli="$(LD_LIBRARY_PATH="$libdir${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}" \
      "$dftd4_prefix/bin/dftd4" --func pbe --noedisp "check_${case}.gen" \
      | awk '/Dispersion energy/ { print $3 }')"
   [[ -n "$cli" ]] || fail "could not read dispersion energy from CLI output ($case)"
   shim="$(awk -v c="$case" '$1 == c { print $2 }' check_shim.dat)"
   printf "    %-9s shim = %s  cli = %s\n" "$case" "$shim" "$cli"
   awk -v a="$shim" -v b="$cli" -v tol="$tolerance" -v c="$case" '
      BEGIN {
         d = a - b; if (d < 0) d = -d
         if (d > tol) {
            printf("FAILED: %s: CLI result differs by %.3e\n", c, d) > "/dev/stderr"
            exit 1
         }
      }' || fail "CLI result differs for $case"
done

# --- 4. repeated calls must not leak memory --------------------------------
echo
echo "==> checking memory stability over $leak_iters consecutive calls"
leak="$(./test_dftd4_leak "$leak_iters")"
echo "$leak" | sed 's/^/    /'
warmup="$(echo "$leak" | awk '/rss after warmup/ { print $NF }')"
final="$(echo "$leak" | awk '/rss at the end/ { print $NF }')"
if [[ "${warmup:-0}" -gt 0 && "${final:-0}" -gt 0 ]]; then
   if (( final > warmup + 64 )); then
      fail "resident memory grew from $warmup to $final pages"
   fi
   echo "    no memory growth (allocator noise limit: 64 pages)"
else
   echo "    note: /proc/self/statm not available; leak check skipped"
fi

# --- 5. VASP API surface & flag compatibility check ------------------------
echo
vasp_sub="${VASP_SUBDFTD4:-}"
if [[ -n "$vasp_sub" && -f "$vasp_sub" ]]; then
   echo "==> checking dftd4 symbols extracted from $vasp_sub"
   names="$(sed -n 's/.*[Uu][Ss][Ee][[:space:]]*dftd4[[:space:]]*,[[:space:]]*only[[:space:]]*:[[:space:]]*//p' \
      "$vasp_sub" | tr ',' '\n' | tr -d '&' | tr -s ' ' | sed 's/^ //; s/ $//' | grep -v '^$' | sort -u)"
   [[ -n "$names" ]] || fail "no 'use dftd4, only:' statements found in $vasp_sub"
else
   if [[ -n "$vasp_sub" ]]; then
      echo "==> note: $vasp_sub not found; checking canonical VASP 6.2-6.5 symbol list"
   else
      echo "==> checking canonical VASP 6.2-6.5 dftd4 symbol list (set VASP_SUBDFTD4 to extract directly)"
   fi
   names="$(printf '%s\n' \
      d4_model \
      damping_param \
      get_dftd4_version \
      get_dispersion \
      get_rational_damping \
      new \
      new_d4_model \
      rational_damping_param \
      realspace_cutoff \
      structure_type)"
fi
echo "$names" | sed 's/^/      /'
{
   echo "program vasp_api_check"
   echo "   use dftd4, only : $(echo "$names" | paste -sd, -)"
   echo "   implicit none"
   echo "end program vasp_api_check"
} > "$check/vasp_api_check.f90"
# VASP compiles with -Mbackslash -Mlarge_arrays -fast; verify module compatibility.
"$fc_nvhpc" -c -module "$check/mod" -I"$shim_prefix/include" \
   -Mbackslash -Mlarge_arrays -fast \
   "$check/vasp_api_check.f90" -o "$check/vasp_api_check.o"
echo "      compiled with VASP-like flags: OK"

echo
echo "==> ALL CHECKS PASSED"
echo "    shim      : $shim_prefix/lib/libdftd4shim.a"
echo "    bridge    : $shim_prefix/lib/libdftd4bridge.so"
echo "    module    : $shim_prefix/include/dftd4.mod"
echo "    library   : $libfile"
