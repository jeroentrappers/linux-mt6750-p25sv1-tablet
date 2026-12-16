# MT6755/MT6750 GPU (Mali-T860 MP2, "MFG") for mainline Panfrost

This page collects what mainline Panfrost needs to drive the Mali-T860 MP2 in the MT6750 (an MT6755 variant) on the P25sv1 tablet. It covers the register window, interrupts, the SPM power domains, the clocks, the supply, the OPPs, and the pieces missing from our tree (`linux/`, v7.3.1 plus our patches).

Unless a row says otherwise, every value here was read in a vendor source file, in a mainline file, or on the device itself. Rows marked **(inferred)** are my own derivations or interpretations, not values from a source.

## Sources

| Short form | What | Pinned location |
| --- | --- | --- |
| **[S]** | Stock DT, decompiled from the device's boot image | `work/stock.dts` |
| **[L]** | Live DT, read from `/proc/device-tree` on the running stock system | `work/live.dts`, `work/livedt/` |
| **[K]** | Stock kernel boot log | `hwinfo/dmesg-boot.txt` |
| **[D]** | DOOGEE MT6755 kernel, Linux 3.18.35 | `https://github.com/SnowCat6/DOOGEE-kernel-3.18/blob/d58aaff41f5839311e2f2acfafe35365e6e1a72e/<path>` |
| **[M]** | Meizu m681 (M3 Note, MT6755) kernel, Linux 3.10.72 | `https://github.com/meizuosc/m681/blob/30175c6210b12814a84d789b6ce0b996031604aa/<path>` |
| **[PL]** | MT6755 preloader source | `https://github.com/svoboda18/preloader/blob/73d33cc801ec3ab49c886529ca2f19a6b11f2d03/platform/mt6755/src/drivers/pll.c` |
| **[ML]** | Mainline Linux. Line numbers are from our tree (`linux/`, v7.3.1). Upstream: `https://github.com/torvalds/linux/blob/v7.3/<path>` | `linux/<path>` |

Vendor files used, all under [D] unless noted:

| Short form | Path |
| --- | --- |
| `D:mt6755.dtsi` | `arch/arm64/boot/dts/mt6755.dtsi` |
| `D:pg.c` | `drivers/clk/mediatek/clk-mt6755-pg.c` (SPM MTCMOS, the "scpsys" clock provider) |
| `D:clk.c` | `drivers/clk/mediatek/clk-mt6755.c` |
| `D:clk.h` | `include/dt-bindings/clock/mt6755-clk.h` |
| `D:gpufreq.c` | `drivers/misc/mediatek/base/power/mt6755/mt_gpufreq.c` |
| `D:gpufreq.h` | `drivers/misc/mediatek/base/power/mt6755/mt_gpufreq.h` |
| `D:platform.c` | `drivers/misc/mediatek/gpu/gpu_mali/mali_midgard/mali-r12p1/drivers/gpu/arm/midgard/platform/mt6755/mtk_config_platform.c` |
| `D:mfg_reg.h` | `.../mali-r12p1/drivers/gpu/arm/midgard/platform/mt6755/mtk_mfg_reg.h` |
| `D:upmu_hw.h` | `drivers/misc/mediatek/include/mt-plat/mt6755/include/mach/upmu_hw.h` |
| `M:mt6755.dtsi` | `arch/arm64/boot/dts/mt6755.dtsi` |
| `M:pg.c` | `drivers/clk/mediatek/clk-mt6755-pg.c` |
| `M:gpufreq.c` | `drivers/misc/mediatek/mach/mt6755/mt_gpufreq.c` |

[D] and [M] agree on every value checked below (GPU node, SPM offsets, status bits, SRAM bits, bus-protect mask, OPP frequencies and voltages).

## 1. Register window and interrupts

| Item | Value | Source |
| --- | --- | --- |
| GPU registers (Mali job/MMU/GPU control) | `0x13040000`, size `0x4000` | [S] line 1711, [L] line 3346 (`mali@13040000`, `reg = <0x13040000 0x4000>`); `D:mt6755.dtsi` L1547-L1558; `M:mt6755.dtsi` L1734-L1744 |
| JOB interrupt | GIC SPI **218** (`0xda`), level low | [L] line 3350, `D:mt6755.dtsi` L1550 |
| MMU interrupt | GIC SPI **217** (`0xd9`), level low | [L] line 3350, `D:mt6755.dtsi` L1551 |
| GPU interrupt | GIC SPI **216** (`0xd8`), level low | [L] line 3350, `D:mt6755.dtsi` L1552 |
| Vendor compatible | `"arm,malit860", "arm,mali-t86x", "arm,malit8xx", "arm,mali-midgard"` | [L] line 3351 |
| Vendor `clock-frequency` | 700 MHz (read by the vendor gpufreq only; Panfrost ignores it) | [L] line 3349, [K] line 405 |
| MFGCFG (MFG top: clock gate, debug) | `0x13000000`, size `0x1000` (`mediatek,mt6755-mfgsys`) | [L] line 3271, `D:mt6755.dtsi` L1526-L1530 |
| Other MFG windows (unused by us) | `mfg_vad@13001000`, `mfg_dfp@13020000` | [L] lines 3737, 4121 |
| Hardware ID | `GPU identified as 0x0860 r0p2` | [K] line 513 |

