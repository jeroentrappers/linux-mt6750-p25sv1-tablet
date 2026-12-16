# Betterlife touch controller (I2C 0x2c, chip ID 0x43)

Protocol notes for a mainline input driver. Sources:

- **[S1] Allwinner vendor BSP, driver V1.2 (2022-02-28)**, the most complete public copy of the same driver family
  (`bl_ts.c`, `fw_update.c`, `bl_chip_common.h`, `bl_chip_custom.h`, `bl_ts.h`):
  https://github.com/chainsx/linux-sun55iw6-vendor/tree/2cb58eb6c1f50019e3437ca3b60694778723fd0c/bsp/drivers/input/ctp/betterlife_ts
  Line numbers below (`bl_ts.c:NNNN`, `fw_update.c:NNN`) refer to this tree. In `bl_chip_common.h`, line numbers are
  for the file with blank lines removed. Search for the quoted text instead.
- **[S2] HiChip HCD3100 BSP, driver for `BLT1680`/`BLT7406A`**, built with `TS_CHIP = BLT7XX6`, which is the chip
  type whose ID is 0x43:
  https://github.com/tjh-l/HCD3100-8y/tree/3250235b12fe16334a80132f1f35ba03ec27d177/components/kernel/source/drivers/input/tp/blt1680
- **[S3] ZTE UMS9620 kernel 5.4 copy** (older variant, without BLT7XX6, used to cross-check register names and
  timings):
  https://github.com/dikeckaan/zte-ums9620-kernel-5.4.254/tree/b50db5b6224c11db42a246e8fcdaad1e1d59f478/drivers/vendor/common/touchscreen_v2/betterlife_ts
- **[T1] This tablet's stock boot log**, `hwinfo/pstore-stage0-1.txt` (probe), plus `hwinfo/last_kmsg.txt` and
  `hwinfo/dmesg.txt` (touch reports, suspend and resume). The stock driver has debug logging enabled. It reports
  itself as `BTL Driver Version: V1.3<2024/02/27>`.
- **[T2] Strings in the stock kernel** (`backup/boot.bin`, gzip payload at offset 2048, decompressed and run through
  `strings`). They confirm which compile-time options the stock build used.
- **[M] Mainline `edt-ft5x06.c`** (for comparison only):
  https://github.com/torvalds/linux/blob/db76e4b3b62c3466ba829ce49da26324be6ae1f2/drivers/input/touchscreen/edt-ft5x06.c

No public source for the exact V1.3 driver was found. GitHub code search for `btl_get_work_mode` and for the V1.3
version string returns nothing. V1.2 [S1] and the BLT7XX6 build [S2] share all the code paths the tablet's log shows,
except `btl_get_work_mode`.

**Upstream status.** No Betterlife touchscreen driver exists in mainline: the only `betterlife` hit in
`torvalds/linux` is the `TP_BETTERLIFE` name string in `drivers/hid/hid-lenovo-go-s.c`. Web search found no
linux-input patch either. lore.kernel.org could not be searched directly because it serves an anti-bot challenge to
scripts, so a mailing-list submission is not ruled out completely. There is also no `betterlife` vendor prefix in
`vendor-prefixes.yaml`. The vendor drivers use `compatible = "BTL,betterlife_ts"`.

Labels used below: **[source]** means read directly in vendor code, **[tablet]** means observed on this tablet, and
**[inferred]** means my own reading of the evidence, not stated anywhere.

---

## 1. Chip identification

### Chip ID (bootloader command, not a normal register)

The chip ID is not read from the running firmware. The driver puts the controller into its update (bootloader) mode,
sends the flash "read/write register" command for register 0xE7, reads 1 byte, and then leaves update mode. Leaving
update mode resets the chip.

```c
// fw_update.c:117  btl_get_chip_id()
cmd[0] = RW_REGISTER_CMD;     // 0x0a
cmd[1] = ~cmd[0];             // 0xf5
cmd[2] = CHIP_ID_REG;         // 0xe7
SET_WAKEUP_LOW;               // = btl_enter_update_with_i2c()
btl_i2c_transfer(BTL_FLASH_I2C_ADDR, cmd,3,I2C_WRITE);   // write 0a f5 e7 to 0x2c
btl_i2c_transfer(BTL_FLASH_I2C_ADDR, buf,1,I2C_READ);    // read 1 byte from 0x2c
if(*buf == BTL_FLASH_ID) { ... SET_WAKEUP_HIGH; break; } // = btl_exit_update_with_i2c()
```

