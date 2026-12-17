#!/bin/sh
# Replay an MT6755 AFE DL1 playback start by hand, one register write at a time, each logged and
# synced first, to find the write that hangs the SoC. Run ON the tablet, detached:
#   nohup afe-regtest.sh > /dev/null 2>&1 &
# Needs snd_soc_mt6755_afe loaded (it powers the AUDIO domain and leaves AFE_ON set).
# DMA buffer: lk's boot framebuffer (reserved, idle once the display driver flips its own buffers).
L=/var/log/afe-regtest.log
A=0x11220000
BUF=0x7f1d0000
w() {	# w <offset> <value> <what>
	echo "$(date +%T.%N | cut -c1-12) write $1 = $2  ($3) [was $(busybox devmem $(printf 0x%x $((A + $1))) 32)]" >> $L
	sync
	busybox devmem $(printf 0x%x $((A + $1))) 32 $2
	sleep ${PAUSE:-1}
}
r() { echo "    read $1 = $(busybox devmem $(printf 0x%x $((A + $1))) 32) ($2)" >> $L; sync; }

echo "=== $(date) $(uname -r)" >> $L
r 0x000 AUDIO_TOP_CON0; r 0x010 AFE_DAC_CON0; r 0x014 AFE_DAC_CON1; r 0x3a0 IRQ_MCU_CON
# memif buffer (hw_params)
w 0x040 $BUF "DL1_BASE"
w 0x048 $((BUF + 0xffff)) "DL1_END"
w 0x014 $(( $(busybox devmem $((A + 0x14)) 32) & ~0xf | 10 )) "DAC_CON1 DL1 48 kHz"
# interconnect I05 -> O03, I06 -> O04
w 0x024 $(( $(busybox devmem $((A + 0x24)) 32) | (1 << 21) )) "CONN1 I05->O03"
w 0x028 $(( $(busybox devmem $((A + 0x28)) 32) | (1 << 6) )) "CONN2 I06->O04"
# ADDA BE hw_params
w 0x260 0 "PREDIS_CON0"
w 0x264 0 "PREDIS_CON1"
w 0x10c 0xf74f0000 "DL_SRC2_CON1 gain"
w 0x108 $(( (8 << 28) | (3 << 24) | (3 << 11) | (1 << 1) )) "DL_SRC2_CON0 48k x8, unmute, gain on"
# DAPM supplies: AUDIO_TOP DAC clocks, ADDA on, DL on
w 0x000 $(( $(busybox devmem $A 32) & ~((1 << 25) | (1 << 26)) )) "AUDIO_TOP_CON0 DAC + PREDIS clocks on"
w 0x124 $(( $(busybox devmem $((A + 0x124)) 32) | 1 )) "ADDA_UL_DL_CON0 ADDA on"
w 0x108 $(( $(busybox devmem $((A + 0x108)) 32) | 1 )) "DL_SRC2_CON0 DL on"
# trigger: memif on, then IRQ1
w 0x010 $(( $(busybox devmem $((A + 0x10)) 32) | (1 << 1) )) "DAC_CON0 DL1 on"
r 0x044 "DL1_CUR (moving?)"; sleep 1; r 0x044 "DL1_CUR"
w 0x3ac 4800 "IRQ_MCU_CNT1 (100 ms)"
w 0x3a0 $(( ($(busybox devmem $((A + 0x3a0)) 32) & ~0xf0) | (10 << 4) | 1 )) "IRQ_MCU_CON IRQ1 48 kHz on"
sleep 2
r 0x3a4 IRQ_MCU_STATUS; echo "    asys irqs $(awk '/asys-isr/{print $2}' /proc/interrupts)" >> $L
# undo
w 0x3a0 $(( $(busybox devmem $((A + 0x3a0)) 32) & ~1 )) "IRQ1 off"
w 0x3a8 0x5f "IRQ clear"
w 0x010 $(( $(busybox devmem $((A + 0x10)) 32) & ~(1 << 1) )) "DL1 off"
w 0x108 $(( $(busybox devmem $((A + 0x108)) 32) & ~1 )) "DL off"
echo "=== survived" >> $L; sync