The vendor interrupt-names are upper case (`"JOB", "MMU", "GPU"`); Panfrost and the mainline binding need lower case `"job", "mmu", "gpu"` ([ML] `drivers/gpu/drm/panfrost/panfrost_job.c` L878, `panfrost_mmu.c` L958, `panfrost_gpu.c` L535).

The interrupt numbers are true GIC SPI numbers (the vendor GIC node is `mediatek,mt6735-gic` with 3 interrupt cells, [L] line 1187). In our mainline DT the root `interrupt-parent` is `&sysirq` (`mediatek,mt6577-sysirq`, [ML] `arch/arm64/boot/dts/mediatek/mt6755.dtsi` L12, L101-L108). That inverter turns `IRQ_TYPE_LEVEL_LOW` into active-high at the GIC, so the vendor flags can be used as they are, the same as for UART (`GIC_SPI 91 IRQ_TYPE_LEVEL_LOW`) in the same file.

## 2. MFG power-up sequence (SPM MTCMOS)

The MT6755 GPU has **two** SPM power domains, MFG_ASYNC (the asynchronous bridge) and MFG (the GPU core). There is no per-shader-core domain (no MFG_CORE0/1, unlike MT8183). Both domains are powered together: MFG_ASYNC first, then MFG. They are powered off in the reverse order.

### Registers

SPM base is `0x10006000` ([L] line 1816 `sleep@10006000`; [L] line 3564, `scpsys@10001000` with `reg = <0x10001000 0x1000 0x10006000 0x1000>`). INFRACFG_AO base is `0x10001000` ([L] line 3279).

| Register | Address | Use | Source |
| --- | --- | --- | --- |
| `POWERON_CONFIG_EN` | SPM + `0x000` | must hold `(0xb16 << 16) \| 1` (project code + enable) before any `*_PWR_CON` write | `D:pg.c` L124, L161, L832 |
| `PWR_STATUS` | SPM + `0x180` | | `D:pg.c` L125 |
| `PWR_STATUS_2ND` | SPM + `0x184` | | `D:pg.c` L126 |
| `MFG_ASYNC_PWR_CON` | SPM + `0x334` | | `D:pg.c` L140, `M:pg.c` L129 |
| `MFG_PWR_CON` | SPM + `0x338` | | `D:pg.c` L132, `M:pg.c` L121 |
| `DIS_PWR_CON` | SPM + `0x30c` | display domain, see "SMI and display" below | `D:pg.c` L131 |
| `INFRA_TOPAXI_PROTECTEN` | INFRACFG_AO + `0x220` | bus protect, read-modify-write (no SET/CLR registers) | `D:pg.c` L146 |
| `INFRA_TOPAXI_PROTECTSTA1` | INFRACFG_AO + `0x228` | bus protect status | `D:pg.c` L147 |

`*_PWR_CON` bit layout: `PWR_RST_B` bit 0, `PWR_ISO` bit 1, `PWR_ON` bit 2, `PWR_ON_2ND` bit 3, `PWR_CLK_DIS` bit 4, SRAM PDN from bit 8, SRAM ACK from bit 12 or 16 ([D:pg.c] L71-L76, L182-L220). This is the same layout as the mainline `mtk-pm-domains` driver ([ML] `drivers/pmdomain/mediatek/mtk-pm-domains.c` L45-L49).

| Domain | Status bit (`PWR_STATUS`/`_2ND`) | SRAM PDN | SRAM PDN ACK | Bus protect (`TOPAXI_PROTECTEN`) | Source |
| --- | --- | --- | --- | --- | --- |
| MFG_ASYNC | bit **23** | none | none | none | `D:pg.c` L177, L1230-L1296; `M:pg.c` L157 |
| MFG | bit **4** | bit **8** | bit **16** | bit **21** | `D:pg.c` L172, L195, L209-L210, L259-L267; `M:pg.c` L152, L175, L196-L197 |
| DIS (for reference) | bit 3 | bit 8 | bit 12 | bit 1 | `D:pg.c` L171, L194, L207-L208 |

The MFG SRAM ACK is at bit 16, not bit 12 as on MT8183 or MT6735 (`D:pg.c` L191 says "jade", the MT6755 code name).

