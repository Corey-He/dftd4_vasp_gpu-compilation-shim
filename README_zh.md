# dftd4_vasp_gpu-compilation-shim

[English](README.md) | **中文**

一个轻量、自洽的 **GCC/gfortran → NVHPC/nvfortran 垫片（shim）**，用于在 **NVIDIA HPC SDK（NVHPC）编译的 GPU 版 VASP（OpenACC）** 中启用 **DFT-D4 色散修正（`IVDW = 13`）**。

由于 Fortran `.mod` 模块文件格式随编译器私有、`nvfortran` 直接编译上游 [`dftd4`](https://github.com/dftd4/dftd4) 及其依赖存在兼容性问题，本项目采用 **GCC/gfortran 编译 `dftd4` 3.7.0 + C ABI 跨编译器垫片** 的方式，让 NVHPC 版 GPU VASP 稳定、无污染地调用 DFT-D4。

---

## 为什么需要垫片

上游 [`dftd4`](https://github.com/dftd4/dftd4) 官方及 CI 仅支持 **GCC** 与 **Intel** 编译器，而 GPU 版（OpenACC）VASP 依赖 **NVHPC（`nvfortran`）** 编译。在多个 NVHPC 版本上直接用 `nvfortran` 编译 `dftd4` 3.x 会反复触发编译器错误与内部错误（ICE），例如 `get_lattice_points` 泛型接口二义性以及延迟长度字符串相关的 ICE。上游在两个 Issue 中均明确表示暂无官方支持计划：

> *"No, there are currently no plans from my side. ... Note that there are a couple of outstanding bug reports for the NVHPC compilers which remain unaddressed and might impact compiling `dftd4`."*
> —— 上游 `dftd4` 作者在 [`dftd4/dftd4#140`](https://github.com/dftd4/dftd4/issues/140)（2022）中的回复

> *"Unfortunately, there is no support for these compilers, and there are no plans to implement support. We simply do not have any platforms/applications in our group, where the NVHPC compilers are used."*
> —— 上游 `dftd4` 维护者在 [`dftd4/dftd4#288`](https://github.com/dftd4/dftd4/issues/288)（2025）中的官方回复

本仓库正是为了解决这一痛点而存在——让 GPU 版 VASP 通过编译器无关的 C ABI 稳定调用官方支持的 GCC/gfortran 版 `dftd4`：

1. **Fortran 模块文件不可跨编译器混用**：`nvfortran` 无法读取 `gfortran` 生成的 `dftd4.mod`，因此 VASP `src/subdftd4.F` 中的 `use dftd4` 不能直接指向 GCC 编译产物。
2. **NVHPC 直接编译上游 `dftd4` 无官方支持**：使用 `nvfortran` 编译 `dftd4` 3.7.0 及其子项目容易遇到编译器兼容问题，且缺乏上游 CI 覆盖。
3. **运行库环境冲突**：超算 `LD_LIBRARY_PATH` 中往往已存在另一份同名 `libdftd4.so.3`（例如 Intel/MKL 编译版），或者加载 NVHPC 后 `LIBRARY_PATH` 会暴露 `libblas_lp64.so.0` 造成混链。

垫片架构如下：

```text
VASP (nvfortran, -DDFTD4 -acc)
  └─ use dftd4                       ← shim_install/include/dftd4.mod   [nvfortran 编译]
       ├─ C API 调用 ───────────────► libdftd4bridge.so                 [gfortran 编译，自洽]
       │                                （内部静态打包完整 GCC 版 libdftd4.a）
       └─ get_rational_damping ─────► dftd4_bridge.f90                  [gfortran C ABI 桥接]
```

两套编译器**只在 C ABI 边界上相遇**（`iso_c_binding` / `dftd4.h`），不混用任何 Fortran `.mod`；同时 `libdftd4bridge.so` 使用独立 soname 并静态打包 `libdftd4.a`，完全不受外部 `LD_LIBRARY_PATH` 中同名 `libdftd4.so` 的干扰。

---

## 上游项目与版本兼容性

- **原始 DFT-D4 仓库**：<https://github.com/dftd4/dftd4>（Release [`v3.7.0`](https://github.com/dftd4/dftd4/releases/tag/v3.7.0)）
- **VASP Wiki DFT-D4 文档**：<https://vasp.at/wiki/DFT-D4>

| VASP 版本 | 对应的 DFT-D4 API | 说明 |
| --- | --- | --- |
| VASP 6.2 – 6.5.x | **DFT-D4 3.x**（已实测 **`v3.7.0`**） | 使用本垫片对接的 3.x Fortran/C API |
| VASP 6.6.0+ | DFT-D4 4.0.0+（或兼容模式下的 3.x） | `dftd4` 4.0.0 起变更了 API，VASP 6.6.0 原生适配新 API |

> **默认版本**：`scripts/build_dftd4_gcc.sh` 默认使用 `DFTD4_VERSION=3.7.0`，对应 VASP 6.2 – 6.5.x。

---

## 环境要求（Prerequisites）

- **GCC 工具链**：`gcc`、`gfortran`、`ar`
- **NVIDIA HPC SDK**：`nvfortran`（编译 GPU VASP 时还需 `mpif90` / `mpicc` / `nvc++`）
- **构建工具**：`meson`、`ninja`、`python3`、`pkg-config`（使用 `--fetch` 时需 `curl` 或 `wget`）
- **系统 netlib BLAS/LAPACK**：`libblas.so` 与 `liblapack.so` 开发包（Ubuntu/Debian 为 `libblas-dev`、`liblapack-dev`；RHEL/Rocky 为 `blas-devel`、`lapack-devel`）
- **可选依赖**：`pytest`（用于跑通 `dftd4` `meson test` 中的命令行数值测试）
- **离线超算提示**：`meson setup` 阶段会拉取 Meson wrap 子项目（`mctc-lib`、`mstore`、`multicharge`、`json-fortran`）。若登录节点无外网，请提前准备好 `subprojects/` 目录。

---

## 仓库目录结构

```text
dftd4_vasp_gpu-compilation-shim/
├── src/
│   ├── dftd4_shim.f90           # nvfortran 编译的 `dftd4` 模块（转调 C API）
│   └── dftd4_bridge.f90         # gfortran 编译的 C ABI 桥接（按泛函名查阻尼参数）
├── scripts/
│   ├── build_dftd4_gcc.sh       # 用 GCC/gfortran 编译并测试上游 dftd4（默认串行）
│   ├── build_dftd4_nvhpc_shim.sh# 生成 libdftd4bridge.so、libdftd4shim.a、dftd4.mod
│   └── test_dftd4_shim.sh       # 5 项交叉验证脚本
├── tests/
│   ├── test_dftd4_shim.f90      # nvfortran 测试程序（复刻 VASP 调用序列）
│   ├── test_dftd4_capi.c        # gcc 参考程序（直接调用 C API）
│   └── test_dftd4_leak.f90      # 20000 次连续调用内存泄漏测试
└── examples/
    ├── vasp/
    │   ├── makefile.include.snippet       # 可直接粘贴进 VASP makefile.include 的片段
    │   └── makefile.include.nvhpc_gpu_ref # 脱敏的 NVHPC OpenACC VASP 6.5.1 参考配置
    └── h2o-d4/                            # 最小 H2O IVDW=13 验证算例（不含 POTCAR）
```

---

## 快速开始

### 1. 用 GCC/gfortran 编译上游 `dftd4`

```bash
# 方式 A：自动下载官方 dftd4 v3.7.0 到 third_party/
./scripts/build_dftd4_gcc.sh --fetch

# 方式 B：指定已解压的 dftd4 v3.7.0 源码目录
./scripts/build_dftd4_gcc.sh --src /path/to/dftd4-3.7.0
```

编译产物安装到 `install_gcc/`（含 `libdftd4.so`、`libdftd4.a`、`include/dftd4.h`、`bin/dftd4` 及 gfortran 模块）。

### 2. 编译 NVHPC 垫片

先加载 NVHPC 环境（确保 `nvfortran` 在 `PATH` 中），然后运行：

```bash
# 若集群中 cuda 与 nvhpc 模块冲突，先 purge
module purge
module load fftw openmpi nvhpc   # 替换为所在集群的模块名

./scripts/build_dftd4_nvhpc_shim.sh
```

产物安装到 `shim_install/`：

| 文件 | 用途 |
| --- | --- |
| `shim_install/include/dftd4.mod` | `nvfortran` 格式的 `dftd4` 模块（编译 VASP 时通过 `-I` 引入） |
| `shim_install/lib/libdftd4shim.a` | 垫片本体静态库（`-ldftd4shim`） |
| `shim_install/lib/libdftd4bridge.so` | 自洽 `gfortran` 桥接动态库，内置完整 GCC 版 `libdftd4.a`（`-ldftd4bridge`） |

### 3. 运行 5 项自动验证

```bash
# 可选：指定本地 VASP 的 subdftd4.F 直接提取符号列表
# VASP_SUBDFTD4=/path/to/vasp/src/subdftd4.F ./scripts/test_dftd4_shim.sh
./scripts/test_dftd4_shim.sh
```

`test_dftd4_shim.sh` 包含以下 5 项验证：

1. **nvfortran 垫片 ↔ GCC C API 对比**：对气相水二聚体（`cluster`）与周期性水盒子（`periodic`）比较能量、梯度与 virial。*实测最大差异 `0.000e+00`（逐位一致）。*
2. **与 GCC `dftd4` 命令行独立对比**：导出 `.gen`（Å）后用 `dftd4 --func pbe --noedisp` 计算。*实测差异 `~3e-15`（cluster）和 `~2e-11`（periodic），远优于 `1e-10`。*
3. **重复调用无内存泄漏**：连续执行 `20000` 次 `new` → `new_d4_model` → `get_dispersion`，通过 `/proc/self/statm` 监测常驻内存。*实测 warmup 与结束均为 `1760` 页。*
4. **零 `LD_LIBRARY_PATH` 自洽运行**：`env -u LD_LIBRARY_PATH ./test_dftd4_shim standalone` 验证可独立运行，且 `ldd` 仅依赖 `libdftd4bridge.so`，不会被其它 `libdftd4.so` 截胡。
5. **VASP 接口面与编译选项检查**：自动确认 VASP 所需的全部 10 个符号（`d4_model`、`damping_param`、`get_dftd4_version`、`get_dispersion`、`get_rational_damping`、`new`、`new_d4_model`、`rational_damping_param`、`realspace_cutoff`、`structure_type`）在 `nvfortran -Mbackslash -Mlarge_arrays -fast` 下编译通过。

### 常用环境变量

| 脚本 | 变量 | 默认值 | 说明 |
| --- | --- | --- | --- |
| `build_dftd4_gcc.sh` | `DFTD4_SRC` | 自动探测 | 已解压的 `dftd4` 源码目录 |
| `build_dftd4_gcc.sh` | `DFTD4_VERSION` | `3.7.0` | 上游版本号（`--fetch` 时使用） |
| `build_dftd4_gcc.sh` | `PREFIX` | `<repo>/install_gcc` | GCC 版 `dftd4` 安装目录 |
| `build_dftd4_gcc.sh` | `OPENMP` | `false` | 设为 `true` 可开启 GCC 版 OpenMP |
| `build_dftd4_gcc.sh` | `SKIP_TESTS` | `0` | 设为 `1` 跳过 `meson test` |
| `build_dftd4_gcc.sh` | `SYS_BLAS_LIBDIR` | 自动探测 | 系统 netlib `liblapack.so`/`libblas.so` 目录 |
| `build_dftd4_nvhpc_shim.sh` | `DFTD4_PREFIX` | `<repo>/install_gcc` | GCC 版 `dftd4` 安装目录 |
| `build_dftd4_nvhpc_shim.sh` | `PREFIX` | `<repo>/shim_install` | 垫片安装目录 |
| `build_dftd4_nvhpc_shim.sh` | `FC_NVHPC` | `nvfortran` | NVHPC Fortran 编译器 |
| `test_dftd4_shim.sh` | `VASP_SUBDFTD4` | *(空)* | 可选：本地 VASP `src/subdftd4.F` 路径 |
| `test_dftd4_shim.sh` | `TOLERANCE` | `1.0e-10` | 数值比对容忍度 |
| `test_dftd4_shim.sh` | `LEAK_ITERS` | `20000` | 内存泄漏测试调用次数 |

---

## 接入 GPU 版 VASP

将 [`examples/vasp/makefile.include.snippet`](examples/vasp/makefile.include.snippet) 粘贴到 GPU 版 VASP 的 `makefile.include` 末尾：

```make
DFTD4_SHIM_ROOT ?= /path/to/dftd4_vasp_gpu-compilation-shim/shim_install
CPP_OPTIONS     += -DDFTD4
INCS            += -I$(DFTD4_SHIM_ROOT)/include
LLIBS           += -L$(DFTD4_SHIM_ROOT)/lib -ldftd4shim -ldftd4bridge \
                   -Wl,-rpath,$(DFTD4_SHIM_ROOT)/lib
```

关键注意点：
- `-ldftd4shim` **必须**写在 `-ldftd4bridge` 前面。
- **不要**再添加 `-ldftd4`、`-lgfortran` 或 gfortran 的 `include/dftd4/gcc-*` 路径。
- `-Wl,-rpath,...` 让 VASP 可执行文件无需设置 `LD_LIBRARY_PATH` 即可找到 `libdftd4bridge.so`。
- 对于 **NVHPC > 25.1**，还需在 `CC` 和 `FC` 中添加 `-gpu=tripcount:host`（见完整参考文件 [`examples/vasp/makefile.include.nvhpc_gpu_ref`](examples/vasp/makefile.include.nvhpc_gpu_ref)）。
- **组内共享 / 可迁移部署**：可将 `libdftd4bridge.so` 复制到 `<vasp_root>/lib/`，然后执行 `patchelf --set-rpath '$ORIGIN/../lib:<其它路径>' <vasp_root>/bin/vasp_std`，这样其他用户无需访问编译者的私有目录。

### `INCAR` 使用方式

```text
IVDW = 13        ! 启用 DFT-D4
```

可选覆盖默认阻尼参数（不写则按泛函自动选取，如 PBE 为 `S6=1.0, S8=0.9595, A1=0.3857, A2=4.8069`）：

```text
VDW_S6 = 1.0
VDW_S8 = 0.9595
VDW_A1 = 0.3857
VDW_A2 = 4.8069
```

在 `OUTCAR` 中确认生效：

```text
 Van der Waals corrections
   IVDW    =     13    specifies the selected vdW correction
   DFT-D4  = v3.7.0
   VDW_S6  =  1.0000  S6 parameter of DFT-D4
   ...
```

最小验证算例见 `examples/h2o-d4/`（需自行准备授权的 `POTCAR`）。

---

## 实测计算环境（参考配置）

| 组件 | 实测版本 |
| --- | --- |
| 操作系统 | Ubuntu 24.04（`x86_64`） |
| GCC / gfortran | `13.3.0` |
| NVIDIA HPC SDK | `25.7`（`nvfortran 25.7-0`）、CUDA `12.9` |
| MPI | OpenMPI `5.0.10`（NVHPC 25.7 构建） |
| GPU | NVIDIA V100（`-gpu=cc70,cuda12.9`） |
| VASP | VASP `6.5.1` OpenACC GPU（`vasp_std`、`vasp_gam`） |
| DFT-D4 | `v3.7.0`（`meson test` 51 项：50 通过 + 1 项上游预期失败） |
| 实机算例 | H2O（`IVDW = 13`，单卡 V100）：SCF 19 步收敛，`E0 = -14.221110 eV`，`OUTCAR` 输出 `DFT-D4 = v3.7.0` |

> 在独立 `cuda` 模块与 `nvhpc` 冲突的集群上，建议先执行 `module purge`，再加载对应版本的 `fftw`、`hdf5`（如启用）、NVHPC 构建的 `openmpi` 与 `nvhpc` 模块（例如 FFTW 3.3.10 + OpenMPI 5.0.10 + NVHPC 25.7）。

---

## 设计取舍与已知限制

- **默认关闭 GCC 版 `dftd4` 的 OpenMP**：GPU 版 VASP 使用 NVHPC `-mp`（`libnvomp`），避免同一进程再加载 `libgomp`。D4 计算相对 DFT 耗时极小；若确有需要可设 `OPENMP=true`，`build_dftd4_nvhpc_shim.sh` 会自动补上 `-fopenmp`。
- **构建时清除 `LIBRARY_PATH`**：避免 NVHPC 自带的 `libblas.so`（`libblas_lp64.so.0`）混入 GCC/netlib 的 BLAS/LAPACK 链接。
- **实空间截断**：`dftd4` 3.7 C API 内部固定使用默认截断（`cn=30`、`disp2=60`、`disp3=40` bohr），与 VASP 的 `realspace_cutoff()` 完全一致；`cutoff` 参数仅作接口兼容保留。
- **阻尼函数**：仅支持 rational（Becke-Johnson）阻尼（即 VASP `IVDW = 13` 所用形式）。
- **`uhf` 参数**：仅为兼容 `mctc-lib` 接口保留，色散模型本身不使用自旋多重度。
- **`VDW_S6/S8/A1/A2` 覆盖正常生效**：阻尼参数以数值直接传给 C API，不做缓存。
- **内存安全**：每次 `get_dispersion` 调用都会创建并销毁底层 C 对象，`structure_type` 和 `d4_model` 不保存 C 指针，可在 Fortran 中安全赋值与拷贝。
- **升级 `dftd4`**：因为 `libdftd4.a` 是静态打包进 `libdftd4bridge.so` 的，升级后必须重新运行 `build_dftd4_gcc.sh` 与 `build_dftd4_nvhpc_shim.sh`。

---

## 引用

如在科研中使用 DFT-D4，请引用原始文献：

- Caldeweyher, E.; Ehlert, S.; Hansen, A.; Neugebauer, H.; Spicher, S.; Bannwarth, C.; Grimme, S. *J. Chem. Phys.* **2019**, *150*, 154122.
- Caldeweyher, E.; Mewes, J.-M.; Ehlert, S.; Grimme, S. *Phys. Chem. Chem. Phys.* **2020**, *22*, 8499–8512.

## 致谢与 AI 辅助说明

- 本仓库中的垫片程序、桥接代码、构建与验证脚本借助开源 AI 模型 **DeepSeek** 协助完成。
- 本 GitHub 仓库的结构整理、文档编写与发布打包同样借助了 AI 工具完成。

## 许可证

- 本仓库（垫片源码、桥接代码、构建/测试脚本、算例与文档）采用 [MIT License](LICENSE)。
- 上游 [`dftd4`](https://github.com/dftd4/dftd4) 不在本仓库内分发，其自身采用 **LGPL-3.0-or-later**。
- **VASP** 为商业闭源软件，本仓库不包含任何 VASP 源码或 `POTCAR` 文件。
