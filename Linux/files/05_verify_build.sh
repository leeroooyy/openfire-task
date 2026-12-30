#!/bin/bash
set -euo pipefail

WORK=/tmp/openfire-build
FIRSTBOOT=/var/lib/cloud/scripts/per-instance/10-openfire.sh
CREDS=/root/Openfire_creds/credentials.txt
fail() {
  echo "ERROR: $1"
  journalctl -u openfire -n 40 --no-pager || true
  tail -n 60 /opt/openfire/logs/openfire.log || true
  exit 1
}
cred() { sed -n "s/^$1=//p" "$CREDS"; }

systemctl is-enabled openfire
tar -C /opt -cpf "$WORK/pristine.tar" openfire

[[ "$(head -c 2 "$FIRSTBOOT")" == '#!' ]] || fail "first boot script must start with #!"
"$FIRSTBOOT" || fail "first boot script failed"

VM_IP="$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')"
echo "VM network address: $VM_IP"

check_ports() {
  local p
  for p in 5222 9090 9091; do
    for _ in $(seq 1 60); do
      if timeout 5 bash -c "</dev/tcp/$VM_IP/$p" 2>/dev/null; then break; fi
      sleep 2
    done
    ss -Hltn "sport = :$p"
    timeout 5 bash -c "</dev/tcp/$VM_IP/$p" || fail "port $p is not reachable on $VM_IP"
    echo "Port $p on $VM_IP: ok"
  done
}
check_admin_login() {
  local jar="$WORK/cookies.txt" base="http://$VM_IP:9090" csrf code
  rm -f "$jar"
  curl -s -m 20 --retry 5 --retry-connrefused -c "$jar" -o /dev/null "$base/login.jsp" || true
  csrf="$(awk '$6 == "csrf" { print $7 }' "$jar")"
  code="$(printf 'login=true&username=admin&password=%s&csrf=%s' "$(cred ADMIN_PASSWORD)" "$csrf" \
    | curl -s -m 20 -b "$jar" -c "$jar" -o /dev/null -w '%{http_code}' --data @- "$base/login.jsp" || true)"
  [[ "$code" == 302 ]] || fail "admin login: HTTP $code"
  code="$(curl -s -m 20 -b "$jar" -o /dev/null -w '%{http_code}' "$base/index.jsp" || true)"
  [[ "$code" == 200 ]] || fail "admin console after login: HTTP $code"
  echo "Admin console login: ok"
}
check_xmpp_login() {
  local domain auth reply
  domain="$(cred XMPP_DOMAIN)"
  auth="$(printf '\0%s\0%s' "$(cred XMPP_USER)" "$(cred XMPP_PASSWORD)" | base64 -w0)"
  reply="$({
      printf "<stream:stream to='%s' xmlns='jabber:client' xmlns:stream='http://etherx.jabber.org/streams' version='1.0'>" "$domain"
      sleep 3
      printf "<auth xmlns='urn:ietf:params:xml:ns:xmpp-sasl' mechanism='PLAIN'>%s</auth>" "$auth"
      sleep 5
    } | timeout 30 openssl s_client -connect "$VM_IP:5222" -starttls xmpp -xmpphost "$domain" 2>&1 || true)"
  if [[ "$reply" != *"<success"* ]]; then
    echo "$reply" | tail -n 20
    fail "XMPP login of user1"
  fi
  echo "XMPP login over TLS: ok"
}

check_ports
check_admin_login
check_xmpp_login
systemctl restart openfire
check_ports
check_admin_login
check_xmpp_login
echo "After service restart: ok"
set -x

systemctl stop openfire
rm -rf /opt/openfire /root/Openfire_creds
tar -C /opt -xpf "$WORK/pristine.tar"
if command -v restorecon >/dev/null; then restorecon -R /opt/openfire; fi
[[ ! -e /opt/openfire/conf/openfire.xml && ! -e /opt/openfire/embedded-db/openfire.script ]] || fail "image is not clean"
systemctl is-enabled openfire

. /opt/openfire/VERSION
echo "BUILD_SUMMARY openfire=$OPENFIRE_VERSION java=$JAVA_VERSION"