Constants [source, `bl_chip_common.h`]:

```c
#define BTL_FLASH_I2C_ADDR   0x2c   //7bit addr
RW_REGISTER_CMD = 0x0a,
CHIP_ID_REG     = 0xe7,
```

So the wire sequence for the chip ID is:

1. Enter update mode (see below).
2. Write `0a f5 e7` to 0x2c, then STOP.
3. Read 1 byte from 0x2c. This board returns **0x43**.
4. Exit update mode (see below). This includes a hardware reset.

**Enter update mode, "I2C_UPDATE_MODE_NEW"** (used by BLT7XX6, so by this chip) [source, `fw_update.c:174`]:

```c
unsigned char buf[4] = {0x63, 0x75, 0x69, 0x33};   // "cui3"
// cmd[16] = buf repeated 4 times
btl_i2c_transfer(CTP_SLAVE_ADDR, cmd, sizeof(cmd), I2C_WRITE);  // 16-byte write
MDELAY(50);
```

On the wire this is one 16-byte write to 0x2c: `63 75 69 33` repeated 4 times, followed by 50 ms. The older
"I2C_UPDATE_MODE_OLD" variant writes 200 bytes of `5a a5` instead. **[T2]** shows that the stock kernel uses the NEW
variant. It contains the NEW variant's error string `bl_enter_update_with_i2c failed:send i2c cmd error___`, which
explains the `bl_` name in the original question, and not the OLD variant's `...send 5a a5 error___`.

**Exit update mode** [source, `fw_update.c:228` and `:162`]:

```c
void btl_exit_update_with_i2c(void)
{
	unsigned char cmd[2] = {0x5a, 0xa5};
    MDELAY(20);
	btl_i2c_transfer(CTP_SLAVE_ADDR, cmd, sizeof(cmd), I2C_WRITE);   // write 5a a5
	MDELAY(20);
	btl_ts_reset_wakeup();     // RST high 20 ms, low 20 ms, high 20 ms
	MDELAY(30);
	btl_switch_protocol();     // write 'U','F','O' (55 46 4f), then 30 ms
}
static void btl_switch_protocol(void)
{
    unsigned char cmd[] = {'U', 'F', 'O'};
	ret = btl_i2c_transfer(CTP_SLAVE_ADDR, cmd,sizeof(cmd),I2C_WRITE);
	MDELAY(30);
}
```

### What 0x43 means

In the chip table [S1, S2 `bl_chip_common.h`], 0x43 is `BTL_FLASH_ID` for chip type **`BLT7XX6`**:

```c
#elif(TS_CHIP == BLT7XX6)
#define BTL_ARGUMENT_BASE_OFFSET	0xfc00
#define	MAX_POINT_NUM	10
#define BTL_FLASH_ID	0x43
#define	MAX_FLASH_SIZE	0x10000
#define VERTIFY_START_OFFSET 0x23
#define VERTIFY_END_OFFSET   0x24
#define	FW_CHECKSUM_DELAY_TIME	250
#define CTP_TYPE             SELF_INTERACTIVE_CTP      // = 0x02
#define UPDATE_MODE          I2C_UPDATE_MODE_NEW
```

- `SELF_INTERACTIVE_CTP = 0x02` matches `btl_update_fw:ctpType = 2` in [T1].
- [S2] builds this chip type as `BTL_CHIP_NAME "BLT7406A"`. The directory is called `blt1680`, and the firmware zips
  are named `BLT7XX6_BLT1680_...`. So the part is a BLT7xx6-family self-capacitance plus mutual-capacitance
  ("self interactive") controller with 64 KiB flash.
- [S1] uses a different value of `TS_CHIP` (`BL7XX1`, ID 0x41, `BTL_CHIP_NAME "BL3676"`), but its code is the same.
- The other IDs, for reference: BL6XX0 0x20, BL6XX1 0x21, BL6XX3 0x22, BL6XX8 0x23, BL7XX0 0x40, BL7XX1 0x41,
  BL6XX6 and BL7XX3 0x42, BLM18 0x60, and BL8XXX_60/61/63 0x05/0x06/0x04.

The stock log [T1] uses the format `chipID = %x`, so "43" is hex:

```
btl_get_chip_id:buf = 43
I2C communication success:chipID = 43!
```

