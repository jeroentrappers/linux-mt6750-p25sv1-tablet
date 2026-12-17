#!/bin/sh
# Bisect the MT6755 playback hang through the ALSA stack. Run ON the tablet, detached.
# Stage A: open + hw_params + prepare (aplay blocks on an empty FIFO before starting).
# Stage B: feed data, so the stream starts.
L=/var/log/audio-bisect.log
log() { echo "$(date +%T.%N | cut -c1-12) $*" >> $L; sync; }
log "=== $(uname -r)"
modprobe snd_soc_mt6755_afe; modprobe snd_soc_mt6351; modprobe snd_soc_aw8738; modprobe mt6755_mt6351
sleep 3
log "card: $(head -1 /proc/asound/cards)"
amixer -q -c0 sset 'Speaker' off; amixer -q -c0 sset 'Headphone' off
amixer -q -c0 sset 'ADDA_DL_CH1 DL1_CH1' on; amixer -q -c0 sset 'ADDA_DL_CH2 DL1_CH2' on
log "routing set"
rm -f /tmp/f; mkfifo /tmp/f
aplay -v -D hw:0,0 -f S16_LE -r 48000 -c 2 /tmp/f > /tmp/aplay.out 2>&1 &
exec 3>/tmp/f
sleep 3
log "stage A done (prepared): $(cat /proc/asound/card0/pcm0p/sub0/status | tr '\n' ' ')"
log "hw_params: $(cat /proc/asound/card0/pcm0p/sub0/hw_params | tr '\n' ' ')"
[ "${1:-B}" = A ] && { exec 3>&-; log "=== stopped after A"; exit 0; }
log "stage B: feeding data"
head -c 192000 /dev/zero >&3
sleep 2
log "stage B running: $(cat /proc/asound/card0/pcm0p/sub0/status | tr '\n' ' ') irqs $(awk '/asys-isr/{print $2}' /proc/interrupts)"
exec 3>&-
sleep 2
log "=== survived"
