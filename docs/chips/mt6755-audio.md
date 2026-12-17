# MT6755/MT6750 audio (AFE + MT6351 codec) on the P25sv1 tablet, for mainline ALSA

This page plans how to get the speaker, the headphones and the microphones working under ALSA (ASoC) on the P25sv1 tablet. The board pairs an MT6750 (MT6755 family) with the MT6351 PMIC, which also holds the audio codec. The kernel is our tree, `linux/` (v7.3.1 plus our patches).

The page covers what the board has, the register-level differences between the MT6755 AFE and the upstream MT6797 AFE driver, the MT6351 codec, the clocks and the power domain, the speaker amplifier and the jack, the DAPM routes, and a proposed DT fragment.

Unless a row says otherwise, every value here was read in a vendor source file, in a mainline file, or on the device itself. Rows marked **(inferred)** are my own derivations or interpretations, not values from a source.

## Sources

| Short form | What | Pinned location |
| --- | --- | --- |
| **[L]** | Live DT, read from `/proc/device-tree` on the running stock system | `work/live.dts` (line numbers below), `work/livedt/` |
| **[S]** | Stock DT, decompiled from the boot image (no board overlay) | `work/stock.dts` |
| **[K]** | Stock kernel boot log | `hwinfo/dmesg-boot.txt` |
| **[KR]** | Stock kernel log during playback | `hwinfo/dmesg.txt` |
| **[I]** | Stock kernel image (`Linux version 3.18.119`, built from `.../android10NEW/mt6750_10/kernel-3.18`), read with `strings` | `work/stock-Image` |
| **[V]** | Stock vendor partition, `/etc` read with `debugfs` (not mounted, nothing copied into the repo) | `backup/vendor.bin`: `/etc/audio_param/AudioParamOptions.xml`, `/etc/audio_device.xml` |
| **[D]** | DOOGEE MT6755 kernel, Linux 3.18.35 | `https://github.com/SnowCat6/DOOGEE-kernel-3.18/blob/d58aaff41f5839311e2f2acfafe35365e6e1a72e/<path>` |
| **[M]** | Meizu m681 (M3 Note, MT6755) kernel, Linux 3.10.72 | `https://github.com/meizuosc/m681/blob/30175c6210b12814a84d789b6ce0b996031604aa/<path>` |
| **[ML]** | Mainline Linux. Line numbers are from our tree (`linux/`, v7.3.1). Upstream: `https://github.com/torvalds/linux/blob/v7.3/<path>` | `linux/<path>` |

Vendor files used, all under [D] unless noted:

| Short form | Path |
| --- | --- |
| `D:Afe.h` | `sound/soc/mediatek/mt_soc_audio_6755/AudDrv_Afe.h` (AFE register map) |
| `D:control.c` | `sound/soc/mediatek/mt_soc_audio_6755/mt_soc_afe_control.c` |
| `D:conn.c` | `sound/soc/mediatek/mt_soc_audio_6755/mt_soc_afe_connection.c` (interconnect tables) |
| `D:AudClk.c` | `sound/soc/mediatek/mt_soc_audio_6755/AudDrv_Clk.c` |
| `D:Gpio.c` | `sound/soc/mediatek/mt_soc_audio_6755/AudDrv_Gpio.c` |
| `D:codec.c` | `sound/soc/mediatek/mt_soc_audio_6755/mt_soc_codec_63xx.c` (MT6351 codec) |
| `D:Ana.h` | `sound/soc/mediatek/mt_soc_audio_6755/AudDrv_Ana.h` (MT6351 audio register map) |
| `D:v6797/Afe.h` | `sound/soc/mediatek/mt_soc_audio_6797/AudDrv_Afe.h` (vendor MT6797, for comparison) |
| `D:clk.c` | `drivers/clk/mediatek/clk-mt6755.c` |
| `D:clk.h` | `include/dt-bindings/clock/mt6755-clk.h` |
| `D:pg.c` | `drivers/clk/mediatek/clk-mt6755-pg.c` (SPM MTCMOS) |
| `D:clkbuf.c` | `drivers/misc/mediatek/base/power/mt6755/mt_clkbuf_ctl.c` |
| `D:spm_reg.h` | `drivers/misc/mediatek/base/power/include/spm_v2/mt_spm_reg_mt6755.h` |
| `D:accdet.c`, `D:reg_accdet.h` | `drivers/misc/mediatek/accdet/mt6755/accdet.c`, `.../reg_accdet.h` |
| `D:pinfunc.h` | `arch/arm64/boot/dts/mt6755-pinfunc.h` |
| `D:vz6750.dts` | `arch/arm64/boot/dts/vz6750_66_i_n.dts` (DOOGEE board, used to tell reference defaults from board choices) |
| `M:upmu_hw.h` | `drivers/misc/mediatek/mach/mt6755/include/mach/upmu_hw.h` (MT6351 register addresses) |

[M] has the same `mt_soc_audio_6755` driver. Its `AudDrv_Afe.h` gives every register offset identical to `D:Afe.h` (checked by script), and its `mt_soc_afe_connection.c` has the same `mConnectionReg` table.

The stock kernel runs this same driver family. [I] contains only `mt_soc_codec_63xx` and none of `mt_soc_codec_6353`, and the `[name:mt_soc_*&]` tags in [I] match the file names of `mt_soc_audio_6755`. The stock build is newer than [D]: it prints `Aud_Switch_cntr`, which [D] does not, and its DT has `use_ul_260k`, which [D] never reads. So [D] is a close reference, not the exact stock source.

## Status (2026-12-17)

Implemented (kernel patches 0118-0121; the `mt6755-pmic.c` regmap bridge is in 0117):

- **SPM AUDIO power domain** (`mediatek,mt6755-audio-pd` in `mt6755-mfg.c`): powers up, status bit 24 set, SRAM banks released, AFE registers readable.
- **PMIC regmap bridge** (`mediatek,mt6351-p25sv1`): the upstream MT6351 codec probes through it; `update_bits` goes through the locked `mt6755_pmic_rmw()`.
- **`mt6351.c` opt-outs**: `mediatek,no-ul-260k` and `mediatek,no-vusb33-ldo-control` (section 3.3 rows 1-2).
- **MT6755 AFE driver** (`sound/soc/mediatek/mt6755/`): DL1, DL2, VUL; IRQ1/2/7; ADDA back end with the MT6755 uplink and the packed interconnect bits of section 2.2. The IRQ handler tests the clear bit, not the enable bit (upstream MT6797 uses the enable shift, wrong for IRQ7).
- **Machine driver** with the `awinic,aw8738` amplifier on GPIO22, card controls and routes of section 6. Jack detection is left out: GPIO2 reads low with nothing known about the plug state, so the polarity is unmeasured.
- GPIO24 (HP de-pop) hogged high. lk already leaves GPIO149-151 in their AUD function (mode 1), the INFRA audio gates open and the muxes on clk26m / syspll1_d4, so no clock code was needed.

Measured:

