# MT6755/MT6750 display pipeline (DISP, DSI, MIPI TX) and the ER88577 panel

This page collects what a mainline DRM/KMS driver needs to drive the P25sv1 display: the 800×1280 BOE 10.1" IPS panel with an ER88577 controller, on DSI0 with 4 lanes in video mode. Today Linux only scans out lk's framebuffer at `0x7f1d0000` through `simple-framebuffer` (`dts/mt6750-p25sv1-tablet.dts` L59-L66), and `mt6755-bringup.c` turns off lk's overlay layer (`linux/drivers/soc/mediatek/mt6755-bringup.c` L96-L158).

The page covers the stock DDP path and the routing registers lk leaves behind, then maps each block to the nearest SoC data in mainline `mediatek-drm` (our tree `linux/`, v7.3.1). It also covers clocks, the power domain, SMI and M4U, and the panel (timings, command table, GPIOs, LCD bias). It ends with a two-phase bring-up plan.

Unless a row says otherwise, every value here was read in a vendor source file, in a mainline file, in a disassembly of our own `lk.bin` or stock kernel `Image`, or on the device. Rows marked **(inferred)** are my own derivations, not values read from a source.

## Sources

| Short form | What | Pinned location |
| --- | --- | --- |
| **[S]** | Stock DT, decompiled from the device's boot image | `work/stock.dts` |
| **[L]** | Live DT of the running stock Android (`/proc/device-tree`) | `work/live.dts`, `work/livedt/` |
| **[K]** | Stock kernel boot log | `hwinfo/dmesg-boot.txt` |
| **[LKB]** | Our lk image (partition dump). File offset `0x200` = load address `0x46000000`, Thumb-2 code; disassembled with capstone | `backup/lk.bin` |
| **[KI]** | Stock kernel image (Linux 3.18, arm64). VA = `0xffffffc000080000` + file offset | `work/stock-Image` |
| **[D]** | DOOGEE MT6755 kernel, Linux 3.18.35 | `https://github.com/SnowCat6/DOOGEE-kernel-3.18/blob/d58aaff41f5839311e2f2acfafe35365e6e1a72e/<path>` |
| **[M]** | Meizu m681 (M3 Note, MT6755) kernel, Linux 3.10.72 | `https://github.com/meizuosc/m681/blob/30175c6210b12814a84d789b6ce0b996031604aa/<path>` |
| **[LK]** | MT6755 lk source (same author as the preloader used in `mt6755-gpu.md`) | `https://github.com/svoboda18/lk/blob/37ec8bcbc4361c0e267617f517d154656804c17a/platform/mt6755/<file>` |
| **[ML]** | Mainline Linux. Line numbers are from our tree (`linux/`, v7.3.1) | `linux/<path>` |

Vendor files used:

| Short form | Path |
| --- | --- |
| `D:path.c` | `drivers/misc/mediatek/video/mt6755/ddp_path.c` |
| `D:reg.h` | `drivers/misc/mediatek/video/mt6755/ddp_reg.h` |
| `D:dsi.c` | `drivers/misc/mediatek/video/mt6755/ddp_dsi.c` |
| `D:rdma.c` | `drivers/misc/mediatek/video/mt6755/ddp_rdma.c` |
| `D:gamma.c` | `drivers/misc/mediatek/video/common/corr10/ddp_gamma.c` (GAMMA and CCORR) |
| `D:clk.c` | `drivers/clk/mediatek/clk-mt6755.c` |
| `D:lcm_drv.h` | `drivers/misc/mediatek/lcm/inc/lcm_drv.h` |
| `D:m4u_reg.h`, `D:m4u_port.h` | `drivers/misc/mediatek/m4u/mt6755/` |
| `M:path.c`, `M:reg.h` | `drivers/misc/mediatek/video/mt6755/dispsys/ddp_path.c`, `ddp_reg.h` |
| `M:clk.c` | `drivers/clk/mediatek/clk-mt6755.c` |
| `LK:path.c`, `LK:reg.h`, `LK:dsi.c`, `LK:info.c`, `LK:ovl.c`, `LK:rdma.c`, `LK:disp.c` | `ddp_path.c`, `include/platform/ddp_reg.h`, `ddp_dsi.c`, `ddp_info.c`, `ddp_ovl.c`, `ddp_rdma.c`, `mt_disp_drv.c` |
| `GPU` | our own `docs/chips/mt6755-gpu.md` (SPM, DIS power domain) |

[D] and [M] agree on every DDP value checked below: the path table, the mutex bits, the register offsets, and the MMSYS clock gates. [LK] is the source of what lk itself programs. It differs from the kernel in the primary path (no UFOE, see §1) and in one clock header (see §3).

## 0. Device facts

| Item | Value | Source |
| --- | --- | --- |
| Panel driver name (lk and stock kernel) | `er88577_h3_800x1280_dsi4l_vdo_boe_ips_10p1_rj` | [L] L67 `atag,videolfb` (hex-encoded name in the tag body); [LKB] string at file `0x5c4cc`; [KI] string at file `0xd097f8`; `docs/hardware.md` L32 (`/sys/kernel/debug/mtkfb`) |
| `atag,videolfb-lcmname` | `nt35695_fhd_dsi_cmd_truly_nt50358_drv`: a placeholder, **not** this panel | [L] L59 |
| Framebuffer | `0x7f1d0000`, `0xdb0000` bytes (mblock-7) | [K] L5; [L] L67 tag body (`fb_base` `0x7f1d0000`, `vram` `0xdb0000`) |
| lk's own refresh estimate | 57.15 fps (`fps` = 5715 in the `atag,videolfb` body) | [L] L67, decoded little-endian |
| `atag,videolfb-fps` | `0x1770` = 6000 (60.00 Hz nominal) | [L] L68 |
| lk's layers | `FB_LAYER` = framebuffer (`eRGBA8888` or `eBGRA8888`); `BOOT_MENU_LAYER` = second buffer right after it | `LK:disp.c` L248-L270; our `mt6755-bringup.c` L96-L102 (layers 0 and 3 observed on device) |
| Stock M4U | `4G DRAM Mode is: 0`, IRQ 179 | [K] L240-L242 |

## 1. The DDP path and the routing registers

### 1.1 Blocks, addresses and interrupts

All from [L] (live DT of stock Android). Interrupt cells are `<GIC_SPI n IRQ_TYPE_LEVEL_LOW>`: `0x08` in [L] is level-low, as in the vendor dtsi.

| Block | Base | SPI | [L] line |
| --- | --- | --- | --- |
| MMSYS_CONFIG | `0x14000000` | 196 | L3293-L3300 (`"mediatek,mt6755-mmsys"`, `#clock-cells = 1`) |
| MDP_RDMA, RSZ, WROT, TDSHP, MDP_COLOR | `0x14001000`-`0x14007000` | | L1432, L1453, L3612, L3580, L4021 |
| OVL0 | `0x14008000` | 184 | L3015-L3019 |
| OVL1 | `0x14009000` | 185 | L1467-L1471 |
| RDMA0 | `0x1400a000` | 186 | L3312-L3316 |
| RDMA1 | `0x1400b000` | 187 | L4204 |
| WDMA0 | `0x1400c000` | 188 | L1461-L1465 |
| COLOR0 | `0x1400d000` | 189 | L3588-L3592 |
| CCORR0 | `0x1400e000` | 190 | L3668-L3672 |
| AAL0 | `0x1400f000` | 191 | L1740-L1744 |
| GAMMA0 | `0x14010000` | 192 | L2956-L2960 |
| DITHER0 | `0x14011000` | 193 | L2975-L2979 |
| DSI0 | `0x14012000` | 194 | L1847-L1851 |
| DPI0 | `0x14013000` | 195 | L4152 |
| MUTEX | `0x14014000` | 177 | L3934 |
| SMI_LARB0 | `0x14015000` | 201 | L4046 |
| SMI_COMMON | `0x14016000` | | L4215-L4220 |
| WDMA1 | `0x14017000` | 197 | L1803; `dispsys` L1675-L1682 |
| OVL0_2L | `0x14018000` | 199 | L4142 |
| OVL1_2L | `0x14019000` | 200 | L2937-L2941 |
| UFOE | **no register block**: only an MMSYS mux point | | `LK:reg.h` L1020 and `D:reg.h` L1007 (`DDP_REG_BASE_DISP_UFOE 0`) |
| MIPI_TX0 (DSI D-PHY) | `0x10215000` | | L3327-L3330 |
| DISP_PWM0 | `0x1100e000` | | L1704 |
| M4U | `0x10205000` | 147 | L4309-L4316 |

