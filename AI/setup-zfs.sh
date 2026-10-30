#!/usr/bin/env bash
# =============================================================================
#  setup-zfs.sh — ZFS-датасеты под AI Agent Stack
#
#  ЗАПУСКАТЬ НА ХОСТЕ PROXMOX (не внутри LXC!): датасеты, ARC, права и
#  маунт в конфиг LXC живут на хосте.
#
#  Что делает:
#    1) создаёт <pool>/<base> (lz4, atime=off, acltype=posixacl, xattr=sa,
#       dnodesize=auto) и дочерние датасеты ollama, gguf, hf, hf-cache,
#       unsloth (recordsize=1M) и db (recordsize=16K);
#    2) поднимает ZFS ARC до --arc-gb ГиБ (по умолчанию 16; Proxmox 8/9 сам
#       ограничивает ARC 10% RAM): /etc/modprobe.d/zfs.conf + live-apply;
#    3) chown -R <uid>:<uid> (по умолчанию 100000) под unprivileged LXC;
#    4) прописывает в /etc/pve/lxc/<CTID>.conf lxc.mount.entry с rbind
#       (обычный bind/mp0 НЕ показывает вложенные ZFS-датасеты в контейнере);
#    5) печатает сводку-проверку: свойства датасетов, ARC, конфиг LXC.
#
#  Идемпотентен: существующие датасеты не пересоздаются, блоки в конфигах
#  обновляются по маркерам «>>> ai-agent-stack <<<».
#
#  Запуск:  sudo bash scripts/setup-zfs.sh [--pool tank] [--base ai]
#                 [--ctid 150] [--arc-gb 16] [--uid 100000] [--quota 4T]
#                 [--dry-run] [--help]
#  Примеры: sudo bash scripts/setup-zfs.sh --pool tank --ctid 150
#           sudo bash scripts/setup-zfs.sh --dry-run --arc-gb 24 --quota 4T
# =============================================================================
set -euo pipefail

POOL=""
BASE="ai"
CTID=""
ARC_GB=16
MAP_UID=100000
QUOTA=""
DRY=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --pool)    POOL="$2";    shift 2 ;;
    --base)    BASE="$2";    shift 2 ;;
    --ctid)    CTID="$2";    shift 2 ;;
    --arc-gb)  ARC_GB="$2";  shift 2 ;;
    --uid)     MAP_UID="$2"; shift 2 ;;
    --quota)   QUOTA="$2";   shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) grep '^#' "$0" | head -40; exit 0 ;;
    *) echo "Неизвестный аргумент: $1"; exit 1 ;;
  esac
done

C_GREEN='\033[0;32m'; C_YELLOW='\033[1;33m'; C_RED='\033[0;31m'; C_OFF='\033[0m'
info() { echo -e "${C_GREEN}[+]${C_OFF} $*"; }
warn() { echo -e "${C_YELLOW}[!]${C_OFF} $*"; }
fail() { echo -e "${C_RED}[x]${C_OFF} $*"; exit 1; }
run()  { if [[ $DRY -eq 1 ]]; then info "[dry-run] $*"; else "$@"; fi; }

[[ "$ARC_GB"  =~ ^[0-9]+$ ]] || fail "--arc-gb: целое число ГиБ"
[[ "$MAP_UID" =~ ^[0-9]+$ ]] || fail "--uid: числовой uid"
[[ -z "$CTID" || "$CTID" =~ ^[0-9]+$ ]] || fail "--ctid: числовой VMID контейнера"

# Хук для CI/песочницы: пропустить проверку root. В бою не используйте.
[[ $EUID -eq 0 || -n "${AI_STACK_SKIP_ROOT_CHECK:-}" ]] \
  || fail "Запускайте от root НА ХОСТЕ Proxmox: sudo bash $0"
if grep -qa 'container=lxc' /proc/1/environ 2>/dev/null; then
  fail "Это LXC-контейнер. Скрипт запускается на ХОСТЕ Proxmox."
fi

# --- 0. ZFS доступен? -----------------------------------------------------------
command -v zfs >/dev/null 2>&1 && command -v zpool >/dev/null 2>&1 \
  || fail "ZFS не найден (в Proxmox предустановлен; иначе: apt install zfsutils-linux)"

