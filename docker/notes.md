#
#<div align='center'>
#  <a href='https%3A//community-scripts.org' target='_blank' rel='noopener noreferrer'>
#    <img src='https%3A//raw.githubusercontent.com/community-scripts/core/main/images/logo-description.png' alt='Community-Scripts' width='192' height='112' style='width%3A192px;height%3A112px;'/>
#  </a>
#
#  <h2 style='font-size%3A 24px; margin%3A 20px 0;'>Docker LXC</h2>
#
#  <p style='margin%3A 16px 0;'>
#    <a href='https%3A//community-scripts.org/donate' target='_blank' rel='noopener noreferrer'>
#      <img src='https%3A//img.shields.io/badge/%25E2%259D%25A4%25EF%25B8%258F-Sponsoring%2520%2526%2520Donations-FF5E5B' alt='Sponsoring and donations' />
#    </a>
#  </p>
#
#  <p style='margin%3A 12px 0;'>
#    <a href='https%3A//community-scripts.org/scripts/docker' target='_blank' rel='noopener noreferrer'>
#      <img src='https%3A//img.shields.io/badge/%25F0%259F%2593%25A6-Open%2520Script%2520Page-00617f' alt='Open script page' />
#    </a>
#  </p>
#
#  <span style='margin%3A 0 10px;'>
#    <i class="fa fa-github fa-fw" style="color%3A #f5f5f5;"></i>
#    <a href='https%3A//github.com/community-scripts/ProxmoxVE' target='_blank' rel='noopener noreferrer' style='text-decoration%3A none; color%3A #00617f;'>GitHub</a>
#  </span>
#  <span style='margin%3A 0 10px;'>
#    <i class="fa fa-comments fa-fw" style="color%3A #f5f5f5;"></i>
#    <a href='https%3A//github.com/community-scripts/ProxmoxVE/discussions' target='_blank' rel='noopener noreferrer' style='text-decoration%3A none; color%3A #00617f;'>Discussions</a>
#  </span>
#  <span style='margin%3A 0 10px;'>
#    <i class="fa fa-exclamation-circle fa-fw" style="color%3A #f5f5f5;"></i>
#    <a href='https%3A//github.com/community-scripts/ProxmoxVE/issues' target='_blank' rel='noopener noreferrer' style='text-decoration%3A none; color%3A #00617f;'>Issues</a>
#  </span>
#</div>
arch: amd64
cores: 8
dev0: /dev/dri/renderD128,gid=992
dev7: /dev/dri/card1,gid=44
features: nesting=1,keyctl=1
hostname: docker
memory: 32768
mp0: /mnt/D14/data,mp=/mnt/data
mp1: /mnt/D14/photos,mp=/mnt/photos
mp10: /M2TB/appdata,mp=/mnt/appdata
mp13: /M2TB/cache,mp=/mnt/cache
mp14: /M2TB/docker,mp=/mnt/docker
mp2: /mnt/D14/docs,mp=/mnt/docs
mp3: /mnt/D14/nvr,mp=/mnt/nvr
mp4: /mnt/D14/cloud,mp=/mnt/cloud
mp5: /mnt/D14/share,mp=/mnt/share
mp6: /mnt/D14/backups,mp=/mnt/backups
mp7: /mnt/D14/games,mp=/mnt/games
mp8: /mnt/D14/projects,mp=/mnt/projects
mp9: /M2TB/stacks,mp=/mnt/stacks
net0: name=eth0,bridge=vmbr0,hwaddr=,ip=dhcp,type=veth
onboot: 0
ostype: debian
rootfs: M2TB-lxc:subvol-122-disk-0,size=100G
swap: 512
tags: community-script;docker
timezone: Asia/Yekaterinburg
unprivileged: 1
lxc.idmap: u 0 100000 1000
lxc.idmap: u 1000 1000 1
lxc.idmap: u 1001 101001 64535
lxc.idmap: g 0 100000 1000
lxc.idmap: g 1000 1000 1
lxc.idmap: g 1001 101001 64535
dev1: /dev/nvidia0,gid=44
dev2: /dev/nvidiactl,gid=44
dev3: /dev/nvidia-uvm,gid=44
dev4: /dev/nvidia-uvm-tools,gid=44
dev5: /dev/nvidia-modeset,gid=44
dev6: /dev/nvidia-caps/nvidia-cap1,gid=44
dev8: /dev/nvidia-caps/nvidia-cap2,gid=44
lxc.cgroup2.devices.allow: c 195:* rwm
lxc.cgroup2.devices.allow: c 507:* rwm
lxc.cgroup2.devices.allow: c 235:* rwm
lxc.prlimit.memlock: unlimited