The probe accepts the chip only if the value equals `BTL_FLASH_ID` [source, `bl_ts.c` probe]:
`else if(ts->chipInfo.chipID != BTL_FLASH_ID) { BTL_ERROR("Please specify the IC model:0x%x!", ...); ret = -1; ... }`

### Work mode

`WORK_MODE_REG = 0x00` [source, `enum fw_reg`], with values `NORMAL_MODE = 0x00` and `FACTORY_MODE = 0x40`
[source, `enum work_mode`]. The stock V1.3 driver calls `btl_get_work_mode` before `btl_get_chip_id`, and on this
tablet it logs `btl_get_work_mode:buf = 0` [T1]. Its strings [T2] (`btl_get_work_mode:i2c write error___` and
`...:i2c read error___`) show a separate write followed by a read, as in `btl_read_fw()`.
**[inferred]** It writes register byte 0x00, then reads 1 byte, and 0 means normal (running firmware) mode. This is
the cheap presence and mode check to use in a mainline probe, because it does not need the bootloader.

### Other identification registers (normal mode, via `btl_read_fw`) [source, `enum fw_reg`, `fw_update.c:274+`]

| Reg | Name | Read | Meaning |
|---|---|---|---|
| 0xB6 | `BTL_FWVER_PJ_ID_REG` | 3 bytes | firmware version, argument (config) version, project ID. This board: `fwID=1 argID=8 prjID=1` [T1] |
| 0xB5 | `BTL_PRJ_ID_REG` | 1 | project ID (COB projects) |
| 0xB4 | `BTL_PRJ_INFO_REG` | 8 | project info string (`PROJECT_INFO_LEN 8`) |
| 0xB8 | `BTL_CHIP_ID_REG` | – | defined but not used by the probe |
| 0x33 | `COB_ID_REG` | 6 | COB ID (self-capacitance CTP only) |
| 0xEE | `BTL_PROTECT_REG` | 1 | 0x55 = firmware write-protected (skips auto-update) |
| 0x23 / 0x24 | `BTL_CHANNEL_TX_REG` / `BTL_CHANNEL_RX_REG` | 1 each | channel counts. This board: `tx_channel:26,rx_channel=14` [T1] |
| 0x98 | `RESOLUTION_REG` | – | defined, not used **[inferred: resolution; not verified]** |

---

## 2. Touch report

### Register, length and read

On each interrupt the driver reads from **register 0x01 (`TS_DATA_REG`)**, **`2 + 6 * MAX_POINT_NUM` bytes**, with a
write-then-read (repeated start) transaction [source, `bl_ts.c:2244` `btl_ts_update_data()`]:

```c
u8  cmd = TS_DATA_REG;                       // 0x01
u8  point_data[2 + 6 * MAX_POINT_NUM]={0};
ret = btl_i2c_write_read(ts->client, CTP_SLAVE_ADDR, &cmd, 1, point_data, 2 + 6 * MAX_POINT_NUM);
```

For BLT7XX6, `MAX_POINT_NUM = 10`, so the read is **62 bytes**. **[tablet]** The stock driver logs 10 slots per
report (one real point followed by nine `eventFlag:3, id:15, x:4095, y:4095` entries), so the stock build uses
MAX_POINT_NUM = 10, even if the panel is specified for 5 fingers. Unused slots read as all `0xFF`.

### Layout (buffer index = register address − 1)

| buf idx | reg | Content |
|---|---|---|
| 0 | 0x01 | gesture code. Only used in gesture or suspend mode (`btl_ts_gesture_report(ts->input_dev, point_data[0])`) |
| 1 | 0x02 | `touch_num = point_data[1] & 0x0f` (number of fingers) |
| 2+6i | 0x03+6i | bits 7..6 = event flag, bits 3..0 = X[11:8] |
| 3+6i | 0x04+6i | X[7:0] |
| 4+6i | 0x05+6i | bits 7..4 = touch ID, bits 3..0 = Y[11:8] |
| 5+6i | 0x06+6i | Y[7:0] |
| 6+6i | 0x07+6i | not used by the driver **[inferred: weight or area, as in the FocalTech layout]** |
| 7+6i | 0x08+6i | pressure, only with `BTL_CTP_PRESSURE` (the driver reads `point_data[7]` for the first point only) |

Code [source, `bl_ts.c` `btl_ts_update_data()`]:

