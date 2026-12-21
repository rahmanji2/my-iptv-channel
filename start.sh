#!/bin/sh
# RS TV — start.sh v2
# লুপে একটা একটা করে মুভি চালায় (concat নয়), তাই প্রতিটা মুভির নাম, পরের মুভি,
# ইন্ট্রো, বিরতি স্লাইড, অডিও নরমালাইজ আর নষ্ট লিংক স্কিপ করা যায়।
#
# Env overrides (Render-এ ডিফল্টই ব্যবহার হয়, লোকাল টেস্টে বদলানো যায়):
#   PLAYLIST=/app/playlist.txt  LIVE_DIR=/usr/share/nginx/html/live
#   ASSET_DIR=/app  INTRO_SECS=5  INTERMISSION_SECS=10  MAX_SECS= (খালি = পুরো মুভি)

export TZ=Asia/Dhaka

PLAYLIST=${PLAYLIST:-/app/playlist.txt}
LIVE_DIR=${LIVE_DIR:-/usr/share/nginx/html/live}
ASSET_DIR=${ASSET_DIR:-/app}
INTRO_SECS=${INTRO_SECS:-5}
INTERMISSION_SECS=${INTERMISSION_SECS:-10}
# MAX_SECS খালি থাকলে পুরো মুভি চলবে; টেস্টে e.g. MAX_SECS=20 দিলে ২০ সেকেন্ড চলবে

log() { echo "[$(date '+%H:%M:%S')] $*"; }

mkdir -p "$LIVE_DIR"

# Nginx থাকলে ব্যাকগ্রাউন্ডে চালাও (লোকাল টেস্টে না থাকলে চুপচাপ এগিয়ে যাও)
if command -v nginx >/dev/null 2>&1; then nginx || true; fi

# লোগো আর ফন্ট ডিকোড করো
base64 -d "$ASSET_DIR/logo.png.b64" > /tmp/logo.png
base64 -d "$ASSET_DIR/font.ttf.b64" > /tmp/font.ttf
FONT=/tmp/font.ttf

# ঘড়ি + তারিখ প্রতি সেকেন্ডে আপডেট করো (ঢাকা সময়), যেমন: 17:30:00  21 Dec 2026
date '+%H:%M:%S  %d %b %Y' > /tmp/clock.txt
( while true; do date '+%H:%M:%S  %d %b %Y' > /tmp/clock.txt; sleep 1; done ) &

# ---------- URL decode + মুভির নাম বের করা ----------

