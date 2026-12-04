#!/bin/bash
# WLAN-Watchdog für den vzlogger-Pi (stromzaehler).
# Aufruf alle 5 min über /etc/cron.d/wifi-watchdog:
#   PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
#   */5 * * * * root /usr/local/bin/wifi-watchdog.sh
#
# Ablauf: Fritzbox anpingen. Bei Fehlschlag WLAN aus/an. Nach 3 Fehlschlägen
# in Folge Reboot – aber höchstens MAX_REBOOTS Mal hintereinander. Danach gibt
# der Watchdog auf, bis die Fritzbox wieder einmal erreichbar war.
# (Hintergrund: Am 2026-12-04 hing er sonst in einer Reboot-Schleife, weil
# weder ein Reboot noch WLAN aus/an das Problem lösen konnte.)

TARGET=192.168.178.1
MAX_FAILS=3
MAX_REBOOTS=3

# Fehlversuche: /run wird bei jedem Boot geleert -> zählt pro Boot neu.
FAIL_FILE=${FAIL_FILE:-/run/wifi-watchdog.fails}
# Reboots: /var/lib überlebt den Neustart -> zählt über Boots hinweg.
STATE_DIR=${STATE_DIR:-/var/lib/wifi-watchdog}
REBOOT_FILE=$STATE_DIR/reboots
GAVE_UP_FILE=$STATE_DIR/gave-up

log() { logger -t wifi-watchdog "$*"; }

mkdir -p "$STATE_DIR"

if ping -c 3 -W 5 "$TARGET" >/dev/null 2>&1; then
    if [[ -e "$REBOOT_FILE" ]] || [[ -e "$GAVE_UP_FILE" ]]; then
        log "Fritzbox wieder erreichbar, Zähler zurückgesetzt"
    fi
    rm -f "$FAIL_FILE" "$REBOOT_FILE" "$GAVE_UP_FILE"
    exit 0
fi

fails=$(( $(cat "$FAIL_FILE" 2>/dev/null || echo 0) + 1 ))
echo "$fails" > "$FAIL_FILE"
reboots=$(cat "$REBOOT_FILE" 2>/dev/null || echo 0)

if [[ "$fails" -lt "$MAX_FAILS" ]]; then
    log "Fritzbox nicht erreichbar (Versuch $fails), WLAN wird neu aufgebaut"
    nmcli radio wifi off
    sleep "${NMCLI_PAUSE:-5}"
    nmcli radio wifi on
    exit 0
fi

if [[ "$reboots" -lt "$MAX_REBOOTS" ]]; then
    # Zähler nicht speicherbar (z. B. SD-Karte read-only) -> kein Reboot,
    # sonst wäre das Limit wirkungslos und der Pi startet endlos neu.
    if ! echo $(( reboots + 1 )) 2>/dev/null > "$REBOOT_FILE"; then
        log "Reboot-Zähler konnte nicht gespeichert werden – kein Reboot"
        exit 1
    fi
    log "Fritzbox nicht erreichbar (Versuch $fails), Reboot $(( reboots + 1 ))/$MAX_REBOOTS"
    sync
    reboot
    exit 0
fi

# Aufgegeben: nur einmal loggen, danach still bleiben.
if [[ ! -e "$GAVE_UP_FILE" ]]; then
    touch "$GAVE_UP_FILE"
    log "Aufgegeben nach $MAX_REBOOTS Reboots ohne Erfolg – manuell prüfen (Stick/Fritzbox/Config)"
fi