### Power-on order (vendor `MFG_sys_enable_op`, `D:pg.c` L1536-L1540)

1. `POWERON_CONFIG_EN = 0x0b160001`.
2. **MFG_ASYNC** (`spm_mtcmos_ctrl_mfg_async(STA_POWER_ON)`, `D:pg.c` L1266-L1292):
   set `PWR_ON`, set `PWR_ON_2ND`, wait for bit 23 in both `PWR_STATUS` and `PWR_STATUS_2ND`, clear `PWR_CLK_DIS`, clear `PWR_ISO`, set `PWR_RST_B`.
3. **MFG** (`spm_mtcmos_ctrl_mfg2(STA_POWER_ON)`, `D:pg.c` L889-L950):
   set `PWR_ON`, set `PWR_ON_2ND`, wait for bit 4 in both status registers, clear `PWR_CLK_DIS`, clear `PWR_ISO`, set `PWR_RST_B`, clear SRAM PDN bit 8, wait until ACK bit 16 reads 0, release bus protect (clear bit 21 in `TOPAXI_PROTECTEN`, wait until bit 21 of `PROTECTSTA1` is 0; `D:pg.c` L947, helper at L326-L355).

The vendor registers the MFG power gate with `mfg_sel` as its "pre-clock" (`D:pg.c` L1961), and the code notes that the SRAM PDN handshake needs the MFG core clock (`D:pg.c` L862, L926). So `mfg_sel` (topckgen) must run before step 3.

### Power-off order (`MFG_sys_disable_op`, `D:pg.c` L1582-L1586)

1. **MFG** (`D:pg.c` L834-L893): set bus protect bit 21 and wait for it in `PROTECTSTA1`, set SRAM PDN bit 8 and wait for ACK bit 16 = 1, set `PWR_ISO`, set `PWR_CLK_DIS`, clear `PWR_RST_B`, clear `PWR_ON`, clear `PWR_ON_2ND`, wait for bit 4 = 0 in both status registers.
2. **MFG_ASYNC** (`D:pg.c` L1238-L1264): the same without SRAM or bus protect, status bit 23.

This is exactly the order of mainline `scpsys_power_on()` / `scpsys_power_off_internal()` ([ML] `drivers/pmdomain/mediatek/mtk-pm-domains.c` L696-L780, L784-L815): supply, clocks, `PWR_ON`/`_2ND`, wait, `CLK_DIS`/`ISO`/`RST_B`, SRAM, then bus protect. It uses `INFRA_TOPAXI_PROTECTEN 0x220` / `PROTECTSTA1 0x228` ([ML] `include/linux/soc/mediatek/infracfg.h` L442-L443) through `BUS_PROT_INFRA_UPDATE_TOPAXI()`, which does a read-modify-write like the vendor code ([ML] `mtk-pm-domains.h` L110-L114). **So MT6755 needs only a new domain table, not new driver logic.**

### Who powers MFG at boot

- The preloader powers on only DIS (`[PL]` L660). Its `MFG_CG_CLR` write is inside `#if 0` (`[PL]` L674-L679).
- The stock kernel powers on MFG_ASYNC and MFG unconditionally at `scpsys` init (`D:pg.c` L2091-L2092, `CLK_OF_DECLARE(... "mediatek,mt6755-scpsys" ...)` at L2094), and later the Mali driver turns them off and on at runtime.
- **(inferred)** So under a mainline kernel MFG is **off** until our power-domain driver turns it on. A register read of `0x13040000` before that will hang the bus.

### Mainline relatives

- **MT8183** has the same SPM generation: `MFG_ASYNC` at `0x334` with bit 23, `MFG` at `0x338`, status at `0x180`/`0x184`, SRAM PDN bit 8 (ACK bit 12) ([ML] `drivers/pmdomain/mediatek/mt8183-pm-domains.h` L42-L61). That is the closest template. MT6755 differs only in the MFG SRAM ACK bit (16), the bus-protect mask (bit 21 only, in `TOPAXI_PROTECTEN`, not `_1`), and the lack of MFG_CORE0/1/2D.
- **MT6735** (also in mainline, `mt6735-pm-domains.h` L50-L61) uses the older SPM layout (`MFG_PWR_CON 0x214`, `PWR_STATUS 0x60c`, bus protect bit 14), so it **cannot** be reused for MT6755.
- **MT6797** (legacy `mtk-scpsys.c` L797-L803, `PWR_STATUS 0x180`) also has `mfg_async` at `0x334`, but with a different status bit (13).

## 3. MFG clocks