```c
touch_num = point_data[1] & 0x0f;
if ((touch_num > MAX_POINT_NUM) || (touch_num == 0))
{
    goto exit_work_func;            // -> btl_release_all_points()
}
#if defined(BTL_CTP_PRESSURE)
pressure = point_data[7];
#endif
for (i = 0; i < MAX_POINT_NUM; i++)
{
	eventFlag = point_data[2 + 6 * i] >> 6;
	id = point_data[4 + 6 * i] >> 4;
	input_x  = ((point_data[2 + 6 * i] & 0x0f) << 8) | point_data[3 + 6 * i];
	input_y  = ((point_data[4 + 6 * i] & 0x0f) << 8) | point_data[5 + 6 * i];
    if((id!=0x0f)&&((eventFlag == CTP_MOVE) || (eventFlag == CTP_DOWN)))
        btl_touch_down(ts, id, input_x, input_y, 1, pressure);
	else if(eventFlag == CTP_UP)
        btl_touch_up(ts, id, input_x, input_y);
}
input_sync(ts->input_dev);
```

Event flag values [source, `ctp_pen_state_enum`]: `CTP_DOWN = 0`, `CTP_UP = 1`, `CTP_MOVE = 2`,
`CTP_RESERVE = 3`. ID 0x0F means an empty slot.

### Lift-off behaviour [tablet]

In the stock logs, the per-point flags seen are 0 (down) and 2 (move) for real points, and 3 for empty slots. No
report with `eventFlag:1` appears (`grep -c "eventFlag:1," last_kmsg.txt` = 0). When the finger lifts, the firmware
raises one more interrupt in which `touch_num == 0`: the driver logs `btl_ts_update_data` but no point lines, then
takes the `exit_work_func` path, which calls `btl_release_all_points()`. Example from `last_kmsg.txt`:

```
[463.294201] ... eventFlag:2, id:0, x:753, y:155
[463.307412] ... btl_ts_irq_handler
[463.307429] ... btl_ts_update_data          <- touch_num == 0: release all
[463.829453] ... btl_ts_irq_handler
[463.835454] ... eventFlag:0, id:0, x:489, y:1001
```

**[inferred]** A mainline driver must therefore treat a frame as the complete set of active contacts. It should
report the valid slots (`id != 0xF`, flag 0 or 2), then call `input_mt_sync_frame()` with
`INPUT_MT_DIRECT | INPUT_MT_DROP_UNUSED` (or with `INPUT_MT_TRACK` and the contact positions), so that slots missing
from a frame, including the `touch_num == 0` frame, are released. It should not rely on UP events.

### Coordinates, rate and IRQ

- The coordinates are 12-bit. The stock probe logs `TP_MAX_X = 800 TP_MAX_Y= 1280` [T1], and the raw values in the
  logs fall inside 0..800 × 0..1280 (for example `x:749, y:163`, `x:489, y:1001`). So the firmware reports panel
  coordinates directly and the driver applies no scaling. The stock driver only defines optional `BOARD_X_POL`,
  `BOARD_Y_POL` and `SWAP_XY` macros [S1 `fw_update.c` header]. **[inferred]** No axis swap is needed for portrait
  800×1280. Confirm on hardware.
- Report rate **[tablet]**: interrupts arrive every ~20 ms while touching (`462.325678`, `.345785`, `.365777`,
  `.385825`), which is about 50 Hz. Each 62-byte read takes ~6 ms on the stock 100 kHz bus.
- IRQ trigger **[source]**: `BTL_IRQ_TAB {IRQF_TRIGGER_FALLING, ...}` with `ts->int_trigger_type = 0`
  (`bl_ts.h:218`, `bl_ts.c:2528`). **[tablet]** `INT trigger type:0` = falling edge. The vendor handler queues a
  work item that disables the IRQ, reads, reports, and re-enables it. A threaded IRQ with `IRQF_ONESHOT` and a
  falling-edge trigger is the mainline equivalent.

### Relation to the FocalTech layout [inferred]

This is the FocalTech FT5x06 register layout: reg 0x01 gesture, reg 0x02 TD_STATUS, 6-byte points from reg 0x03,
event in bits 7..6, ID in bits 7..4 of the third byte, 0xA5 = power mode. Mainline `edt-ft5x06.c` in GENERIC_FT
mode reads from reg 0x00 with `tdata_offset = 3` and `point_len = 6`, and decodes points the same way [M,
`edt_ft5x06_ts_isr()`:
`type = buf[0] >> 6; x = get_unaligned_be16(buf) & 0x0fff; y = get_unaligned_be16(buf + 2) & 0x0fff; id = (buf[2] >> 4) & 0x0f;`].
It is still **not a safe drop-in**, for two reasons:

