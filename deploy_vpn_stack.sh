#!/bin/bash
set -e

# Цвета для вывода
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

info()  { echo -e "${GREEN}[INFO]${NC} $1"; }
warn()  { echo -e "${YELLOW}[WARN]${NC} $1"; }
error() { echo -e "${RED}[ERROR]${NC} $1"; exit 1; }

# Проверка root
if [[ $EUID -ne 0 ]]; then
   error "Скрипт должен выполняться от root (sudo)."
fi

# Запрос домена
read -p "Введите основной домен (например, cloud-ip.cc): " MAIN_DOMAIN
if [[ -z "$MAIN_DOMAIN" ]]; then
    error "Домен не может быть пустым."
fi

AD_DOMAIN="ad.${MAIN_DOMAIN}"
IHWG_DOMAIN="ihwg.${MAIN_DOMAIN}"
IHPAN_DOMAIN="ihpan.${MAIN_DOMAIN}"
HOM_DOMAIN="hom.${MAIN_DOMAIN}"

info "Будут использованы поддомены:"
info "  AdGuard Home:      ${AD_DOMAIN}"
info "  Amnezia Web Panel: ${IHWG_DOMAIN}"
info "  3x-ui Panel:       ${IHPAN_DOMAIN}"
info "  Homepage:          ${HOM_DOMAIN}"

read -p "Введите email для Let's Encrypt уведомлений: " SSL_EMAIL
if [[ -z "$SSL_EMAIL" ]]; then
    warn "Email не указан, но он потребуется при настройке SSL в NPM."
fi

# ----------------------------------------------------------------------
# 1. Базовая настройка и установка Docker + cron
# ----------------------------------------------------------------------
info "Обновление системы и установка зависимостей..."
apt update && apt upgrade -y
apt install -y curl wget git ufw jq software-properties-common build-essential cron

# Установка Docker
if ! command -v docker &> /dev/null; then
    info "Установка Docker..."
    curl -fsSL https://get.docker.com | bash
    systemctl enable docker
    systemctl start docker
fi

# Установка Docker Compose plugin
if ! docker compose version &> /dev/null; then
    info "Установка Docker Compose plugin..."
    apt install -y docker-compose-plugin
fi

# Включение и запуск cron
systemctl enable cron || true
systemctl start cron || true

# ----------------------------------------------------------------------
# 2. Настройка firewall (UFW)
# ----------------------------------------------------------------------
info "Настройка UFW..."
ufw --force disable
ufw default deny incoming
ufw default allow outgoing
ufw allow 22/tcp comment 'SSH'
ufw allow 80/tcp comment 'HTTP'
ufw allow 443/tcp comment 'HTTPS'
ufw allow 443/udp comment 'Hysteria2'
ufw allow 3000/tcp comment 'Dockhand'
ufw allow 5050/tcp comment '3x-ui'
ufw allow 8080/tcp comment 'AdGuard Home'
ufw allow 3001/tcp comment 'Homepage'
ufw allow 5000/tcp comment 'Amnezia Web Panel'
ufw allow 51820/udp comment 'WireGuard fallback'
ufw --force enable

# ----------------------------------------------------------------------
# 3. Оптимизация сети (BBR и sysctl)
# ----------------------------------------------------------------------
info "Оптимизация параметров сети..."
cat >> /etc/sysctl.conf <<EOF
net.core.default_qdisc = fq
net.ipv4.tcp_congestion_control = bbr
net.ipv4.tcp_fastopen = 3
net.ipv4.tcp_slow_start_after_idle = 0
net.ipv4.ip_forward = 1
net.ipv6.conf.all.forwarding = 1
EOF
sysctl -p

modprobe tcp_bbr
echo "tcp_bbr" >> /etc/modules-load.d/modules.conf

# ----------------------------------------------------------------------
# 4. Создание структуры папок
# ----------------------------------------------------------------------
BASE_DIR="/opt/private"
mkdir -p $BASE_DIR/{npm,dockhand,3x-ui,adguard,crowdsec,homepage,amnezia-panel}
mkdir -p $BASE_DIR/stacks
mkdir -p $BASE_DIR/data/{certbot,nginx,adguard,crowdsec,homepage,xray,amnezia-panel}

# ----------------------------------------------------------------------
# 5. Docker Compose файл (единый стек) — убрана устаревшая строка version
# ----------------------------------------------------------------------
cat > $BASE_DIR/docker-compose.yml <<EOF
networks:
  private-net:
    driver: bridge
    ipam:
      config:
        - subnet: 172.20.0.0/24