| Item | Value | Source |
| --- | --- | --- |
| MFGCFG base | `0x13000000` | [L] line 3271 |
| `MFG_CG_CON` / `MFG_CG_SET` / `MFG_CG_CLR` | MFGCFG + `0x0` / `0x4` / `0x8` | `D:clk.c` L1427-L1431, L481 |
| `MFG_BG3D` gate (the GPU core clock gate) | bit 0, parent `mfg_sel` | `D:clk.c` L1434, `D:clk.h` L279 |
| `mfg_sel` mux | topckgen `CLK_CFG_1` (`0x10000050`, SET `0x54`, CLR `0x58`), bits **[25:24]**, power-down (gate) bit **31**, update bit **7** in `CLK_CFG_UPDATE` (`0x10000004`) | `D:clk.c` L934, L992-L993, L970 |
| `mfg_sel` parents | 0 `clk26m`, 1 `mmpll_ck`, 2 `univpll_d3` (416 MHz), 3 `syspll_d3` (364 MHz) | `D:clk.c` L688-L693; `syspll_d3` = 364 MHz at `D:gpufreq.c` L1432 |
| GPU PLL | **MMPLL** in APMIXEDSYS (`0x1000c000`): `CON0` `+0x240` (enable bit 0), `CON1` `+0x244`, `PWR_CON0` `+0x24c` | `D:clk.c` L468, L1155; `D:gpufreq.c` L241 |
| `MMPLL_CON1` layout | bit 31 = PCW change strobe, bits [26:24] = log2 post-divider, bits [20:0] = PCW with 14 fraction bits; `f = (PCW / 2^14) * 26 MHz / 2^postdiv` | `D:gpufreq.c` L1481-L1484, L1501, L1615-L1627 |
| PCW formula (vendor) | `dds = round(kHz * 4 * 16384 / 26000)` for post-divider 4 (`POST_DIV4` = 1, value written to [26:24] is 2) | `D:gpufreq.c` L1399-L1412, L1510-L1519; enum at `D:gpufreq.h` L58-L62 |
| SMI common (`mfg-smi-common`) | mmsys `MM_DISP0_SMI_COMMON` (DISP_CG_CON0 bit 0) | `D:clk.c` L1488, [L] line 3355 |

Vendor DT wiring: the Mali node uses `<&mfgsys MFG_BG3D>`, `<&mmsys MM_DISP0_SMI_COMMON>`, `<&scpsys SCP_SYS_MFG>`, `<&scpsys SCP_SYS_DIS>` ([L] line 3355, phandles `0x23`/`0x1f`/`0x1e`; `D:mt6755.dtsi` L1555-L1557). The `gpufreq` node uses `TOP_MUX_MFG` (7), `TOP_MMPLL_CK` (35), `TOP_SYSPLL_D3` (47) ([L] line 2822-2826; `D:clk.h` L25, L53, L65).

### Frequency changes (vendor method)

All OPPs (351–728 MHz) use post-divider 4, so the VCO runs at 1404–2912 MHz. When the post-divider stays the same, the vendor writes `MMPLL_CON1` directly (`D:gpufreq.c` L1499-L1501). When it changes, it first parks `mfg_sel` on `syspll_d3`, reprograms MMPLL, then switches back (`D:gpufreq.c` L1415-L1427, L1451-L1484).

Mainline has the same idea as a clock notifier: MT8183 parks its MFG mux on 26 MHz during PLL rate changes (`clk_mt8183_reg_mfg_mux_notifier`, [ML] `drivers/clk/mediatek/clk-mt8183.c` L836-L855). **(inferred)** The mainline `mtk_pll` rate code picks the smallest post-divider with `f * postdiv >= fmin` (default fmin 1000 MHz, [ML] `drivers/clk/mediatek/clk-pll.c` L149-L170). For the GPU range that means /2 above 500 MHz and /4 below, so the post-divider *will* change between OPPs, and the MFG mux notifier is needed.

### What the boot loaders leave running

| Item | State after preloader | Source |
| --- | --- | --- |
| MMPLL | powered, enabled, `MMPLL_CON1 = 0x82140000` → PCW 0x140000 = 80.0 × 26 MHz = 2080 MHz VCO, /4 → **520 MHz** | `[PL]` L379-L380, L477, L540-L541 |
| `mfg_sel` | `CLK_CFG_1 = 0x01000300` → bits [25:24] = 1 = `mmpll_ck`, gate bit 31 = 0 (running) | `[PL]` L637 |
| MFG_ASYNC / MFG MTCMOS | **off** (only DIS is powered) | `[PL]` L660-L666 |
| `MFG_BG3D` gate | **gated** (the clear is under `#if 0`) | `[PL]` L674-L679 |
| DIS MTCMOS, all DISP CGs (includes SMI common) | on | `[PL]` L660, L671-L673 |

