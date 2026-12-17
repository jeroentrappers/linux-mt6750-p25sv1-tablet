#!/bin/sh
# Staged audio bring-up test, run ON the tablet as root. Each step is logged to
# /var/log/audio-steptest.log and synced before it runs, so after a crash the last line names
# the step that killed the board. Usage: audio-steptest.sh [last-step]  (default: all)
# Steps: 1 routing only, 2 AFE DL1 playback into a muted codec, 3 codec HP buffer (no amp),
#        4 speaker amp, 5 capture (VUL from the internal mic).
L=/var/log/audio-steptest.log
LAST=${1:-5}
step() { echo "$(date +%T) step $1: $2 (irqs $(awk '/asys-isr/{print $2}' /proc/interrupts))" >> $L; sync; }
mx() { amixer -q -c0 sset "$@"; }
play() {	# 2 s of 1 kHz at -12 dBFS, with a hard timeout
	python3 -c 'import math,struct,sys; sys.stdout.buffer.write(b"".join(struct.pack("<hh",v,v) for v in (int(8192*math.sin(2*math.pi*1000*i/48000)) for i in range(96000))))' |
		timeout 6 aplay -q -D hw:0,0 -f S16_LE -r 48000 -c 2 -; echo "aplay exit $?" >> $L; sync
}

echo "=== $(date) $(uname -r)" >> $L; sync
mx 'Speaker' off; mx 'Headphone' off
step 1 "AFE routing DL1 -> ADDA"
mx 'ADDA_DL_CH1 DL1_CH1' on; mx 'ADDA_DL_CH2 DL1_CH2' on; mx 'DAC In Mux' 'Normal Path'
[ "$LAST" -ge 2 ] || exit 0
step 2 "DL1 playback, HP mux open, pins off"
mx 'HPL Mux' Open; mx 'HPR Mux' Open
play
[ "$LAST" -ge 3 ] || exit 0
step 3 "DL1 playback through the HP buffer (headphone pin on, speaker off)"
mx 'HPL Mux' 'Audio Playback'; mx 'HPR Mux' 'Audio Playback'; mx 'Headphone' 6,6; mx 'Headphone' on
play
[ "$LAST" -ge 4 ] || exit 0
step 4 "speaker amp on"
mx 'Speaker' on
play
[ "$LAST" -ge 5 ] || exit 0
step 5 "capture internal mic"
mx 'Speaker' off; mx 'Headphone' off
mx 'UL1_CH1 ADDA_UL_CH1' on; mx 'UL1_CH2 ADDA_UL_CH2' on; mx 'AIF Out Mux' 'Normal Path'
mx 'PGA L Mux' AIN0; mx 'ADC L Mux' 'Left Preamplifier'
timeout 6 arecord -q -D hw:0,2 -f S16_LE -r 48000 -c 2 -d 2 /tmp/rec.wav; echo "arecord exit $?" >> $L
step done "all steps survived"
