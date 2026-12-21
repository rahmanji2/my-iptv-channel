#!/bin/sh

# ঢাকা টাইমজোন — ঘড়িতে বাংলাদেশের সময় দেখাবে
export TZ=Asia/Dhaka

# HLS ফোল্ডার তৈরি
mkdir -p /usr/share/nginx/html/live

# Nginx ওয়েব সার্ভার ব্যাকগ্রাউন্ডে রান
nginx

# লোগো আর টিকার ছবি ডিকোড করো
base64 -d /app/logo.png.b64 > /tmp/logo.png
base64 -d /app/bar.png.b64 > /tmp/bar.png
base64 -d /app/badge.png.b64 > /tmp/badge.png
base64 -d /app/ticker.png.b64 > /tmp/ticker.png
base64 -d /app/font.ttf.b64 > /tmp/font.ttf

# ঘড়ির সময় প্রতি সেকেন্ডে আপডেট করো (ঢাকা সময়)
TZ=Asia/Dhaka date '+%H:%M:%S' > /tmp/clock.txt
( while true; do TZ=Asia/Dhaka date '+%H:%M:%S' > /tmp/clock.txt; sleep 1; done ) &

# মাস্টার প্লেলিস্ট — প্লেয়ার নেট অনুযায়ী 1080p / 720p / 480p বেছে নেবে
cat > /usr/share/nginx/html/live/stream.m3u8 <<EOF
#EXTM3U
#EXT-X-VERSION:3
#EXT-X-STREAM-INF:BANDWIDTH=5000000,RESOLUTION=1920x1080
1080.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=2800000,RESOLUTION=1280x720
720.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=1300000,RESOLUTION=854x480
480.m3u8
EOF

# FFmpeg দিয়ে ২৪/৭ লুপ লাইভ স্ট্রিম — নিচে বামে লোগো + ঢাকার ঘড়ি, স্ক্রলিং টিকার সহ
ffmpeg -re -f concat -safe 0 -protocol_whitelist file,http,https,tcp,tls -stream_loop -1 -i /app/playlist.txt \
  -loop 1 -framerate 30 -i /tmp/logo.png \
  -loop 1 -framerate 30 -i /tmp/bar.png \
  -loop 1 -framerate 30 -i /tmp/badge.png \
  -loop 1 -framerate 30 -i /tmp/ticker.png \
  -filter_complex '[0:v]scale=1920:1080:force_original_aspect_ratio=decrease,pad=1920:1080:(ow-iw)/2:(oh-ih)/2,format=yuv420p[base];[1:v]scale=150:-1[logo];[base][logo]overlay=20:902[wl];[wl][2:v]overlay=0:H-h[wb];[wb][4:v]overlay=x='\''W-mod(t*120,W+w)'\'':y=H-100[wt];[wt][3:v]overlay=0:H-100[wc];[wc]drawtext=fontfile=/tmp/font.ttf:textfile=/tmp/clock.txt:reload=1:fontcolor=white:fontsize=58:box=1:boxcolor=black@0.5:boxborderw=12:x=185:y=898[comp];[comp]split=3[s1][s2][s3];[s1]copy[v1];[s2]scale=1280:720[v2];[s3]scale=854:480[v3]' \
  -map '[v1]' -map '0:a?' -c:v libx264 -preset ultrafast -b:v 4500k -maxrate 4500k -bufsize 9000k -c:a aac -b:a 160k -ar 44100 -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments -hls_segment_filename '/usr/share/nginx/html/live/1080_%03d.ts' /usr/share/nginx/html/live/1080.m3u8 \
  -map '[v2]' -map '0:a?' -c:v libx264 -preset ultrafast -b:v 2500k -maxrate 2500k -bufsize 5000k -c:a aac -b:a 128k -ar 44100 -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments -hls_segment_filename '/usr/share/nginx/html/live/720_%03d.ts' /usr/share/nginx/html/live/720.m3u8 \
  -map '[v3]' -map '0:a?' -c:v libx264 -preset ultrafast -b:v 1000k -maxrate 1000k -bufsize 2000k -c:a aac -b:a 96k -ar 44100 -f hls -hls_time 4 -hls_list_size 5 -hls_flags delete_segments -hls_segment_filename '/usr/share/nginx/html/live/480_%03d.ts' /usr/share/nginx/html/live/480.m3u8
