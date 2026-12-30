#!/bin/bash
set -euo pipefail

if   command -v apt-get >/dev/null; then PM=apt
elif command -v dnf     >/dev/null; then PM=dnf
elif command -v zypper  >/dev/null; then PM=zypper
else echo "Unsupported package manager"; exit 1
fi
echo "Package manager: $PM"

PKGS=(ca-certificates jq unzip fontconfig)
command -v curl    >/dev/null || PKGS+=(curl)
command -v tar     >/dev/null || PKGS+=(tar)
command -v openssl >/dev/null || PKGS+=(openssl)

case "$PM" in
  apt)
    export DEBIAN_FRONTEND=noninteractive
    APT=(apt-get -y -o DPkg::Lock::Timeout=600 -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold)
    for i in 1 2 3 4 5; do
      if "${APT[@]}" update && "${APT[@]}" full-upgrade && "${APT[@]}" install "${PKGS[@]}"; then break; fi
      if [[ "$i" -eq 5 ]]; then echo "apt failed 5 times"; exit 1; fi
      echo "apt failed (mirror sync?), retry $i/5 in 60s"
      sleep 60
    done
    ;;
  dnf)
    dnf -y upgrade
    dnf -y install "${PKGS[@]}"
    ;;
  zypper)
    for i in $(seq 1 60); do
      if zypper --non-interactive lr >/dev/null 2>&1; then break; fi
      echo "Waiting for SUSE repositories... ($i/60)"
      sleep 10
    done
    zypper --non-interactive --gpg-auto-import-keys refresh
    zypper --non-interactive update
    zypper --non-interactive install "${PKGS[@]}"
    ;;
esac

jq --version
openssl version