1. It never looks at the finger count, and it releases a slot only on an explicit UP (type 1), which this firmware
   does not appear to send. The result would be stuck touches.
2. `edt_ft5x06_ts_identify()` probes registers 0xBB (22 bytes), 0xA6 and 0xA8 and picks a variant from the value at
   0xA8. Nothing says what this firmware returns there.

A small dedicated driver is the safer route.

---

## 3. Power-up / reset sequence

### Stock tablet [tablet]

The stock V1.3 driver controls the supply itself (`btl_vcc_off` / `btl_vcc_on`). It gets regulator `vtouch`, which
the MT6351 PMIC provides as **`vldo28`**:

```
sysfs: cannot create duplicate filename '/devices/platform/mt-pmic/regulator/regulator.29/soc:touch-vtouch'
vldo28: could not add device link soc:touch err -17
```

[T2] contains `Failed to set vcc voltage`, so the driver also sets a voltage. [S3] sets 2.8 V:
`regulator_set_voltage(ts->vcc, 2800000, 2800000)`. **[inferred]** VCC = VLDO28 at 2.8 V. No separate IOVCC was seen.

Timeline from [T1]:

```
0.866  btl_ts_probe start; "TP_MAX_X = 800 TP_MAX_Y= 1280 rst = 10 int = 1"
0.884  btl_vcc_off (ts->vcc_status = 0)
0.944  btl_vcc_on                       (+60 ms off time)
1.114  btl_get_work_mode -> 0           (+170 ms after VCC on, reset pulse included)
1.115  btl_get_chip_id ... 1.175 buf = 43
1.404  chipID = 43 OK                   (+230 ms: exit-update with reset + "UFO")
1.404..1.975 auto-update check -> NONE_UPDATE
1.995  IRQ requested (falling), enabled; ESD + charge watchdogs started
2.006  btl_get_basic_chip_info: tx 26, rx 14
```

(`rst = 10 int = 1` are MediaTek `tpd` pinctrl or GPIO indices from the stock DT, not necessarily SoC GPIO numbers.)

### Power-on code [source, `bl_ts.c:416` `btl_power_on()`]

Without `BTL_IOVCC_SUPPORT`:

```c
btl_gpio_output(ts, 0);        // RST = 0 and INT driven 0
MDELAY(10);
btl_vcc_off(client);           // VCC off
MDELAY(50);
btl_vcc_on(client);            // VCC on
MDELAY(20);
btl_gpio_output(ts, 1);        // RST = 1 and INT driven 1
MDELAY(20);
BTL_GPIO_AS_INT(ts->irq_gpio_number);   // INT back to input
MDELAY(10);
```

The probe then calls the reset pulse [source, `bl_ts.c:238`]:

```c
void btl_ts_reset_wakeup(void)
{
	BTL_GPIO_OUTPUT(ts->reset_gpio_number, 1);  msleep(20);
	BTL_GPIO_OUTPUT(ts->reset_gpio_number, 0);  msleep(20);
	BTL_GPIO_OUTPUT(ts->reset_gpio_number, 1);  msleep(20);
}
```

[S2] has the same 20/20/20 ms timings. [S3] uses 10/10/20 ms and adds `msleep(20)` after the reset in its probe.
The reset is **active low**: low holds the chip in reset, high releases it.

### Probe order in the vendor code [source, `bl_ts.c` `btl_ts_probe()`]

1. Power on (above), then `btl_ts_reset_wakeup()`.
2. (V1.3 only) `btl_get_work_mode()`: read reg 0x00. **[inferred]**
3. `btl_get_chip_id()`: enter update mode, read ID, exit update mode. The exit includes `5a a5`, a reset pulse and
   `"UFO"`.
4. `btl_auto_update_fw()`: protect flag, version, checksum. It does not write flash when unchanged (section 5).
5. Register the input device, request the falling-edge IRQ and enable it.
6. Start the ESD watchdog and the charger watchdog (stock build: both enabled, from the "started" lines in [T1]).
7. `btl_get_basic_chip_info()`: read reg 0x24 (RX) and 0x23 (TX) channel counts.

### What must be written before reports start?

