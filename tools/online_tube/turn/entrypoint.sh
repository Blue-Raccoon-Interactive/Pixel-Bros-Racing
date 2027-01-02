#!/bin/sh
set -eu

valid_ipv4() {
  case "$1" in
    ''|*[!0-9.]*) return 1 ;;
  esac
  printf '%s\n' "$1" | awk -F. '
    NF != 4 { exit 1 }
    { for (i = 1; i <= 4; i++) if ($i !~ /^[0-9]+$/ || length($i) > 3 || $i > 255) exit 1 }
    END { if (NR != 1) exit 1 }'
}

umask 077
secret="$(cat /run/secrets/turn_secret)"
case "$secret" in
  ''|*[!0-9a-f]*) echo 'Segredo TURN inválido.' >&2; exit 1 ;;
esac
test "${#secret}" -eq 64 || { echo 'Segredo TURN precisa de 64 caracteres hexadecimais.' >&2; exit 1; }
valid_ipv4 "$PBR_TURN_BIND_IP" && [ "$PBR_TURN_BIND_IP" != 0.0.0.0 ] || exit 1
case "$PBR_TURN_REALM" in
  ''|*[!A-Za-z0-9.-]*) echo 'Domínio TURN inválido.' >&2; exit 1 ;;
esac

config=/tmp/pbr-turnserver.conf
cat /etc/pbr-turnserver.conf > "$config"
printf 'listening-ip=%s\nrelay-ip=%s\nrealm=%s\nstatic-auth-secret=%s\n' \
  "$PBR_TURN_BIND_IP" "$PBR_TURN_BIND_IP" "$PBR_TURN_REALM" "$secret" >> "$config"
if [ -n "${PBR_TURN_PUBLIC_IP:-}" ]; then
  valid_ipv4 "$PBR_TURN_PUBLIC_IP" || exit 1
  printf 'external-ip=%s/%s\n' "$PBR_TURN_PUBLIC_IP" "$PBR_TURN_BIND_IP" >> "$config"
fi
unset secret
exec turnserver -c "$config"