# --- 1. Пул ---------------------------------------------------------------------
if [[ -z "$POOL" ]]; then
  mapfile -t POOLS < <(zpool list -H -o name 2>/dev/null || true)
  if [[ ${#POOLS[@]} -eq 1 ]]; then
    POOL="${POOLS[0]}"
  elif [[ ${#POOLS[@]} -gt 1 ]] && printf '%s\n' "${POOLS[@]}" | grep -qx 'rpool'; then
    POOL="rpool"
    warn "Пулов несколько (${POOLS[*]}) — беру rpool. Если модели будут на другом диске: --pool <имя>"
  else
    fail "Укажите пул: --pool <имя>. Найдены: ${POOLS[*]:-никакие (ZFS-пулов нет)}"
  fi
fi
zpool list -H -o name "$POOL" >/dev/null 2>&1 \
  || fail "Пул '$POOL' не найден. Есть: $(zpool list -H -o name 2>/dev/null | tr '\n' ' ')"

BASE_DS="${POOL}/${BASE}"
info "Пул: ${POOL} -> датасет: ${BASE_DS} (ARC: ${ARC_GB} GiB, uid: ${MAP_UID}, dry-run: $([[ $DRY -eq 1 ]] && echo да || echo нет))"

# --- 2. Родительский датасет ------------------------------------------------------
if zfs list -H -o name "$BASE_DS" >/dev/null 2>&1; then
  info "Датасет $BASE_DS уже существует — обновляю свойства"
  for kv in compression=lz4 atime=off acltype=posixacl xattr=sa dnodesize=auto; do
    run zfs set "$kv" "$BASE_DS"
  done
else
  GUESS="/${POOL}/${BASE}"
  if [[ -d "$GUESS" ]] && [[ -n "$(ls -A "$GUESS" 2>/dev/null || true)" ]]; then
    fail "Каталог $GUESS уже существует (не ZFS-датасет) и не пуст.
    Освободите путь и повторите, например:
      mv ${GUESS} ${GUESS}.old          # zfs create положит датасет на это место
      bash $0 ...                        # повторный запуск
      cp -a ${GUESS}.old/. ${GUESS}/ && rm -rf ${GUESS}.old   # вернуть данные"
  fi
  info "Создаю $BASE_DS"
  run zfs create -o compression=lz4 -o atime=off -o acltype=posixacl \
                 -o xattr=sa -o dnodesize=auto "$BASE_DS"
fi

HOST_PATH="$(zfs get -H -o value mountpoint "$BASE_DS")"
if [[ "$HOST_PATH" == "none" || "$HOST_PATH" == "legacy" ]]; then
  fail "У $BASE_DS mountpoint=$HOST_PATH. Скрипт работает с автомаунтом: zfs set mountpoint=/${POOL}/${BASE} ${BASE_DS}"
fi

# --- 3. Дочерние датасеты (1:1 с подкаталогами стека /mnt/model/*) ----------------
CHILDREN_1M=(ollama gguf hf hf-cache unsloth)
for d in "${CHILDREN_1M[@]}"; do
  if zfs list -H -o name "$BASE_DS/$d" >/dev/null 2>&1; then
    info "  $BASE_DS/$d существует"
  else
    run zfs create -o recordsize=1M "$BASE_DS/$d"
  fi
done
if ! zfs list -H -o name "$BASE_DS/db" >/dev/null 2>&1; then
  run zfs create -o recordsize=16K "$BASE_DS/db"
fi
# свойства выставляем идемпотентно (действуют только на НОВЫЕ файлы):
for d in "${CHILDREN_1M[@]}"; do run zfs set recordsize=1M "$BASE_DS/$d"; done
run zfs set recordsize=16K "$BASE_DS/db"
# датасеты с интенсивной записью исключаем из авто-снапшотов (sanoid и т.п.):
run zfs set com.sun:auto-snapshot=false "$BASE_DS/hf-cache" "$BASE_DS/unsloth"
if [[ -n "$QUOTA" ]]; then run zfs set "quota=$QUOTA" "$BASE_DS"; fi

# --- 4. ARC: кеш моделей в RAM ----------------------------------------------------
ARC_BYTES=$(( ARC_GB * 1024 * 1024 * 1024 ))
MODPROBE_DIR="/etc/modprobe.d"
MODPROBE_CONF="$MODPROBE_DIR/zfs.conf"
BLOCK_BEGIN="# >>> ai-agent-stack (setup-zfs.sh) >>>"
BLOCK_END="# <<< ai-agent-stack (setup-zfs.sh) <<<"

ARC_NOW="$(cat /sys/module/zfs/parameters/zfs_arc_max 2>/dev/null || echo неизвестен)"
if [[ "$ARC_NOW" =~ ^[0-9]+$ ]]; then
  info "ARC сейчас: ${ARC_NOW} байт$(awk -v b="$ARC_NOW" 'BEGIN{printf " (%.1f GiB)", b/1073741824}')"
  (( ARC_NOW < ARC_BYTES )) && warn "Это дефолт Proxmox 8/9 (10% RAM) — меньше одной модели. Поднимаю до ${ARC_GB} GiB."
else
  info "Текущий zfs_arc_max: ${ARC_NOW}"
fi

if [[ $DRY -eq 1 ]]; then
  info "[dry-run] $MODPROBE_CONF: options zfs zfs_arc_max=${ARC_BYTES} (${ARC_GB} GiB)"
else
  ARC_COMMENT="# ARC ${ARC_GB} GiB — кеш моделей (Proxmox 8/9 по умолчанию даёт ARC только 10% RAM)"
  mkdir -p "$MODPROBE_DIR"
  if [[ -f "$MODPROBE_CONF" ]] && grep -qF "$BLOCK_BEGIN" "$MODPROBE_CONF"; then
    _tmp="$(mktemp)"
    awk -v b="$BLOCK_BEGIN" -v e="$BLOCK_END" '$0==b{skip=1;next} $0==e{skip=0;next} !skip' \
      "$MODPROBE_CONF" > "$_tmp"
    { cat "$_tmp"; echo "$BLOCK_BEGIN"; echo "$ARC_COMMENT"; \
      echo "options zfs zfs_arc_max=${ARC_BYTES}"; echo "$BLOCK_END"; } > "$MODPROBE_CONF"
    rm -f "$_tmp"
  else
    [[ -f "$MODPROBE_CONF" && "$(tail -c1 "$MODPROBE_CONF" | wc -l)" -eq 0 ]] \
      && echo >> "$MODPROBE_CONF" || true
    { echo "$BLOCK_BEGIN"; echo "$ARC_COMMENT"; \
      echo "options zfs zfs_arc_max=${ARC_BYTES}"; echo "$BLOCK_END"; } >> "$MODPROBE_CONF"
  fi
  info "$MODPROBE_CONF: zfs_arc_max=${ARC_BYTES} (${ARC_GB} GiB)"
  if [[ -e /sys/module/zfs/parameters/zfs_arc_max ]]; then
    echo "$ARC_BYTES" > /sys/module/zfs/parameters/zfs_arc_max \
      && info "ARC применён на лету (без ребута)" \
      || warn "Не удалось применить ARC на лету — вступит после ребута"
  else
    warn "/sys/module/zfs/parameters/zfs_arc_max недоступен — ARC вступит после ребута"
  fi
  run update-initramfs -u -k all
fi

# --- 5. Права под unprivileged LXC (uid-mapping 100000) ----------------------------
info "Права: chown -R ${MAP_UID}:${MAP_UID} ${HOST_PATH}"
run chown -R "${MAP_UID}:${MAP_UID}" "$HOST_PATH"

# --- 6. Конфиг LXC: rbind-маунт моделей ---------------------------------------------
if [[ -n "$CTID" ]]; then
  CONF="/etc/pve/lxc/${CTID}.conf"
  ENTRY="lxc.mount.entry: ${HOST_PATH} mnt/model none rbind,optional,create=dir 0 0"
  [[ -f "$CONF" ]] || fail "Конфиг $CONF не найден (контейнер $CTID существует?)"
  if [[ $DRY -eq 1 ]]; then
    info "[dry-run] $CONF: заменю маунт /mnt/model на: $ENTRY"
  else
    _tmp="$(mktemp)"
    awk -v b="$BLOCK_BEGIN" -v e="$BLOCK_END" '
      $0==b {skip=1; next}
      $0==e {skip=0; next}
      skip  {next}
      $1=="lxc.mount.entry:" && $3=="mnt/model" {
        print "# [setup-zfs.sh] заменено rbind-записью ниже: " $0; next}
      $1 ~ /^mp[0-9]+:$/ && index($0, "mp=/mnt/model") > 0 {
        print "# [setup-zfs.sh] заменено rbind-записью ниже: " $0; next}
      {print}
    ' "$CONF" > "$_tmp"
    { cat "$_tmp"; echo "$BLOCK_BEGIN"; echo "$ENTRY"; echo "$BLOCK_END"; } > "$CONF"
    rm -f "$_tmp"
    info "$CONF: маунт моделей -> mnt/model (rbind)"
    if command -v pct >/dev/null 2>&1 && pct status "$CTID" >/dev/null 2>&1; then
      warn "Контейнер $CTID запущен — перезапустите для применения маунта: pct restart $CTID"
    else
      info "Маунт применится при следующем старте контейнера (pct start $CTID)"
    fi
  fi
fi

# --- 7. Проверка ----------------------------------------------------------------------
echo
info "================= ПРОВЕРКА ================="
if zfs list "$BASE_DS" >/dev/null 2>&1; then
  info "Датасеты ${BASE_DS}:"
  zfs list -o name,mountpoint,used,avail,recordsize,compression,atime -r -s name "$BASE_DS"
  echo "  (xattr=sa, dnodesize=auto, acltype=posixacl наследуются от ${BASE_DS})"
else
  warn "Датасет $BASE_DS ещё не создан (dry-run или ошибка выше)"
fi
echo
info "ARC: $(grep -h 'zfs_arc_max' "$MODPROBE_CONF" 2>/dev/null || echo 'нет записи')"
echo "  живое значение: $(cat /sys/module/zfs/parameters/zfs_arc_max 2>/dev/null || echo '?') байт"
if [[ -n "$CTID" && $DRY -eq 0 ]]; then
  echo
  info "Конфиг LXC (${CONF}):"
  grep -n 'mnt/model' "$CONF" || true
  echo "  после перезапуска контейнера проверьте внутри:"
  echo "    pct exec $CTID -- ls -la /mnt/model"
  echo "    pct exec $CTID -- df -h /mnt/model"
fi
echo
info "Памятка: recordsize действует только на НОВЫЕ файлы — модели, скачанные"
info "раньше, перенесите (mv) после смены настроек, иначе останется старый блок."
info "Снапшот перед чисткой: zfs snapshot ${BASE_DS}/gguf@before-cleanup-\$(date +%F)"
info "============================================"