- **Nothing is required from the normal-mode register map.** After a reset, the resume path (below) only resets the
  chip and does a 1-byte write of `0x01` (`btl_i2c_test()`, which just sets the register pointer and checks for an
  ACK), then enables the IRQ. Touch reports work after resume on the stock tablet [tablet: touches at 462.3 s after
  `System resume coplete!` at 461.65 s].
- **Leaving update mode:** if the driver entered update mode (chip ID or flash access), it must run the exit
  sequence: `5a a5`, 20 ms, reset pulse, 30 ms, `55 46 4f` ("UFO"), 30 ms. **[inferred]** The meaning of "UFO"
  (`btl_switch_protocol`) is undocumented. Resume does not send it, so it does not seem to be needed after a plain
  reset. It is probably needed only after the bootloader has run. Because the stock probe always sends it once,
  sending it once in probe after the reset copies stock behaviour.
- **AC_REG (0x8B, charger mode)** is not part of bring-up. The stock build enables `BTL_CHARGE_PROTECT_SUPPORT`
  ([T1] `btl_charge_switch ... started`, [T2] `obtain value of AC_REG error!`). A 3-second delayed work item reads
  0x8B and, if it differs from the charger state, writes `8b <state>` and reads it back
  [source, `bl_ts.c:2048`]:

  ```c
  unsigned char cmdCharge[2] = {AC_REG, 0x00};
  chrStatus = btl_get_charge_status();          // 1 = charging, 0 = not
  btl_i2c_write_read(ts->client,CTP_SLAVE_ADDR, cmdCharge, 1, &buf,sizeof(buf));
  if(chrStatus != buf) { cmdCharge[1] = chrStatus; btl_i2c_write(ts->client, CTP_SLAVE_ADDR, cmdCharge, 2); ... }
  ```

  [T1] logs `DisCharging!` every 3 s, so the value written on this tablet is 0. **[inferred]** Writing `8b 01` while
  a charger is connected enables a charger-noise filter. This is optional: a power-supply notifier could drive it
  later.
- **ESD watchdog** (optional) [source, `bl_ts.c:1947`]: every 3 s it reads 4 bytes from **0xF9** (`BTL_ESD_REG`). If
  the read fails, or the 4 bytes equal the previous read, it calls `btl_esd_recovery()`, a power and reset cycle.
  [tablet] The values increase: `90 0 0 0`, `26 1 0 0`, `bc 1 0 0`, `52 2 0 0` (about 0x96 per 3 s).
  **[inferred]** This is a little-endian frame or tick counter, roughly 50 per second.

---

## 4. Suspend / resume

### Sleep command [source, `bl_ts.c:3193` `btl_enter_sleep()`]

```c
unsigned char cmd[]={LPM_REG,0x03};      // write a5 03
ret = btl_i2c_write(ts->client, CTP_SLAVE_ADDR, cmd, 2);
msleep(20);
```

`LPM_REG = 0xa5`, with `enum lpm { ACTIVE_MODE = 0, MONITOR_MODE = 1, STANDBY_MODE = 2, SLEEP_MODE = 3, GESTURE_MODE = 4 }`.
Suspend [source, `bl_ts.c:3237`] stops the ESD and charger work, sends `a5 03`, cancels work, drives the wakeup
(reset) GPIO low (`ctp_wakeup(0, 0)` in the Allwinner port), disables the IRQ, and releases all points. The
Allwinner port then also turns off the LDO.

[tablet] The stock suspend logs `btl_enter_sleep` → `BTL send sleep cmd success.` after ~22 ms → `btl_irq_disable`
→ `System suspend.`. No `btl_vcc_off` appears, so the stock MTK build keeps VCC on during suspend.

### Wake [source, `bl_ts.c:3293` `btl_exit_sleep()` and `btl_wakeup_sleep()`]

```c
btl_ts_reset_wakeup();        // RST 1 (20 ms), 0 (20 ms), 1 (20 ms)
ret = btl_i2c_test();         // write single byte 0x01 to 0x2c (ACK check)
usleep_range(10000, 11000);
btl_irq_enable(ts);
```

Sleep mode is left only by a hardware reset. There is no "wake" register write. [tablet] `btl_wakeup_sleep` to
`BTL wakeup sleep success.` takes 83 to 88 ms, and the first touch interrupt follows straight away.

Gesture wake (`BTL_GESTURE_REG 0xD0`, write `d0 01` / `d0 00`) exists in the source but is not enabled in the stock
build: suspend called `btl_enter_sleep`, not `btl_gesture_mode_enter`.

