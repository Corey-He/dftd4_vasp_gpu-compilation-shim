# H2O DFT-D4 Smoke Test

Minimal single-point calculation (`IVDW = 13`) to verify that a GPU-accelerated VASP binary compiled with `dftd4_vasp_gpu-compilation-shim` loads `libdftd4bridge.so` and runs DFT-D4 dispersion correctly.

> **Note:** `POTCAR` is proprietary VASP data and is **not** included in this repository. Generate it from your own licensed pseudopotential library.

## How to Run

```bash
cp -r examples/h2o-d4 ~/d4_smoke
cd ~/d4_smoke

# Concatenate O then H POTCARs (must match the order in POSCAR)
cat /path/to/potpaw_PBE/O/POTCAR /path/to/potpaw_PBE/H/POTCAR > POTCAR

# Edit partition, modules, and VASP_BIN in run.slurm, then submit
cp run.slurm.example run.slurm
sbatch run.slurm
```

## Expected Output in `OUTCAR`

Check that `OUTCAR` prints the DFT-D4 block with the expected version and damping parameters:

```text
 Van der Waals corrections
   IVDW    =     13    specifies the selected vdW correction
   DFT-D4  = v3.7.0
   VDW_S6  =  1.0000  S6 parameter of DFT-D4
   VDW_S8  =  0.9595  S8 parameter of DFT-D4
   VDW_A1  =  0.3857  A1 parameter of DFT-D4
   VDW_A2  =  4.8069  A2 parameter of DFT-D4
```

Reference result (VASP 6.5.1 OpenACC GPU, NVHPC 25.7, single V100, PBE + `IVDW = 13`, `potpaw_PBE.64`):
- SCF converged in **19 steps**
- Final energy `E0 ≈ -14.221110 eV`
- `OUTCAR` reports `DFT-D4 = v3.7.0`

If VASP exits with `The code was not compiled with DFTD4 support.`, verify that you launched the binary compiled with `-DDFTD4`.
