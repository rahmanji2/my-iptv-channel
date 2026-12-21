FROM alpine:latest

# প্রয়োজনীয় টুল ইনস্টল (tzdata — ঢাকা টাইমজোনের জন্য)
RUN apk update && apk add --no-cache ffmpeg nginx tzdata

ENV TZ=Asia/Dhaka

WORKDIR /app

# ফাইলগুলো কনটেইনারে কপি
COPY playlist.txt /app/playlist.txt
COPY start.sh /app/start.sh
COPY logo.png.b64 /app/logo.png.b64
COPY title.png.b64 /app/title.png.b64
COPY bar.png.b64 /app/bar.png.b64
COPY badge.png.b64 /app/badge.png.b64
COPY ticker.png.b64 /app/ticker.png.b64
COPY font.ttf.b64 /app/font.ttf.b64
RUN chmod +x /app/start.sh

# Nginx কনফিগারেশন
RUN echo 'events {} http { server { listen 8080; location /live { root /usr/share/nginx/html; add_header Access-Control-Allow-Origin *; types { application/vnd.apple.mpegurl m3u8; video/mp2t ts; } } } }' > /etc/nginx/nginx.conf

EXPOSE 8080

CMD ["/app/start.sh"]