**[inferred] Mainline mapping:** in suspend, write `a5 03`, disable the IRQ, and optionally assert reset or disable
the regulator. In resume, enable the regulator if it was disabled (wait ≥ 20 ms), pulse reset (assert 20 ms,
deassert, wait ≥ 20 to 60 ms), check for an ACK, then enable the IRQ.

---

## 5. Firmware storage and auto-update

- **Firmware is in on-chip flash.** The chip boots and reports from flash. The host never uploads firmware at boot.
  BLT7XX6 has `MAX_FLASH_SIZE 0x10000` (64 KiB), and its configuration ("argument") block is at
  `BTL_ARGUMENT_BASE_OFFSET 0xfc00` [source]. The stock kernel embeds an image (`fwbin`, `fwLen = b1c0` = 45 504
  bytes [T1]) only so that it can reflash when the version or checksum differs.
- **The stock auto-update on this tablet is a no-op** [T1]:

  ```
  btl_update_fw_for_self_interactive_ctp:ret=0 fwID=1 argID=8 prjID=1
  isBlank = 0  ver1 = 1 ver2 = 8 binVer1 = 1 binVer2 = 8 specificAddr = 0
  fw_checksum = 0x85f8,fw_bin_checksum = 0x85f8___
  Update case 4:NONE_UPDATE
  ```

- **The decision logic** [source, `fw_update.c:1426`, `:1244`]:
  1. If `btl_get_protect_flag()` (reg 0xEE == 0x55) is set and the image is the built-in header, return without
     doing anything. On this tablet the flag was read but `protectFlag = ...` was not logged, so it is not 0x55.
  2. Read 0xB6 (3 bytes). The chip counts as "blank" if the read fails, if byte 0 is 0x00, 0xFF or 0xB6, or if
     `btl_read_flash_vertify()` fails. That check enters update mode, reads 2 bytes of flash at
     0xFC00 + 0x23 = 0xFC23, compares them with the image (`aa 55` here [T1]), and exits update mode.
  3. Otherwise it compares the firmware and argument versions and the checksum. To get the checksum it writes
     `8a aa` (`CHECKSUM_CAL_REG`, `CHECKSUM_CAL`), waits 250 ms, and reads 3 bytes from reg 0x3F: byte 0 = 0x01 when
     ready, bytes 1..2 = checksum, big-endian. It retries up to 5 × 50 ms. A flash is triggered only if something
     differs.
- **Skipping auto-update is safe [inferred, high confidence]:** the firmware on this unit already matches the stock
  image (same version 1/8, same checksum 0x85F8), and the chip reports from flash without host help. A mainline
  driver needs no firmware file. The one risk is a chip left blank or half-flashed, for example after an interrupted
  update. That chip would not ACK normal reads, or reg 0xB6 would read 0x00 or 0xFF. Recovery would then need the
  flashing path below with `fwbin` extracted from the stock kernel.
- **Flash protocol, for reference** (all in update mode, at 0x2c) [source, `fw_update.c:604+`]:
  - Erase all: `09 f6`.
  - Write: `0f f0 AH AL EH EL <≤128 data>` (start and end addresses, big-endian, end inclusive), with 5 ms between
    chunks.
  - Read: write `0d f2 AH AL EH EL`, STOP, then read N bytes.
  - Write order: everything up to 0xFC23 first, then 4 verify bytes `ff ff xx xx` at 0xFC23, then the rest. After
    the checksum matches, the real `aa 55` verify bytes are written at 0xFC23.
  - Command bytes: `ERASE_SECTOR_MAIN_CMD 0x06`, `ERASE_ALL_MAIN_CMD 0x09`, `RW_REGISTER_CMD 0x0a`,
    `READ_MAIN_CMD 0x0D`, `WRITE_MAIN_CMD 0x0F`, `WRITE_RAM_CMD 0x11`, `READ_RAM_CMD 0x12`.
    Every command is followed by its bitwise complement.

---

## 6. I2C quirks

- **Address width:** 8-bit register addresses and 8-bit data. Each access is a 1-byte register write optionally
  followed by a read [source, `btl_i2c_write_read()` and `btl_read_fw()`].
