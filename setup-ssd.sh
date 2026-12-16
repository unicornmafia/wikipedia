#!/bin/bash
# One-time (needs root): a 150G LVM volume on the SSD for the wiki database.
#   sudo bash ~/src/wiki/setup-ssd.sh
set -euo pipefail
VG=ubuntu-vg LV=wikidb MNT=/srv/wikidb
lvs "$VG/$LV" >/dev/null 2>&1 || lvcreate -L 150G -n "$LV" "$VG"
blkid "/dev/$VG/$LV" >/dev/null 2>&1 || mkfs.ext4 -L wikidb "/dev/$VG/$LV"
mkdir -p "$MNT"
grep -q "/dev/$VG/$LV" /etc/fstab || \
  echo "/dev/$VG/$LV  $MNT  ext4  defaults,noatime  0  2" >> /etc/fstab
systemctl daemon-reload
mountpoint -q "$MNT" || mount "$MNT"
mkdir -p "$MNT/mysql"
chown -R thomas:thomas "$MNT"
df -h "$MNT"
vgs "$VG"