decode_url() {
  _rest=$1
  _out=
  while [ -n "$_rest" ]; do
    _c=${_rest%"${_rest#?}"}
    if [ "$_c" = "%" ]; then
      _hex=${_rest#%}
      _hex=${_hex%"${_hex#??}"}
      _dec=$(printf '%d' "0x$_hex" 2>/dev/null)
      _out="$_out$(printf "\\$(printf '%03o' "$_dec")")"
      _rest=${_rest#%??}
    else
      _out="$_out$_c"
      _rest=${_rest#?}
    fi
  done
  printf '%s' "$_out"
}

# URL থেকে "নাম (সাল)" বের করো, যেমন: Jailer (2023)
parse_name() {
  _u=${1%%\?*}
  _b=${_u##*/}
  _d=$(decode_url "$_b")
  _n=${_d%.*}
  _n=$(printf '%s' "$_n" | sed -E -e 's/\(([0-9]{4}) \)/(\1)/' -e 's/ (1080p|720p|2160p|480p).*//' -e 's/ *\((Hindi Dubbed|Hindi Dub)\)//g' -e 's/ *$//')
  _y=$(printf '%s' "$_n" | grep -oE '\([0-9]{4}\)' | head -1)
  if [ -n "$_y" ]; then
    _base=$(printf '%s' "$_n" | sed -E 's/ \([0-9]{4}\)//' | sed -E 's/ *$//')
    printf '%s %s' "$_base" "$_y"
  else
    printf '%s' "$_n"
  fi
}

# ---------- HLS আউটপুট (৩টা রেজোলিউশন) ----------

# মাস্টার প্লেলিস্ট — প্লেয়ার নেট অনুযায়ী 1080p / 720p / 480p বেছে নেবে
cat > "$LIVE_DIR/stream.m3u8" <<EOF
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
1080.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
720.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1300000,RESOLUTION=854x480
480.m3u8
EOF

# ---------- ইন্ট্রো ক্লিপ বানাও (লোগো, কালো ব্যাকগ্রাউন্ড, ৫ সেকেন্ড) ----------

INTRO_OK=0
if ffmpeg -y -v error \
  -f lavfi -i "color=c=black:s=1920x1080:r=30:d=$INTRO_SECS" \
  -loop 1 -framerate 30 -i /tmp/logo.png \
  -f lavfi -t "$INTRO_SECS" -i anullsrc=r=44100:cl=stereo \
  -filter_complex "[1:v]scale=600:-1[lg];[0:v][lg]overlay=(W-w)/2:(H-h)/2,fade=t=in:st=0:d=1,fade=t=out:st=$((INTRO_SECS - 1)):d=1[v]" \
  -map "[v]" -map 2:a -c:v libx264 -preset ultrafast -pix_fmt yuv420p -c:a aac -b:a 128k -shortest /tmp/intro.mp4
then
  INTRO_OK=1
  log "Intro clip ready: /tmp/intro.mp4 (${INTRO_SECS}s)"
else
  log "WARN: intro build failed, continuing without intro"
fi

# ---------- একটা ভিডিও ফাইলকে ৩ রেজোলিউশনে HLS-এ চালানো ----------

# ইন্ট্রো চালাও (কোনো ওভারলে নেই — ক্লিপের ভেতরেই লোগো আছে)
play_intro() {
  [ "$INTRO_OK" = "1" ] || return 0
  log "INTRO (${INTRO_SECS}s)"
  VIDEO_FILTER='[0:v]split=3[s1][s2][s3];[s1]copy[v1];[s2]scale=1280:720[v2];[s3]scale=854:480[v3]'
  ffmpeg -v error -re -i /tmp/intro.mp4 -filter_complex "$VIDEO_FILTER" \
    -map '[v1]' -map '0:a' -c:v libx264 -preset ultrafast -b:v 4500k -maxrate 4500k -bufsize 9000k -c:a aac -b:a 160k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/1080_%03d.ts" "$LIVE_DIR/1080.m3u8" \
    -map '[v2]' -map '0:a' -c:v libx264 -preset ultrafast -b:v 2500k -maxrate 2500k -bufsize 5000k -c:a aac -b:a 128k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/720_%03d.ts" "$LIVE_DIR/720.m3u8" \
    -map '[v3]' -map '0:a' -c:v libx264 -preset ultrafast -b:v 1000k -maxrate 1000k -bufsize 2000k -c:a aac -b:a 96k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/480_%03d.ts" "$LIVE_DIR/480.m3u8"
  return 0
}

# বিরতি স্লাইড চালাও — "পরের মুভি আসছে…" + পরের মুভির নাম (১০ সেকেন্ড)
play_intermission() {
  _nextname=$1
  {
    printf '%s\n' "পরের মুভি আসছে…"
    printf '%s\n' "$_nextname"
  } > /tmp/inter.txt
  log "INTERMISSION (${INTERMISSION_SECS}s) -> $_nextname"
  ffmpeg -v error -re -f lavfi -i "color=c=black:s=1920x1080:r=30:d=$INTERMISSION_SECS" \
    -loop 1 -framerate 30 -i /tmp/logo.png \
    -f lavfi -t "$INTERMISSION_SECS" -i anullsrc=r=44100:cl=stereo \
    -filter_complex "[1:v]scale=300:-1[lg];[0:v][lg]overlay=(W-w)/2:280[bg];[bg]drawtext=fontfile=$FONT:textfile=/tmp/inter.txt:reload=0:fontcolor=white:fontsize=56:box=1:boxcolor=black@0.5:boxborderw=16:x=(w-text_w)/2:y=520[v];[v]split=3[s1][s2][s3];[s1]copy[v1];[s2]scale=1280:720[v2];[s3]scale=854:480[v3]" \
    -map '[v1]' -map 2:a -c:v libx264 -preset ultrafast -b:v 4500k -maxrate 4500k -bufsize 9000k -c:a aac -b:a 160k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/1080_%03d.ts" "$LIVE_DIR/1080.m3u8" \
    -map '[v2]' -map 2:a -c:v libx264 -preset ultrafast -b:v 2500k -maxrate 2500k -bufsize 5000k -c:a aac -b:a 128k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/720_%03d.ts" "$LIVE_DIR/720.m3u8" \
    -map '[v3]' -map 2:a -c:v libx264 -preset ultrafast -b:v 1000k -maxrate 1000k -bufsize 2000k -c:a aac -b:a 96k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/480_%03d.ts" "$LIVE_DIR/480.m3u8"
  return 0
}

# একটা মুভি চালাও — নাম, পরের মুভির নোটিশ, লোগো+ঘড়ি+তারিখ, অডিও নরমালাইজ
play_movie() {
  _url=$1
  _name=$2
  _nextname=$3
  _dur=$4
  _has_audio_in=$5

  printf '%s' "$_name" > /tmp/movie.txt
  printf '%s' "পরের মুভি: $_nextname" > /tmp/next.txt

  # অডিও আছে কিনা — লুপে আগেই ffprobe করা হয়েছে, সেটাই ব্যবহার করো
  _has_audio=$_has_audio_in

  # ভিডিও ফিল্টার: নাম উপরে বামে, পরের মুভি উপরে ডানে (প্রথম ৩০ সেকেন্ড),
  # লোগো উপরে + ঘড়ি/তারিখ নিচে (নিচে বামে)
  if [ "$_has_audio" = "1" ]; then
    # loudnorm + asplit: একই অডিও ৩টা আউটপুটে দিতে asplit লাগে
    _audio_filter='[0:a]loudnorm=I=-16:TP=-1.5:LRA=11,asplit=3[ao1][ao2][ao3];'
    _amap1='[ao1]'; _amap2='[ao2]'; _amap3='[ao3]'
  else
    _audio_filter=''
    _amap1='2:a'; _amap2='2:a'; _amap3='2:a'
    log "NOTE: no audio stream, using silent audio"
  fi

  _filter="[0:v]scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2,format=yuv420p[base];[1:v]scale=-1:82[logo];[base][logo]overlay=20:898[wl];[wl]drawtext=fontfile=$FONT:textfile=/tmp/movie.txt:reload=1:fontcolor=white:fontsize=40:box=1:boxcolor=black@0.5:boxborderw=10:x=20:y=20[wm];[wm]drawtext=fontfile=$FONT:textfile=/tmp/next.txt:reload=1:fontcolor=white:fontsize=36:box=1:boxcolor=black@0.5:boxborderw=10:x=w-tw-20:y=20:enable='lt(t,30)'[wn];[wn]drawtext=fontfile=$FONT:textfile=/tmp/clock.txt:reload=1:fontcolor=white:fontsize=58:box=1:boxcolor=black@0.5:boxborderw=12:x=20:y=990[comp];${_audio_filter}[comp]split=3[s1][s2][s3];[s1]copy[v1];[s2]scale=1280:720[v2];[s3]scale=854:480[v3]"

  if [ -n "$MAX_SECS" ]; then _t_opt="-t $MAX_SECS"; _dur="$MAX_SECS"; else _t_opt=""; fi
  # লোগো/anullsrc ইনপুটও একই সময়ে শেষ হতে হবে, নাহলে ffmpeg কখনো থামবে না
  if [ -n "$_dur" ]; then _in_t="-t $_dur"; _to=""; else _in_t=""; _to="timeout 14400"; fi

  log "NOW PLAYING: $_name"
  _start=$(date +%s)
  # shellcheck disable=SC2086
  $_to ffmpeg -v error -re $_t_opt -protocol_whitelist file,http,https,tcp,tls,httpproxy -i "$_url" \
    -loop 1 $_in_t -framerate 30 -i /tmp/logo.png \
    -f lavfi $_in_t -i anullsrc=r=44100:cl=stereo \
    -filter_complex "$_filter" \
    -map '[v1]' -map "$_amap1" -c:v libx264 -preset ultrafast -b:v 4500k -maxrate 4500k -bufsize 9000k -c:a aac -b:a 160k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/1080_%03d.ts" "$LIVE_DIR/1080.m3u8" \
    -map '[v2]' -map "$_amap2" -c:v libx264 -preset ultrafast -b:v 2500k -maxrate 2500k -bufsize 5000k -c:a aac -b:a 128k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/720_%03d.ts" "$LIVE_DIR/720.m3u8" \
    -map '[v3]' -map "$_amap3" -c:v libx264 -preset ultrafast -b:v 1000k -maxrate 1000k -bufsize 2000k -c:a aac -b:a 96k -ar 44100 -shortest -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments+omit_endlist -hls_segment_filename "$LIVE_DIR/480_%03d.ts" "$LIVE_DIR/480.m3u8"
  _rc=$?
  _elapsed=$(( $(date +%s) - _start ))
  log "ENDED: $_name (rc=$_rc, ${_elapsed}s)"
  if [ "$_rc" != "0" ] && [ "$_elapsed" -lt 10 ]; then
    return 1
  fi
  return 0
}

# ---------- মূল লুপ (নিজে থেকে রিস্টার্ট হয়) ----------

log "RS TV v2 starting — playlist: $PLAYLIST"
fails=0

while true; do
  if [ ! -s "$PLAYLIST" ]; then
    log "WARN: playlist missing/empty: $PLAYLIST — retry in 30s"
    sleep 30
    continue
  fi

  # প্লেলিস্ট পড়ো: file 'URL' লাইন বা সরাসরি URL — দুটোই চলবে
  sed -e "s/^file '//" -e "s/'$//" -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$PLAYLIST" \
    | grep -v '^$' | grep -v '^#' > /tmp/playlist_urls.txt
  _total=$(wc -l < /tmp/playlist_urls.txt)
  if [ "$_total" = "0" ]; then
    log "WARN: no URLs in playlist — retry in 30s"
    sleep 30
    continue
  fi
  log "Playlist loaded: $_total entries"

  _i=1
  _skipped=""
  while [ "$_i" -le "$_total" ]; do
    _url=$(sed -n "${_i}p" /tmp/playlist_urls.txt)
    # পরের মুভি: লিস্টের পরেরটা, তবে এই চক্রে আগেই বাদ পড়া লিংকগুলো এড়িয়ে যাও
    _next_i=$_i
    _tries=0
    while [ "$_tries" -lt "$_total" ]; do
      _next_i=$((_next_i + 1))
      [ "$_next_i" -gt "$_total" ] && _next_i=1
      case " $_skipped " in *" $_next_i "*) ;; *) break;; esac
      _tries=$((_tries + 1))
    done
    _nexturl=$(sed -n "${_next_i}p" /tmp/playlist_urls.txt)
    _name=$(parse_name "$_url")
    _nextname=$(parse_name "$_nexturl")

    # একবার ffprobe: ভিডিও আছে কিনা, অডিও আছে কিনা, দৈর্ঘ্য কত (১৫ সেকেন্ড টাইমআউট)
    _probe=$(timeout 15 ffprobe -v error -show_entries stream=codec_type:format=duration -of csv "$_url" 2>/dev/null)
    if ! printf '%s' "$_probe" | grep -q 'video'; then
      log "SKIP (unreachable/no video): $_url"
      echo "$(date '+%Y-%m-%d %H:%M:%S') SKIP $_url" >> /tmp/rs-tv-skips.log
      _skipped="$_skipped $_i"
      _i=$((_i + 1))
      continue
    fi
    if printf '%s' "$_probe" | grep -q 'audio'; then _has_audio=1; else _has_audio=0; fi
    _dur=$(printf '%s' "$_probe" | grep -oE 'format,[0-9]+(\.[0-9]+)?' | head -1 | sed 's/^format,//' | awk '{printf "%d", ($1+0.999)}')
    case "$_dur" in ""|0) _dur="";; esac

    play_intro
    if play_movie "$_url" "$_name" "$_nextname" "$_dur" "$_has_audio"; then
      fails=0
    else
      fails=$((fails + 1))
      log "WARN: movie exited abnormally fast (consecutive fast fails: $fails)"
      echo "$(date '+%Y-%m-%d %H:%M:%S') FAST-FAIL $_url" >> /tmp/rs-tv-skips.log
      if [ "$fails" -ge 3 ]; then
        log "Too many fast failures, cooling down 15s"
        sleep 15
        fails=0
      fi
    fi

    play_intermission "$_nextname"
    _i=$((_i + 1))
  done

  log "Playlist finished — looping from the start"
  sleep 2
done