- **Normal-mode reads use a repeated start.** `btl_i2c_write_read()` sends a 2-message `i2c_transfer()`
  (write `reg`, then `I2C_M_RD`) [source, `bl_ts.c:43`]:

  ```c
  struct i2c_msg msgs[] = {
      { .addr = addr, .flags = 0, .len = writelen, .buf = writebuf },
      { .addr = client->addr, .flags = I2C_M_RD, .len = readlen, .buf = readbuf },
  };
  ret = i2c_transfer(client->adapter, msgs, 2) == 2 ? 0 : -1;
  ```

  It is used for the touch report, ESD, AC_REG and the channel counts. Plain `i2c_smbus_read_i2c_block_data()` or a
  regmap with `reg_bits = 8` gives the same transaction.
- **Bootloader and firmware-info accesses use a STOP between write and read.** `btl_read_fw()` (regs 0xB6, 0xB5, 0xEE,
  0x3F) and the flash and chip-ID commands go through `btl_i2c_transfer()`, which does two separate `i2c_transfer()`
  calls (write, then read) [source, `fw_update.c:55`, `:75`]. **[inferred]** The normal-mode registers likely accept
  either form. In the bootloader, keep the separate write and read the vendor uses.
- **One address for both modes.** `CTP_SLAVE_ADDR` (normal) and `BTL_FLASH_I2C_ADDR` (bootloader) are both 0x2c on
  this board ([T1] `BTL I2C Address: 0x2c`). In [S2] the normal address is 0x24 and the bootloader stays at 0x2c, so
  some boards use two addresses.
- **Retries:** every vendor transfer is retried up to 3 times.
- **Transfer sizes:** the longest normal read is 62 bytes (10-point report). Writes in update mode are up to 134
  bytes (`6 + FLASH_WSIZE 128`) and 16 bytes for the enter-update magic. Reads in update mode are up to
  `FLASH_RSIZE 128`.
- **DMA:** the stock MTK 3.18 build uses DMA for all transfers, not just firmware. [T2] contains
  `btl [DMA][release] Allocate DMA I2C Buffer release!`, `btl_i2c_write_read:client is Null or readlen > DMA_MAX_LEN`,
  `btl_i2c_write:... writelen > DMA_MAX_LEN` and the symbol `btl_dma_alloct`. This is the legacy MediaTek I2C
  driver's requirement for transfers over 8 bytes. **[inferred]** Mainline `i2c-mt65xx` handles DMA and
  write-then-read internally, so a mainline client driver needs no DMA code. The 62-byte read with repeated start
  must be supported by the adapter, and i2c-mt65xx does support it.
- **Bus speed:** the stock bus runs at 100 kHz. **[inferred]** This comes from the ~6 ms that a 62-byte report read
  takes in [T1] and from the project DT's `clock-frequency = <100000>` on i2c0. No faster speed was tested.

---

## Summary for a mainline driver [inferred]

- **Supplies and GPIOs:** `vcc-supply` = VLDO28 at 2.8 V; reset GPIO `GPIO_ACTIVE_LOW`; IRQ `IRQ_TYPE_EDGE_FALLING`.
- **Probe:**
  1. Enable VCC and wait ≥ 20 ms.
  2. Assert reset for 20 ms, deassert it, and wait 20 to 60 ms.
  3. Read reg 0x00. Expect 0x00.
  4. Optionally read 0xB6 (3 bytes) for the firmware version and 0x23/0x24 for the channel counts.
  5. Optionally do the chip-ID dance (`63 75 69 33` ×4, wait 50 ms, write `0a f5 e7`, read 1 byte = 0x43, write
     `5a a5`, reset, write `UFO`, wait 30 ms).
  6. Request a threaded IRQ.
- **IRQ:** read 62 bytes from reg 0x01 with a repeated start. `n = b[1] & 0x0f`. For each slot `i` in 0..9 with
  `p = &b[2 + 6*i]`: `ev = p[0] >> 6`, `id = p[2] >> 4`, `x = (p[0] & 0x0f) << 8 | p[1]`,
  `y = (p[2] & 0x0f) << 8 | p[3]`. Report a slot when `id < 10` and `ev` is 0 or 2. Then call
  `input_mt_sync_frame()` with `INPUT_MT_DROP_UNUSED` and `input_sync()`. If `n == 0`, release everything.
- **Size:** 800 × 1280, 10 slots (the firmware reports up to 10; the panel spec says 5).
- **Suspend:** write `a5 03`, disable the IRQ, and optionally assert reset. **Resume:** reset pulse, then enable the
  IRQ.
- **No firmware loading.** ESD (0xF9) and charger (0x8B) work are optional extras.
