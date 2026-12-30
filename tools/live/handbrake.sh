#!/bin/bash
# tools/live/handbrake.sh OUT_FOLDER [CASE...]: HandBrake 1.12.0 (~/.y700/HandBrakeCLI, the official one) on the tablet, as people use it: reads a film, scales it if wanted, and
# encodes it with the chip (vt_*) or with the processors (x264, x265). A line a case: pictures a second, cores busy, watts, temperature. Then this Mac fetches every
# film into OUT_FOLDER and compares each picture with the source (PSNR; a scaled one with a scaled source). Cases: hd uhd down ten x264 x265 chip (reads with the chip too). About a minute.
set -u
out=$1; shift; mkdir -p "$out"; cases=${*:-hd uhd down ten x264}
here=$(cd "$(dirname "$0")" && pwd); src=$here/../../local/encoder
{ printf 'CASES=%q\n' "$cases"; cat <<'REMOTE'
cd ~/.y700; mkdir -p hb; rm -f hb/*(N)
for c in ${=CASES}; do
  case $c in
    hd)   a=(-i encoder/hd.mov   -e vt_h265 -q 60) ;;
    uhd)  a=(-i encoder/uhd.mov  -e vt_h265 -q 60) ;;
    chip) a=(-i encoder/uhd.mov  -e vt_h265 -q 60 --enable-hw-decoding videotoolbox) ;;
    down) a=(-i encoder/uhd.mov  -e vt_h264 -q 60 -w 1920 -l 1080) ;;
    ten)  a=(-i encoder/hd10.mov -e vt_h265_10bit -q 60) ;;
    x264) a=(-i encoder/hd.mov   -e x264 --encoder-preset fast -q 22) ;;
    x265) a=(-i encoder/hd.mov   -e x265 --encoder-preset fast -q 24) ;;
  esac
  t0=$(perl -MTime::HiRes=time -e 'print time')
  ./HandBrakeCLI "${a[@]}" -o hb/$c.mp4 --crop 0:0:0:0 --non-anamorphic -a none --cfr > /tmp/hb.out 2> /tmp/hb.$c.err < /dev/null &
  P=$!; w=0; n=0; while kill -0 $P 2>/dev/null; do sleep 1; cpu=$(ps -o time= -p $P 2>/dev/null); [ -n "$cpu" ] && last=$cpu; done; wait $P; code=$?
  t1=$(perl -MTime::HiRes=time -e 'print time')
  echo "$c: exit $code, $(perl -ne 'if (/^\[(\d+):(\d+):(\d+)\] (encvt_Init|encx26|x26[45] \[|encx265|.*sync: first pts)/) { $a //= $1*3600+$2*60+$3 } if (/^\[(\d+):(\d+):(\d+)\] work: average/) { $b = $1*3600+$2*60+$3 } $n = $1 if /got (\d+) frames/; END { printf "%d pictures in %d s", $n, $b - $a }' /tmp/hb.$c.err), processor time $last, $(printf '%.1f' $(( t1 - t0 ))) s, $(ls -l hb/$c.mp4 2>/dev/null | awk '{print $5}') bytes; $(sysctl -n debug.baldur_gpu_clock | grep -o 'processors [0-9.]* C, battery [0-9.]* C'); $(grep -i 'vt_init\|VTCompression\|error\|fail' /tmp/hb.$c.err | head -2 | tr '\n' ' ')"
done
REMOTE
} > "${TMPDIR:-/tmp}/hb.$$"
"$here/tablet.sh" "$(cat "${TMPDIR:-/tmp}/hb.$$")"; rm -f "${TMPDIR:-/tmp}/hb.$$"
"$here/tablet.sh" 'cd ~/.y700/hb && tar c *' | tar x -C "$out"
same=setparams=range=tv:color_primaries=bt709:color_trc=bt709:colorspace=bt709     # HandBrake labels its films, the sources have no label: ffmpeg would convert between them
for c in $cases; do
  [ -s "$out/$c.mp4" ] || { echo "$c: no film"; continue; }
  case $c in uhd|down|chip) s=uhd.mov ;; ten) s=hd10.mov ;; *) s=hd.mov ;; esac
  scale=null; [ "$c" = down ] && scale=scale=1920:1080:flags=lanczos
  fmt=yuv420p; [ "$c" = ten ] && fmt=yuv420p10le
  what=$(ffprobe -v error -count_frames -select_streams v -show_entries stream=codec_name,profile,width,height,pix_fmt,nb_read_frames -of csv=p=0 "$out/$c.mp4")
  want=$(ffprobe -v error -count_frames -select_streams v -show_entries stream=nb_read_frames -of csv=p=0 "$src/$s")
  psnr=$(ffmpeg -v info -i "$out/$c.mp4" -i "$src/$s" -lavfi "[0:v]$same,settb=1/30,setpts=N,format=$fmt[a];[1:v]$same,settb=1/30,setpts=N,$scale,format=$fmt[b];[a][b]psnr=stats_file=$out/$c.psnr" -f null - 2>&1 | grep -o 'average:[0-9.inf]* min:[0-9.inf]*')
  echo "$c: $what of $want pictures, $psnr"
done
