#!/bin/sh
# 過去の先読みだけで展開後10.4 GiB。Nix の min-free は GC の開始条件で、空きは予約しない。
minimum_kib=$((16 * 1024 * 1024))
available=$(/bin/df -Pk /nix | /usr/bin/awk 'NR == 2 {print $4}')
case "$available" in
  ''|*[!0-9]*)
    echo "Nix の空き容量を取得できないため自動ビルドを見送ります" >&2
    exit 1 ;;
esac
if [ "$available" -lt "$minimum_kib" ]; then
  echo "$(date '+%F %T') /nix の空き $((available / 1024)) MiB が 16 GiB 未満のため自動ビルドを見送ります" >&2
  exit 1
fi