The LK `platform/mt6755/pll.c` touches only commented-out MMPLL code (`https://github.com/svoboda18/lk/blob/37ec8bcbc4361c0e267617f517d154656804c17a/platform/mt6755/pll.c` L43-L100). **(inferred)** On the device, the stock kernel's boot log reports `GPU current F=520000KHz` right after gpufreq init ([K] line 416), which agrees with the preloader's 520 MHz.

### Extra MFG register writes in the vendor Mali glue

`pm_callback_power_on()` (`D:platform.c` L93-L143) runs on every GPU power-up:

1. VGPU on (`mt_gpufreq_voltage_enable_set(1)`).
2. Enable, in this order: DIS MTCMOS, SMI common clock, MFG MTCMOS, `MFG_BG3D`.
3. `writel(0x7, MFGCFG + 0x1c)` (`D:platform.c` L139). **The meaning of MFGCFG `0x1c` is not documented in any source I found.** **(inferred)** It is in the MFGCFG block, so it is lost each time MFG is powered off, and it must be written again after every power-up, before the GPU runs jobs.

On power-off, the glue writes `MFG_DEBUG_SEL` (`+0x180`) = 3 and polls `MFG_DEBUG_A` (`+0x184`) bit 2 (bus idle) before it gates the clock and the MTCMOS (`D:mfg_reg.h` L18-L20, `D:platform.c` L171-L212). Mainline genpd has no such hook. **(inferred)** Panfrost already soft-resets and idles the GPU before runtime suspend, so the idle poll should be optional.

### SMI and display

The vendor turns on the DIS MTCMOS and the SMI common clock before the GPU (`D:platform.c` L118-L127). **(inferred)** The Mali on MT6755 reaches EMI through its own port, not through SMI larbs (there is no GPU larb in the M4U tables), so this is most likely a vendor precaution. For bring-up it costs nothing: the preloader leaves DIS and the DISP CGs on, and our tree has no driver that turns them off. For a clean solution, nest `mfg_async` under the `dis` domain in the DT, so genpd keeps DIS on while the GPU is on.

## 4. GPU supply

| Item | Value | Source |
| --- | --- | --- |
| Rail | **MT6351 `VGPU` buck** (not the MT6311) | `D:gpufreq.c` L117 (`VGPU_SET_BY_PMIC`), L172-L184 (`MT6351_PMIC_BUCK_VGPU_*`), L1579-L1588 |
| Enable | `BUCK_VGPU_CON2` (PMIC `0x0618`) bit 0 (`BUCK_VGPU_EN`) | `D:upmu_hw.h` L328, L5041-L5043 |
| Voltage | `BUCK_VGPU_CON5` (PMIC `0x061E`) bits [6:0] (`VOSEL_ON`) | `D:upmu_hw.h` L331, L5068-L5070 |
| Control mode | `BUCK_VGPU_CON0` (`0x0614`) bit 0 `EN_CTRL`, bit 1 `VOSEL_CTRL` (0 = software) | `D:upmu_hw.h` L326, L5029-L5034 |
| Encoding | `µV = 600000 + 6250 × VOSEL` (max code 0x7F) | `D:gpufreq.c` L779-L814 |
| Stock DT limits | 600000–1393750 µV, ramp 6250 µV/µs, enable ramp 180 µs, `regulator-always-on`, `regulator-boot-on` | [S] lines 2525-2535, [L] lines 364-374 |
| Boot voltage | 1.000 V at 520 MHz, as read by the stock kernel | [K] line 416 |

The MT6311 at I2C3 `0x6b` (`compatible = "mediatek,ext_buck"`, [L] line 4244, `D:mt6755.dtsi` L1234) supplies the CPU: the stock log shows it only under CPU DVFS (`[CPUHVFS] ext_buck = 0/1 ... use_i2c = 1`, `get_cur_volt_extbuck`, [K] lines 916-1003). **(inferred)** It does not feed the GPU on this board.

The vendor code also has a variant where the GPU is fed from VCORE (`MT_GPUFREQ_GPU_SOURCE_FROM_VCORE`, chosen only with `CONFIG_MTK_PMIC_CHIP_MT6353`, `D:gpufreq.c` L105-L109). That applies to MT6353 boards like the k50v1, **not** to the P25sv1. Our P25sv1 has an MT6351, and its boot log shows the MT6351 table (`mt_gpufreq_dvfs_table_type: 0` with 1.125/1.0/0.93125 V, [K] lines 406-414).

### OPP table (device, efuse segment 0, `mt_gpufreq_opp_tbl_e1_0`)

From the stock boot log ([K] lines 407-414); the same table is in `D:gpufreq.c` L137-L153, L248-L257 and `M:gpufreq.c` L140-L155.