### 1.2 Primary path

| Who | Module list | Source |
| --- | --- | --- |
| **lk** (what is running when Linux starts) | **OVL0 → COLOR0 → CCORR → AAL → GAMMA → DITHER → RDMA0 → (PWM0) → DSI0** | `LK:path.c` L75 (`/*PRIMARY_DISP*/`) |
| Stock kernel (Android) | OVL0_2L, OVL0, OVL1_2L, OVL0_VIRTUAL → COLOR0 → CCORR → AAL → GAMMA → DITHER → RDMA0 → **UFOE** → (PWM0) → DSI0 | `D:path.c` L71-L77; `M:path.c` L56-L62 |

lk does not route through UFOE: RDMA0's output selector goes straight to DSI0. The kernel puts UFOE (bypassed, `ufoe_enable` not set) between RDMA0 and DSI0, and adds the two 2-layer OVLs as a cascade in front of OVL0. PWM0 has no data path (`module_can_connect` = 0, `LK:path.c` L172-L185). It sits in the list only so that it joins the mutex.

The lk path is exactly the topology of mainline's MT8167 main path (`[ML] drivers/gpu/drm/mediatek/mtk_drm_drv.c` L114-L123).

### 1.3 MMSYS routing registers (base `0x14000000`)

Offsets from `D:reg.h` L1343-L1362, identical in `M:reg.h` (L1327, L1340, L1342) and `LK:reg.h` (L1273-L1292). Input-to-index maps from `LK:path.c` L91-L131 (same in `D:path.c` L143-L184, `M:path.c` L128-L169).

| Offset | Register | Meaning of the value | Value lk leaves **(inferred: from the lk tables and `ddp_connect_path_l`, `LK:path.c` L316-L405; not yet read back on the device)** |
| --- | --- | --- | --- |
| `0x030` | `DISP_OVL0_MOUT_EN` | bit 0 → COLOR0, bit 1 → WDMA0 | `0x1` |
| `0x034` | `DISP_OVL1_MOUT_EN` | bit 0 → RDMA1, bit 1 → WDMA1, bit 2 → OVL0 | not written |
| `0x038` | `DISP_DITHER_MOUT_EN` | bit 0 → RDMA0, bit 1 → UFOE, bit 2 → WDMA0 | `0x1` |
| `0x03c` | `DISP_UFOE_MOUT_EN` | bit 0 → DSI0, bit 1 → DPI0, bit 2 → WDMA0 | not written |
| `0x058` | `DISP_COLOR0_SEL_IN` | 0 = RDMA0, 1 = OVL0 | `1` |
| `0x05c` | `DISP_WDMA0_SEL_IN` | 0 = OVL0, 1 = DITHER, 2 = UFOE, 3 = OVL1 | not written |
| `0x060` | `DISP_UFOE_SEL_IN` | 0 = RDMA0, 1 = DITHER | not written |
| `0x064` | `DSI0_SEL_IN` | 0 = UFOE, 1 = RDMA0, 2 = RDMA1 | `1` |
| `0x068` | `DPI0_SEL_IN` | 0 = UFOE, 1 = RDMA0, 2 = RDMA1 | not written |
| `0x06c` | `DISP_RDMA0_SOUT_SEL_IN` | 0 = UFOE, 1 = COLOR0, 2 = DSI0, 3 = DPI0 | `2` |
| `0x070` | `DISP_RDMA1_SOUT_SEL_IN` | 0 = DSI0, 1 = DPI0 | not written |
| `0x074` | `DISP_OVL0_SOUT_SEL_IN` | 0 = to OVL0_SEL (normal), 1 = to OVL1_2L (cascade) | `0` |
| `0x078` | `DISP_OVL0_SEL_IN` | 0 = OVL0, 1 = OVL1, 2 = OVL1_2L | not written, so reset value **(inferred: 0)** |
| `0x07c` | `DISP_OVL1_SOUT_SEL_IN` | 0 = OVL1, 1 = OVL0 path | not written |
| `0x100`-`0x118` | `MMSYS_CG_CON0/SET0/CLR0`, `CG_CON1/SET1/CLR1` | clock gates, see §3 | |
| `0x140`, `0x144` | `MMSYS_SW0_RST_B`, `SW1_RST_B` | soft resets | |
| `0x150` | `MMSYS_LCM_RST_B` | bit 0 drives the LCM_RST pad (GPIO158 in mode 1) | `1` (panel out of reset) |

The stock kernel's path (through UFOE) would instead be `DITHER_MOUT_EN` = `0x1`, `RDMA0_SOUT_SEL_IN` = 0, `UFOE_SEL_IN` = 0, `UFOE_MOUT_EN` = `0x1`, `DSI0_SEL_IN` = 0 **(inferred, from the same tables)**.

The routing between COLOR0, CCORR, AAL, GAMMA and DITHER has no mux register (no `mout`/`sel` entry exists for these modules in any of the three tables), so it is hard-wired **(inferred)**.

### 1.4 MUTEX (base `0x14014000`)

| Item | Value | Source |
| --- | --- | --- |
| Per-mutex registers | `EN` `0x20 + 0x20·n`, `RST` `0x28 + 0x20·n`, `MOD` `0x2c + 0x20·n`, `SOF` `0x30 + 0x20·n`, six mutexes | `D:reg.h` L1818-L1849; `LK:reg.h` L1786-L1815 |
| `INTEN` / `INTSTA` | `0x000` / `0x004`; bit n = mutex n SOF, bit n+10 = EOF (`DISP_MUTEX_TOTAL` = 10) | `D:reg.h` L1818-L1819; `D:path.c` L1037-L1047 |
| `SOF` fields | SOF source [2:0], SOF timing [4:3], SOF wait [5], **EOF source [8:6]**, EOF timing [10:9], EOF wait [11] | `D:reg.h` L1850-L1855 |
| SOF/EOF source values | 0 = single (command mode / memory out), 1 = DSI0, 2 = DPI0 | `D:reg.h` L1857-L1862 |
| Video mode | SOF = EOF = DSI0: lk writes `mode << 6 \| mode` = **`0x41`** | `LK:path.c` L566-L617; `D:path.c` L668-L703 |
| Module bits | OVL0 **7**, OVL1 **8**, RDMA0 **9**, RDMA1 **10**, WDMA0 **11**, COLOR0 **12**, CCORR **13**, AAL **14**, GAMMA **15**, DITHER **16**, WDMA1 **17**, PWM0 **18**, OVL0_2L **19**, OVL1_2L **20**; UFOE and DSI0 have no bit | `LK:path.c` L135-L160; `D:path.c` L216-L250; `M:path.c` L201-L217 |
| lk's primary mutex | mutex **0** **(inferred: first free mutex, `acquire_mutex`, `LK` `ddp_manager.c` L212-L230)**: `EN` = 1, `MOD` = `0x0005f280` (bits 7, 9, 12-16, 18), `SOF` = `0x41` **(inferred)** | |

## 2. Mainline `mediatek-drm`: closest SoC data per block

### 2.1 Summary

