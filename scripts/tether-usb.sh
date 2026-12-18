#!/usr/bin/env bash
# Tethering transparente por USB usando sshuttle + el iPhone.
# Uso: sudo ./scripts/tether-usb.sh
set -euo pipefail

if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
  echo "Ejecutalo con sudo: sudo $0" >&2
  exit 1
fi

REAL_USER=${SUDO_USER:-${USER}}
REAL_HOME=$(getent passwd "$REAL_USER" | cut -d: -f6)
SSH_KEY="$REAL_HOME/.ssh/id_ed25519"
if [[ ! -f "$SSH_KEY" ]]; then
  echo "No encuentro la clave SSH en $SSH_KEY" >&2
  exit 1
fi

TUNNEL_PORT=2222
if ! pgrep -f "iproxy $TUNNEL_PORT" >/dev/null 2>&1; then
  echo "No parece estar corriendo 'iproxy $TUNNEL_PORT 22'." >&2
  echo "Levantalo en otra terminal: iproxy $TUNNEL_PORT 22" >&2
  exit 1
fi

# Interfaz dummy con IP propia y ruta por defecto de baja prioridad.
# Necesaria para que los paquetes lleguen a la cadena OUTPUT (donde sshuttle
# hace REDIRECT) aunque la Wi-Fi de la PC esté apagada, y para que la IP
# origen no sea 127.0.0.1 (el kernel descartaría las respuestas).
DUMMY_IF=iostether0
DUMMY_IP=10.255.255.1
ROUTE_METRIC=10000
LINK_CREATED=0

cleanup() {
  if [[ $LINK_CREATED -eq 1 ]]; then
    ip link del "$DUMMY_IF" 2>/dev/null || true
    echo "Interfaz dummy $DUMMY_IF eliminada."
  else
    ip route del default dev "$DUMMY_IF" metric "$ROUTE_METRIC" 2>/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

if ! ip link show dev "$DUMMY_IF" >/dev/null 2>&1; then
  ip link add "$DUMMY_IF" type dummy
  LINK_CREATED=1
fi
ip link set dev "$DUMMY_IF" up
if ! ip -4 addr show dev "$DUMMY_IF" | grep -q "$DUMMY_IP/32"; then
  ip addr add "$DUMMY_IP/32" dev "$DUMMY_IF"
fi
if ! ip route show default | grep -q "dev $DUMMY_IF metric $ROUTE_METRIC"; then
  ip route add default dev "$DUMMY_IF" metric "$ROUTE_METRIC"
fi
echo "Ruta dummy lista: $DUMMY_IP en $DUMMY_IF (default metric $ROUTE_METRIC)"

sshuttle \
  --python /var/jb/usr/bin/python3 \
  -e "ssh -i $SSH_KEY" \
  -r "mobile@localhost:$TUNNEL_PORT" \
  --dns --to-ns 1.1.1.1 --disable-ipv6 \
  0/0
