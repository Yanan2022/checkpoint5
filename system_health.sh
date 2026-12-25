#!/bin/bash
# system_health.sh - Vérifie l'état du système et enregistre un rapport
# Utilisation : sudo ./system_health.sh

# ---------- Configuration ----------
LOG_FILE="/var/log/system_health.log"
DISK_LIMIT=80                          # seuil d'alerte disque en %
PING_HOST="google.com"
SERVICES="ssh apache2 nginx cron"      # sur CentOS/RHEL : sshd httpd nginx crond

export LC_ALL=C                        # sortie des commandes toujours en anglais

# ---------- 1. Informations système ----------
system_info() {
    echo "Date: $(date)"
    echo "Hostname: $(hostname)"
    if command -v lsb_release > /dev/null; then
        echo "OS: $(lsb_release -ds 2> /dev/null)"
    else
        # lsb_release n'est pas toujours installé
        echo "OS: $(grep '^PRETTY_NAME=' /etc/os-release | cut -d '"' -f 2)"
    fi
    echo "Kernel: $(uname -r)"
    echo "Uptime: $(uptime -p | sed 's/^up //')"
}

# ---------- 2. CPU et mémoire ----------
cpu_memory() {
    # La 1re mesure de top est une moyenne depuis le démarrage :
    # on en fait 2 et on garde la dernière. CPU utilisé = 100 - idle
    local idle
    idle=$(top -bn2 -d 1 | grep 'Cpu(s)' | tail -n 1 | sed 's/.*, *\([0-9.]*\) *id.*/\1/')
    echo "CPU Usage: $(echo "$idle" | awk '{printf "%.0f", 100 - $1}')%"
    echo "Memory Usage: $(free -h | awk '/^Mem:/ {print $3 " / " $2}')"
    echo "Top 5 CPU processes:"
    ps -eo pid,user,%cpu,%mem,comm --sort=-%cpu | head -n 6
}

# ---------- 3. Disques ----------
disk_usage() {
    # On ignore les systèmes de fichiers virtuels et les snaps (toujours à 100%)
    df -hP -x tmpfs -x devtmpfs -x squashfs | tail -n +2 |
    while read -r partition size used avail percent mount; do
        echo "Disk: $partition $percent used ($used of $size, $avail free) on $mount"
        if [ "${percent%\%}" -gt "$DISK_LIMIT" ] 2> /dev/null; then
            echo "WARNING: $partition is above ${DISK_LIMIT}% ($percent)"
        fi
    done
}

# ---------- 4. Réseau ----------
network_status() {
    local ip_address
    # Première adresse IPv4 qui n'est pas la boucle locale (127.0.0.1)
    ip_address=$(ip a | awk '/inet / && $2 !~ /^127\./ {print $2; exit}' | cut -d '/' -f 1)
    if ping -c 2 "$PING_HOST" > /dev/null 2>&1; then
        echo "Network: ${ip_address:-no IP} - OK (ping success)"
    else
        echo "Network: ${ip_address:-no IP} - FAILED (cannot reach $PING_HOST)"
    fi
}

# ---------- 5. Services ----------
services_status() {
    local service
    echo "Services:"
    for service in $SERVICES; do
        if systemctl cat "$service" > /dev/null 2>&1; then
            echo "  $service: $(systemctl is-active "$service")"
        else
            echo "  $service: not installed"
        fi
    done
}

# ---------- 6. Journal ----------
save_log() {
    # Ajoute la date et l'heure devant chaque ligne, puis écrit dans le journal
    local now
    now=$(date '+%Y-%m-%d %H:%M:%S')
    if [ "$(id -u)" -eq 0 ]; then
        sed "s/^/[$now] /" >> "$LOG_FILE"
    else
        sed "s/^/[$now] /" | sudo tee -a "$LOG_FILE" > /dev/null
    fi
}

# ---------- Programme principal ----------
report=$(
    echo "===== SYSTEM HEALTH REPORT ====="
    system_info
    cpu_memory
    disk_usage
    network_status
    services_status
)

echo "$report"

if echo "$report" | save_log; then
    echo "Report saved to $LOG_FILE"
    echo "================================"
else
    echo "ERROR: could not write to $LOG_FILE" >&2
    exit 1
fi