| Block | Closest mainline data | Fits as is? | Differences |
| --- | --- | --- | --- |
| **mmsys** (routing, main path) | **MT8167** (`mt8167-mmsys.h`, `mt8167_mmsys_driver_data`) | No: needs a new `mediatek,mt6755-mmsys` | Same offsets and the same values for all five MT8167 routes. MT6755 also has `OVL0_SOUT_SEL_IN` `0x074` and `OVL0_SEL_IN` `0x078` (both 0). The clock driver name differs (`clk-mt6755-mm`). |
| **mutex** | Register layout of **MT8173/MT2701**; SOF/EOF encoding of **MT8183** | No: new module-bit table | Bits differ from every mainline SoC (MT8167 is off by one). No mutex clock gate. |
| **OVL** (0, 1) | **MT8173** (`mt8173_ovl_driver_data`) | Yes | Address register `0xf40`, 8-bit GMC fields, 4 layers, RGB565 = 0. |
| OVL_2L (0, 1) | MT8183 `ovl-2l` | Not needed at first | Different mutex and routing semantics (cascade). Leave unused. |
| **RDMA0** | **MT8173** (`fifo_size = SZ_8K`) | Yes | RDMA1 has a 4 KiB pseudo FIFO **(inferred, from `D:rdma.c`)**. |
| **COLOR0** | **MT8173** (`color_offset = 0x0c00`) | Yes | Not MT8167 (`0x0400`). |
| **CCORR0** | **MT8183** (`matrix_bits = 10`) | Yes | |
| **AAL0** | **MT8183** (no driver data, no gamma in AAL) | Yes **(inferred)** | Mainline also writes `DISP_AAL_OUTPUT_SIZE` `0x4d8`. The vendor map has no register there (`D:reg.h` L1200-L1223). Probably harmless; check it. |
| **GAMMA0** | Neither MT8173 nor MT8183 exactly | New data | 512-entry, 10-bit, **absolute** LUT at `0x700` (not MT8183's `lut_diff`), and no dither inside GAMMA (MT6755 has a separate DITHER block, unlike MT8173's `has_dither`). |
| **DITHER0** | **MT8183** dither (generic `ddp_dither`) | Yes | |
| **UFOE** | MT8173 `disp-ufoe` | Leave out | No register block on MT6755, only an MMSYS mux. Route RDMA0 → DSI0 directly, as lk does. |
| **DSI0** | **MT8173** (`mt8173_dsi_driver_data`) | Yes | No `SIZE_CON` at `0x38`, no shadow control, CMDQ at `0x200`, VM CMD at `0x130`. |
| **MIPI TX** | **MT8173-style PHY** (`phy-mtk-mipi-dsi-mt8173.c`, `mt8173_mipitx_data`) | Yes, with two notes | Same offsets and fields at `0x10215000`. Notes: lk programs the lane impedance (RT) codes from an efuse at `0x10206190`, and lk has spread spectrum on by default. Not the MT8183 style. |
| SMI larb0 | MT8167 generation (`SMI_LARB_MMU_EN` at `0xfc0`) | Only with an IOMMU | See §3.4. |

### 2.2 mmsys routing (`[ML] drivers/soc/mediatek/mt8167-mmsys.h` L6-L38, `mtk-mmsys.c` L56-L60)

MT8167 defines `OVL0_MOUT_EN` `0x030`, `DITHER_MOUT_EN` `0x038`, `COLOR0_SEL_IN` `0x058`, `DSI0_SEL_IN` `0x064` and `RDMA0_SOUT_SEL_IN` `0x06c`, with `DITHER_MOUT_EN_RDMA0` = 1, `RDMA0_SOUT_DSI0` = 2, `DSI0_SEL_IN_RDMA0` = 1. It reuses the generic `OVL0_MOUT_EN_COLOR0` and `COLOR0_SEL_IN_OVL0` (both 1). All of these equal the MT6755 values in §1.3. Proposed `mt6755-mmsys.h` **(inferred)**:

```c
#define MT6755_DISP_REG_CONFIG_DISP_OVL0_MOUT_EN	0x030
#define MT6755_DISP_REG_CONFIG_DISP_DITHER_MOUT_EN	0x038
#define MT6755_DISP_REG_CONFIG_DISP_COLOR0_SEL_IN	0x058
#define MT6755_DISP_REG_CONFIG_DSI0_SEL_IN		0x064
#define MT6755_DISP_REG_CONFIG_DISP_RDMA0_SOUT_SEL_IN	0x06c
#define MT6755_DISP_REG_CONFIG_DISP_OVL0_SOUT_SEL_IN	0x074
#define MT6755_DISP_REG_CONFIG_DISP_OVL0_SEL_IN		0x078

static const struct mtk_mmsys_routes mt6755_mmsys_routing_table[] = {
	/* OVL0 -> (sout 0) -> OVL0_SEL (0) -> OVL0_MOUT bit 0 -> COLOR0_SEL (1) */
	MMSYS_ROUTE(OVL, 0, COLOR, 0, MT6755_DISP_REG_CONFIG_DISP_OVL0_SOUT_SEL_IN, 0x1, 0x0),
	MMSYS_ROUTE(OVL, 0, COLOR, 0, MT6755_DISP_REG_CONFIG_DISP_OVL0_SEL_IN, 0x3, 0x0),
	MMSYS_ROUTE(OVL, 0, COLOR, 0, MT6755_DISP_REG_CONFIG_DISP_OVL0_MOUT_EN,
		    OVL0_MOUT_EN_COLOR0, OVL0_MOUT_EN_COLOR0),
	MMSYS_ROUTE(OVL, 0, COLOR, 0, MT6755_DISP_REG_CONFIG_DISP_COLOR0_SEL_IN,
		    COLOR0_SEL_IN_OVL0, COLOR0_SEL_IN_OVL0),
	/* DITHER0 -> RDMA0 */
	MMSYS_ROUTE(DITHER, 0, RDMA, 0, MT6755_DISP_REG_CONFIG_DISP_DITHER_MOUT_EN, 0x7, 0x1),
	/* RDMA0 -> DSI0, bypassing UFOE as lk does */
	MMSYS_ROUTE(RDMA, 0, DSI, 0, MT6755_DISP_REG_CONFIG_DISP_RDMA0_SOUT_SEL_IN, 0x3, 0x2),
	MMSYS_ROUTE(RDMA, 0, DSI, 0, MT6755_DISP_REG_CONFIG_DSI0_SEL_IN, 0x3, 0x1),
};
```

`mtk_mmsys_driver_data` for `mediatek,mt6755-mmsys`: `.clk_driver = "clk-mt6755-mm"`, routes above. Optionally add `.sw0_rst_offset = 0x140` and `.num_resets = 64`: same offset as `MT8183_MMSYS_SW0_RST_B` used by MT8173 (`mtk-mmsys.c` L62-L68) **(inferred: the bit assignment of `SW0/1_RST_B` is not checked)**.

DRM side (`mtk_drm_drv.c`): `mt6755_mmsys_driver_data = { .main_path = mt8167_mtk_ddp_main (or a copy), .main_len = 8, .mmsys_dev_num = 1 }` plus a `{ .compatible = "mediatek,mt6755-mmsys", ... }` entry in the table at L335-L361. Leave `shadow_register` false, like MT8167 and MT8173: writes then happen in the vblank IRQ (`mtk_crtc.c` L646-L658).

### 2.3 Mutex (`[ML] drivers/soc/mediatek/mtk-mutex.c`)

- Register offsets: `MT2701_MUTEX0_MOD0` `0x2c` and `MT2701_MUTEX0_SOF0` `0x30` (L18-L19) match MT6755 (§1.4). `MT8183_MUTEX0_MOD0`/`SOF0` are swapped (`0x30`/`0x2c`) and do **not** match.
- SOF encoding: `mt8183_mutex_sof` (L689-L693) gives DSI0 = `1 | 1 << 6` = `0x41`, the value lk writes. MT8173 (`mt2712_mutex_sof`) has no EOF field.
- Module bits: none of the existing tables fit. MT8167 (L69-L80) is one lower everywhere (`OVL0` 6 vs 7, …, `DITHER` 15 vs 16).
- No clock: MT6755 has no mutex gate in its MMSYS clock list (`D:clk.c` L1486-L1520), so `.no_clk = true`, as on MT8167 (L757-L764).

```c
#define MT6755_MUTEX_MOD_DISP_OVL0	7
#define MT6755_MUTEX_MOD_DISP_OVL1	8
#define MT6755_MUTEX_MOD_DISP_RDMA0	9
#define MT6755_MUTEX_MOD_DISP_RDMA1	10
#define MT6755_MUTEX_MOD_DISP_WDMA0	11
#define MT6755_MUTEX_MOD_DISP_COLOR0	12
#define MT6755_MUTEX_MOD_DISP_CCORR0	13
#define MT6755_MUTEX_MOD_DISP_AAL0	14
#define MT6755_MUTEX_MOD_DISP_GAMMA0	15
#define MT6755_MUTEX_MOD_DISP_DITHER0	16
#define MT6755_MUTEX_MOD_DISP_WDMA1	17
#define MT6755_MUTEX_MOD_DISP_PWM0	18
#define MT6755_MUTEX_MOD_DISP_OVL0_2L	19
#define MT6755_MUTEX_MOD_DISP_OVL1_2L	20

static const struct mtk_mutex_data mt6755_mutex_driver_data = {
	.mutex_mod = mt6755_mutex_mod,		/* DDP_COMPONENT_* -> bits above */
	.mutex_sof = mt8183_mutex_sof,		/* SOF | EOF << 6 */
	.mutex_mod_reg = MT2701_MUTEX0_MOD0,	/* 0x2c */
	.mutex_mod1_reg = MT2701_MUTEX0_MOD1,	/* unused: all bits < 32 */
	.mutex_sof_reg = MT2701_MUTEX0_SOF0,	/* 0x30 */
	.no_clk = true,
};
```