services:
  npm:
    image: jc21/nginx-proxy-manager:latest
    container_name: npm
    restart: unless-stopped
    ports:
      - "80:80"
      - "443:443"
      - "81:81"
    volumes:
      - $BASE_DIR/npm/data:/data
      - $BASE_DIR/npm/letsencrypt:/etc/letsencrypt
    networks:
      - private-net

  dockhand:
    image: fnsys/dockhand:latest
    container_name: dockhand
    restart: unless-stopped
    ports:
      - "3000:3000"
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
      - dockhand_data:/app/data
      - $BASE_DIR/stacks:/stacks:ro
    environment:
      - PUBLIC_URL=http://localhost:3000
    networks:
      - private-net

  x-ui:
    image: ghcr.io/mhsanaei/3x-ui:latest
    container_name: x-ui
    restart: unless-stopped
    ports:
      - "5050:5050"
      - "8443:8443"
      - "8443:8443/udp"
    volumes:
      - $BASE_DIR/3x-ui/db:/etc/x-ui
      - $BASE_DIR/3x-ui/cert:/root/cert
      - $BASE_DIR/data/xray:/etc/xray
    environment:
      - XUI_WEB_PORT=5050
      - XUI_USERNAME=admin
      - XUI_PASSWORD=admin
    networks:
      - private-net

  adguard:
    image: adguard/adguardhome:latest
    container_name: adguard
    restart: unless-stopped
    ports:
      - "53:53/tcp"
      - "53:53/udp"
      - "8080:80"
      - "784:784/udp"
    volumes:
      - $BASE_DIR/adguard/work:/opt/adguardhome/work
      - $BASE_DIR/adguard/conf:/opt/adguardhome/conf
    networks:
      - private-net

  crowdsec:
    image: crowdsecurity/crowdsec:latest
    container_name: crowdsec
    restart: unless-stopped
    ports:
      - "8080:8080"
    volumes:
      - $BASE_DIR/crowdsec/data:/var/lib/crowdsec/data
      - $BASE_DIR/crowdsec/config:/etc/crowdsec
      - /var/log/auth.log:/var/log/auth.log:ro
      - /var/log/syslog:/var/log/syslog:ro
    environment:
      - COLLECTIONS=LePresidente/adguardhome crowdsecurity/nginx crowdsecurity/linux
    networks:
      - private-net

  homepage:
    image: ghcr.io/gethomepage/homepage:latest
    container_name: homepage
    restart: unless-stopped
    ports:
      - "3001:3000"
    volumes:
      - $BASE_DIR/homepage/config:/app/config
      - /var/run/docker.sock:/var/run/docker.sock:ro
    environment:
      - PUID=1000
      - PGID=1000
    networks:
      - private-net

  amnezia-panel:
    image: prvtpro/amnezia-panel:1.2.0
    container_name: amnezia-panel
    restart: unless-stopped
    ports:
      - "5000:5000"
    volumes:
      - $BASE_DIR/data/amnezia-panel:/app/data
    environment:
      - SECRET_KEY=change_this_secret_key_in_production
    networks:
      - private-net

volumes:
  dockhand_data:
    name: dockhand_data

EOF

# ----------------------------------------------------------------------
# 6. Скрипты автообновления GeoIP / GeoSite
# ----------------------------------------------------------------------
mkdir -p $BASE_DIR/scripts
cat > $BASE_DIR/scripts/update_geo.sh <<'EOF'
#!/bin/bash
GEOIP_URL="https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geoip.dat"
GEOSITE_URL="https://github.com/Loyalsoldier/v2ray-rules-dat/releases/latest/download/geosite.dat"
XRAY_DATA="/opt/private/data/xray"

curl -L -o ${XRAY_DATA}/geoip.dat.new ${GEOIP_URL}
curl -L -o ${XRAY_DATA}/geosite.dat.new ${GEOSITE_URL}
mv ${XRAY_DATA}/geoip.dat.new ${XRAY_DATA}/geoip.dat
mv ${XRAY_DATA}/geosite.dat.new ${XRAY_DATA}/geosite.dat
docker restart x-ui
echo "GeoIP/GeoSite обновлены $(date)" >> /var/log/geo_update.log
EOF
chmod +x $BASE_DIR/scripts/update_geo.sh

# Добавляем задание в crontab
if command -v crontab &> /dev/null; then
    (crontab -l 2>/dev/null; echo "0 3 * * 0 $BASE_DIR/scripts/update_geo.sh") | crontab -
    info "Cron задание добавлено (обновление GeoIP/GeoSite по воскресеньям в 3:00)"
else
    warn "crontab не найден, задание не добавлено. Установите cron вручную."
fi

# ----------------------------------------------------------------------
# 7. Запуск Docker-стека
# ----------------------------------------------------------------------
info "Запуск Docker-стека..."
cd $BASE_DIR
docker compose pull
docker compose up -d

# ----------------------------------------------------------------------
# 8. Финальные инструкции
# ----------------------------------------------------------------------
IP=$(curl -s ifconfig.me)
echo "=================================================="
echo -e "${GREEN}✅ Установка завершена!${NC}"
echo "=================================================="
echo -e "Dockhand:           ${GREEN}http://${IP}:3000${NC} (создайте учётную запись при первом входе)"
echo -e "3x-ui:              ${GREEN}http://${IP}:5050${NC} (admin / admin)"
echo -e "AdGuard Home:       ${GREEN}http://${IP}:8080${NC}"
echo -e "Homepage:           ${GREEN}http://${IP}:3001${NC}"
echo -e "Amnezia Web Panel:  ${GREEN}http://${IP}:5000${NC} (admin / admin)"
echo -e "NPM:                ${GREEN}http://${IP}:81${NC} (admin@example.com / changeme)"
echo ""
echo -e "${YELLOW}📌 Amnezia Web Panel умеет управлять AmneziaWG, Xray и Telegram MTProto на удалённых серверах через SSH.${NC}"
echo -e "${YELLOW}   Для работы добавьте ваш VPN-сервер в панель, указав IP, логин и пароль или SSH-ключ.${NC}"
echo ""
echo -e "${YELLOW}⚠️  Важно:${NC}"
echo "1. Смените пароли в 3x-ui, NPM и Amnezia Web Panel."
echo "2. В NPM добавьте Proxy Hosts для поддоменов с SSL (Let's Encrypt):"
echo "   - ${AD_DOMAIN}      → http://adguard:80"
echo "   - ${IHWG_DOMAIN}    → http://amnezia-panel:5000"
echo "   - ${IHPAN_DOMAIN}   → http://x-ui:5050"
echo "   - ${HOM_DOMAIN}     → http://homepage:3000"
echo "3. Для работы поддоменов направьте A-записи на IP вашего сервера."
echo "=================================================="
