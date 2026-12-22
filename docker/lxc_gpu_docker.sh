#!/usr/bin/env bash
# =============================================================================
# Proxmox LXC (unprivileged) + Docker + iGPU + NVIDIA
# Исправлен: архитектура, NVIDIA mounts, AppArmor warning
# Homelab: 14500HX + iGPU + 1080 Ti | ZFS-aware | 2026
# =============================================================================

set -euo pipefail

RD='\033[0;31m'; YW='\033[1;33m'; GN='\033[0;32m'
BL='\033[0;34m'; CL='\033[0m'; BOLD='\033[1m'

msg_info()  { echo -e " ${BL}[INFO]${CL} $1"; }
msg_ok()    { echo -e " ${GN}[OK]${CL} $1"; }
msg_warn()  { echo -e " ${YW}[WARN]${CL} $1"; }
msg_error() { echo -e " ${RD}[ERROR]${CL} $1"; exit 1; }
header()    { echo -e "\n${BOLD}${BL}=== $1 ===${CL}\n"; }

ask() {
  local prompt="$1" default="${2:-}" var
  if [[ -n "$default" ]]; then
    read -rp "$prompt [$default]: " var
    echo "${var:-$default}"
  else
    read -rp "$prompt: " var
    echo "$var"
  fi
}

ask_yes_no() {
  local prompt="$1" default="${2:-y}" yn
  while true; do
    read -rp "$prompt [y/n] (default: $default): " yn
    yn=${yn:-$default}
    case $yn in
      [Yy]*) return 0 ;;
      [Nn]*) return 1 ;;
      *) echo "y или n" ;;
    esac
  done
}

# ======================== Host checks ========================
check_host() {
  header "Проверка хоста Proxmox"

  command -v pveversion >/dev/null || msg_error "Это не Proxmox"
  msg_ok "Proxmox: $(pveversion | head -1)"

  # --- Архитектура ---
  HOST_ARCH=$(dpkg --print-architecture 2>/dev/null || uname -m)
  case "$HOST_ARCH" in
    amd64|x86_64) HOST_ARCH="amd64" ;;
    arm64|aarch64) HOST_ARCH="arm64" ;;
    *) msg_error "Неподдерживаемая архитектура хоста: $HOST_ARCH" ;;
  esac
  msg_ok "Архитектура хоста: $HOST_ARCH"

  if command -v zfs >/dev/null 2>&1; then
    HAS_ZFS=1
    msg_ok "ZFS доступен"
  else
    HAS_ZFS=0
    msg_warn "ZFS не найден"
  fi

  if command -v nvidia-smi >/dev/null 2>&1; then
    HAS_NVIDIA=1
    msg_ok "NVIDIA драйвер найден"
    nvidia-smi --query-gpu=name,driver_version --format=csv,noheader 2>/dev/null | head -3 || true
  else
    HAS_NVIDIA=0
    msg_warn "nvidia-smi не найден"
  fi

  if [[ -d /dev/dri ]]; then
    HAS_IGPU=1
    msg_ok "iGPU / DRI обнаружен"
  else
    HAS_IGPU=0
  fi

  if pveversion | grep -qE 'pve-manager/(8\.[1-9]|9\.)' || \
     (command -v zfs >/dev/null && zfs version 2>/dev/null | grep -qE '2\.[2-9]|2\.[1-9][0-9]'); then
    OVERLAY2_OK=1
    msg_ok "Ожидается поддержка overlay2"
  else
    OVERLAY2_OK=0
    msg_warn "Будет использован fuse-overlayfs"
  fi
}