### 2.4 OVL (`[ML] mtk_disp_ovl.c`)

| Item | MT6755 | Mainline MT8173 data (L684-L691) |
| --- | --- | --- |
| Global registers | `INTEN` `0x004`, `INTSTA` `0x008`, `EN` `0x00c`, `RST` `0x014`, `ROI_SIZE` `0x020`, `DATAPATH_CON` `0x024`, `ROI_BGCLR` `0x028`, `SRC_CON` `0x02c` (`D:reg.h` L1966-L1975) | same (L23-L34) |
| Per layer (stride `0x20`) | `CON` `0x030`, `SRCKEY` `0x034`, `SRC_SIZE` `0x038`, `OFFSET` `0x03c`, `PITCH` `0x044`, **`ADDR` `0xf40`** (L1 `0xf60`, L2 `0xf80`, L3 `0xfa0`) (`D:reg.h` L1976-L2007) | `DISP_REG_OVL_ADDR_MT8173` `0x0f40` |
| Layer RDMA | `RDMAn_CTRL` `0x0c0`, `RDMAn_MEM_GMC_SETTING` `0x0c8`: ultra [7:0], pre-ultra [15:8] (8-bit fields), `FIFO_CTRL` `0x0d0` (`D:reg.h` L2008-L2019) | `gmc_bits = 8` |
| `L_CON` | alpha [7:0], alpha enable [8], CFMT [15:12], MTX [19:16], byte swap [24], RGB swap [25], source [29:28] (`LK:reg.h` L2103-L2112) | same (`OVL_CON_*`, L59-L86) |
| Format codes | 0 = RGB565 (BGR565 with swap), 1 = RGB888, 2 = RGBA8888, 3 = ARGB8888, 4/5 = UYVY/YUYV (`LK:ovl.c` L50-L63) | `fmt_rgb565_is_0 = true` |
| Layers | 4 (`layer <= 3`, `LK:ovl.c` L342-L344) | `layer_nr = 4` |
| Vblank | `INTEN` bit 1 (frame complete) | `OVL_FME_CPL_INT`, used as the CRTC vblank (L170-L209) |

**MT8173 OVL data fits unchanged.**

### 2.5 RDMA (`[ML] mtk_disp_rdma.c` L379-L395)

Register layout (`GLOBAL_CON` `0x010`, `SIZE_CON_0/1` `0x014/0x018`, `MEM_CON` `0x024`, `MEM_SRC_PITCH` `0x02c`, `GMC_SETTING_0` `0x030`, `FIFO_CON` `0x040`, `MEM_START_ADDR` `0xf00`) matches (`D:reg.h` L2235-L2276). The vendor FIFO size is 512 entries of 16 bytes = **8 KiB** (`D:rdma.c` L199-L203), the same as MT8173's `SZ_8K`. The vendor sets RDMA1's pseudo size to 256 entries (4 KiB, `D:rdma.c` L238-L241), so MT2701's `SZ_4K` data would fit RDMA1 **(inferred)**.

### 2.6 COLOR, CCORR, AAL, GAMMA, DITHER

| Block | MT6755 registers | Mainline choice |
| --- | --- | --- |
| COLOR0 | `CFG_MAIN` `0x400`, `START` **`0xc00`**, width/height `0xc50`/`0xc54` (`D:reg.h` L1264, L1318-L1326; `LK:reg.h` L1195, L1249-L1257) | MT8173 data, `color_offset = 0x0c00` (`mtk_disp_color.c` L21, L144) |
| CCORR0 | `EN` `0x000`, `CFG` `0x020`, `SIZE` `0x030`, `COEF_0` `0x080` (`LK:reg.h` L1584-L1595); coefficients 1.0 = 1024 packed two per word (`D:gamma.c` L370-L395) | MT8183 data, `matrix_bits = 10` (`mtk_disp_ccorr.c` L172-L174) |
| AAL0 | `EN` `0x000`, `CFG` `0x020`, `SIZE` `0x030`; no output-size register at `0x4d8` in the vendor map (`D:reg.h` L1200-L1223) | MT8183 (no data): bypass, no gamma (`mtk_disp_aal.c` L208-L214) |
| GAMMA0 | `EN` `0x000`, `CFG` `0x020` (bit 1 = LUT enable), `SIZE` `0x030`, `LUT` `0x700`, 512 absolute entries (`LK:reg.h` L1630-L1641; `D:gamma.c` L140-L150) | New: `{ .lut_bank_size = 512, .lut_bits = 10, .lut_size = 512 }`, no `lut_diff`, no `has_dither` **(inferred)**. MT8173 data would also program dither bits inside GAMMA (`mtk_disp_gamma.c` L296-L308). |
| DITHER0 | `EN` `0x000`, `CFG` `0x020` (`LK:reg.h` L1738-L1743) | Generic `ddp_dither` (`mtk_ddp_comp.c` L297-L302), compatible `mediatek,mt8183-disp-dither` |

### 2.7 DSI (`[ML] mtk_dsi.c`)

The MT6755 DSI register map (`LK:reg.h` L842-L915) has the same offsets as mainline (L35-L137). The details that select the driver data:

| Feature | MT6755 | MT8173 data | MT8183 data |
| --- | --- | --- | --- |
| `DSI_SIZE_CON` `0x38` | reserved (`rsv_38`) | not used | used (`has_size_ctl`) |
| Shadow control | none | none | `has_shadow_ctl` |
| CMDQ | `0x200` (`LK:dsi.c` L201) | `0x200` | `0x200` |
| VM CMD | `0x130`/`0x134` (`LK:dsi.c` L202) | `0x130` | `0x130` |

**MT8173 DSI data fits** (`mtk_dsi.c` L1275-L1279). Mainline needs three clocks: `engine`, `digital` and `hs` (L1216-L1227). The HS clock is the MIPI TX PLL output.

### 2.8 MIPI TX (`[ML] drivers/phy/mediatek/phy-mtk-mipi-dsi-mt8173.c`)

The MT6755 map (`LK:reg.h` L940-L972 and the field structs at L40-L220) is the MT8173 one: `DSI_CON` `0x00`, clock lane `0x04`, data lanes `0x08`-`0x14`, `TOP_CON` `0x40`, `BG_CON` `0x44`, `PLL_CON0`-`CON3` `0x50`-`0x5c`, `PLL_CHG` `0x60`, `PLL_TOP` `0x64`, `PLL_PWR` `0x68`, `SW_CTRL*` `0x80`-`0x8c`. The bit fields also match (mainline L10-L79). The MT8183 PHY (`LANE_CON` `0x0c`, `PLL_PWR` `0x28`, …) does **not** match.

lk's PLL programming (`LK:dsi.c` L895-L1148) against mainline `mtk_mipi_tx_pll_prepare` (L122-L200):

| Step | lk | Mainline MT8173 |
| --- | --- | --- |
| TX divider by data rate | ≥500 → 1, ≥250 → 2, ≥125 → 4, >62 → 8, ≥50 → 16 (Mbps) | identical |
| PCW | `data_rate × txdiv / 13` (26 MHz reference) | `data_rate × 2 × txdiv / 26 MHz` = same |
| Lane RT (impedance) codes | read from efuse word `0x10206190` (clock lane [19:16], lanes 0-3 [27:24], [23:20], [15:12], [11:8]); if 0, use 8 | not programmed (reset value) |
| `TOP_CON` impedance code | not touched | set to 8 |
| Bandgap voltages | only `CORE_EN`/`CKEN` | also sets all `Vxx_SEL` = 4 |
| Spread spectrum | **on** unless `ssc_disable` (this panel does not set it): `SSC_PRD` = `0x1b1`, delta from `ssc_range` (default 5) | off |

`mt8173_mipitx_data` (`mppll_preserve = 0`) is the right starting point. Optionally add a `calibration-data` nvmem cell for the RT codes (the hook exists in `phy-mtk-mipi-dsi.c` L67-L90). Our tree has no efuse nvmem node for `0x10206000` yet.

## 3. Clocks, power, SMI and M4U

### 3.1 MMSYS clock gates (`MMSYS_CONFIG` + `0x100`/`0x104`/`0x108`: CON0/SET0/CLR0; `0x110`/`0x114`/`0x118`: CON1/SET1/CLR1; a set bit means gated)

From `D:clk.c` L1474-L1520 (identical in `M:clk.c` L1335-L1342); all parents are `mm_sel`, except DPI pixel (`dpi0_sel`).

