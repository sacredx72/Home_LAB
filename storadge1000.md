# Итоговая инструкция

Обозначения: CT1 = NAS/Cockpit, CT2 = Docker. Датасеты: `/tank/data` (общий), `/tank/appdata` (служебное). Все команды — если не указано иное, **на хосте Proxmox**.

---

## Этап 1. Хост: карта uid + датасеты

```bash
# 1. Делегирование uid (добавить строку root:1000:1 в оба файла, второй обычно уже есть)
echo 'root:1000:1' >> /etc/subuid
echo 'root:1000:1' >> /etc/subgid
```

```bash
# 2. Одинаковый idmap в ОБОИХ конфиги — /etc/pve/lxc/101.conf и 102.conf
#    (контейнеры должны быть ОСТАНОВЛЕНЫ)
lxc.idmap: u 0 100000 1000
lxc.idmap: u 1000 1000 1        # ← ключ: ct-uid 1000 = хост-uid 1000 напрямую
lxc.idmap: u 1001 101001 64535
lxc.idmap: g 0 100000 1000
lxc.idmap: g 1000 1000 1
lxc.idmap: g 1001 101001 64535
# сумма по u и по g = 65536 — проверьте
```

```bash
# 3. Датасеты и права (владелец = 1000, setgid для наследования группы)
zfs create -p tank/appdata                 # если ещё нет — служебные данные CT2
chown -R 1000:1000 /tank/data /tank/appdata
chmod -R g+rwX /tank/data
find /tank/data /tank/appdata -type d -exec chmod g+s {} +
```

```bash
# 4. Точки монтирования (если mpX уже есть — не трогаем)
pct set 101 -mp0 /tank/data,mp=/mnt/data
pct set 102 -mp0 /tank/data,mp=/mnt/data
pct set 102 -mp1 /tank/appdata,mp=/mnt/appdata

# 5. CT2 — фичи для Docker
pct set 102 -features nesting=1,keyctl=1 -onboot 1
pct start 101 && pct start 102
```

## Этап 2. CT1 (NAS/Cockpit) — 3 действия

```bash
pct enter 101
chown -R nas:nas /home/nas        # после смены idmap вернуть владельца домашке
nano /etc/samba/smb.conf          # добавить в шару data:
```

```ini
[data]
   path = /mnt/data
   read only = no
   valid users = nas
   create mask = 0664             # новые файлы — group-writable
   directory mask = 0775
   inherit permissions = yes
```

```bash
systemctl restart smbd
exit
# Проверка: с клиента записать файл через SMB, на хосте →
stat -c '%u:%g %n' /tank/data/*     # должно быть 1000:1000
```

## Этап 3. CT2 — установка Docker

```bash
pct enter 102
apt update && apt -y full-upgrade
curl -fsSL https://get.docker.com | sh      # официальный установщик
systemctl enable --now docker
docker info | grep -E "Storage|Root"        # ждём: overlay2, /var/lib/docker
```

```bash
# Тест схемы прав прямо из Docker:
docker run --rm -v /mnt/data:/mnt/data alpine sh -c \
  'touch /mnt/data/.probe && ls -ln /mnt/data/.probe'
# ожидаеем: -rw-r--r-- 1000 1000
exit
rm /tank/data/.probe     # на хосте
```

Если rootfs мал (<40 GB) — вынести движок на отдельный датасет:

```bash
zfs create tank/docker && chown 100000:100000 /tank/docker   # 100000 = root CT2
pct stop 102 && pct set 102 -mp2 /tank/docker,mp=/var/lib/docker && pct start 102
```

## Этап 4. Сервисы — правила из двух строк

| Тип образа | Что писать в compose |
|---|---|
| linuxserver.io | `PUID: 1000`, `PGID: 1000`, `UMASK: "002"` |
| Immich (официальный rootless-вариант) | всё уже `user: '1000:1000'`; `UPLOAD_LOCATION=/mnt/data/immich`, БД → `/mnt/appdata/immich-db` |
| Официальные с поддержкой uid | `user: "1000:1000"` |
| Nextcloud AIO | схему НЕ форсить; файлы — через External Storage (SMB → CT1) |

```bash
mkdir -p /opt/stacks && cd /opt/stacks/<имя>   # каждый стек в своей папке
docker compose up -d
```

## Финальная проверка (2 минуты)

```bash
# 1. Владельцы сквозь всю цепочку:
docker exec immich_server id                  # → uid=1000
stat -c '%u:%g' /tank/data/immich/library     # → 1000 1000 (хост)
# 2. С клиента по SMB переименовать файл, загруженный в Immich — получилось = схема работает
# 3. systemctl status docker — движок поднялся после рестарта CT2
```

**Запомнить два правила:** `chown/chmod` на датасетах — только с хоста; bind-маунты в vzdump не попадают — датасеты защищать ZFS-снапшотами/репликацией.

Готово. Если что-то не сойдётся на каком-то этапе — пишите, на каком шаге и с каким выводом команды.
