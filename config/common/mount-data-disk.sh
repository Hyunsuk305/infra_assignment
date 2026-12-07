#!/bin/bash
# 데이터 디스크를 ext4로 포맷(비어 있을 때만)하고 마운트 + /etc/fstab 등록.
# 사용: sudo bash mount-data-disk.sh <장치> <마운트 위치>    예: /dev/vdb /srv/data
# 안전장치: 이미 파일시스템이 있으면 포맷하지 않음. 파티션이 있거나 다른 곳에 마운트된 장치는 거부.
set -euo pipefail

DEV=${1:?장치 경로가 필요합니다 (예: /dev/vdb)}
MNT=${2:?마운트 위치가 필요합니다 (예: /srv/data)}

if findmnt -rno TARGET "$MNT" >/dev/null 2>&1; then
  echo "이미 마운트됨: $MNT"; exit 0
fi
if [ ! -b "$DEV" ]; then
  echo "장치 없음: $DEV (lsblk 결과를 보고 장치 이름을 지정하세요)"; lsblk; exit 1
fi
if [ "$(lsblk -nro NAME "$DEV" | wc -l)" -gt 1 ]; then
  echo "파티션이 있는 장치는 쓰지 않습니다 (루트 디스크일 수 있음): $DEV"; lsblk "$DEV"; exit 1
fi
if lsblk -nro MOUNTPOINT "$DEV" | grep -q .; then
  echo "다른 곳에 마운트된 장치: $DEV"; exit 1
fi

FSTYPE=$(blkid -o value -s TYPE "$DEV" || true)
if [ -z "$FSTYPE" ]; then
  echo "빈 디스크 → ext4 포맷: $DEV"
  mkfs.ext4 -q -L hb-data "$DEV"
elif [ "$FSTYPE" != "ext4" ]; then
  echo "예상하지 못한 파일시스템($FSTYPE): $DEV. 포맷하지 않고 멈춥니다"; exit 1
fi

UUID=$(blkid -o value -s UUID "$DEV")
mkdir -p "$MNT"
grep -q "UUID=$UUID" /etc/fstab || echo "UUID=$UUID $MNT ext4 defaults,nofail 0 2" >> /etc/fstab
mount "$MNT"
echo "마운트 완료: $DEV → $MNT"
