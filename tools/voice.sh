#!/usr/bin/env bash
# Makes assets/voice.pcm, the open BIOS's start-up voice (bios/intro.s), from text.
#
#   tools/voice.sh            regenerate assets/voice.pcm
#
# Origin: Flite (CMU's speech synthesiser, BSD-style licence) through ffmpeg's `flite` filter,
# voice "awb", the text below (the full stop makes a short pause); then our own robot effect:
# pitch down to 0.78 (asetrate, which slows it too) and slowed a further 0.92 (atempo), a 45 Hz throb (ring modulation
# mixed 60/40 with the plain voice), a 6 ms metallic echo (a comb), a band limit to what the
# player's 8 kHz carries, and a compressor and limiter so the quiet syllables carry on a small
# speaker; trimmed, then normalised to a peak of -1 dB. Nothing here comes from the console: no
# recording, sample or model of its start-up voice was used (docs/provenance.md). CMU's notices
# for Flite and the awb voice data are in THIRD-PARTY-NOTICES.
#
# The result is 8-bit signed mono PCM at the player's rate, 8013 Hz (crates/obios/src/sound.rs
# RATE), committed so that the build does not need ffmpeg: `obios` encodes it to the player's
# ADPCM (sound.rs `voice`) into a kernel bank. Needs ffmpeg built with libflite.
set -eu
here="$(cd "$(dirname "$0")/.." && pwd)"
text="Completely. Reactivated."
voice=awb
rate=8013

chain="aresample=16000,asetrate=16000*0.78,aresample=16000,atempo=0.92,\
highpass=f=150,\
aeval='val(0)*(0.6+0.4*sin(2*PI*45*t))',\
aecho=0.8:0.6:6:0.35,\
lowpass=f=3300,\
acompressor=threshold=0.08:ratio=6:attack=1:release=60:makeup=3,\
alimiter=limit=0.9:level=0,\
silenceremove=start_periods=1:start_threshold=-45dB,areverse,silenceremove=start_periods=1:start_threshold=-45dB,areverse,\
aresample=$rate"
src="flite=text='$text':voice=$voice"

# Pass 1: the peak after the effect; pass 2: gain it to -1 dB.
peak=$(ffmpeg -nostats -y -f lavfi -i "$src" -af "$chain,volumedetect" -f null - 2>&1 \
  | sed -n 's/.*max_volume: \(-\?[0-9.]*\) dB.*/\1/p')
gain=$(awk -v p="$peak" 'BEGIN { printf "%.2f", -1 - p }')
ffmpeg -loglevel error -y -f lavfi -i "$src" -af "$chain,volume=${gain}dB,apad=pad_dur=0.04" \
  -ac 1 -ar $rate -f s8 "$here/assets/voice.pcm"
echo "assets/voice.pcm: $(stat -c %s "$here/assets/voice.pcm") samples at $rate Hz (peak was $peak dB, gain $gain dB)"