- The card registers (`mt6755-mt6351`, Playback_1/2, Capture_1) with all codec and AFE controls.
- **Driving the AFE by hand works.** [`scripts/afe-regtest.sh`](../../scripts/afe-regtest.sh) replays a DL1 playback start with `devmem` (memif from lk's idle boot framebuffer, interconnect, DL SRC2, ADDA on, DL1 on, IRQ1): `DL1_CUR` moves, IRQ1 fires at the programmed rate, and everything switches off cleanly.
- **Starting DL1 playback through ALSA hard-hangs the SoC**, even with the codec outputs closed and the amplifier off ([`scripts/audio-steptest.sh`](../../scripts/audio-steptest.sh) dies at step 2; nothing reaches the journal). Mixer routing alone (step 1) is fine.

Not yet known: which part of the ALSA path differs from the hand replay. Candidates: the DMA buffer the driver allocates (the replay used reserved memory at `0x7f1d0000`), the IRQ path with a live substream, or the codec's DAPM writes over the PMIC wrapper. [`scripts/audio-bisect.sh`](../../scripts/audio-bisect.sh) splits open/`hw_params`/`prepare` (stage A) from the stream start (stage B); stage A was the next test when the work stopped. Since the hang-recovery patch, such tests are safe to run unattended: a hang returns to Debian in about 80 s.

## 0. Summary

- **AFE.** The base is `0x11220000` (size 0x1000), the IRQ is GIC SPI 142, level low, and the AFE sits in the SPM AUDIO power domain. It is **not** register-compatible with upstream `mt6797` in three places:
  1. **The interconnect.** MT6755 uses the older packed layout of MT8173 and MT6735. MT6797 uses one register per output.
  2. **The 24-bit memif mode.** MT6755 sets it in the `AFE_MEMIF_PBUF_SIZE` fields. MT6797 uses `AFE_MEMIF_HD_MODE`/`HDALIGN`, which MT6755 does not have.
  3. **The IRQ counters and the uplink (UL) ADDA path.** MT6755 has no `CNT3`/`CNT4` registers, no `ADDA_NEWIF_CFG2`, and no 260 kHz path.

  Memif base/cur/end, `AFE_DAC_CON0/1` rate, channel and enable bits, `AUDIO_TOP_CON0` power-down bits, DL SRC2, `IRQ_MCU_CON` and the IRQ1/2/7 counters are the same. **Minimal path:** a new `sound/soc/mediatek/mt6755/` driver, forked from `mt6797` (about 1 000 lines, reusing `mtk-afe-fe-dai` and `mtk-afe-platform-driver`). A new compatible string inside `mt6797` is not enough.
- **Codec.** Upstream `sound/soc/codecs/mt6351.c` matches the vendor MT6351 register map exactly. It only needs a `regmap` on its parent device. Give it one through a small regmap bridge (`reg_read`/`reg_write`/`reg_update_bits` → `mt6755_pmic_read/write/rmw`), plus two fixes:
  - skip the 260 kHz ANC uplink path on MT6755 (`use_ul_260k = 0` on this board);
  - stop the codec from toggling `VUSB33`, which also powers USB.
- **Speaker.** There is **no I2C amplifier and no I2S/TDM link.** The board has an analog one-wire-mode class-D/K amplifier (AW8736 type) whose enable pin is **GPIO22**. Stock sends **3 pulses** (2 µs low/high) and then waits 35 ms. Mainline `awinic,aw8738` (`sound/soc/codecs/aw8738.c`) does exactly this. The vendor config `MTK_AUDIO_SPEAKER_PATH=int_hp_buf` says the amplifier input is the MT6351 **headphone buffer** (HPL/HPR), not the line-out.
- **Jack.** Plug detection is an EINT on **GPIO2** (level low). The key and microphone detection is the MT6351 ACCDET block (`0x0F46`–`0x0F74`). Phase 1 can use a plain GPIO jack. ACCDET comes later.
- **Clocks and power.** You need:
  - the SPM AUDIO MTCMOS (`0x10006314`, status bit 24, SRAM bits 8–11/12–15; the same as MT6797 and MT8183);
  - the INFRA gates `INFRA_AUDIO` (PDN1 bit 25) and `INFRA_AUDIO_26M_BCLK` (PDN2 bit 4);
  - the TOPCKGEN muxes `audio_sel` (→ clk26m) and `aud_intbus_sel` (→ syspll1_d4).

  The APLLs are not needed for the PMIC (ADDA) path. On the PMIC side, the 26 MHz audio clock comes from the **RF transceiver's clock buffer 4** (stock prints "clkbuf is from RF"), and that buffer has no AP driver in mainline (see section 4.4).
- **Kernel config:** `CONFIG_SOUND` is currently off in `work/out/.config`.

## 1. What the board has (local evidence)

### 1.1 AFE (audio front end) node

| Item | Value | Source |
| --- | --- | --- |
| Compatible (vendor) | `mediatek,mt_soc_pcm_dl1` (label `audgpio`), plus many `mt_soc_*` stub nodes at the same address | [L] L3761-L3786 |
| Register window | `0x11220000`, size `0x1000` (AFE). `audiosys@11220000` with size `0x10000` is the vendor clock provider for the `AUDIO_TOP_CON0` gates | [L] L3761, L3717-L3724 |
| AFE internal SRAM | `0xC000` bytes (vendor buffer pool; not needed with DRAM buffers) | `D:Afe.h` L377 |
| Interrupt | `<GIC_SPI 0x8e IRQ_TYPE_LEVEL_LOW>` = **SPI 142, level low**. Stock maps it to Linux IRQ 174 | [L] L3775; [S] L1469; [K] L745-L747 (`afe_irq_number=174`, `AFE_BASE_PHY=0x11220000`) |
| Clocks (24) | `clock-names` at [L] L3764; phandles at L3783 (`0x25` = audiosys, `0x1e` = scpsys, `0x02` = infrasys `@10001000`, `0x1c` = topckgen, `0x26` = apmixedsys, `0x27` = clk26m). They are decoded in section 4 | [L] L3764, L3783, L2948, L2869, L1545, L3564, L4547 |
| Pin states | `default`, `audpmicclk-mode0/1`, `audi2s1-mode0/1`, `extamp-pullhigh/low`, `extamp2-pullhigh/low`, `rcvspk-pullhigh/low`, `hpdepop-pullhigh/low` | [L] L3777 |

### 1.2 Pins (`pins = <(gpio << 8) | mode>`)

| State | Pin(s) | Meaning | Source |
| --- | --- | --- | --- |
| `audpmicclk-mode1` | GPIO149, GPIO150, GPIO151, mode 1 | `AUD_CLK_MOSI`, `AUD_DAT_MOSI`, `AUD_DAT_MISO`: the AFE↔MT6351 digital audio link | [L] L2365-L2378; `D:pinfunc.h` L893-L905 |
| `audpmicclk-mode0` | the same pins, mode 0 (GPIO), used while audio is off | [L] L2649-L2664 |
| `extamp-pullhigh/low` | **GPIO22** output high/low | [L] L2581-L2584, L2183-L2187 |
| `extamp2-pullhigh/low` | **GPIO21** output high/low | [L] L2300-L2303, L2533-L2537 |
| `rcvspk-pullhigh/low` | GPIO120 output | [L] L2205-L2208, L2037-L2041 |
| `hpdepop-pullhigh/low` | GPIO24 output | [L] L2194-L2197, L2692-L2696 |
| `audi2s1-mode1` | GPIO5/6/7 mode 2 = `I2S0_BCK/LRCK/DI` | [L] L1976-L1987; `D:pinfunc.h` L58, L67, L76 |
| ACCDET EINT | GPIO2 (`accdeteint@0`, mode 0, no bias) | [L] L2356-L2359 |

The DOOGEE board has the same `pmicclk`, `rcvspk` (GPIO120) and `hpdepop` (GPIO24) states, but it puts `extamp` on GPIO115 and `extamp2` on GPIO54 (`D:vz6750.dts`). So **GPIO22/GPIO21 are a choice made by our board's ODM**, while GPIO120 and GPIO24 may just be reference-design defaults **(inferred)**.

The I2S0 pins and the `mt_soc_routing_pcm` `i2s1*-gpio` properties ([L] L2996-L3001) are reference leftovers. Nothing on this board uses an external I2S/TDM device: there is no smart-PA I2C client on any bus, and `MTK_SMARTPA_DUMMY_LIB` is empty in [V].

### 1.3 MT6351 codec

- Stock binds `mediatek,mt_soc_codec_63xx` with `use_ul_260k = <0>` and `use_hp_depop_flow = <0>` ([L] L1754-L1758).
- Codec probe logs `clkbuf is from RF, CW00=0x21f` ([K] L810). The PMIC's audio 26 MHz therefore comes from an RF (MT6176) clock buffer, not from the PMIC DCXO (`D:codec.c` L275-L312, L4578; `D:clkbuf.c` L717-L745). The RF buffer setup is `mediatek,clkbuf-config = <2 1 1 1>`, so buffer 4 (audio) is under SW control ([L] L4472-L4476; `D:clkbuf.c` L975-L989; `CLOCK_BUFFER_SW_CONTROL = 1` in `.../mt_clkbuf_ctl.h` L64-L66).
- The codec registers are reached over the PMIC wrapper (stock `Ana_Set_Reg`, PMIC base 0, `D:Ana.h` L69). The ranges are in section 3.1.

### 1.4 Speaker, receiver and headphone path

- **Stock HAL feature options** ([V] `AudioParamOptions.xml`):
  - `MTK_AUDIO_SPEAKER_PATH = int_hp_buf`;
  - `MTK_AUDIO_NUMBER_OF_SPEAKER = 2`;
  - `MTK_AUDIO_NUMBER_OF_MIC = 2`, `MTK_DUAL_MIC_SUPPORT = no`;
  - `SPK_PATH_INT = yes`, `SPK_PATH_LO = no`, `SPK_PATH_HP = no`;
  - `RCV_PATH_INT = yes`.
- **Stock mixer paths** ([V] `audio_device.xml`): `speaker_output` → `Speaker_Amp_Switch`, `headphoneSpeaker_output` → `Headset_Speaker_Amp_Switch`, `ext_speaker_output` → `Ext_Speaker_Amp_Switch`, `headphone_output` → `Audio_Amp_L/R_Switch`.
- **The MT6351 has no speaker amplifier of its own.** The vendor comments "MT6351 has no spk amp output, just LO" (`D:codec.c` L1847). Its outputs are HPL/HPR, HS (receiver) and LOL (line-out).
- **The external amplifier is GPIO-only.** `Ext_Speaker_Amp_Change(true)` drives `extamp` low, waits 1–1.5 ms, then calls `AudDrv_GPIO_EXTAMP_Select(true, 3)`. That sends 3 pulses of 2 µs low / 2 µs high and ends high. It then sleeps 35 ms (`SPK_WARM_UP_TIME`). Turning it off drives the pin low (`D:codec.c` L1924-L2018; `D:Gpio.c` L260-L298). The comment names this sequence `AW8736_MODE3` (`D:codec.c` L1907-L1920). [I] has `Ext_Speaker_Amp_Switch` and the `extamp*` state names, but no `Audio_Speaker_class_Switch`, so `CONFIG_MTK_SPEAKER` is off and the pinctrl path above is the one built in **(inferred from the string set)**.
- **The amplifier input is most likely the headphone buffer (inferred).**
  - `int_hp_buf` points that way.
  - During playback with no headset event in the log, stock powers the HP output stage: `HP_Ana_Switch_to_On`/`_Release` appear on every DL2 playback start ([KR] L409-L415, L733-L734). `HP_Ana_Switch_*` is called from the HP and `Headset_Speaker_Amp_Change` power-up sequences (`D:codec.c` L401-L442, L2124-L2190).
  - Two speakers suggests stereo HPL/HPR into one stereo amplifier, or two mono amplifiers sharing GPIO22. If two mono parts are fitted, GPIO21 (`extamp2`) may enable the second one **(inferred; must be probed)**.
- **HP de-pop switch, GPIO24.** `AudDrv_GPIO_HPDEPOP_Select(true)` drives it **low** ("switch to ground to de pop-noise") during HP power transitions, and `false` drives it **high** ("release to normal output") (`D:Gpio.c` L363-L384; `D:codec.c` L401-L442). The stock build has `CONFIG_MTK_HP_ANASWITCH` ([KR] L414). **(inferred)** If this switch is fitted, GPIO24 must be high for any sound to reach the jack.
- **Receiver/speaker switch, GPIO120** (`rcvspk`): driven high only by the `Receiver_Speaker_Switch` control, which serves the 2-in-1 receiver/speaker option (`D:codec.c` L2048-L2087). A tablet with no earpiece most likely leaves it unconnected **(inferred)**. Keep it low.

### 1.5 Headset detection (ACCDET)

| Item | Value | Source |
| --- | --- | --- |
| Node | `accdet@` `mediatek,mt6755-accdet`, `interrupt-parent` = mt-eic (`0x1a`), `interrupts = <2 IRQ_TYPE_LEVEL_LOW>` → **EINT2 = GPIO2** | [L] L1491-L1510, L3685-L3694 |
| Mode | `accdet-mic-mode = 1` (ACC mode), `accdet-mic-vol = 7`, `accdet-eint-level-pol = 8`, `accdet-plugout-debounce = 0x100` | [L] L1491-L1510 |
| Keys | 3-key thresholds `0 0x50 0xdc 0x190` (stock log: mid 80, up 220, down 400 mV) | [L] L1497; [K] L457-L458 |
| Stock probe | `accdet set EINT finished, accdet_irq=290, headsetdebounce=256000` (so the GPIO EINT mode, `CONFIG_ACCDET_EINT`) | [K] L452-L465 |
| PMIC registers | `ACCDET_CON0` `0x0F46` … `ACCDET_CON24` `0x0F74`; `AUDENC_ANA_CON10` `0x0D1C` (mic bias), `AUDENC_ANA_CON11` `0x0D1E`; AUXADC ch5 `ADC5` `0x0E0A`; `INT_CON0` bits 12-14 | `D:reg_accdet.h` L1-L60; `M:upmu_hw.h` L943-L966, L768-L769, L888; `docs/chips/mt6351.md` L135, L294 |

### 1.6 Microphones

The stock mixer paths ([V] `audio_device.xml`, mapped to upstream `mt6351.c` names in section 6) are:

- `builtin_Mic_SingleMic`: preamp `IN_ADC1`;
- `headset_mic_input`: `IN_ADC2`;
- `builtin_Mic_BackMic` and `Mic2`: `IN_ADC3`.

The board has two built-in microphones (`MTK_AUDIO_NUMBER_OF_MIC=2`) but no dual-mic noise suppression. **(inferred)** `IN_ADC1`/`IN_ADC2`/`IN_ADC3` are the `AIN0`/`AIN1`/`AIN2` inputs of upstream `mt6351.c`, which ties `AIN0` to Mic Bias 0, `AIN1` to Mic Bias 1 plus the DCC pull-high (the headset), and `AIN2` to Mic Bias 2 (`linux/sound/soc/codecs/mt6351.c` L1312-L1333).

## 2. MT6755 AFE vs the upstream MT6797 AFE (register level)

I compared the offsets with a script: `D:Afe.h` (MT6755), `D:v6797/Afe.h` (vendor MT6797) and `linux/sound/soc/mediatek/mt6797/mt6797-reg.h` ([ML]). Upstream MT6797 matches vendor MT6797, so every difference below is an SoC difference.

### 2.1 What is the same (reuse as is)

| Block | Registers | Notes |
| --- | --- | --- |
| Top | `AUDIO_TOP_CON0..3` `0x000-0x00c` | The `AUDIO_TOP_CON0` power-down bits are the same: AFE 2, I2S 6, 22M 8, 24M 9, APLL2_TUNER 18, APLL_TUNER 19, ADC 24, DAC 25, DAC_PREDIS 26, TML 27 (`D:clk.c` L1617-L1626 vs `mt6797-reg.h` L268-L306). Stock sets bit 14 (`APB3_SEL`) at init (`D:AudClk.c` L226, L238). |
| Memif enable/rate/mono | `AFE_DAC_CON0` `0x010`, `AFE_DAC_CON1` `0x014` | CON0 enable bit = block + 1: DL1 1, DL2 2, VUL 3, DAI 4, (bit 5 see below), AWB 6, MOD_DAI 7, DL1_D2 8, VUL_D2 9 (`D:control.c` L1905-L1940 with the `Soc_Aud_Digital_Block` order). CON1 rates: DL1 [3:0], DL2 [7:4], I2S [11:8], AWB [15:12], VUL [19:16], MOD_DAI [31:30]. CON0: VUL_D2 rate [23:20], DAI rate [25:24]. Mono bits: DL1 21, DL2 22, AWB 24, VUL 27, VUL_D2 CON0 bit 10 (`D:control.c` L1025-L1105). All of these match the `mt6797-reg.h` `*_SFT` values (L359-L454). |
| Memif pointers | DL1 `0x040`, DL2 `0x050`, AWB `0x070`, VUL `0x080`, DAI `0x090`, MOD_DAI `0x330`, VUL_D2 `0x350` (BASE/END/CUR at the same +0/+8/+C or +4 offsets) | Identical |
| Upper address bit | `AFE_MEMIF_MSB` `0x0cc` bits 0-8 | Same register. The bit order per memif is in `D:control.c` L3853-L3890. Only needed above 4 GiB. |
| 24-bit output | `AFE_CONN_24BIT` `0x06c` | Same |
| ADDA | `AFE_ADDA_DL_SRC2_CON0/1` `0x108/0x10c`, `UL_SRC_CON0/1` `0x114/0x118`, `TOP_CON0` `0x120`, `UL_DL_CON0` `0x124`, `NEWIF_CFG0/1` `0x138/0x13c`, `PREDIS_CON0/1` `0x260/0x264` | The DL SRC2 setup is the same as upstream (rate << 28, 0x3 << 24, 0x3 << 11, voice bit 5, bit 1; `CON1 = 0xf74f0000`): `D:control.c` L1534-L1575 vs `mt6797-dai-adda.c` L160-L210. Both write `NEWIF_CFG0 = 0x03F87201`. |
| IRQ control | `AFE_IRQ_MCU_CON` `0x3a0`, `STATUS` `0x3a4`, `CLR` `0x3a8`, `CNT1` `0x3ac`, `CNT2` `0x3b0`, `EN` `0x3b4`, `CNT7` `0x3dc` | Same bits: IRQ1 on 0 / rate [7:4], IRQ2 on 1 / rate [11:8], IRQ3 rate [19:16], IRQ7 rate [27:24] / on 14, IRQ5 on 12 (`D:control.c` L2043-L2100 vs `mt6797-reg.h` L639-L700). |
| Sidetone, SGEN, gain 1/2, ASRC, PCM2 | Same offsets | Not needed for the first bring-up. |

### 2.2 What differs

| # | Area | MT6755 | Upstream MT6797 driver | Consequence |
| --- | --- | --- | --- | --- |
| 1 | **Interconnect** | **Packed, MT8173-style.** `AFE_CONN0-4` `0x020-0x030`, `CONN5` `0x05c`, `CONN6` `0x0bc`, `CONN7-10` at **`0x460-0x46c`**. Each (input, output) pair has its own register and bit from a table (`D:conn.c` L118-L330; `D:Afe.h` L419-L423, L444, L455, L621-L624). `0x420/0x438/0x440-0x44c` are `AFE_GAIN1_CONN*`/`AFE_GAIN2_CONN*`, not CONN registers. | One register per output, one bit per input. `AFE_CONN7` = `0x420` … `AFE_CONN29` = `0x4c0` (`mt6797-reg.h` L19-L154, `mt6797-interconnection.h`). | **Every mixer control must be rewritten.** Under the upstream layout, `0x4b8-0x4c0` is `FPGA_CFG2/3/0` on MT6755. The same scheme as upstream MT8173 is confirmed for the pairs below (`linux/sound/soc/mediatek/mt8173/mt8173-afe-pcm.c` L612-L625). |
| 2 | Memif "HD" (24-bit) mode | Fetch format in `AFE_MEMIF_PBUF_SIZE` `0x3d8`, 2 bits per memif: DL1 [17:16], DL2 [19:18], AWB [21:20], VUL [23:22], DL1_D2 [13:12], VUL_D2 [15:14], DAI [25:24], MOD_DAI [27:26]. 0 = 16-bit, 1 = 32-bit word with 24-bit data in the LSBs, 3 = 24-bit data in the MSBs (`D:control.c` L2241-L2315; `mt_soc_digital_type.h` L510-L512). | `AFE_MEMIF_HD_MODE` `0x3f8` and `AFE_MEMIF_HDALIGN` `0x3fc` (absent on MT6755). `runtime_resume` writes `HDALIGN` and `AFE_MEMIF_MSB` bits 22/23 (`mt6797-afe-pcm.c` L673-L704). | Set `hd_reg = AFE_MEMIF_PBUF_SIZE` with the shifts above, or start with S16_LE only (`hd_reg = -1`). For S24_LE, `mtk_memif_set_format()` writes 1, which matches MT6755. S32_LE would need 3, which the common code does not write, so leave it out. Set `hd_align_reg = -1` (upstream MT6797 leaves it at 0, i.e. `AUDIO_TOP_CON0` bit 0 **(inferred side effect)**). Drop the `HDALIGN` and `MSB` bit 22/23 writes. |
| 3 | DL3 | None. `DAC_CON0` bit 5 is "MEM_I2S" (unused). DL1_DATA2 sits at `0x340` instead. | DL3 at `0x360`, enable bit 5, rate in `DAC_CON0` [15:12], mono bit 23 (`mt6797-reg.h` L87, L368-L389, L430). | Drop DL3. Optionally add DL1_D2 (`0x340`; its rate field is unclear in the vendor `SetSampleRate`). |
| 4 | IRQ counters | IRQ1 counter in `CNT1` [19:0] (the vendor writes the whole register). **IRQ3 counter in `CNT1` [31:20]**, IRQ5 in `AFE_IRQ_CNT5` `0x3bc` [17:0], IRQ7 in `CNT7`. No `CNT3`/`CNT4` (`D:control.c` L2103-L2125; `D:Afe.h` L584, L599). | IRQ3 → `AFE_IRQ_MCU_CNT3` `0x3e4`, IRQ4 → `CNT4` `0x3e8`, which MT6755 does not have. | IRQ table: IRQ1, IRQ2, IRQ7. Add IRQ3 only with `cnt_reg = CNT1, shift 20, mask 0xfff`. Drop IRQ4. Keep IRQ1's counter mask at 18 bits (`0x3ffff`), as upstream does, so it does not touch IRQ3's field. |
| 5 | ADDA uplink (UL) | No `AFE_ADDA_NEWIF_CFG2`. UL rate in `UL_SRC_CON0` [18:17] **and** [20:19] (both = voice mode 0-3 for 8/16/32/48 kHz), plus `NEWIF_CFG1` [11:10] = 1 below 48 kHz, 3 at 48 kHz (`D:control.c` L1295-L1320). No 260 kHz ANC/CIC path. | Fixed 260 kHz path: `NEWIF_CFG2[31:28] = 8`, `UL_SRC_CON0` bit 20 = `ul_use_cic_out`, rate in [19:17] (`mt6797-dai-adda.c` L210-L258; `mt6797-reg.h` L62). | Rewrite `mtk_dai_adda_hw_params()` for capture. The codec side must match (section 3.3). |
| 6 | PCM interfaces | `PCM_INTF_CON` `0x530`, `PCM2_INTF_CON` `0x53c` (vendor names) | `PCM_INTF_CON1` `0x530` and `PCM_INTF_CON2` | Leave out the modem PCM DAIs at first. They are for phase 9 (calls). |
| 7 | `AFE_ON_RETM` | `AFE_DAC_CON0` bit 27 is not described in the 6755 header | `runtime_suspend` polls bit 27 up to 100 000 times (`mt6797-afe-pcm.c` L654-L665) | **(inferred)** Keep the poll but bound it; check whether the bit exists on hardware. |
| 8 | `AUDIO_TOP_CON0` bit 2 (`PDN_AFE`) | The vendor ungates it as clock `aud_afe_clk` (`D:clk.c` L1617; `D:AudClk.c` L135, L400) | The upstream driver never writes `PDN_AFE` (it relies on the reset value) | **(inferred)** Clear bit 2 explicitly in `runtime_resume`, and set bit 14 (APB3_SEL) as stock does. |
| 9 | Top-level size | Highest register `0x7d8` (`AFE_ADDA4_ULCF_CFG_30_29`) | `AFE_MAX_REGISTER` = `0x84c` | Use a smaller `max_register`. |

#### Interconnect bits needed for phase 1 (verified in two places)

These come from `D:conn.c` (`mConnectionReg`, `mConnectionbits`) and match upstream MT8173 (`mt8173-afe-pcm.c` L612-L625):

| Path | Input → output | Register | Bit |
| --- | --- | --- | --- |
| DL1 L → ADDA DL L | I05 → O03 | `AFE_CONN1` `0x024` | 21 |
| DL1 R → ADDA DL R | I06 → O04 | `AFE_CONN2` `0x028` | 6 |
| DL2 L → ADDA DL L | I07 → O03 | `AFE_CONN1` `0x024` | 23 |
| DL2 R → ADDA DL R | I08 → O04 | `AFE_CONN2` `0x028` | 8 |
| DL1 L → ADDA DL R (mono duplicate) | I05 → O04 | `AFE_CONN2` `0x028` | 5 |
| ADDA UL L → VUL L | I03 → O09 | `AFE_CONN3` `0x02c` | 0 |
| ADDA UL R → VUL R | I04 → O10 | `AFE_CONN3` `0x02c` | 3 |

(In the table, row I05 gives O03 at `0x24` bit 21 and O04 at `0x28` bit 5; row I06 gives O04 at `0x28` bit 6; row I07 gives O03 at `0x24` bit 23; row I08 gives O04 at `0x28` bit 8; row I03 gives O09 at `0x2C` bit 0; row I04 gives O10 at `0x2C` bit 3.) Use `D:conn.c` for any other pair.

### 2.3 Driver shape

A **new driver, `sound/soc/mediatek/mt6755/`**, forked from `mt6797/`, is the smallest clean path **(inferred)**. A match-data variant inside `mt6797` would have to make the register header, the memif table, the IRQ table, every DAPM mixer and the UL setup conditional. The files:

- `mt6755-reg.h`: written from `D:Afe.h`.
- `mt6755-afe-pcm.c`: memifs DL1, DL2, VUL, AWB, VUL_D2 (VUL12), DAI, MOD_DAI; IRQs 1, 2, 7; the IRQ handler as upstream; `runtime_resume` fixed as in rows 2, 7 and 8; DMA mask 32-bit.
- `mt6755-dai-adda.c`: DL as upstream, UL as in row 5. The mixers use the packed bits above (`SOC_DAPM_SINGLE_AUTODISABLE("DL1_CH1", AFE_CONN1, 21, 1, 0)` and so on).
- `mt6755-dai-hostless.c`: copied, for loopback tests.
- `mt6755-afe-clk.c`: the clock names from section 4.2.
- `mt6755-mt6351.c`: the machine driver (section 6), based on `mt6797-mt6351.c` without the PCM1/2 and Hostless_Speech links.

## 3. MT6351 codec through our PMIC accessors

### 3.1 Register map check

The upstream `sound/soc/codecs/mt6351.h` (L12-L100) uses these PMIC addresses:

- `0x2000-0x2098` (digital `AFE_*` block);
- `0x023A-0x023E` `TOP_CKPDN_CON0` (+SET/CLR);
- `0x029A-0x029E` `TOP_CLKSQ`;
- `0x0800-0x080A` `ZCD_CON0-5`;
- `0x0A00/0x0A02` `LDO_VA18_CON0/1`;
- `0x0A16/0x0A18` `LDO_VUSB33_CON0/1`;
- `0x0CF2-0x0D06` `AUDDEC_ANA_CON0-10`;
- `0x0D08-0x0D20` `AUDENC_ANA_CON0-12`.

Each of these is identical in the MT6755 vendor headers: `D:Ana.h` L70-L525 (`AFE_UL_DL_CON0` = `0x2000`, `AFE_HPANC_CFG0` = `0x2094`, `TOP_CKPDN_CON0` = `0x023A`, `TOP_CLKSQ` = `0x029A`, `ZCD_CON0` = `0x0800`, `LDO_VA18_CON0` = `0x0A00`, `AUDDEC_ANA_CON0` = `0x0CF2`, `AUDENC_ANA_CON0` = `0x0D08`) and `M:upmu_hw.h` L394, L436, L447, L747, L757, L768-L774.

This is expected: the MT6797 and our MT6755 use the same MT6351 die. **The upstream codec driver can be used unchanged at the register level.**

Registers the codec bridge must allow, with accdet added later: `0x0230-0x02A4`, `0x0800-0x080A`, `0x0A00-0x0A18`, `0x0CF2-0x0D28`, `0x0E0A`, `0x0ED8`, `0x0F46-0x0F74`, `0x2000-0x2098`.

### 3.2 Regmap bridge

`mt6351_codec_driver_probe()` takes `dev_get_regmap(pdev->dev.parent, NULL)` (`linux/sound/soc/codecs/mt6351.c` L1450-L1478). Upstream, the parent is the `mt6397` MFD on top of `mtk-pmic-wrap`. Our tree has neither for MT6351. We have `mt6755_pmic_read/write/rmw()` instead (`linux/drivers/soc/mediatek/mt6755-pmic.c` L111-L152), serialised by `pmic_lock`. The bridge:

1. Turn `mt6755-pmic` into (or add next to it) a DT-probed platform driver for a node `pmic { compatible = "mediatek,mt6351-p25sv1"; ... }` **(inferred name)**. Today it registers a plain `platform_device_register_simple("mt6755-pmic", ...)` with no `of_node` (`mt6755-pmic.c` L1519-L1523).
2. In its probe, call `devm_regmap_init(&pdev->dev, NULL, ctx, &cfg)` with:
   - `.reg_bits = 16`, `.val_bits = 16`, `.reg_stride = 2`, `.max_register = 0x20a0`;
   - `.reg_read = mt6755_pmic_read` and `.reg_write = mt6755_pmic_write` through small wrappers;
   - **`.reg_update_bits`** mapped to `mt6755_pmic_rmw(reg, mask, 0, val)`, so that an update is atomic under `pmic_lock`. Our own driver also does read-modify-writes on shared registers (`TOP_CKPDN_CON0` also holds `RG_AUXADC_SMPS_CK_PDN` [9]; see `docs/chips/mt6351.md` L277). A regmap read-then-write across two lock sections could lose a concurrent update;
   - `.cache_type = REGCACHE_NONE`, and `.disable_locking = true` (`pmic_lock` already serialises).
3. Call `devm_of_platform_populate()` so that the child `mediatek,mt6351-sound` node probes with this device as its parent.

### 3.3 Changes needed in `mt6351.c`

| # | Issue | Evidence | Change |
| --- | --- | --- | --- |
| 1 | **The capture path uses the 260 kHz ANC uplink.** `mt_aif_out_event` switches on `AFE_HPANC_CFG0` bits 1/0 for every rate ≤ 48 kHz. | `mt6351.c` L862-L874, L877-L890. This board's stock DT says `use_ul_260k = <0>` ([L] L1756). The vendor 6755 codec only programs `AFE_UL_SRC0_CON0_H` [3:1] and `_L` bit 0 (`D:codec.c` L2914-L2921), and the MT6755 AFE has no 260 kHz path (section 2.2, row 5). | Add an `of_property_read_bool(np, "mediatek,ul-260k")`-style switch, or a compatible match-data flag, that skips the `HPANC_CFG0` writes. **(inferred)** A wrong setting gives silent or garbled capture, not damage. |
| 2 | **`VUSB33` is used as a DAPM supply.** `VUSB33_LDO` clears `LDO_VUSB33_CON0` bit 1 (EN) and sets bit 3 (ON_CTRL, hardware mode) when capture stops. | `mt6351.c` L1209-L1214, L1285-L1286. On our board VUSB33 is the USB PHY supply (`vusb33_fixed`, always on, `mt6750-p25sv1-tablet.dts` L186-L192; `docs/chips/mt6351.md` L459). | Drop the `VUSB33_LDO*` widgets for this board, or turn them into a `regulator` consumer. Until then, capture could cut USB **(inferred)**. |
| 3 | `VA18` is switched the same way | `mt6351.c` L1216-L1220 | Probably harmless (VA18 is the analog/audio LDO), but check what else uses VA18 on this board **(inferred)**. |
| 4 | No HP DC compensation or de-pop | The vendor does `SetDcCompenSation()` and the HP ground switch (`D:codec.c` L2172-L2190) | Polish item. Expect a pop on headphone power-up. |
| 5 | No speaker or amplifier control | | Leave it out of the codec. The amplifier is a separate component (section 5). |

## 4. Clocks and power domains

### 4.1 Vendor clock list, decoded

The order follows `clock-names` in [L] L3764 and `aud_clks[]` in `D:AudClk.c` L134-L158. The IDs come from `D:clk.h`, and the register details from `D:clk.c`.

| Name | Provider / ID | Hardware | Needed for ADDA? |
| --- | --- | --- | --- |
| `aud_afe_clk` | audiosys 1 `AUDIO_AFE` | `AUDIO_TOP_CON0` bit 2 (PDN, no SET/CLR), parent `audio_sel` (`D:clk.c` L1602-L1617) | yes (AFE driver writes the bit) |
| `aud_i2s_clk` | audiosys 2 | `AUDIO_TOP_CON0` bit 6 | no |
| `aud_dac_clk`, `aud_dac_predis_clk`, `aud_adc_clk` | audiosys 8, 9, 7 | `AUDIO_TOP_CON0` bits 25, 26, 24 | yes (DAPM supplies in the ADDA DAI, as upstream) |
| `aud_apll22m_clk`, `aud_apll24m_clk`, `aud_apll1/2_tuner_clk`, `aud_tml_clk` | audiosys 3, 4, 6, 5, 10 | `AUDIO_TOP_CON0` bits 8, 9, 19, 18, 27 | no |
| `aud_apll1/2_div0_clk` | audiosys 11, 12 | `AUDIO_CLK_AUDDIV_0` `0x5a0` bits 0/1 (`D:clk.c` L1608-L1613) | no |
| `scp_sys_aud` | scpsys 9 `SCP_SYS_AUD` (the MTCMOS, see 4.3) | SPM | **yes** (power domain) |
| `aud_infra_clk` | infrasys 48 `INFRA_AUDIO` | INFRACFG_AO `0x10001000`: PDN1 SET `0x88` / CLR `0x8c` / STA `0x94`, **bit 25** (`D:clk.c` L1263-L1267, L1328) | **yes** |
| `aud_peri_26m_clk` | infrasys 55 `INFRA_AUDIO_26M_BCLK` | PDN2 SET `0xa4` / CLR `0xa8` / STA `0xac`, **bit 4** (`D:clk.c` L1268-L1272, L1338) | **yes** (upstream calls it `infra_sys_audio_26m`) |
| `aud_mux1_clk`, `aud_mux2_clk` | topckgen 24/25 `aud_1_sel`/`aud_2_sel` | `CLK_CFG_6` `0xa0` (SET `0xa4`, CLR `0xa8`) bit 16 / bit 24, parents clk26m or apll1/apll2; update bits 25/26 in `0x004` (`D:clk.c` L836-L846, L1027-L1030) | no (I2S only) |
| `top_ad_apll1/2_clk`, `apmixed_apll1/2_clk` | topckgen 33/34, apmixed 9/10 | APLL1 `CON0` `0x1000c2a0` / `PWR_CON0` `0x2b0`; APLL2 `0x2b4` / `0x2c4` (`D:clk.c` L474-L477, L1161-L1162) | no |
| `top_mux_audio_int` | topckgen 18 `aud_intbus_sel` | `CLK_CFG_4` `0x80` (SET `0x84`, CLR `0x88`) [25:24], parents {clk26m, **syspll1_d4**, syspll4_d2}, update bit 18 (`D:clk.c` L795-L799, L1015-L1016) | **yes**. Stock picks syspll1_d4 (`D:AudClk.c` L280-L330) |
| `top_sys_pll1_d4` | topckgen 52 | parent for the line above | yes |
| `top_clk26m_clk` | `clk26m` | fixed | yes |
| *(not in the vendor list)* `audio_sel` | topckgen `TOP_MUX_AUDIO` | `CLK_CFG_4` [17:16], parents {**clk26m**, syspll3_d4, syspll4_d4, syspll1_d16}, update bit 17 (`D:clk.c` L788-L793, L1013-L1014) | **yes**. Upstream MT6797 forces it to clk26m (`mt6797-afe-clk.c` L83-L84) |

Mapping to the upstream MT6797 clock names (`mt6797-afe-clk.c` L25-L31):

| Upstream MT6797 name | MT6755 clock |
| --- | --- |
| `infra_sys_audio_clk` | INFRA_AUDIO |
| `infra_sys_audio_26m` | INFRA_AUDIO_26M_BCLK |
| `mtkaif_26m_clk` | no separate MT6755 gate **(inferred)**; drop it or alias it to the 26M BCLK |
| `top_mux_audio` | audio_sel |
| `top_mux_aud_intbus` | aud_intbus_sel |
| `top_sys_pll3_d4` | not needed |
| `top_sys_pll1_d4` | syspll1_d4 |
| `top_clk26m_clk` | clk26m |

### 4.2 What our tree can offer today

There is no MT6755 clock driver (`docs/chips/mt6755-gpu.md` L209). The GPU glue `mt6755-mfg.c` already claims SPM `0x10006000` and INFRACFG_AO `0x10001000` with `devm_of_iomap` (`linux/drivers/soc/mediatek/mt6755-mfg.c` L202-L204, which requests the regions; `linux/lib/devres.c` `devm_of_iomap` → `devm_ioremap_resource`). A second driver therefore **cannot** map those two regions. Options:

- **Short term (recommended):** extend `mt6755-mfg.c` into a small MT6755 power and clock glue with `#power-domain-cells = <1>` and `#clock-cells = <1>`. Domains: MFG and AUDIO. Clocks: BG3D, INFRA_AUDIO, INFRA_AUDIO_26M_BCLK (simple set/clr gates). Set the two TOPCKGEN muxes once at probe (`CLK_CFG_4`: `audio_sel` = 0 (clk26m), `aud_intbus_sel` = 1 (syspll1_d4), then write bits 17 and 18 to `CLK_CFG_UPDATE` `0x004`), and describe them in DT as fixed clocks. `mt6755-bringup.c` already uses this SET/CLR/UPDATE pattern for `CLK_CFG_7` (`linux/drivers/soc/mediatek/mt6755-bringup.c` L20-L59). This changes the GPU node's references to `<&mfg 0>`.
- **Long term:** a proper `clk-mt6755` (topckgen, infracfg, audiosys) and an MT6755 table in `mtk-pm-domains`, as planned in `docs/chips/mt6755-gpu.md` section 6.

### 4.3 SPM AUDIO power domain

| Item | Value | Source |
| --- | --- | --- |
| `AUDIO_PWR_CON` | SPM + `0x314` | `D:pg.c` L139; `D:spm_reg.h` L157 |
| Status | `PWR_STATUS` `0x180` / `PWR_STATUS_2ND` `0x184`, **bit 24** | `D:pg.c` L178 |
| SRAM | PDN bits [11:8], ACK bits [15:12]; powered on one bit at a time (8, 9, 10, 11), then wait for the ACK to clear | `D:pg.c` L219-L220, L1355-L1361 |
| Bus protect | none in the vendor sequence | `D:pg.c` L1297-L1370 |
| Sequence | on: PWR_ON, PWR_ON_2ND, wait status, clear CLK_DIS, clear ISO, set RST_B, release SRAM. Off: the reverse. | `D:pg.c` L1297-L1370 |
| Mainline twins | MT6797 `audio` domain: `sta_mask BIT(24)`, `ctl_offs 0x314`, SRAM `GENMASK(11,8)` / `GENMASK(15,12)`. MT8183 is the same. | `linux/drivers/pmdomain/mediatek/mtk-scpsys.c` L789-L796; `mt8183-pm-domains.h` L17-L25 |

The SPM project key `POWERON_CONFIG_EN = 0x0b160001` must already be written. `mt6755-mfg.c` and `mt6755-bringup.c` do this.

### 4.4 PMIC-side 26 MHz (open risk)

The MT6351 audio digital block runs from a 26 MHz clock (`CLKSQ` and `AUD_CK` in `TOP_CKPDN_CON0`). The DAPM supplies in `mt6351.c` (L1090-L1110) only gate it inside the PMIC. Its source is the board XO buffer:

- Stock asks for it with `audckbufEnable()` → `clk_buf_ctrl(CLK_BUF_AUDIO, true)`, because this board's buffer comes from the RF chip (`D:codec.c` L275-L312; [K] L810).
- In RF mode, `clk_buf_ctrl()` only records the request (the modem programs the RF buffers over BSI). Only in flight mode does the AP write `SPM_MDBSI_CON` (SPM + `0x404`) bits [2:0] = buffers 2..4 (`D:clkbuf.c` L263-L274, L437-L480; `D:spm_reg.h` L179, L939-L940).

**(inferred)** Under mainline there is no modem, so buffer 4 keeps whatever state lk/preloader left. If the codec gets no clock, set `SPM_MDBSI_CON` bit 2 (the vendor flight-mode path) from the power glue. Check this first (section 7, step 2).

## 5. Speaker amplifier, headphone switch and jack

| Function | Hardware | Mainline handling |
| --- | --- | --- |
| Speaker amplifier enable/mode | **GPIO22**, one-wire pulse mode 3 (2 µs low/high × 3, then held high; warm-up 35 ms; off = low) | `awinic,aw8738` (`linux/sound/soc/codecs/aw8738.c`: the pulse loop at L19-L31, `msleep(40)` at L28; binding `Documentation/devicetree/bindings/sound/awinic,aw8738.yaml`) with `mode-gpios = <&gpio 22 GPIO_ACTIVE_HIGH>`, `awinic,mode = <3>`. Exact part unknown (AW8736-class) **(inferred)**. |
| Second amplifier (if fitted) | GPIO21 (`extamp2`) | A second `awinic,aw8738` instance, only if a probe shows it does something **(inferred)**. |
| HP ground/de-pop switch | GPIO24, high = normal output | `gpio-hog` `output-high` at first. Later a DAPM supply in the machine driver that pulls it low around HP power-up, as stock does **(inferred)**. |
| Receiver switch | GPIO120 | Leave it low (`gpio-hog output-low`) or untouched. |
| Jack plug | GPIO2 / EINT2, `IRQ_TYPE_LEVEL_LOW` (low when plugged, **inferred** from the level and the EINT polarity) | Phase 1: `snd_soc_jack_add_gpios()` in the machine driver (`SND_JACK_HEADPHONE`, `invert` as tested), driving the DAPM pins "Headphone" and "Speaker". Our `pinctrl-mt6755` maps EINT n = GPIO n (`linux/drivers/pinctrl/mediatek/pinctrl-mt6755.c` L1-L11). |
| Headset mic and keys | MT6351 ACCDET (`0x0F46-0x0F74`, AUXADC ch5) | Phase 2: a new `mt6351-accdet` driver modelled on `linux/sound/soc/codecs/mt6359-accdet.c`, over the same regmap. The init values are in `D:accdet.c` L1230-L1290. |

## 6. DAPM routes

These are the machine driver's widgets and routes. The upstream `mt6351.c` widget names come from L1186-L1189 and L1276-L1279. The amplifier's widgets get the `Speaker Amp` prefix.

```c
static const struct snd_soc_dapm_widget mt6755_mt6351_widgets[] = {
	SND_SOC_DAPM_SPK("Speaker", NULL),
	SND_SOC_DAPM_HP("Headphone", NULL),
	SND_SOC_DAPM_MIC("Internal Mic", NULL),
	SND_SOC_DAPM_MIC("Headset Mic", NULL),
	SND_SOC_DAPM_MIC("Back Mic", NULL),		/* second built-in mic (IN_ADC3) */
};

static const struct snd_soc_dapm_route mt6755_mt6351_routes[] = {
	/* headphones */
	{ "Headphone", NULL, "Headphone L" },
	{ "Headphone", NULL, "Headphone R" },
	/* speaker: fed from the HP buffer (int_hp_buf) -- inferred, see 1.4 */
	{ "Speaker Amp IN", NULL, "Headphone L" },
	{ "Speaker Amp IN", NULL, "Headphone R" },
	{ "Speaker", NULL, "Speaker Amp OUT" },
	/* fallback if probing shows the amp sits on line-out:
	 * { "Speaker Amp IN", NULL, "LINEOUT L" }, */
	/* microphones (mic bias is a supply of AINx inside the codec) */
	{ "AIN0", NULL, "Internal Mic" },
	{ "AIN1", NULL, "Headset Mic" },
	{ "AIN2", NULL, "Back Mic" },
};
```

The pins "Speaker", "Headphone" and "Headset Mic" are `snd_soc_dapm_pin_switch` controls. The GPIO jack disables "Speaker" and enables "Headphone" on insertion (via the `snd_soc_jack_pin` list). Default mixer settings for UCM:

| Use | Settings |
| --- | --- |
| Speaker | `HPL Select`/`HPR Select` = `LoudSPK Playback` (the upstream mux has "Open", "LoudSPK Playback", "Audio Playback", "Test Mode", `mt6351.c` L421-L447), `Headphone Volume` as tuned, "Speaker" pin on |
| Headphones | `HPx Select` = `Audio Playback`, "Speaker" pin off |
| Internal mic | `PGA L Select` = AIN0, `ADC L Select` = Left Preamplifier, AFE mixers `VUL_L/R ← ADDA_UL_CH1/2` |
| Headset mic | `PGA L Select` = AIN1 |

AFE side (new driver), with the bits from section 2.2:

- `ADDA_DL_CH1` ← `DL1_CH1` (`CONN1` b21), `DL2_CH1` (`CONN1` b23);
- `ADDA_DL_CH2` ← `DL1_CH2` (`CONN2` b6), `DL1_CH1` (`CONN2` b5), `DL2_CH2` (`CONN2` b8);
- `VUL_CH1` ← `ADDA_UL_CH1` (`CONN3` b0), `VUL_CH2` ← `ADDA_UL_CH2` (`CONN3` b3).

## 7. Minimal bring-up plan

1. **Config.** Enable `SOUND`, `SND`, `SND_SOC`, `SND_SOC_MEDIATEK`, the new `SND_SOC_MT6755` and `SND_SOC_MT6755_MT6351`, `SND_SOC_MT6351` and `SND_SOC_AW8738`. Upstream `SND_SOC_MT6797_MT6351` depends on `MTK_PMIC_WRAP` (`linux/sound/soc/mediatek/Kconfig` L59-L62), so the new machine option must depend on our PMIC glue instead.
2. **Prove the clocks from user space before writing the driver.** Through `/dev/mem` (or a debug sysfs file like `mt6755_pmic/reg`), check:
   - SPM `0x10006180` bit 24 (AUDIO MTCMOS on?);
   - `0x10001094` bit 25 and `0x100010ac` bit 4 (INFRA gates);
   - `0x10000080` (audio muxes);
   - `0x10006404` (`SPM_MDBSI_CON`);
   - PMIC `0x023A` and `0x029A`.

   Then power the domain, ungate, and read `AFE 0x11220000` (`AUDIO_TOP_CON0`), which should not read as 0 or fault.
3. **Power and clock glue** (section 4.2): the AUDIO domain plus 2 INFRA gates, and the mux setup. Optionally set `SPM_MDBSI_CON` bit 2.
4. **PMIC regmap bridge** (section 3.2) and the `mt6351.c` fixes (section 3.3, rows 1-2). Test with the codec's own sine generator (`DAC Select` = `Sgen`, HPL/HPR Select = `LoudSPK Playback`) and GPIO22 pulsed by hand (`gpioset`). This tests codec, headphone buffer and amplifier **without the AFE**, and settles whether the amplifier hangs off HP or LOL.
5. **AFE driver** (section 2.3), with pinctrl `audpmicclk-mode1` (GPIO149-151 function 1) as the `default` state. Test: `aplay` to DL1 → ADDA → headphones; `arecord` from VUL with the internal mic.
6. **Machine driver** plus `aw8738` as an aux device, the GPIO jack and the DAPM routes (section 6). Then a UCM profile for PipeWire (ROADMAP phase 6, item 4).
7. **Later:** ACCDET (headset mic and keys), HP de-pop through GPIO24 and DC compensation, 24-bit memif via `PBUF_SIZE`, BT SCO (BTCVSD at `0x18000000`, IRQ SPI 236, [L] `btcvsd@10001000`; separate from the AFE), FM (merge interface), and the modem PCM DAIs for calls (phase 9).

## 8. Proposed DT fragment (P25sv1)

The cell indices and the new compatibles are **(inferred)** proposals. They depend on the glue in section 4.2.

```dts
#include <dt-bindings/gpio/gpio.h>
#include <dt-bindings/interrupt-controller/irq.h>

/ {
	/* fixed stand-ins until a real topckgen driver exists; the glue sets the muxes */
	aud_mux_clk: aud-mux-clk {		/* audio_sel = clk26m */
		compatible = "fixed-clock";
		#clock-cells = <0>;
		clock-frequency = <26000000>;
		clock-output-names = "audio_sel";
	};

	aud_intbus_clk: aud-intbus-clk {	/* aud_intbus_sel = syspll1_d4 (273 MHz, inferred) */
		compatible = "fixed-clock";
		#clock-cells = <0>;
		clock-frequency = <273000000>;
		clock-output-names = "aud_intbus_sel";
	};

	/*
	 * Existing GPU glue, extended: power domains 0 = MFG, 1 = AUDIO;
	 * clocks 0 = MFG BG3D, 1 = INFRA_AUDIO, 2 = INFRA_AUDIO_26M_BCLK.
	 * (The gpu node then uses <&mfg 0>.)
	 */
	mfg: power-controller@13000000 {
		compatible = "mediatek,mt6755-mfg";
		reg = <0 0x10006000 0 0x1000>, <0 0x10001000 0 0x1000>,
		      <0 0x13000000 0 0x1000>;
		clocks = <&mfg_sel_clk>;
		#clock-cells = <1>;
		#power-domain-cells = <1>;
	};

	afe: audio-controller@11220000 {
		compatible = "mediatek,mt6755-audio";
		reg = <0 0x11220000 0 0x1000>;
		interrupts = <GIC_SPI 142 IRQ_TYPE_LEVEL_LOW>;
		power-domains = <&mfg 1>;
		clocks = <&mfg 1>, <&mfg 2>, <&aud_mux_clk>,
			 <&aud_intbus_clk>, <&clk26m_ref>;
		clock-names = "infra_sys_audio_clk", "infra_sys_audio_26m",
			      "top_mux_audio", "top_mux_aud_intbus",
			      "top_clk26m_clk";
		pinctrl-names = "default";
		pinctrl-0 = <&aud_pmic_pins>;
	};

	/* MT6351 behind the PMIC wrapper, served by the mt6755-pmic regmap bridge */
	pmic: pmic {
		compatible = "mediatek,mt6351-p25sv1";	/* new, mt6755-pmic.c */

		mt6351_snd: audio-codec {
			compatible = "mediatek,mt6351-sound";
			#sound-dai-cells = <0>;
			/* new property, see section 3.3 row 1 */
			mediatek,no-ul-260k;
		};
	};

	speaker_amp: audio-amplifier {
		compatible = "awinic,aw8738";
		mode-gpios = <&gpio 22 GPIO_ACTIVE_HIGH>;
		awinic,mode = <3>;
		sound-name-prefix = "Speaker Amp";
	};

	sound: sound {
		compatible = "mediatek,mt6755-mt6351-sound";	/* new */
		mediatek,platform = <&afe>;
		mediatek,audio-codec = <&mt6351_snd>;
		mediatek,jack-detect-gpios = <&gpio 2 GPIO_ACTIVE_LOW>;	/* polarity to verify */
		audio-aux-devs = <&speaker_amp>;
	};
};

&gpio {
	aud_pmic_pins: aud-pmic-pins {
		pins-aud {
			/* GPIO149 AUD_CLK_MOSI, GPIO150 AUD_DAT_MOSI, GPIO151 AUD_DAT_MISO */
			pinmux = <((149 << 8) | 1)>, <((150 << 8) | 1)>,
				 <((151 << 8) | 1)>;
		};
	};

	hp-depop-hog {
		gpio-hog;
		gpios = <24 GPIO_ACTIVE_HIGH>;
		output-high;			/* release = normal HP output (inferred) */
		line-name = "hp-depop";
	};
};
```

`pinctrl-mt6755` currently supports mux, direction and value only, with numeric pinmux. Pull and drive settings are not available (`pinctrl-mt6755.c` L1-L11). That is enough for these pins.

## 9. Open questions (to check on the device)

1. Is the amplifier fed from HPL/HPR or from LOL? Is it stereo, or two mono parts (does GPIO21 matter)? Settle this with section 7, step 4.
2. Do GPIO24 (de-pop) and GPIO120 (receiver) do anything on this board, and in which state are the headphones silent?
3. Is RF clock buffer 4 running under mainline (`SPM_MDBSI_CON` bit 2)? Does the PMIC's `CLKSQ` see 26 MHz?
4. What is the jack EINT polarity on GPIO2 (plugged = low?), and are ACCDET mic mode 1 (ACC) and mic bias code 7 right for the headset mic?
5. Does `AFE_DAC_CON0` bit 27 (`AFE_ON_RETM`) exist on MT6755? What is the reset value of `AUDIO_TOP_CON0` after MTCMOS power-on?
6. What is the actual syspll1_d4 rate? 273 MHz assumes MAINPLL = 1092 MHz, as on MT6797 **(inferred)**. It only matters if a driver asks for the rate.