| OPP | Frequency | VGPU | VOSEL code **(inferred)** | Vendor power (mW) |
| --- | --- | --- | --- | --- |
| 0 | 728 MHz | 1.125 V | 0x54 | 1297 |
| 1 | 650 MHz | 1.125 V | 0x54 | 1156 |
| 2 | 598 MHz | 1.125 V | 0x54 | 1066 |
| 3 | 520 MHz | 1.000 V | 0x40 | 733 |
| 4 | 468 MHz | 1.000 V | 0x40 | 662 |
| 5 | 429 MHz | 1.000 V | 0x40 | 600 |
| 6 | 390 MHz | 1.000 V | 0x40 | 549 |
| 7 | 351 MHz | 0.93125 V | 0x35 | 428 |

**(inferred)** The vendor power numbers fit `P = c × V² × f` with c ≈ 1408 µW/MHz/V² (for example 1297000 / (1.125² × 728) = 1408), which is a usable `dynamic-power-coefficient`. The MT6750 is sold with a 520 MHz GPU, but the stock kernel on this device allows up to 728 MHz (efuse bound `0x0`, [K] line 404). Start at or below 520 MHz, and enable the 1.125 V OPPs only after testing.

## 5. Mainline status

- **Panfrost supports Mali-T860.** `arm,mali-t860` is in the OF match table with `default_data` ([ML] `drivers/gpu/drm/panfrost/panfrost_drv.c` L1171). GPU model 0x860 is listed ([ML] `panfrost_gpu.c` L219), and the T860 features and errata tables exist (`panfrost_features.h` L42, `panfrost_issues.h` L231). RK3399 uses it as `compatible = "rockchip,rk3399-mali", "arm,mali-t860"` ([ML] `arch/arm64/boot/dts/rockchip/rk3399-base.dtsi` L2180-L2192).
- **Binding** ([ML] `Documentation/devicetree/bindings/gpu/arm,mali-midgard.yaml`): T860 requires a vendor compatible from an enum (today only `rockchip,rk3399-mali`, L52-L55). Clock names are `core` and optional `bus` (max 2 clocks), plus `mali-supply`, **one** `power-domains` entry, `operating-points-v2`, `#cooling-cells`, and `dynamic-power-coefficient` (L61-L117). So a `mediatek,mt6755-mali` entry must be added to the T860 list.
- **Driver side:** with `default_data`, Panfrost takes the first clock as the core clock, an optional `bus` clock, the `mali` supply, and one optional power domain ([ML] `panfrost_device.c` L43-L73, L157-L175; `panfrost_drv.c` L1075-L1080). One domain (MFG, nested under MFG_ASYNC) is enough here, so **no new `panfrost_compatible` data is needed**; the fallback `arm,mali-t860` matches.
- **MediaTek pattern:** `mediatek,mt8183-mali` (Bifrost G72) shows the MediaTek wiring. The GPU node points at `<&mfgcfg CLK_MFG_BG3D>` and the MFG power domains, and the power-controller node nests `mfg_async > mfg > mfg_core*`, with `domain-supply` on `mfg_async` (SRAM) and `mfg` (VGPU) ([ML] `arch/arm64/boot/dts/mediatek/mt8183.dtsi` L873-L901, L1664-L1682; `mt8183-kukui.dtsi` L818-L824). MT8183 needs per-core domains and therefore its own `panfrost_compatible`; MT6755 does not.
- **Reusable mainline code:**
  - `mtk-pm-domains.c`: driver logic as it is; only an `mt6755-pm-domains.h` table and a compatible are new.
  - `clk-mt6735-mfgcfg.c`: an MFGCFG with the same layout (CG `0x0/0x4/0x8`, `BG3D` bit 0, parent `mfg_sel`, `MFG_RESET` at `0xc`), [ML] `drivers/clk/mediatek/clk-mt6735-mfgcfg.c` L14-L41. **(inferred)** The MT6755 `MFG_RESET` offset is the same; no MT6755 source confirms it.
  - `clk-mt8183.c`: the MFG mux notifier (L836-L855).
  - **Not reusable:** the MT6735 topckgen/apmixedsys drivers. In them `mfg_sel` is at `CLK_CFG_1` bits [19:16] and MMPLL at `0x230` ([ML] `clk-mt6735-topckgen.c` L341, `clk-mt6735-apmixedsys.c` L24-L26). MT6755 has bits [25:24] and `0x240`.

## 6. What our tree has, and what is missing

`grep -ril 'mt6755\|mt6750'` over `drivers/soc/mediatek`, `drivers/clk/mediatek`, `drivers/pmdomain` finds only `drivers/soc/mediatek/mt6755-bringup.c` (fixed clock pokes, pads, SPM CPU power-on) and `drivers/soc/mediatek/mt6755-pmic.c` (MT6353/MT6351 PWRAP helpers, charger, RTC). There is **no** MT6755 clock driver, power-domain driver, VGPU regulator, or DT node for any of them. `arch/arm64/boot/dts/mediatek/mt6755.dtsi` has only CPUs, timer, sysirq, GIC and two UARTs.

