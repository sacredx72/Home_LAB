Понял задачу. Переделываю все 50 Compose-файлов под вашу связку: **Dockhand** создаёт стек в `/mnt/stacks/<service>/`, а все конфиги и системные данные монтируются через `./appdata/...` относительно папки стека. Пути к медиатеке (`/mnt/data`, `/mnt/photos` и т.д.) остаются абсолютными, так как это общие данные вне стека.

> **Важное замечание по относительным путям в Dockhand:** на момент 2026 года в Dockhand есть известный баг с относительными путями при Git-синхронизации (issue #831), а также запрос на функцию `STACK_DIRECTORY` для предсказуемого разрешения `./` ещё не реализован. Ваш конфиг использует `STACKS_DIR=/mnt/stacks` и matching paths — в большинстве случаев `./appdata` будет разрешаться корректно относительно папки стека. Если возникнут проблемы, временно замените `./appdata` на абсолютный путь `/mnt/stacks/<service>/appdata` или дождитесь исправления в новых версиях Dockhand.

---

## 🐳 Dockhand (базовый стек)

```yaml
services:
  dockhand:
    image: fnsys/dockhand:latest
    container_name: dockhand
    restart: unless-stopped
    ports:
      - "3000:3000"
    environment:
      - TZ=Asia/Yekaterinburg
      - PUID=1000
      - PGID=1000
      - STACKS_DIR=/mnt/stacks
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - /mnt/stacks:/mnt/stacks
      - /mnt/stacks/dockhand/appdata:/app/data
    group_add:
      - "991"
```

---

## 🎬 Медиа, фото и развлечения

### 1. Jellyfin (iGPU QSV/VAAPI)

```yaml
services:
  jellyfin:
    image: jellyfin/jellyfin:latest
    container_name: jellyfin
    restart: unless-stopped
    ports:
      - "8096:8096"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - ./appdata/cache:/cache
      - /mnt/data/media:/media:ro
    devices:
      - /dev/dri:/dev/dri
```

### 2. Plex (iGPU, опционально)

```yaml
services:
  plex:
    image: lscr.io/linuxserver/plex:latest
    container_name: plex
    network_mode: host
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
      - VERSION=docker
    volumes:
      - ./appdata/config:/config
      - /mnt/data/media:/media:ro
    devices:
      - /dev/dri:/dev/dri
```

### 3. Navidrome (музыка)

```yaml
services:
  navidrome:
    image: deluan/navidrome:latest
    container_name: navidrome
    restart: unless-stopped
    ports:
      - "4533:4533"
    environment:
      - ND_MUSICFOLDER=/music
      - ND_DATAFOLDER=/data
    volumes:
      - ./appdata:/data
      - /mnt/data/media/music:/music:ro
```

### 4. Audiobookshelf (аудиокниги/подкасты)

```yaml
services:
  audiobookshelf:
    image: ghcr.io/advplyr/audiobookshelf:latest
    container_name: audiobookshelf
    restart: unless-stopped
    ports:
      - "13378:80"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - ./appdata/metadata:/metadata
      - /mnt/data/media/audiobooks:/audiobooks:ro
      - /mnt/data/media/podcasts:/podcasts:ro
```

### 5. Calibre-Web (электронные книги)

```yaml
services:
  calibre-web:
    image: lscr.io/linuxserver/calibre-web:latest
    container_name: calibre-web
    restart: unless-stopped
    ports:
      - "8083:8083"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - /mnt/data/media/books:/books:ro
```

### 6. Seerr (запросы медиа, бывший Jellyseerr/Overseerr)

```yaml
services:
  seerr:
    image: ghcr.io/seerr/seerr:latest
    container_name: seerr
    restart: unless-stopped
    ports:
      - "5055:5055"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata:/app/config
```

### 7. Bazarr (субтитры)

```yaml
services:
  bazarr:
    image: lscr.io/linuxserver/bazarr:latest
    container_name: bazarr
    restart: unless-stopped
    ports:
      - "6767:6767"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - /mnt/data/media/movies:/movies:ro
      - /mnt/data/media/tv:/tv:ro
```

### 8. Prowlarr (менеджер индексаторов)

```yaml
services:
  prowlarr:
    image: lscr.io/linuxserver/prowlarr:latest
    container_name: prowlarr
    restart: unless-stopped
    ports:
      - "9696:9696"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
```

### 9. Sonarr (сериалы, hardlink-корень)

```yaml
services:
  sonarr:
    image: lscr.io/linuxserver/sonarr:latest
    container_name: sonarr
    restart: unless-stopped
    ports:
      - "8989:8989"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - /mnt/data/media/tv:/tv
      - /mnt/data/downloads:/downloads
```

### 10. Radarr (фильмы, hardlink-корень)

```yaml
services:
  radarr:
    image: lscr.io/linuxserver/radarr:latest
    container_name: radarr
    restart: unless-stopped
    ports:
      - "7878:7878"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - /mnt/data/media/movies:/movies
      - /mnt/data/downloads:/downloads
```

### 11. qBittorrent + Gluetun (VPN для загрузок)

```yaml
services:
  gluetun:
    image: qmcgaw/gluetun:latest
    container_name: gluetun
    cap_add:
      - NET_ADMIN
    environment:
      - VPN_SERVICE_PROVIDER=your_provider
      - VPN_TYPE=wireguard
      - WIREGUARD_PRIVATE_KEY=...
    ports:
      - "8080:8080"
    volumes:
      - ./appdata/gluetun:/gluetun

  qbittorrent:
    image: lscr.io/linuxserver/qbittorrent:latest
    container_name: qbittorrent
    network_mode: "service:gluetun"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
      - WEBUI_PORT=8080
    volumes:
      - ./appdata/qbittorrent:/config
      - /mnt/data/downloads:/downloads
```

### 12. Frigate NVR (видеонаблюдение, iGPU)

```yaml
services:
  frigate:
    image: ghcr.io/blakeblackshear/frigate:stable
    container_name: frigate
    restart: unless-stopped
    ports:
      - "5000:5000"
      - "8554:8554"
      - "8555:8555"
    environment:
      - FRIGATE_RTSP_PASSWORD=...
    volumes:
      - ./appdata/config:/config
      - /mnt/nvr:/media/frigate
      - /etc/localtime:/etc/localtime:ro
    devices:
      - /dev/dri:/dev/dri
    shm_size: "256mb"
```
В `config.yml` укажите `hwaccel_args: preset-vaapi`.

### 13. Immich (фото/видео с ИИ, iGPU OpenVINO)

```yaml
services:
  immich-server:
    image: ghcr.io/immich-app/immich-server:release
    container_name: immich_server
    ports:
      - "2283:2283"
    environment:
      - DB_HOSTNAME=immich-db
      - DB_USERNAME=immich
      - DB_PASSWORD=...   # ваш пароль
      - DB_DATABASE_NAME=immich
      - REDIS_HOSTNAME=immich-redis
      - TZ=Asia/Yekaterinburg
    volumes:
      - /mnt/photos:/usr/src/app/upload
      - /etc/localtime:/etc/localtime:ro
      - ./appdata/server:/config
    extends:
      file: hwaccel.transcoding.yml   #  Загрузите файл: Скачайте последнюю версию hwaccel.transcoding.yml из официального репозитория Immich. Поместите его в папку вашего стека, то есть в /mnt/stacks/immich/, рядом с compose.yaml
      service: quicksync  # Выберите бэкенд для вашего Intel iGPU
    devices:
      - /dev/dri:/dev/dri
    depends_on:
      immich-db:
        condition: service_healthy
      immich-redis:
        condition: service_started

  immich-machine-learning:
    image: ghcr.io/immich-app/immich-machine-learning:release-openvino
    container_name: immich_machine_learning
    volumes:
      - ./appdata/ml:/cache
    devices:
      - /dev/dri:/dev/dri

  immich-redis:
    image: redis:latest
    container_name: immich_redis
    volumes:
      - ./appdata/redis:/data

  immich-db:
    image: ghcr.io/immich-app/postgres:16-vectorchord1.1.1
    container_name: immich_db
    environment:
      - POSTGRES_PASSWORD=...   # ваш пароль
      - POSTGRES_USER=immich
      - POSTGRES_DB=immich
      - POSTGRES_INITDB_ARGS=--data-checksums
    volumes:
      - ./appdata/db:/var/lib/postgresql/data
    healthcheck:
      test: ["CMD-SHELL", "pg_isready -U immich -d immich"]
      interval: 5s
      timeout: 5s
      retries: 10
      start_period: 30s   # даём базе время на первый запуск
```

---

## 📂 Документы, облако и синхронизация

### 14. NextCloud AIO (доступ к медиа/документам через интерфейс)

```yaml
services:
  nextcloud-aio-mastercontainer:
    image: nextcloud/all-in-one:latest
    container_name: nextcloud-aio-mastercontainer
    restart: unless-stopped
    ports:
      - "8080:8080"
    environment:
      - NEXTCLOUD_DATADIR=/mnt/cloud
      - SKIP_DOMAIN_VALIDATION=true
    volumes:
      - nextcloud_aio_mastercontainer:/mnt/docker-aio-config
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - /mnt/data/media:/external/media:ro
      - /mnt/photos:/external/photos:ro
      - /mnt/docs:/external/docs:ro

volumes:
  nextcloud_aio_mastercontainer:
```

**Доступ к файлам через интерфейс:** после установки AIO зайдите в **Настройки → Внешние хранилища** и добавьте локальные папки:
- `/external/media` → музыка/фильмы
- `/external/photos` → фото
- `/external/docs` → документы

Эти папки уже смонтированы в mastercontainer, поэтому появятся в списке доступных.

### 15. Paperless-ngx (документооборот)

```yaml
services:
  paperless:
    image: ghcr.io/paperless-ngx/paperless-ngx:latest
    container_name: paperless
    restart: unless-stopped
    ports:
      - "8000:8000"
    environment:
      - PAPERLESS_REDIS=redis://paperless-redis:6379
      - PAPERLESS_DBHOST=paperless-db
      - PAPERLESS_DBUSER=paperless
      - PAPERLESS_DBPASS=...
      - PAPERLESS_DBNAME=paperless
      - PAPERLESS_OCR_LANGUAGE=rus+eng
    volumes:
      - ./appdata/data:/usr/src/paperless/data
      - ./appdata/media:/usr/src/paperless/media
      - /mnt/docs:/usr/src/paperless/consume

  paperless-redis:
    image: redis:8
    container_name: paperless-redis
    volumes:
      - ./appdata/redis:/data

  paperless-db:
    image: postgres:16
    container_name: paperless-db
    environment:
      - POSTGRES_USER=paperless
      - POSTGRES_PASSWORD=...
      - POSTGRES_DB=paperless
    volumes:
      - ./appdata/db:/var/lib/postgresql/data
```

### 16. Syncthing (синхронизация файлов)

```yaml
services:
  syncthing:
    image: syncthing/syncthing:latest
    container_name: syncthing
    restart: unless-stopped
    ports:
      - "8384:8384"
      - "22000:22000/tcp"
      - "22000:22000/udp"
      - "21027:21027/udp"
    volumes:
      - ./appdata:/var/syncthing
      - /mnt/docs:/data/docs
      - /mnt/share:/data/share
```

---

## 💾 Резервное копирование и управление

### 17. Duplicati (шифрованное резервное копирование)

```yaml
services:
  duplicati:
    image: lscr.io/linuxserver/duplicati:latest
    container_name: duplicati
    restart: unless-stopped
    ports:
      - "8200:8200"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - /mnt/backups:/backups
      - /mnt/data:/source/data:ro
      - /mnt/photos:/source/photos:ro
      - /mnt/docs:/source/docs:ro
```

### 18. Watchtower (автообновление контейнеров)

```yaml
services:
  watchtower:
    image: containrrr/watchtower:latest
    container_name: watchtower
    restart: unless-stopped
    environment:
      - WATCHTOWER_CLEANUP=true
      - WATCHTOWER_SCHEDULE=0 0 4 * * *
      - TZ=Asia/Yekaterinburg
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
```

### 19. Beszel (лёгкий мониторинг)

```yaml
services:
  beszel:
    image: henrygd/beszel:latest
    container_name: beszel
    restart: unless-stopped
    ports:
      - "8090:8090"
    volumes:
      - ./appdata:/beszel_data
```

### 20. Uptime Kuma (мониторинг доступности)

```yaml
services:
  uptime-kuma:
    image: louislam/uptime-kuma:latest
    container_name: uptime-kuma
    restart: unless-stopped
    ports:
      - "3001:3001"
    volumes:
      - ./appdata:/app/data
```

### 21. Grafana + Prometheus (метрики)

```yaml
services:
  prometheus:
    image: prom/prometheus:latest
    container_name: prometheus
    restart: unless-stopped
    ports:
      - "9090:9090"
    volumes:
      - ./appdata/prometheus:/etc/prometheus
      - ./appdata/prometheus-data:/prometheus

  grafana:
    image: grafana/grafana-oss:latest
    container_name: grafana
    restart: unless-stopped
    ports:
      - "3000:3000"
    environment:
      - GF_SECURITY_ADMIN_PASSWORD=...
    volumes:
      - ./appdata/grafana:/var/lib/grafana
```

### 22. Dockhand (менеджер стеков — если ещё не развёрнут)

См. базовый стек в начале ответа.

---

## 🌐 Сеть, DNS и безопасность

### 23. AdGuard Home (DNS-фильтрация)

```yaml
services:
  adguard:
    image: adguard/adguardhome:latest
    container_name: adguard
    restart: unless-stopped
    ports:
      - "53:53/tcp"
      - "53:53/udp"
      - "3000:3000/tcp"
    volumes:
      - ./appdata/work:/opt/adguardhome/work
      - ./appdata/conf:/opt/adguardhome/conf
```

### 24. Traefik (обратный прокси с автоматическим HTTPS)

```yaml
services:
  traefik:
    image: traefik:latest
    container_name: traefik
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
      - ./appdata:/etc/traefik
      - ./appdata/certs:/certs
    command:
      - --providers.docker=true
      - --entrypoints.web.address=:80
      - --entrypoints.websecure.address=:443
      - --certificatesresolvers.le.acme.email=your@email.com
      - --certificatesresolvers.le.acme.storage=/certs/acme.json
      - --certificatesresolvers.le.acme.tlschallenge=true
```

### 25. Caddy (простой обратный прокси)

```yaml
services:
  caddy:
    image: caddy:latest
    container_name: caddy
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
    volumes:
      - ./appdata/Caddyfile:/etc/caddy/Caddyfile
      - ./appdata/data:/data
      - ./appdata/config:/config
```

Пример `Caddyfile` (создайте в `./appdata/Caddyfile`):
```
service.example.com {
    reverse_proxy service:port
}
```

### 26. Vaultwarden (менеджер паролей)

```yaml
services:
  vaultwarden:
    image: vaultwarden/server:latest
    container_name: vaultwarden
    restart: unless-stopped
    ports:
      - "8081:80"
    environment:
      - ADMIN_TOKEN=...
      - SIGNUPS_ALLOWED=false
    volumes:
      - ./appdata:/data
```

---

## ⚙️ Автоматизация и утилиты

### 27. n8n (автоматизация)

```yaml
services:
  n8n:
    image: docker.n8n.io/n8nio/n8n:latest
    container_name: n8n
    restart: unless-stopped
    ports:
      - "5678:5678"
    environment:
      - N8N_SECURE_COOKIE=false
      - DB_TYPE=postgresdb
      - DB_POSTGRESDB_HOST=n8n-db
      - DB_POSTGRESDB_USER=n8n
      - DB_POSTGRESDB_PASSWORD=...
    volumes:
      - ./appdata:/home/node/.n8n

  n8n-db:
    image: postgres:16
    container_name: n8n-db
    environment:
      - POSTGRES_USER=n8n
      - POSTGRES_PASSWORD=...
      - POSTGRES_DB=n8n
    volumes:
      - ./appdata/db:/var/lib/postgresql/data
```

### 28. Node-RED (IoT и автоматизация)

```yaml
services:
  node-red:
    image: nodered/node-red:latest
    container_name: node-red
    restart: unless-stopped
    ports:
      - "1880:1880"
    environment:
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata:/data
```

### 29. Gotify (push-уведомления)

```yaml
services:
  gotify:
    image: gotify/server:latest
    container_name: gotify
    restart: unless-stopped
    ports:
      - "8082:80"
    environment:
      - GOTIFY_DEFAULTUSER_PASS=...
    volumes:
      - ./appdata:/app/data
```

### 30. IT-Tools (утилиты для разработчика)

```yaml
services:
  it-tools:
    image: corentinth/it-tools:latest
    container_name: it-tools
    restart: unless-stopped
    ports:
      - "8084:80"
```

### 31. Homepage (дашборд)

```yaml
services:
  homepage:
    image: ghcr.io/gethomepage/homepage:latest
    container_name: homepage
    restart: unless-stopped
    ports:
      - "3010:3000"
    environment:
      - PUID=1000
      - PGID=1000
    volumes:
      - ./appdata:/app/config
      - /var/run/docker.sock:/var/run/docker.sock:ro
```

### 32. Actual Budget (финансы)

```yaml
services:
  actual:
    image: actualbudget/actual-server:latest
    container_name: actual
    restart: unless-stopped
    ports:
      - "5006:5006"
    volumes:
      - ./appdata:/data
```

### 33. Mealie (рецепты)

```yaml
services:
  mealie:
    image: ghcr.io/mealie-recipes/mealie:latest
    container_name: mealie
    restart: unless-stopped
    ports:
      - "9925:9000"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata:/app/data
```

### 34. Wiki.js (база знаний)

```yaml
services:
  wikijs:
    image: requarks/wiki:2
    container_name: wikijs
    restart: unless-stopped
    ports:
      - "3002:3000"
    environment:
      - DB_TYPE=postgres
      - DB_HOST=wikijs-db
      - DB_USER=wikijs
      - DB_PASS=...
      - DB_NAME=wikijs
    volumes:
      - ./appdata/data:/wiki/data

  wikijs-db:
    image: postgres:16
    container_name: wikijs-db
    environment:
      - POSTGRES_USER=wikijs
      - POSTGRES_PASSWORD=...
      - POSTGRES_DB=wikijs
    volumes:
      - ./appdata/db:/var/lib/postgresql/data
```

### 35. MinIO (S3-совместимое хранилище)

```yaml
services:
  minio:
    image: quay.io/minio/minio:latest
    container_name: minio
    restart: unless-stopped
    ports:
      - "9000:9000"
      - "9090:9090"
    environment:
      - MINIO_ROOT_USER=admin
      - MINIO_ROOT_PASSWORD=...
    volumes:
      - /mnt/data/software/minio:/data
    command: server /data --console-address ":9090"
```

### 36. code-server (VS Code в браузере)

```yaml
services:
  code-server:
    image: lscr.io/linuxserver/code-server:latest
    container_name: code-server
    restart: unless-stopped
    ports:
      - "8443:8443"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
      - PASSWORD=...
    volumes:
      - ./appdata/config:/config
      - /mnt/projects:/projects
```

### 37. Forgejo (Git-сервер)

```yaml
services:
  forgejo:
    image: codeberg.org/forgejo/forgejo:latest
    container_name: forgejo
    restart: unless-stopped
    ports:
      - "3003:3000"
      - "2222:22"
    environment:
      - USER_UID=1000
      - USER_GID=1000
      - FORGEJO__database__DB_TYPE=postgres
      - FORGEJO__database__HOST=forgejo-db:5432
      - FORGEJO__database__NAME=forgejo
      - FORGEJO__database__USER=forgejo
      - FORGEJO__database__PASSWD=...
    volumes:
      - ./appdata/data:/data
      - /mnt/projects:/projects

  forgejo-db:
    image: postgres:16
    container_name: forgejo-db
    environment:
      - POSTGRES_USER=forgejo
      - POSTGRES_PASSWORD=...
      - POSTGRES_DB=forgejo
    volumes:
      - ./appdata/db:/var/lib/postgresql/data
```

---

## 🏠 Умный дом и IoT

### 38. Home Assistant

```yaml
services:
  homeassistant:
    image: ghcr.io/home-assistant/home-assistant:stable
    container_name: homeassistant
    restart: unless-stopped
    network_mode: host
    environment:
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
      - /etc/localtime:/etc/localtime:ro
    devices:
      - /dev/dri:/dev/dri
```

### 39. Mosquitto (MQTT-брокер)

```yaml
services:
  mosquitto:
    image: eclipse-mosquitto:latest
    container_name: mosquitto
    restart: unless-stopped
    ports:
      - "1883:1883"
      - "9001:9001"
    volumes:
      - ./appdata/config:/mosquitto/config
      - ./appdata/data:/mosquitto/data
      - ./appdata/log:/mosquitto/log
```

### 40. Zigbee2MQTT (мост Zigbee → MQTT)

```yaml
services:
  zigbee2mqtt:
    image: koenkk/zigbee2mqtt:latest
    container_name: zigbee2mqtt
    restart: unless-stopped
    ports:
      - "8085:8080"
    environment:
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata:/app/data
      - /dev/ttyUSB0:/dev/ttyUSB0
    depends_on:
      - mosquitto
```

---

## 📊 Дополнительные сервисы (41–50)

### 41. PhotoPrism (альтернатива Immich для фото)

```yaml
services:
  photoprism:
    image: photoprism/photoprism:latest
    container_name: photoprism
    restart: unless-stopped
    ports:
      - "2342:2342"
    environment:
      - PHOTOPRISM_ADMIN_PASSWORD=...
      - PHOTOPRISM_ORIGINALS_PATH=/photoprism/originals
    volumes:
      - ./appdata/storage:/photoprism/storage
      - /mnt/photos:/photoprism/originals:ro
```

### 42. Stirling-PDF (работа с PDF)

```yaml
services:
  stirling-pdf:
    image: frooodle/s-pdf:latest
    container_name: stirling-pdf
    restart: unless-stopped
    ports:
      - "8086:8080"
    volumes:
      - ./appdata/configs:/configs
      - /mnt/docs:/output
```

### 43. Linkding (закладки)

```yaml
services:
  linkding:
    image: sissbruecker/linkding:latest
    container_name: linkding
    restart: unless-stopped
    ports:
      - "9091:9090"
    volumes:
      - ./appdata:/etc/linkding/data
```

### 44. Memos (заметки)

```yaml
services:
  memos:
    image: neosmemo/memos:stable
    container_name: memos
    restart: unless-stopped
    ports:
      - "5230:5230"
    volumes:
      - ./appdata:/var/opt/memos
```

### 45. Homarr (дашборд, альтернатива Homepage)

```yaml
services:
  homarr:
    image: ghcr.io/ajnart/homarr:latest
    container_name: homarr
    restart: unless-stopped
    ports:
      - "7575:7575"
    volumes:
      - ./appdata/configs:/app/data/configs
      - /var/run/docker.sock:/var/run/docker.sock:ro
```

### 46. Dozzle (логи Docker в реальном времени)

```yaml
services:
  dozzle:
    image: amir20/dozzle:latest
    container_name: dozzle
    restart: unless-stopped
    ports:
      - "9999:8080"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock:ro
```

### 47. Speedtest Tracker (мониторинг скорости)

```yaml
services:
  speedtest-tracker:
    image: lscr.io/linuxserver/speedtest-tracker:latest
    container_name: speedtest-tracker
    restart: unless-stopped
    ports:
      - "8765:80"
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Asia/Yekaterinburg
    volumes:
      - ./appdata/config:/config
```

### 48. LibreSpeed (свой спидтест-сервер)

```yaml
services:
  librespeed:
    image: ghcr.io/librespeed/speedtest:latest
    container_name: librespeed
    restart: unless-stopped
    ports:
      - "8087:8080"
    environment:
      - MODE=standalone
```

### 49. Tandoor Recipes (менеджер рецептов)

```yaml
services:
  tandoor:
    image: vabene1111/recipes:latest
    container_name: tandoor
    restart: unless-stopped
    ports:
      - "8088:8080"
    environment:
      - SECRET_KEY=...
      - DB_ENGINE=django.db.backends.postgresql
      - POSTGRES_HOST=tandoor-db
      - POSTGRES_USER=tandoor
      - POSTGRES_PASSWORD=...
      - POSTGRES_DB=tandoor
    volumes:
      - ./appdata/static:/opt/recipes/staticfiles
      - ./appdata/media:/opt/recipes/mediafiles

  tandoor-db:
    image: postgres:16
    container_name: tandoor-db
    environment:
      - POSTGRES_USER=tandoor
      - POSTGRES_PASSWORD=...
      - POSTGRES_DB=tandoor
    volumes:
      - ./appdata/db:/var/lib/postgresql/data
```

### 50. Foundry VTT (виртуальный настольный сервер для игр)

```yaml
services:
  foundry:
    image: felddy/foundryvtt:release
    container_name: foundry
    restart: unless-stopped
    ports:
      - "30000:30000"
    environment:
      - FOUNDRY_USERNAME=...
      - FOUNDRY_PASSWORD=...
      - FOUNDRY_ADMIN_KEY=...
    volumes:
      - /mnt/games/foundry:/data
```

Если Foundry не используется, этот слот можно заменить на **Backrest** (современный интерфейс для restic) или **Calibre-Web-Automated**.

---

## 🗂️ Сводная таблица путей (для проверки после развёртывания)

| Сервис | Конфиги / системные данные (относительно стека) | Общие данные (абсолютный путь) | Особенность |
|---|---|---|---|
| Jellyfin | `./appdata/config`, `./appdata/cache` | `/mnt/data/media` | `/dev/dri` |
| Plex | `./appdata/config` | `/mnt/data/media` | `/dev/dri` |
| NextCloud AIO | `nextcloud_aio_mastercontainer` (volume) | `NEXTCLOUD_DATADIR=/mnt/cloud` + external | внешние хранилища |
| Immich | `./appdata/server`, `./appdata/ml`, `./appdata/redis`, `./appdata/db` | `/mnt/photos` | `/dev/dri`, `openvino` |
| *arr | `./appdata/config` | `/mnt/data/media` + `/mnt/data/downloads` | hardlink-корень |
| Frigate | `./appdata/config` | `/mnt/nvr` | `/dev/dri`, `shm_size` |
| Paperless | `./appdata/data`, `./appdata/media`, `./appdata/redis`, `./appdata/db` | `/mnt/docs` (consume) | OCR |
| Syncthing | `./appdata` | `/mnt/docs`, `/mnt/share` | P2P |
| Duplicati | `./appdata/config` | `/mnt/backups` + источники | шифрование |

Все стеки создаются в Dockhand через **Create Stack** с содержимым соответствующего блока YAML. После создания Dockhand автоматически создаст папку стека (например, `/mnt/stacks/jellyfin/`) и подпапку `appdata`, если она указана в томах. Если папка `appdata` не создаётся автоматически, создайте её вручную в каталоге стека перед запуском.
