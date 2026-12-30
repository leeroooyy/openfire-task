#!/bin/bash
set -euo pipefail

if ! id openfire >/dev/null 2>&1; then
  useradd --system --user-group --home-dir /opt/openfire --shell /sbin/nologin openfire
fi

rm -f /opt/openfire/conf/openfire.xml
chown -R openfire:openfire /opt/openfire
chmod 0755 /opt/openfire/bin/openfire.sh
chmod 0750 /opt/openfire/conf

cat > /etc/systemd/system/openfire.service <<'UNIT'
[Unit]
Description=Openfire XMPP server
After=network-online.target
Wants=network-online.target
ConditionPathExists=/opt/openfire/conf/openfire.xml

[Service]
User=openfire
Group=openfire
WorkingDirectory=/opt/openfire
Environment=JAVA_HOME=/opt/java/current
Environment=OPENFIRE_HOME=/opt/openfire
Environment=OPENFIRE_OPTS=-Xmx768m
ExecStart=/opt/openfire/bin/openfire.sh
# Java коректно завершується по SIGTERM (код 143)
SuccessExitStatus=143
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT

if command -v restorecon >/dev/null; then restorecon -R /opt/openfire /opt/java; fi
systemctl daemon-reload
systemctl enable openfire.service

PORTS=(5222 5269 7443 9090 9091)
if command -v firewall-cmd >/dev/null && systemctl is-active --quiet firewalld; then
  for p in "${PORTS[@]}"; do firewall-cmd --permanent --add-port="$p/tcp"; done
  firewall-cmd --reload
fi
if command -v ufw >/dev/null && [[ "$(ufw status)" == *"Status: active"* ]]; then
  for p in "${PORTS[@]}"; do ufw allow "$p/tcp"; done
fi