| Bit | CG_CON0 | Bit | CG_CON1 |
| --- | --- | --- | --- |
| 0 | SMI_COMMON | 0 | DSI_ENGINE |
| 1 | SMI_LARB0 | 1 | DSI_DIGITAL |
| 2 | CAM_MDP | 2 | DPI_PIXEL |
| 3-8 | MDP_RDMA, RSZ0, RSZ1, TDSHP, WDMA, WROT | 3 | DPI_ENGINE |
| 9 | FAKE_ENG | | |
| 10 | DISP_OVL0 | | |
| 11 | DISP_OVL1 | | |
| 12 | DISP_RDMA0 | | |
| 13 | DISP_RDMA1 | | |
| 14 | DISP_WDMA0 | | |
| 15 | DISP_COLOR | | |
| 16 | DISP_CCORR | | |
| 17 | DISP_AAL | | |
| 18 | DISP_GAMMA | | |
| 19 | DISP_DITHER | | |
| 20 | MDP_COLOR | | |
| 21 | DISP_UFOE_MOUT | | |
| 22 | DISP_WDMA1 | | |
| 23 | DISP_2L_OVL0 | | |
| 24 | DISP_2L_OVL1 | | |
| 25 | DISP_OVL0_MOUT | | |

Conflict: lk's header puts DSI0 engine/digital at CG_CON1 bits 2/3, PWM0 at bits 0/1, UFOE at CG0 bit 20 and WDMA1 at bit 23 (`LK:reg.h` L1605-L1626). Both kernels say otherwise. lk's header looks copied from another chip **(inferred)**. It does no harm on this board, because the preloader leaves all DISP gates open (`DISP0_CG 0xfffffffc`, `DISP1_CG 0x3f`, `D:clk.c` L496-L497; `GPU` §"SMI and display"). Trust the kernel table. Confirm by reading `0x14000110` on the device.

Other clocks:

| Clock | Register | Source |
| --- | --- | --- |
| `mm_sel` (parent of every gate) | TOPCKGEN `CLK_CFG_0` `0x040`, mux [26:24], gate bit 31; parents `clk26m`, `syspll_d3`, `vencpll_ck`, `syspll1_d2`, `syspll2_d2`, `syspll_d7`, … | `D:clk.c` L666-L672, L930 |
| DSI HS clock | MIPI TX MPPLL (26 MHz reference), provided by the PHY as a clock | §2.8 |
| Stock `dispsys` clock list | includes `MUX_MM`, `MM_VENCPLL`, `SYSPLL2_D2` | [L] L1675-L1682 |

Our tree has `clk-mt6797-mm.c` with the same register offsets (`0x100`/`0x104`/`0x108`, `0x110`/`0x114`/`0x118`) but **different bits** (`[ML] drivers/clk/mediatek/clk-mt6797-mm.c` L15-L79). So `clk-mt6755-mm.c` is a copy of that file with the table above, bound by name (`clk-mt6755-mm`) from `mtk-mmsys`.

### 3.2 Power domain

DIS MTCMOS: `DIS_PWR_CON` at SPM + `0x30c`, status bit 3, SRAM PDN bit 8 / ACK bit 12, bus protect `TOPAXI_PROTECTEN` bit 1. See `GPU` §1-§2 (from `D:pg.c` L131, L171, L194, L207-L208) and the proposed `MT6755_POWER_DOMAIN_DIS` table there. The preloader powers DIS on, and nothing in our tree turns it off. As long as lk's display is used, keep `dis` always-on or leave it out of the DT (`GPU`, item 2).

### 3.3 SMI common and larb0

| Item | Value | Source |
| --- | --- | --- |
| SMI_COMMON | `0x14016000`; clock CG0 bit 0 | [L] L4215-L4220; `D:clk.c` |
| SMI_LARB0 | `0x14015000`, SPI 201; clock CG0 bit 1 | [L] L4046 |
| Larb0 ports | 0 OVL0, 1 RDMA0, 2 WDMA0, 3 OVL1, 4 RDMA1, 5 WDMA1, 6 OVL0_2L, 7 OVL1_2L, 8 MDP_RDMA, 9 MDP_WDMA, 10 MDP_WROT | `D:m4u_port.h` L22-L32 (larb0 port index = M4U port id for larb0 **(inferred)**) |
| Per-port IOMMU switch | `SMI_LARB_MMU_EN` = larb + **`0xfc0`**, bit n = port n uses M4U; `SMI_LARB_SEC_EN` = `0xfc4` | `D:m4u_reg.h` L328-L330; vendor `m4u_config_port` |
| Mainline equivalent | `MT8167_SMI_LARB_MMU_EN 0xfc0` and `mtk_smi_larb_config_port_mt8167` | `[ML] drivers/memory/mtk-smi.c` L74-L75, L223-L228, L507-L509 |

### 3.4 Can mainline skip the M4U?

Yes, for bring-up **(inferred, well supported)**:

- lk has no M4U code: the only `m4u` strings in [LKB] are DT node names, and lk's `ddp_info.c` ungates SMI and leaves the larb alone (`LK:info.c` L184-L192). The ports therefore stay in physical mode (`MMU_EN` reset value 0), and lk scans out `0x7f1d0000` as a physical address. Only the stock kernel switches the display ports to virtual (`m4u_config_port`).
- Mainline `mediatek-drm` has no SMI or IOMMU dependency in its code: no `larb` or `iommu` reference in `drivers/gpu/drm/mediatek/*.c`. It uses the first component (OVL0) as the DMA device (`mtk_drm_drv.c` L562-L575). Without an `iommus` property, GEM buffers come from CMA as physical addresses.
- All RAM is below 4 GiB (`0x40000000`-`0xffffffff`, 3 GiB; `4G DRAM Mode is: 0`, [K] L241). The 32-bit OVL and RDMA address registers reach all of it. Give CMA at least 32 MiB (`CONFIG_CMA_SIZE_MBYTES`): an 800×1280 XRGB buffer is 4 MiB.
- Do **not** probe `mtk-smi` larb0 without an IOMMU. Its resume path writes `*larb->mmu` to `0xfc0`. Keep the SMI clocks on through the clock driver (`CLK_IS_CRITICAL` on CG0 bits 0-1, or a consumer).
- Caveat: the DT bindings for OVL and RDMA list `iommus` as required (`Documentation/devicetree/bindings/display/mediatek/mediatek,ovl.yaml`, `mediatek,rdma.yaml`). A DT without it is fine locally but not upstreamable.
- Later: the MT6755 M4U register map (`D:m4u_reg.h`: `INVLD` `0x20`, `STANDARD_AXI_MODE` `0x48`, `DCM_DIS` `0x50`, `WR_LEN` `0x54`, `CTRL_REG` `0x110`, `IVRP_PADDR` `0x114`, `INT_MAIN_CONTROL` `0x124`) lines up with mainline `mtk_iommu.c` (gen-2 M4U, L38-L93). An `mt6755` entry modelled on MT8167 is plausible **(inferred, not checked bit by bit)**.

## 4. The panel

### 4.1 Driver parameters (`get_params`)

Read from two independent disassemblies. In [LKB], the `LCM_DRIVER` struct sits at file `0x69d14`: name → `0x4605c2cc`, `get_params` `0x460244b8`, `init` `0x460245a4`, `suspend` `0x46024630`, `resume` `0x4602462c` (a tail call to `init`), `compare_id` `0x46024430`. In [KI] it sits at file `0xfcaa70`, with `get_params` at `0xffffffc0004cfa98`. Field offsets come from `D:lcm_drv.h` L505-L653. The stock struct is 4 bytes longer in front of `dsi` (memset size `0x428` vs `0x3fc`), but every relative offset inside `LCM_DSI_PARAMS` matches. lk's struct is shorter (memset `0x380`), and its fields match the same relative layout.