# ======================== Select Storage ========================
select_storage() {
  header "Выбор Storage для rootfs"

  mapfile -t STORAGES < <(pvesm status -content rootdir 2>/dev/null | awk 'NR>1 {print $1}')
  [[ ${#STORAGES[@]} -eq 0 ]] && msg_error "Нет storage с rootdir"

  echo "Доступные storage:"
  echo
  local i=1
  declare -A ST_MAP
  for s in "${STORAGES[@]}"; do
    local info
    info=$(pvesm status | awk -v st="$s" '$1==st {printf "%-14s %-10s Free: %s", $1, $2, $6}')
    printf "  %2d) %s\n" "$i" "$info"
    ST_MAP[$i]="$s"
    ((i++))
  done
  echo
  echo "Рекомендация: 2 ТБ m.2 ZFS или local (120 ГБ SSD)"
  echo

  local choice
  while true; do
    choice=$(ask "Номер storage" "1")
    [[ -n "${ST_MAP[$choice]:-}" ]] && { STORAGE="${ST_MAP[$choice]}"; break; }
    echo "Неверный выбор"
  done
  msg_ok "Storage: $STORAGE"
}

# ======================== Select Template ========================
select_template() {
  header "Выбор шаблона LXC (только $HOST_ARCH)"

  pveam update >/dev/null 2>&1 || true

  # Жёсткая фильтрация по архитектуре хоста
  mapfile -t TEMPLATES < <(pveam available --section system 2>/dev/null | \
    grep -E "(debian-1[2-3]|ubuntu-2[4-6]).*_${HOST_ARCH}" | \
    awk '{print $2}' | sort -r)

  [[ ${#TEMPLATES[@]} -eq 0 ]] && msg_error "Нет подходящих шаблонов $HOST_ARCH. Выполни: pveam update"

  echo "Доступные шаблоны ($HOST_ARCH):"
  echo
  local i=1
  declare -A TPL_MAP
  for t in "${TEMPLATES[@]}"; do
    [[ $i -gt 15 ]] && break
    printf "  %2d) %s\n" "$i" "$t"
    TPL_MAP[$i]="$t"
    ((i++))
  done
  echo

  local choice
  while true; do
    choice=$(ask "Номер шаблона" "1")
    [[ -n "${TPL_MAP[$choice]:-}" ]] && { TEMPLATE="${TPL_MAP[$choice]}"; break; }
    echo "Неверный выбор"
  done

  # Дополнительная защита
  if [[ "$TEMPLATE" != *"_${HOST_ARCH}"* ]]; then
    msg_error "Выбран шаблон другой архитектуры! Нужен только $HOST_ARCH"
  fi

  if ! pveam list local 2>/dev/null | grep -q "$TEMPLATE"; then
    msg_info "Скачиваю $TEMPLATE ..."
    pveam download local "$TEMPLATE" || msg_error "Ошибка скачивания"
  fi
  msg_ok "Шаблон: $TEMPLATE"
}

# ======================== Parameters ========================
gather_params() {
  header "Параметры контейнера"

  local nextid
  nextid=$(pvesh get /cluster/nextid 2>/dev/null || echo "100")
  CTID=$(ask "CTID" "$nextid")
  pct status "$CTID" &>/dev/null && msg_error "CTID $CTID уже существует"

  while true; do
    HOSTNAME=$(ask "Hostname (a-z 0-9 -)" "docker-gpu")
    HOSTNAME=$(echo "$HOSTNAME" | tr '[:upper:]' '[:lower:]' | sed 's/[^a-z0-9-]//g')
    if [[ -z "$HOSTNAME" || "$HOSTNAME" =~ ^- || "$HOSTNAME" =~ -$ || ${#HOSTNAME} -gt 63 ]]; then
      msg_warn "Некорректный hostname"; continue
    fi
    [[ "$HOSTNAME" =~ ^[a-z0-9]([a-z0-9-]*[a-z0-9])?$ ]] && break
    msg_warn "Некорректный формат"
  done
  msg_ok "Hostname: $HOSTNAME"

  ROOT_SIZE=$(ask "Размер rootfs (GB)" "40")
  CORES=$(ask "CPU cores" "6")
  MEMORY=$(ask "RAM (MB)" "12288")
  SWAP=$(ask "Swap (MB)" "1024")

  UNPRIVILEGED=1
  msg_ok "Unprivileged: да"

  header "Сеть"
  BRIDGE=$(ask "Bridge" "vmbr0")
  if ask_yes_no "DHCP?" "y"; then
    IP_CONFIG="ip=dhcp"
  else
    local ip gw
    ip=$(ask "IP (например 192.168.1.50/24)")
    gw=$(ask "Gateway")
    IP_CONFIG="ip=${ip},gw=${gw}"
  fi

  header "Пользователь"
  USERNAME=$(ask "Имя пользователя" "docker")
  USER_UID=1000

  if ask_yes_no "Сгенерировать пароль?" "y"; then
    PASSWORD=$(openssl rand -base64 18 | tr -d '/+=' | head -c 16)
    msg_ok "Пароль: $PASSWORD"
  else
    PASSWORD=$(ask "Пароль")
  fi

  header "GPU"
  ENABLE_NVIDIA=0
  ENABLE_IGPU=0
  [[ $HAS_NVIDIA -eq 1 ]] && ask_yes_no "Пробросить NVIDIA?" "y" && ENABLE_NVIDIA=1
  [[ $HAS_IGPU -eq 1 ]] && ask_yes_no "Пробросить iGPU?" "y" && ENABLE_IGPU=1

  ZFS_MOUNTS=()
  if [[ $HAS_ZFS -eq 1 ]]; then
    header "ZFS mount points (данные)"
    echo "dataset → путь внутри CT  |  Enter = закончить"
    while true; do
      local ds mp
      ds=$(ask "ZFS dataset" "")
      [[ -z "$ds" ]] && break
      mp=$(ask "Путь внутри CT" "/mnt/$(basename "$ds")")
      ZFS_MOUNTS+=("$ds" "$mp")
    done
  fi
}

# ======================== Summary ========================
show_summary() {
  header "Итоговая конфигурация"
  cat <<EOF
  CTID         : $CTID
  Hostname     : $HOSTNAME
  Template     : $TEMPLATE
  Arch         : $HOST_ARCH
  Storage      : $STORAGE
  Rootfs       : ${ROOT_SIZE}G
  CPU / RAM    : $CORES cores / ${MEMORY} MB
  Unprivileged : $UNPRIVILEGED
  Network      : $BRIDGE / $IP_CONFIG
  User         : $USERNAME (UID $USER_UID)
  Password     : $PASSWORD
  NVIDIA       : $ENABLE_NVIDIA
  iGPU         : $ENABLE_IGPU
EOF
  [[ ${#ZFS_MOUNTS[@]} -gt 0 ]] && {
    echo "  ZFS mounts  :"
    local i=0
    while [[ $i -lt ${#ZFS_MOUNTS[@]} ]]; do
      echo "    ${ZFS_MOUNTS[$i]} → ${ZFS_MOUNTS[$((i+1))]}"
      i=$((i+2))
    done
  }
  echo
  ask_yes_no "Создать контейнер?" "y" || msg_error "Отменено"
}

# ======================== Create LXC ========================
create_lxc() {
  header "Создание LXC $CTID (unprivileged)"

  pct create "$CTID" "local:vztmpl/${TEMPLATE}" \
    --hostname "$HOSTNAME" \
    --memory "$MEMORY" \
    --cores "$CORES" \
    --swap "$SWAP" \
    --rootfs "${STORAGE}:${ROOT_SIZE}" \
    --net0 "name=eth0,bridge=${BRIDGE},${IP_CONFIG}" \
    --unprivileged 1 \
    --features "nesting=1,keyctl=1,fuse=1" \
    --password "$PASSWORD" \
    --start 0 \
    --onboot 0

  local conf="/etc/pve/lxc/${CTID}.conf"

  # AppArmor + обход предупреждения и ошибки профилей
  {
    echo "lxc.apparmor.profile: unconfined"
    echo "lxc.mount.entry: /dev/null sys/module/apparmor/parameters/enabled none bind 0 0"
  } >> "$conf"

  if [[ $ENABLE_IGPU -eq 1 ]]; then
    msg_info "Добавляю iGPU..."
    {
      echo "lxc.mount.entry: /dev/dri dev/dri none bind,optional,create=dir"
      echo "lxc.cgroup2.devices.allow: c 226:* rwm"
    } >> "$conf"
  fi

  if [[ $ENABLE_NVIDIA -eq 1 ]]; then
    msg_info "Добавляю NVIDIA devices (исправленный вариант)..."
    {
      # Основные устройства
      for dev in /dev/nvidia0 /dev/nvidia1 /dev/nvidia2 /dev/nvidia3 \
                 /dev/nvidiactl /dev/nvidia-modeset \
                 /dev/nvidia-uvm /dev/nvidia-uvm-tools; do
        [[ -e "$dev" ]] || continue
        echo "lxc.mount.entry: $dev ${dev#/} none bind,optional,create=file"
      done

      # Директория nvidia-caps — обязательно create=dir
      if [[ -d /dev/nvidia-caps ]]; then
        echo "lxc.mount.entry: /dev/nvidia-caps dev/nvidia-caps none bind,optional,create=dir"
        for cap in /dev/nvidia-caps/*; do
          [[ -e "$cap" ]] || continue
          echo "lxc.mount.entry: $cap ${cap#/} none bind,optional,create=file"
        done
      fi

      # cgroup allow
      echo "lxc.cgroup2.devices.allow: c 195:* rwm"
      echo "lxc.cgroup2.devices.allow: c 234:* rwm"
      echo "lxc.cgroup2.devices.allow: c 235:* rwm"
      echo "lxc.cgroup2.devices.allow: c 509:* rwm"
      echo "lxc.cgroup2.devices.allow: c 510:* rwm"
      echo "lxc.cgroup2.devices.allow: c 511:* rwm"
    } >> "$conf"
  fi

  msg_ok "Контейнер создан"
}

# ======================== Inside setup ========================
setup_inside() {
  header "Настройка внутри контейнера"

  pct start "$CTID"
  sleep 5

  msg_info "Жду systemd..."
  for i in {1..60}; do
    pct exec "$CTID" -- systemctl is-system-running --wait 2>/dev/null | grep -qE 'running|degraded' && {
      msg_ok "systemd готов"; break
    }
    sleep 2
  done

  for i in {1..30}; do
    pct exec "$CTID" -- ping -c1 -W1 1.1.1.1 &>/dev/null && {
      msg_ok "Сеть OK"; break
    }
    sleep 2
  done

  msg_info "Жду apt..."
  for i in {1..60}; do
    if pct exec "$CTID" -- bash -c '
      ! pgrep -x apt-get >/dev/null &&
      ! pgrep -x apt >/dev/null &&
      ! pgrep -x dpkg >/dev/null &&
      ! fuser /var/lib/apt/lists/lock >/dev/null 2>&1 &&
      ! fuser /var/lib/dpkg/lock-frontend >/dev/null 2>&1
    ' 2>/dev/null; then
      msg_ok "apt свободен"
      break
    fi
    if [[ $i -eq 30 ]]; then
      msg_warn "Принудительно освобождаю apt..."
      pct exec "$CTID" -- bash -c '
        killall -9 apt-get apt dpkg 2>/dev/null || true
        rm -f /var/lib/apt/lists/lock /var/lib/dpkg/lock* /var/cache/apt/archives/lock
        dpkg --configure -a 2>/dev/null || true
      ' || true
    fi
    sleep 3
  done

  msg_info "Устанавливаю пакеты + Docker..."

  pct exec "$CTID" -- bash -c "
    set -e
    export DEBIAN_FRONTEND=noninteractive

    apt_retry() {
      local n=1 max=8
      while true; do
        \"\$@\" && break
        [[ \$n -ge \$max ]] && { echo 'apt failed'; return 1; }
        echo \"apt attempt \$n failed — retry...\"
        sleep 5
        n=\$((n+1))
        rm -f /var/lib/apt/lists/lock /var/lib/dpkg/lock* /var/cache/apt/archives/lock 2>/dev/null || true
        dpkg --configure -a 2>/dev/null || true
      done
    }

    apt_retry apt-get update -qq
    apt_retry apt-get install -y -qq locales curl ca-certificates gnupg lsb-release sudo \
      fuse-overlayfs uidmap jq

    sed -i 's/# en_US.UTF-8 UTF-8/en_US.UTF-8 UTF-8/' /etc/locale.gen 2>/dev/null || true
    locale-gen en_US.UTF-8 >/dev/null 2>&1 || true
    update-locale LANG=en_US.UTF-8 >/dev/null 2>&1 || true

    if ! id $USERNAME &>/dev/null; then
      useradd -m -u $USER_UID -s /bin/bash -G sudo $USERNAME
      echo '$USERNAME:$PASSWORD' | chpasswd
      echo '$USERNAME ALL=(ALL) NOPASSWD:ALL' > /etc/sudoers.d/$USERNAME
      chmod 440 /etc/sudoers.d/$USERNAME
    fi

    install -m 0755 -d /etc/apt/keyrings
    curl -fsSL https://download.docker.com/linux/ubuntu/gpg 2>/dev/null | gpg --dearmor -o /etc/apt/keyrings/docker.gpg || \
    curl -fsSL https://download.docker.com/linux/debian/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
    chmod a+r /etc/apt/keyrings/docker.gpg

    . /etc/os-release
    if [[ \"\$ID\" == \"ubuntu\" ]]; then
      DOCKER_REPO=\"ubuntu\"
      CODENAME=\"\${VERSION_CODENAME:-noble}\"
    else
      DOCKER_REPO=\"debian\"
      CODENAME=\"\${VERSION_CODENAME:-bookworm}\"
    fi

    case \"\$CODENAME\" in
      jammy|noble|oracular|plucky|bookworm|trixie) ;;
      *) [[ \"\$ID\" == \"ubuntu\" ]] && CODENAME=\"noble\" || CODENAME=\"bookworm\" ;;
    esac

    echo \"deb [arch=\$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/\${DOCKER_REPO} \${CODENAME} stable\" \
      > /etc/apt/sources.list.d/docker.list

    apt_retry apt-get update -qq
    apt_retry apt-get install -y -qq \
      docker-ce docker-ce-cli containerd.io \
      docker-buildx-plugin docker-compose-plugin

    usermod -aG docker $USERNAME

    mkdir -p /etc/docker
    if [[ $OVERLAY2_OK -eq 1 ]]; then
      cat > /etc/docker/daemon.json <<EOF
{
  \"storage-driver\": \"overlay2\",
  \"log-driver\": \"json-file\",
  \"log-opts\": { \"max-size\": \"50m\", \"max-file\": \"5\" },
  \"features\": { \"buildkit\": true }
}
EOF
    else
      cat > /etc/docker/daemon.json <<EOF
{
  \"storage-driver\": \"fuse-overlayfs\",
  \"log-driver\": \"json-file\",
  \"log-opts\": { \"max-size\": \"50m\", \"max-file\": \"5\" },
  \"features\": { \"buildkit\": true }
}
EOF
    fi

    systemctl enable --now docker
    sleep 3
    docker info 2>/dev/null | grep -E 'Storage Driver|Server Version|Runtimes' || true
  "

  if [[ $ENABLE_NVIDIA -eq 1 ]]; then
    msg_info "Устанавливаю NVIDIA Container Toolkit..."
    pct exec "$CTID" -- bash -c '
      set -e
      export DEBIAN_FRONTEND=noninteractive

      curl -fsSL https://nvidia.github.io/libnvidia-container/gpgkey | \
        gpg --dearmor -o /usr/share/keyrings/nvidia-container-toolkit-keyring.gpg

      curl -s -L https://nvidia.github.io/libnvidia-container/stable/deb/nvidia-container-toolkit.list | \
        sed "s#deb https://#deb [signed-by=/usr/share/keyrings/nvidia-container-toolkit-keyring.gpg] https://#g" | \
        tee /etc/apt/sources.list.d/nvidia-container-toolkit.list

      if grep -qi "<!doctype\|<html\|404\|Not Found" /etc/apt/sources.list.d/nvidia-container-toolkit.list; then
        echo "Ошибка: получен HTML вместо репозитория"
        rm -f /etc/apt/sources.list.d/nvidia-container-toolkit.list
        exit 1
      fi

      apt-get update -qq
      apt-get install -y -qq nvidia-container-toolkit

      mkdir -p /etc/nvidia-container-runtime
      if [ -f /etc/nvidia-container-runtime/config.toml ]; then
        sed -i "s/#no-cgroups = false/no-cgroups = true/" /etc/nvidia-container-runtime/config.toml || true
        grep -q "no-cgroups = true" /etc/nvidia-container-runtime/config.toml || \
          echo "no-cgroups = true" >> /etc/nvidia-container-runtime/config.toml
      else
        echo "no-cgroups = true" > /etc/nvidia-container-runtime/config.toml
      fi

      nvidia-ctk runtime configure --runtime=docker
      systemctl restart docker
    '
  fi

  if [[ $ENABLE_IGPU -eq 1 ]]; then
    pct exec "$CTID" -- bash -c '
      export DEBIAN_FRONTEND=noninteractive
      apt-get install -y -qq intel-media-va-driver-non-free vainfo mesa-va-drivers 2>/dev/null || true
      usermod -aG video,render '"$USERNAME"' 2>/dev/null || true
    '
  fi

  # Жёстко чиним ownership (unprivileged)
  msg_info "Исправляю ownership /home/$USERNAME..."
  pct exec "$CTID" -- bash -c "
    set -e
    mkdir -p /home/$USERNAME
    chown -R $USERNAME:$USERNAME /home/$USERNAME
    chmod 750 /home/$USERNAME
    mkdir -p /home/$USERNAME/.docker
    chown -R $USERNAME:$USERNAME /home/$USERNAME/.docker
    chmod 700 /home/$USERNAME/.docker
    ls -ld /home/$USERNAME
    id $USERNAME
  "

  msg_ok "Внутренняя настройка завершена"
}

# ======================== ZFS mounts ========================
setup_zfs_mounts() {
  [[ ${#ZFS_MOUNTS[@]} -eq 0 ]] && return
  header "ZFS mount points"
  local conf="/etc/pve/lxc/${CTID}.conf"
  local idx=0 i=0
  while [[ $i -lt ${#ZFS_MOUNTS[@]} ]]; do
    local ds="${ZFS_MOUNTS[$i]}"
    local mp="${ZFS_MOUNTS[$((i+1))]}"
    i=$((i+2))
    if ! zfs list -H -o name "$ds" &>/dev/null; then
      msg_info "Создаю $ds"
      zfs create -o compression=lz4 -o atime=off -o xattr=sa -o acltype=posixacl "$ds" || true
    fi
    local host_mp
    host_mp=$(zfs get -H -o value mountpoint "$ds")
    [[ "$host_mp" == "none" || "$host_mp" == "legacy" ]] && {
      host_mp="/$ds"
      zfs set mountpoint="$host_mp" "$ds"
    }
    echo "mp${idx}: ${host_mp},mp=${mp}" >> "$conf"
    msg_ok "$ds → $mp"
    ((idx++))
  done
  pct stop "$CTID" 2>/dev/null || true
  sleep 2
  pct start "$CTID"
}

# ======================== Final ========================
final() {
  header "Финальные проверки"

  msg_info "Проверка docker compose..."
  if pct exec "$CTID" -- su - "$USERNAME" -c "docker compose version" 2>/dev/null; then
    msg_ok "docker compose работает"
  else
    msg_warn "docker compose не отвечает"
  fi

  if [[ $ENABLE_NVIDIA -eq 1 ]]; then
    msg_info "Проверка NVIDIA..."
    pct exec "$CTID" -- docker run --rm --gpus all nvidia/cuda:12.6.0-base-ubuntu24.04 nvidia-smi 2>/dev/null || \
      msg_warn "NVIDIA тест не прошёл (проверь драйвер на хосте)"
  fi

  header "Готово!"
  echo -e "${GN}Контейнер успешно создан.${CL}"
  echo
  echo "  CTID     : $CTID"
  echo "  Hostname : $HOSTNAME"
  echo "  Arch     : $HOST_ARCH"
  echo "  User     : $USERNAME (UID $USER_UID)"
  echo "  Password : $PASSWORD"
  echo "  Config   : /etc/pve/lxc/${CTID}.conf"
  echo
  echo "Команды:"
  echo "  pct enter $CTID"
  echo "  pct exec $CTID -- su - $USERNAME"
  echo "  pct exec $CTID -- docker info"
  [[ $ENABLE_NVIDIA -eq 1 ]] && echo "  pct exec $CTID -- docker run --rm --gpus all nvidia/cuda:12.6.0-base-ubuntu24.04 nvidia-smi"
  echo
  msg_ok "Готово"
}

# ======================== Main ========================
main() {
  clear
  echo -e "${BOLD}${BL}"
  echo "  Proxmox LXC (unprivileged) + Docker + GPU"
  echo "  14500HX + iGPU + 1080 Ti • исправленная версия 2026"
  echo -e "${CL}"

  [[ $EUID -ne 0 ]] && msg_error "Нужен root"

  check_host
  select_storage
  select_template
  gather_params
  show_summary
  create_lxc
  setup_inside
  setup_zfs_mounts
  final
}

main "$@"