### Missing pieces, in bring-up order

1. **SPM project code.** Mainline `mtk-pm-domains` never writes `POWERON_CONFIG_EN` (no hit for `0xb16` under `drivers/pmdomain/mediatek`). Our `mt6755-bringup.c` writes `(0xb16 << 16) | 1` before CPU power-on (L304, L361). **(inferred)** Check that this has already happened when the power domains probe (or do it once in an early initcall), or SPM `*_PWR_CON` writes are ignored.
2. **Power domains:** `include/dt-bindings/power/mediatek,mt6755-power-controller.h`, `drivers/pmdomain/mediatek/mt6755-pm-domains.h` (at least `MFG_ASYNC`, `MFG`; better also `DIS`), a `mediatek,mt6755-power-controller` entry in `mtk-pm-domains.c` and `Documentation/devicetree/bindings/power/mediatek,power-controller.yaml`. Suggested table **(inferred, from §2)**:
   ```c
   [MT6755_POWER_DOMAIN_MFG_ASYNC] = {
   	.name = "mfg_async", .sta_mask = BIT(23), .ctl_offs = 0x334,
   	.pwr_sta_offs = 0x180, .pwr_sta2nd_offs = 0x184,
   	.caps = MTK_SCPD_KEEP_DEFAULT_OFF,
   },
   [MT6755_POWER_DOMAIN_MFG] = {
   	.name = "mfg", .sta_mask = BIT(4), .ctl_offs = 0x338,
   	.pwr_sta_offs = 0x180, .pwr_sta2nd_offs = 0x184,
   	.sram_pdn_bits = BIT(8), .sram_pdn_ack_bits = BIT(16),
   	.bp_cfg = { BUS_PROT_INFRA_UPDATE_TOPAXI(BIT(21)) },
   	.caps = MTK_SCPD_DOMAIN_SUPPLY | MTK_SCPD_KEEP_DEFAULT_OFF,
   },
   [MT6755_POWER_DOMAIN_DIS] = {
   	.name = "dis", .sta_mask = BIT(3), .ctl_offs = 0x30c,
   	.pwr_sta_offs = 0x180, .pwr_sta2nd_offs = 0x184,
   	.sram_pdn_bits = BIT(8), .sram_pdn_ack_bits = BIT(12),
   	.bp_cfg = { BUS_PROT_INFRA_UPDATE_TOPAXI(BIT(1)) },
   },
   ```
   While lk's framebuffer is in use, `dis` must not be turned off. **(inferred)** Leave it out at first, or mark it always-on.
3. **Clocks (minimum):** an MFGCFG gate driver (copy of `clk-mt6735-mfgcfg.c` with a `mediatek,mt6755-mfgcfg` compatible). For a first test its parent can be a `fixed-clock` "mfg_sel" at 520 MHz, because the preloader leaves `mfg_sel` = MMPLL/4 = 520 MHz running (§3). No DVFS then.
4. **Clocks (full):** an `apmixedsys` driver with MMPLL (`CON0 0x240`, `PWR_CON0 0x24c`, `CON1 0x244`: PCW bits [20:0] with 14 fraction bits, post-divider [26:24], change strobe bit 31). A `topckgen` driver with at least `mfg_sel` (`CLK_CFG_1` `0x50/0x54/0x58`, shift 24, width 2, gate 31, update `0x004` bit 7) and the MFG mux notifier. Plus the parents `univpll_d3`, `syspll_d3`. This is also the base for display, MSDC and USB clocks, which `mt6755-bringup.c` currently pokes by hand.
5. **MFGCFG `0x1c = 0x7` after every MFG power-up** (§3). **(inferred)** The cleanest place is the `enable` op of the `BG3D` gate in the MFGCFG clock driver: Panfrost enables the core clock in runtime resume, after genpd has powered MFG. This needs an MFGCFG driver with custom gate ops, as `clk-mt8173-mfgtop.c` does for its own MFG quirks.
6. **VGPU regulator:** MT6351 `VGPU` (PMIC `0x0618` bit 0 enable, `0x061E` [6:0] VOSEL, 600 mV + 6.25 mV/step, 0.6–1.39375 V) as a regulator on top of `mt6755_pmic_read/write()`. Mainline has no MT6351 regulator driver (only `mtk-pmic-wrap.c` and a sound binding mention it). Until it exists, leave VGPU at the boot value (1.0 V), omit `mali-supply` and `domain-supply`, and run at a fixed 520 MHz. **(inferred)** Before relying on this, check on the device that VGPU is enabled and at `0x40` through `/sys/kernel/mt6755_pmic/reg` (registers `0x618`, `0x61e`).
7. **Binding:** add `mediatek,mt6755-mali` to the T860 enum in `arm,mali-midgard.yaml`; add MT6755 compatibles to the power-controller, MFGCFG and (later) topckgen/apmixedsys clock bindings.
8. **DT nodes:** `infracfg` syscon, SPM syscon with the power controller, MFGCFG, GPU, OPP table (below).