| Parameter | Value | lk offset | Stock kernel offset |
| --- | --- | --- | --- |
| type | 2 = DSI | `0x000` | `0x000` |
| width × height | 800 × 1280 | `0x018`/`0x01c` | `0x018`/`0x01c` |
| `dsi.mode` | **2 = `SYNC_EVENT_VDO_MODE`** (`D:lcm_drv.h` L191-L196) | `0x16c` | `0x1d0` |
| `LANE_NUM` | **4** | `0x180` | `0x1e4` |
| data format / `PS` | RGB888 / `PACKED_PS_24BIT_RGB888` | `0x190`/`0x198` | `0x1f4`/`0x1fc` |
| `packet_size` | 256 | `0x1a0` | `0x204` |
| `vertical_sync_active` | **2** | `0x1a8` | `0x20c` |
| `vertical_backporch` | **14** | `0x1ac` | `0x210` |
| `vertical_frontporch` | **36** | `0x1b0` | `0x214` |
| `vertical_active_line` | 1280 | `0x1b8` | `0x21c` |
| `horizontal_sync_active` | **20** | `0x1bc` | `0x220` |
| `horizontal_backporch` | **20** | `0x1c0` | `0x224` |
| `horizontal_frontporch` | **20** | `0x1c4` | `0x228` |
| `horizontal_active_pixel` | 800 | `0x1cc` | `0x230` |
| `PLL_CLOCK` | **210** (MHz; DSI bit clock 420 Mbps per lane: `data_Rate = PLL_CLOCK × 2`, `LK:dsi.c` L960) | `0x224` | `0x294` |
| not set (0) | `ssc_disable` (so SSC is on in lk), `cont_clock`, `esd_check_enable`, physical size, `ufoe_enable` | | |

Derived **(inferred)**:

- htotal = 800 + 20 + 20 + 20 = **860**; vtotal = 1280 + 36 + 2 + 14 = **1332**.
- Pixel clock for exactly 60 Hz: 860 × 1332 × 60 = **68.73 MHz** (412 Mbps per lane at 24 bpp over 4 lanes).
- lk runs the link at 420 Mbps per lane, the equivalent of a **70.0 MHz** mode clock in mainline. Mainline sets `data_rate = pixelclock × bpp / lanes` (`mtk_dsi.c` L710-L711). lk itself estimates 57.15 fps, which includes DSI packet overhead (§0).
- Mainline mode flags: `MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_LPM`, with neither `BURST` nor `SYNC_PULSE`. In `mtk_dsi` that selects sync-event mode, as in stock. Format `MIPI_DSI_FMT_RGB888`, 4 lanes.
- Physical size: not given by the driver. 10.1" 16:10 gives about **135 × 216 mm**, the same as the other 10.1" 800×1280 panels in mainline (`panel-boe-th101mb31ig002-28a.c` L267-L268, L292-L293).

### 4.2 Command tables and power sequence

The table format is 66-byte entries (`cmd`, `count`, 64 parameter bytes). `0xfc` = delay of `count` ms, `0xfd` = end. The push loop walks a fixed 5 entries ([LKB] `0x46024554`; [KI] `0xffffffc0004cfb58`).

| Table | Entries | lk address | Stock kernel address |
| --- | --- | --- | --- |
| init | `0x11` (one parameter, `0x00`), delay 120 ms, `0x29` (one parameter, `0x00`), delay 20 ms, end | `0x46069b90` (file `0x69d90`) | `0xffffffc00104a7d0` |
| suspend | `0x28`, delay 20 ms, `0x10`, delay 120 ms, end | `0x460699c8` (file `0x69bc8`) | `0xffffffc00104a920` |

**There is no register-level init table.** The panel runs on its OTP defaults plus sleep-out and display-on. The table sends `0x11`/`0x29` as one-parameter DCS writes with a dummy `0x00` byte. A plain `mipi_dsi_dcs_exit_sleep_mode()` / `set_display_on()` should be equivalent **(inferred)**.

Power-on sequence, lk `init` ([LKB] `0x460245a4`-`0x4602461e`):

1. Wait 50 ms.
2. **GPIO6** to GPIO mode, output, **low**; wait 100 ms. GPIO6 is `0x80000006` in the legacy `mt_set_gpio_*` API.
3. GPIO6 **high**; wait 50 ms.
4. Reset high; wait 10 ms.
5. Reset low; wait 20 ms.
6. Reset high; wait 120 ms.
7. Send the init table.

The stock kernel's `init` ([KI] `0xffffffc0004cfbdc`) is the same without the low phase of GPIO6: it only drives GPIO6 high, then runs the same reset pulse and table.

Power-off (`suspend`, [LKB] `0x46024630`):

1. Send the suspend table; wait 20 ms.
2. Reset low; wait 20 ms.
3. GPIO6 low.

`compare_id` ([LKB] `0x46024430`) powers up the same way, sets the maximum return size to 2 (`0x00023700`) and reads DCS register `0x04`, but always returns 1, so it is no real identification.

### 4.3 Reset and power GPIOs

| Signal | Pin | Evidence |
| --- | --- | --- |
| LCM reset | **GPIO158**, mode 1 = LCM_RST pad function, driven by `MMSYS_LCM_RST_B` (`0x14000150` bit 0). Both lk and the stock kernel implement `SET_RESET_PIN` as a write to that register. | `LK:dsi.c` L2194-L2197; `D:dsi.c` L2678-L2681; pinmux `0x9e01` = pin 158, function 1 in [L] `lcm_rst_gpio_mode1@gpio83` L2701-L2707 and `lcm_rst_out0/1_gpio` L2766-L2775, L1952-L1961 (the node names say gpio83, but the pins are 158) |
| LCM reset as GPIO | GPIO158, mode 0, output high/low | [L] `lcm_rst_gpio_mode2/3` L2071-L2080, L2137-L2146 (pins `0x9e00`) |
| Panel power enable | **GPIO6**, active high | [LKB] and [KI] `init`/`suspend` above. **(inferred)** It most likely switches the bias or LDO enable of the panel supply. |
| `lcd_bias_enp0/1_gpio` | GPIO11, mode 0 (`0xb00`) | [L] L2170-L2178, L2393-L2401; referenced by `mtkfb` (L3620-L3632). Neither lk's nor the stock kernel's ER88577 driver uses it (they drive GPIO6). **(inferred)** These are generic reference-design states; GPIO11 may not even be wired to the panel. |
| TE | GPIO44 (`mode_te_gpio` `0x2c00`) | [L] L2241-L2248; not used in video mode |
| Backlight | DISP_PWM0 `0x1100e000` | already in our DT (`dts/mt6750-p25sv1-tablet.dts` L405-L420) |
| `vmipi` (MIPI TX supply) | PMIC LDO 1.8 V, on | [K] L319; [L] L660-L664 |

### 4.4 LCD bias at I2C0 `0x3e`

| Finding | Source |
| --- | --- |
| The stock DT declares `i2c_lcd_bias@3e` (`mediatek,i2c_lcd_bias`, status okay) and `lcm@73` (`mediatek,I2C_LCD_BIAS`) on I2C0 `0x11007000`. Both are generic MTK reference nodes. | [L] L1592, L1621-L1632 |
| The only "NT50358" evidence is the placeholder `lcmname` `nt35695_fhd_dsi_cmd_truly_nt50358_drv`. | [L] L59 |
| Neither the ER88577 driver in lk nor the one in the stock kernel touches I2C: their `init`, `suspend` and `compare_id` call only GPIO, reset, delay and DSI functions. | [LKB], [KI] disassembly above |
| The stock kernel has `display_bias_enable/disable` (regulators `dsv_pos`/`dsv_neg`), but the ER88577 driver does not call it. | [KI] strings; `init` disassembly |
| `docs/hardware.md` L13 lists the bias chip as unknown. | |

Conclusion **(inferred)**: no evidence shows that lk programs a bias chip for this panel. Either the supply rails come from a GPIO6-enabled part that runs on fixed or OTP voltages, or a chip at `0x3e` runs on its power-on defaults. The comment "LCD bias (NT50358), programmed by lk" in our DT (`dts/mt6750-p25sv1-tablet.dts` L320) is not supported by this evidence and should be softened.

Check on the device (read-only):

```sh
i2cdetect -y -r 0 0x3e 0x3e
i2cget -y 0 0x3e 0x00
i2cget -y 0 0x3e 0x01
i2cget -y 0 0x3e 0x03
```

For reference, if the part answers: NT50358, SM5109, TPS65132 and OCP2130 share one map. Register `0x00` = VPOS and `0x01` = VNEG, each 4.0 V + n × 0.1 V (`0x0f` = 5.5 V, `0x14` = 6.0 V). Register `0x03` holds the active-discharge bits (APPS/DISP/DISN). Register `0xff` stores to EEPROM, so never write it. Mainline `drivers/regulator/tps65132-regulator.c` (`"ti,tps65132"`, L29-L41) drives this map with `enable-gpios` per rail **(inferred: family datasheet knowledge, not read from this board)**.

### 4.5 Mainline panel driver

Mainline already has an ER88577 entry: `"starry,er88577"` in `drivers/gpu/drm/panel/panel-boe-th101mb31ig002-28a.c` (L282-L308, L417-L422). But:

- Its init (L119-L185) writes a full register table (`0xe0 0xab 0xba`, `0xe1 0xba 0xab`, `0xb1`…`0xf3`) for a different glass. Our panel needs only `0x11`/`0x29`. Sending another vendor's gamma and power table is wrong.
- Its timings (hfp/hsync/hbp 25/25/25, vfp/vsync/vbp 20/4/12) and `SYNC_PULSE` mode differ from ours.
- Its sequencing is close to ours: power supply, LP-11 (`lp11_before_reset`), 50 ms, `enable` GPIO high, 50 ms, reset pulse, then init with sleep-out (120 ms) and display-on (20 ms). The driver takes `enable-gpios` (required), `reset-gpios` (optional, active-low semantics through the GPIO flags) and a `power-supply`.

Proposal: add a third `panel_desc` to that driver (compatible e.g. `"boe,er88577-p25sv1"`, name to be agreed upstream) with:

- the mode from §4.1;
- `lanes = 4`, `MIPI_DSI_FMT_RGB888`, `MIPI_DSI_MODE_VIDEO | MIPI_DSI_MODE_LPM`;
- an init callback that sends only exit-sleep, 120 ms, display-on, 20 ms;
- `enter_sleep_to_reset_down_delay_ms = 20` (from the suspend table).

Mode:

```c
static const struct drm_display_mode p25sv1_er88577_mode = {
	.clock = 70000,		/* 420 Mbps/lane as in lk; 68730 for exact 60 Hz (inferred) */
	.hdisplay = 800,  .hsync_start = 800 + 20,  .hsync_end = 800 + 20 + 20,  .htotal = 860,
	.vdisplay = 1280, .vsync_start = 1280 + 36, .vsync_end = 1280 + 36 + 2,  .vtotal = 1332,
	.width_mm = 135, .height_mm = 216,	/* inferred, 10.1" 16:10 */
};
```

## 5. Bring-up plan

### Phase 0: confirm the lk state (read-only, on the running Debian)

These reads replace every **(inferred)** in §1.3 and §1.4 with measured values. `devmem` comes from busybox; `/dev/mem` access must be allowed. Read only, never write.

```sh
for a in 0x14000030 0x14000038 0x14000058 0x14000064 0x1400006c 0x14000074 0x14000078 \
         0x14000100 0x14000110 0x14000150 \
         0x14014020 0x1401402c 0x14014030 \
         0x14008000 0x1400800c 0x1400802c 0x14008030 0x14008038 0x14008044 0x14008f40 \
         0x1400a010 0x14012014 0x14015fc0 0x10215050 0x10215054 0x10215058 0x10206190; do
  printf '%s %s\n' $a $(busybox devmem $a 32)
done
```

Expected values:

- `OVL0_MOUT` = 1, `DITHER_MOUT` = 1, `COLOR0_SEL` = 1, `DSI0_SEL` = 1, `RDMA0_SOUT` = 2.
- `MUTEX0`: `EN` = 1, `MOD` = `0x5f280`, `SOF` = `0x41`.
- `CG_CON0/1` = 0 (all gates open).
- `LARB0 MMU_EN` (`0x14015fc0`) = 0.
- `DSI_MODE_CTRL` (`0x14012014`) = 2 (sync-event video mode).
- `PLL_CON2` (`0x10215058`): PCW for 420 Mbps with txdiv 2 = `0x409d89d8` **(inferred: 420 × 2 / 13 = 64 remainder 8, so integer part `0x40` in bits [30:24], then the fraction bytes `0x9d`, `0x89`, `0xd8` by lk's formula in `LK:dsi.c`)**.

### Phase A: take over lk's running pipeline (no DSI, PHY or panel programming)

Can mainline `mediatek-drm` do this? **Not as is.** Its CRTC enable is a full power-up: `mtk_crtc_ddp_hw_init` (`mtk_crtc.c` L341ff) takes runtime PM, prepares the mutex, starts every component and connects the MMSYS routes. The DSI encoder runs `mtk_dsi_poweron` (L694ff): it sets the PHY rate, resets DSI and reprograms the timings, and the panel's prepare and enable run. It also needs the `clk-mt6755-mm` clock provider and all the new SoC data. There is no "adopt the running pipeline" path. That is phase B.

For phase A, write a small KMS driver (about 300 lines, e.g. `drivers/gpu/drm/tiny/mt6755-lkfb.c`) that touches only OVL0 layer 0:

- **Probe**:
  - `ioremap` OVL0 (`0x14008000`).
  - Check that `SRC_CON` bit 0 is set, `L0_ADDR` (`0xf40`) equals the `simple-framebuffer` base, and `ROI_SIZE` = `0x05000320`.
  - Read `L0_CON` (`0x030`) and keep its `CFMT`/byte-swap bits. lk uses `eRGBA8888`/`eBGRA8888` (`LK:disp.c` L267-L270), and `simple-framebuffer` with `a8r8g8b8` already displays correctly. So advertise `DRM_FORMAT_XRGB8888` (and `ARGB8888`) and do not touch the format bits.
  - Call `aperture_remove_conflicting_devices()` on `0x7f1d0000` to unbind simpledrm.
- **Plane update**, a `drm_simple_display_pipe` with GEM DMA (CMA) buffers:
  - Write `L0_ADDR` = buffer physical address and `L0_PITCH` [15:0] = pitch.
  - Optionally write `L0_SRC_SIZE` `0x038` = `(1280 << 16) | 800` and `L0_OFFSET` = 0.
  - In video mode the OVL picks up register writes at the next mutex SOF. Write them from the vblank interrupt, as mainline does without CMDQ (`mtk_crtc.c` L646-L658), to avoid a half-updated frame **(inferred)**.
- **Vblank**:
  - OVL0 frame-complete interrupt, SPI 184: enable with `INTEN` (`0x004`) bit 1, clear by writing 0 to `INTSTA` (`0x008`), as `mtk_disp_ovl.c` L170-L209 does.
  - Alternative: RDMA0 SPI 186, `INT_ENABLE` `0x000` bit 1 (frame start) or bit 2 (frame end) (`mtk_disp_rdma.c` L21-L28).
- **Leave alone**: everything else. That covers MMSYS, the mutex, RDMA0, the PQ blocks, DSI0, the MIPI TX, GPIO6, GPIO158, the clocks and DIS. Keep the `disp_pwm` backlight as today.
- **Prerequisites**: larb0 `MMU_EN` = 0 (phase 0), CMA ≥ 32 MiB, buffers below 4 GiB (always true here). The existing `mt6755_bringup_lk_layers()` can stay; the new driver keeps layer 3 off.
- **Limits**: no modeset and no DPMS. Turning the panel off means at most disabling layer 0 (`SRC_CON` bit 0) and the backlight.

DT fragment for phase A (custom compatible, not for upstream):

```dts
	display@14008000 {
		compatible = "mediatek,mt6755-lk-ovl";	/* local driver only */
		reg = <0 0x14008000 0 0x1000>;		/* OVL0 */
		interrupts = <GIC_SPI 184 IRQ_TYPE_LEVEL_LOW>;
		memory-region = <&lk_fb>;		/* optional: lk's buffer, to adopt the boot logo */
		width = <800>;
		height = <1280>;
	};
```

Keep the `framebuffer0` node for the console until this driver binds.

### Phase B: full `mediatek-drm` with MT6755 data

Driver data and files to add:

| # | Where | What |
| --- | --- | --- |
| 1 | `drivers/pmdomain/mediatek/mt6755-pm-domains.h`, binding header, `mtk-pm-domains.c` | `DIS` domain (`GPU` item 2). `MFG` can come later. |
| 2 | `drivers/clk/mediatek/clk-mt6755-mm.c`, `dt-bindings/clock/mediatek,mt6755-clk.h` | MMSYS gates from §3.1. Parent `mm_sel`: a fixed clock at first, or a topckgen mux (`CLK_CFG_0` [26:24]). Mark SMI common and larb0 critical while there is no IOMMU. |
| 3 | `drivers/soc/mediatek/mt6755-mmsys.h`, `mtk-mmsys.c` | Routing table §2.2, `mediatek,mt6755-mmsys`, `clk_driver = "clk-mt6755-mm"` |
| 4 | `drivers/soc/mediatek/mtk-mutex.c` | `mt6755_mutex_mod[]`, `mt6755_mutex_driver_data` (§2.3), `mediatek,mt6755-disp-mutex` |
| 5 | `drivers/gpu/drm/mediatek/mtk_drm_drv.c` | `mt6755_mmsys_driver_data` (main path = MT8167's list), `mediatek,mt6755-mmsys` entry, plus `mediatek,mt6755-disp-*` entries in `mtk_ddp_comp_dt_ids` (or rely on the fallback compatibles) |
| 6 | `drivers/gpu/drm/mediatek/mtk_disp_gamma.c` | `mt6755_gamma_driver_data` (§2.6) |
| 7 | `drivers/phy/mediatek/phy-mtk-mipi-dsi.c` | `mediatek,mt6755-mipi-tx` → `mt8173_mipitx_data` (or only use the fallback). Optional: RT-code calibration from efuse `0x10206190`. |
| 8 | `drivers/gpu/drm/panel/panel-boe-th101mb31ig002-28a.c` | New `panel_desc` (§4.5) |
| 9 | DT bindings | Add `mediatek,mt6755-*` compatibles to the mmsys, mutex, ovl, rdma, color, ccorr, aal, gamma, dither, dsi, dsi-phy and panel bindings |

Untouched, fallback compatible works: OVL (MT8173), RDMA (MT8173), COLOR (MT8173), CCORR (MT8183), AAL (MT8183), DITHER (MT8183), DSI (MT8173), MIPI TX (MT8173).

Proposed DT, all **(inferred)**. Clock indices are placeholders for the new binding header. `&spm` is the future power controller.

```dts
	mmsys: syscon@14000000 {
		compatible = "mediatek,mt6755-mmsys", "syscon";
		reg = <0 0x14000000 0 0x1000>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		#clock-cells = <1>;
		#reset-cells = <1>;
	};

	ovl0: ovl@14008000 {
		compatible = "mediatek,mt6755-disp-ovl", "mediatek,mt8173-disp-ovl";
		reg = <0 0x14008000 0 0x1000>;
		interrupts = <GIC_SPI 184 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_OVL0>;		/* CG0 bit 10 */
		/* no iommus: larb0 ports stay physical */
	};

	rdma0: rdma@1400a000 {
		compatible = "mediatek,mt6755-disp-rdma", "mediatek,mt8173-disp-rdma";
		reg = <0 0x1400a000 0 0x1000>;
		interrupts = <GIC_SPI 186 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_RDMA0>;		/* CG0 bit 12 */
	};

	color0: color@1400d000 {
		compatible = "mediatek,mt6755-disp-color", "mediatek,mt8173-disp-color";
		reg = <0 0x1400d000 0 0x1000>;
		interrupts = <GIC_SPI 189 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_COLOR>;		/* CG0 bit 15 */
	};

	ccorr0: ccorr@1400e000 {
		compatible = "mediatek,mt6755-disp-ccorr", "mediatek,mt8183-disp-ccorr";
		reg = <0 0x1400e000 0 0x1000>;
		interrupts = <GIC_SPI 190 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_CCORR>;		/* CG0 bit 16 */
	};

	aal0: aal@1400f000 {
		compatible = "mediatek,mt6755-disp-aal", "mediatek,mt8183-disp-aal";
		reg = <0 0x1400f000 0 0x1000>;
		interrupts = <GIC_SPI 191 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_AAL>;		/* CG0 bit 17 */
	};

	gamma0: gamma@14010000 {
		compatible = "mediatek,mt6755-disp-gamma";	/* new data, see 2.6 */
		reg = <0 0x14010000 0 0x1000>;
		interrupts = <GIC_SPI 192 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_GAMMA>;		/* CG0 bit 18 */
	};

	dither0: dither@14011000 {
		compatible = "mediatek,mt6755-disp-dither", "mediatek,mt8183-disp-dither";
		reg = <0 0x14011000 0 0x1000>;
		interrupts = <GIC_SPI 193 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DISP_DITHER>;		/* CG0 bit 19 */
	};

	mutex: mutex@14014000 {
		compatible = "mediatek,mt6755-disp-mutex";
		reg = <0 0x14014000 0 0x1000>;
		interrupts = <GIC_SPI 177 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
	};

	mipi_tx0: dsi-phy@10215000 {
		compatible = "mediatek,mt6755-mipi-tx", "mediatek,mt8173-mipi-tx";
		reg = <0 0x10215000 0 0x1000>;
		clocks = <&clk26m_ref>;
		clock-output-names = "mipi_tx0_pll";
		#clock-cells = <0>;
		#phy-cells = <0>;
	};

	dsi0: dsi@14012000 {
		compatible = "mediatek,mt6755-dsi", "mediatek,mt8173-dsi";
		reg = <0 0x14012000 0 0x1000>;
		interrupts = <GIC_SPI 194 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&spm MT6755_POWER_DOMAIN_DIS>;
		clocks = <&mmsys CLK_MM_DSI_ENGINE>,		/* CG1 bit 0 */
			 <&mmsys CLK_MM_DSI_DIGITAL>,		/* CG1 bit 1 */
			 <&mipi_tx0>;
		clock-names = "engine", "digital", "hs";
		phys = <&mipi_tx0>;
		phy-names = "dphy";
		#address-cells = <1>;
		#size-cells = <0>;

		panel@0 {
			compatible = "boe,er88577-p25sv1";	/* name to be agreed */
			reg = <0>;
			enable-gpios = <&gpio 6 GPIO_ACTIVE_HIGH>;
			reset-gpios = <&gpio 158 GPIO_ACTIVE_LOW>;
			pinctrl-names = "default";
			pinctrl-0 = <&lcm_pins>;
			backlight = <&backlight>;
			/* power-supply: GPIO6-switched rail or bias regulator, see 4.4 */

			port {
				panel_in: endpoint {
					remote-endpoint = <&dsi0_out>;
				};
			};
		};

		port {
			dsi0_out: endpoint {
				remote-endpoint = <&panel_in>;
			};
		};
	};

	&gpio {
		lcm_pins: lcm-pins {
			pins-rst {
				pinmux = <((158 << 8) | 0)>;	/* GPIO158 as plain GPIO, not LCM_RST (mode 1) */
				output-high;
			};
			pins-en {
				pinmux = <((6 << 8) | 0)>;	/* GPIO6 */
				output-high;
			};
		};
	};
```

Notes for phase B:

- **Pin states at probe.** The panel driver requests `enable` with `GPIOD_OUT_LOW` and `reset` with `GPIOD_OUT_HIGH` (`panel-boe-th101mb31ig002-28a.c` L374-L382). The enable request turns the running panel off at probe, and the reset request (logical high, active-low flag) asserts reset. That is acceptable for phase B, which repowers the panel anyway, but it must never run in phase A. While both drivers exist, never let the panel node probe together with the phase A driver.
- **Reset pin.** Switching GPIO158 from mode 1 (`MMSYS_LCM_RST_B`) to plain GPIO is the simplest way to reset the panel. Set the pinmux state high before the switch, so that the pin does not glitch low **(inferred)**.
- **simpledrm handoff.** `mediatek-drm` already calls `aperture_remove_all_conflicting_devices()` (`mtk_drm_drv.c` L661), so simpledrm is replaced cleanly. Expect a blink: DSI reset plus panel repower.
- **Order of testing:**
  1. Clock and power-domain drivers with the display untouched (clock tree in debugfs, `clk_ignore_unused` dropped).
  2. mmsys and mutex probe.
  3. The pipeline with the panel node but `status = "disabled"`; check that the routing writes match phase 0.
  4. Enable the panel.
- **Upstream** needs IOMMU support (bindings require `iommus`). For local use, physical addressing (§3.4) is enough.

## 6. Open questions

1. Read the phase-0 registers to confirm lk's routing, mutex 0, `MMU_EN` = 0 and the CG state (§1.3, §1.4, §3.1 conflict).
2. Is there a chip at I2C0 `0x3e`, and what does GPIO6 switch? Read-only `i2cget` (§4.4), and a meter on the panel FPC rails (AVDD/AVEE ≈ ±5.5 V expected for a 10.1" IPS, **(inferred)**).
3. Mode clock: 70.0 MHz (lk's 420 Mbps link) or 68.73 MHz (exactly 60 Hz nominal). Measure `vrefresh` with the phase A vblank counter and compare it with lk's 57.15 estimate.
4. Does writing `DISP_AAL_OUTPUT_SIZE` (`0x4d8`) on MT6755 do any harm? If it does, add an AAL data flag that skips it.
5. M4U: is the MT6755 M4U close enough to mainline `mtk_iommu` (MT8167 or MT8173 data) to enable the IOMMU later?
