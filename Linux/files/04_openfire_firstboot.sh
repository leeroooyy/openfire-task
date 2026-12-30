#!/bin/bash
set -euo pipefail

CREDS=/root/Openfire_creds/credentials.txt
CONF=/opt/openfire/conf/openfire.xml
if [[ -f "$CREDS" ]]; then
  exit 0
fi
umask 077
mkdir -p "$(dirname "$CREDS")"

IMDS=http://169.254.169.254/latest
TOKEN="$(curl -sf -m 5 --retry 5 -X PUT "$IMDS/api/token" -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' || true)"
IP="$(curl -sf -m 5 --retry 5 -H "X-aws-ec2-metadata-token: $TOKEN" "$IMDS/meta-data/public-ipv4" || true)"
if [[ ! "$IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]]; then
  IP="$(ip -4 route get 1.1.1.1 | sed -n 's/.* src \([0-9.]*\).*/\1/p')"
fi

new_password() { tr -dc 'A-Za-z0-9' < /dev/urandom | head -c 16 || true; }
ADMIN_PASSWORD="$(new_password)"
USER_PASSWORD="$(new_password)"

cat > "$CREDS" <<INFO
# Openfire - credentials of this VM (generated on first start)
ADMIN_CONSOLE=http://$IP:9090
ADMIN_CONSOLE_TLS=https://$IP:9091
ADMIN_USER=admin
ADMIN_PASSWORD=$ADMIN_PASSWORD
XMPP_DOMAIN=$IP
XMPP_PORT=5222
XMPP_USER=user1
XMPP_PASSWORD=$USER_PASSWORD
INFO
cat /opt/openfire/VERSION >> "$CREDS"

cat > "$CONF" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<jive>
  <adminConsole>
    <port>9090</port>
    <securePort>9091</securePort>
    <interface>0.0.0.0</interface>
  </adminConsole>
  <connectionProvider>
    <className>org.jivesoftware.database.EmbeddedConnectionProvider</className>
  </connectionProvider>
  <autosetup>
    <run>true</run>
    <locale>en</locale>
    <xmpp>
      <domain>$IP</domain>
      <fqdn>$IP</fqdn>
      <auth>
        <anonymous>false</anonymous>
      </auth>
    </xmpp>
    <database>
      <mode>embedded</mode>
    </database>
    <admin>
      <email>admin@example.com</email>
      <password>$ADMIN_PASSWORD</password>
    </admin>
    <users>
      <user1>
        <username>user1</username>
        <password>$USER_PASSWORD</password>
        <name>User One</name>
      </user1>
    </users>
  </autosetup>
</jive>
XML
chown openfire:openfire "$CONF"
systemctl start openfire

for i in $(seq 1 60); do
  CODE="$(curl -s -m 5 -o /dev/null -w '%{http_code}' http://127.0.0.1:9090/login.jsp || true)"
  if [[ "$CODE" == 200 && -n "$(ss -Hltn 'sport = :5222')" ]] && ! grep -q '<autosetup>' "$CONF"; then
    echo "Openfire is ready"
    ls -la "$(dirname "$CREDS")"
    exit 0
  fi
  echo "Waiting for Openfire... ($i/60), HTTP $CODE"
  sleep 5
done
journalctl -u openfire -n 40 --no-pager || true
tail -n 40 /opt/openfire/logs/openfire.log || true
echo "ERROR: Openfire did not start"
exit 1
