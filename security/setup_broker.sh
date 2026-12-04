set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
    echo "run with sudo"
    exit 1
fi
here="$(cd "$(dirname "$0")" && pwd)"
owner="${SUDO_USER:-root}"
users=(gateway uno1 nano monitor admin)
passwd_file=/etc/mosquitto/passwd
creds="$here/credentials.env"

umask 077
: >"$creds"
rm -f "$passwd_file"
first=1
for u in "${users[@]}"; do
    pw="$(openssl rand -base64 24 | tr -d '/+=\n' | cut -c1-20)"
    if [ "$first" -eq 1 ]; then
        mosquitto_passwd -b -c "$passwd_file" "$u" "$pw"
        first=0
    else mosquitto_passwd -b "$passwd_file" "$u" "$pw"; fi
    echo "${u^^}_PASS=$pw" >>"$creds"
done
chown "$owner":"$owner" "$creds"
chown mosquitto:mosquitto "$passwd_file"
chmod 640 "$passwd_file"

install -o mosquitto -g mosquitto -m 640 "$here/acl.conf" /etc/mosquitto/acl

if [ -f /etc/mosquitto/conf.d/lan.conf ]; then
    mv /etc/mosquitto/conf.d/lan.conf /etc/mosquitto/lan.conf.anonymous.bak # outside conf.d so it is not loaded
fi
cat >/etc/mosquitto/conf.d/lan.conf <<'EOF'
allow_anonymous false
password_file /etc/mosquitto/passwd
acl_file /etc/mosquitto/acl

listener 1883

listener 9001
protocol websockets
EOF

systemctl restart mosquitto
systemctl --no-pager --lines=0 status mosquitto | head -3
echo "done. passwords are in $creds"
echo "undo: sudo mv /etc/mosquitto/lan.conf.anonymous.bak /etc/mosquitto/conf.d/lan.conf && sudo systemctl restart mosquitto"