### Proposed DT fragment

The binding constants below **do not exist yet**; they are the IDs we would create in items 2–4. Interrupts and addresses are from §1, domains from §2, clocks from §3, OPPs from §4.

```dts
/* mt6755.dtsi */
#include <dt-bindings/power/mediatek,mt6755-power-controller.h>	/* new */
#include <dt-bindings/clock/mediatek,mt6755-clk.h>		/* new */

/ {
	soc {
		infracfg: syscon@10001000 {
			compatible = "mediatek,mt6755-infracfg", "syscon";
			reg = <0 0x10001000 0 0x1000>;
		};

		scpsys: syscon@10006000 {
			compatible = "mediatek,mt6755-scpsys", "syscon", "simple-mfd";
			reg = <0 0x10006000 0 0x1000>;

			spm: power-controller {
				compatible = "mediatek,mt6755-power-controller";
				#address-cells = <1>;
				#size-cells = <0>;
				#power-domain-cells = <1>;

				mfg_async: power-domain@MT6755_POWER_DOMAIN_MFG_ASYNC {
					reg = <MT6755_POWER_DOMAIN_MFG_ASYNC>;
					#address-cells = <1>;
					#size-cells = <0>;
					#power-domain-cells = <1>;

					mfg: power-domain@MT6755_POWER_DOMAIN_MFG {
						reg = <MT6755_POWER_DOMAIN_MFG>;
						/* SRAM PDN handshake needs the MFG core clock */
						clocks = <&topckgen CLK_TOP_MFG_SEL>;
						clock-names = "mfg";
						mediatek,infracfg = <&infracfg>;
						#power-domain-cells = <0>;
					};
				};
			};
		};

		mfgcfg: clock-controller@13000000 {
			compatible = "mediatek,mt6755-mfgcfg";
			reg = <0 0x13000000 0 0x1000>;
			power-domains = <&spm MT6755_POWER_DOMAIN_MFG>;
			#clock-cells = <1>;
			#reset-cells = <1>;
		};

		gpu: gpu@13040000 {
			compatible = "mediatek,mt6755-mali", "arm,mali-t860";
			reg = <0 0x13040000 0 0x4000>;
			interrupts = <GIC_SPI 218 IRQ_TYPE_LEVEL_LOW>,
				     <GIC_SPI 217 IRQ_TYPE_LEVEL_LOW>,
				     <GIC_SPI 216 IRQ_TYPE_LEVEL_LOW>;
			interrupt-names = "job", "mmu", "gpu";
			clocks = <&mfgcfg CLK_MFG_BG3D>;
			clock-names = "core";
			power-domains = <&spm MT6755_POWER_DOMAIN_MFG>;
			operating-points-v2 = <&gpu_opp_table>;
			#cooling-cells = <2>;
			dynamic-power-coefficient = <1408>;	/* inferred, §4 */
			status = "disabled";
		};

		gpu_opp_table: opp-table-gpu {
			compatible = "operating-points-v2";

			opp-351000000 {
				opp-hz = /bits/ 64 <351000000>;
				opp-microvolt = <931250>;
			};
			opp-390000000 {
				opp-hz = /bits/ 64 <390000000>;
				opp-microvolt = <1000000>;
			};
			opp-429000000 {
				opp-hz = /bits/ 64 <429000000>;
				opp-microvolt = <1000000>;
			};
			opp-468000000 {
				opp-hz = /bits/ 64 <468000000>;
				opp-microvolt = <1000000>;
			};
			opp-520000000 {
				opp-hz = /bits/ 64 <520000000>;
				opp-microvolt = <1000000>;
			};
			/* 598/650/728 MHz at 1125000 uV: stock-enabled on this unit, add after testing */
		};
	};
};

/* mt6750-p25sv1-tablet.dts, once the MT6351 VGPU regulator exists */
&mfg {
	domain-supply = <&mt6351_vgpu_reg>;
};

&gpu {
	mali-supply = <&mt6351_vgpu_reg>;
	status = "okay";
};
```

**(inferred)** For the first bring-up (items 1–3 and 5 only, with no DVFS and no regulator): drop `operating-points-v2`, `mali-supply`, `domain-supply` and the `clocks` of `mfg`, and give `mfgcfg` a 520 MHz `fixed-clock` parent. Without an OPP table Panfrost runs without devfreq, at the boot clock.
