#!/bin/bash
# =============================================================================
# UVDesk Proxmox LXC Installer (Community-Scripts-Stil)
#
# Repo:        https://github.com/HatchetMan111/UV-Desk-Server
# Upstream:    https://github.com/uvdesk/community-skeleton (OSL-3.0, v1.1.8)
# App:         UVDesk Community Helpdesk – Ticket-System (Symfony 5.4) mit
#              Agenten-Dashboard, Kunden-Support-Center, Mailbox-Abruf
# Stack:       Debian 12, PHP 8.2 (FPM) + MariaDB 10.11 + Nginx,
#              In-Container-Build (Composer) – kein Node nötig
# Web-UI:      http://<CT-IP>:8080        (Support Center / Knowledgebase)
# Admin:       http://<CT-IP>:8080/en/member/login
#
# Einzeiler:
#   bash -c "$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/UV-Desk-Server/main/install/uvdesk.sh)"
#
# Modi:
#   (keine)        Neu-Installation (nächste freie CT-ID)
#   --update       App-Code auf den gepinnten Tag aktualisieren (DB bleibt)
#   --uninstall    Container entfernen
#   --status       Service-/HTTP-Status des bestehenden Containers
#   --id <N>       Explizite CT-ID (für --update/--uninstall/--status)
#   --ram <MB>     RAM in MB (Standard 3072)
#   --disk <GB>    Disk in GB (Standard 12)
#   --cores <N>    vCPU (Standard 2)
#   --hostname X   CT-Hostname (Standard: uv-email-desk)
#   --port <N>     Web-Port im CT (Standard 8080)
#   --storage X    Rootfs-Storage (Standard: auto – local-lvm bevorzugt)
#   --admin-name X Anzeigename des Super-Admins (Standard: Admin)
#   --admin-email X E-Mail/Login des Super-Admins (Standard: admin@uvdesk.local)
#   --admin-pass X Admin-Passwort (Standard: generiert, wird ausgegeben)
#   --reset-pass   Setzt das Admin-Passwort auch bei bestehender Installation
#   --yes          Keine Rückfrage (für Automatisierung)
#
# set -Eeuo pipefail + ERR-Trap: vollständige Fehlerkette (Stacktrace, Logs,
# Exit-Codes). Bei Fehler wird ein `bash -x`-Log angeboten.
# =============================================================================

set -Eeuo pipefail

# ---------- Variablen (oben, Community-Scripts-Konform) ----------------------
APP_NAME="uvdesk"
APP_TITLE="UVDesk"
# App-Metadaten (gepinnter Upstream-Tag; per Env UV_TAG überschreibbar)
APP_REPO="https://github.com/uvdesk/community-skeleton.git"
UV_TAG="${UV_TAG:-v1.1.8}"
APP_PORT="${UV_PORT:-8080}"

CTID=""
CT_HOSTNAME="uv-email-desk"
CT_RAM=3072
CT_DISK=12
CT_CORES=2
CT_BRIDGE="vmbr0"
CT_STORAGE=""          # leer = auto (local-lvm bevorzugt, sonst erster rootdir-Storage)
CT_TEMPLATE=""
TMPL_STORAGE="local"
CT_UNPRIVILEGED=1
CT_ONBOOT=1
ASSUME_YES=0
RESET_PASS=0
MODE="install"
# Roh-URL des Installers (für Reinstall-Hinweise in der Fehlerkette)
ONE_LINER="https://raw.githubusercontent.com/HatchetMan111/UV-Desk-Server/main/install/uvdesk.sh"

# Admin-Defaults (Konsistenz mit Inner-Script).
# UVDesk kennt keinen Benutzernamen – Login ist die E-Mail-Adresse.
ADMIN_NAME="Admin"
ADMIN_EMAIL="admin@uvdesk.local"
ADMIN_PASS=""

# Farben / Helper
RED=$'\033[0;31m'; GREEN=$'\033[0;32m'; YELLOW=$'\033[1;33m'
BLUE=$'\033[0;34m'; BOLD=$'\033[1m'; NC=$'\033[0m'
info()  { echo -e "${BLUE}ℹ${NC} $*"; }
ok()    { echo -e "${GREEN}✔${NC} $*"; }
warn()  { echo -e "${YELLOW}⚠${NC} $*"; }
err()   { echo -e "${RED}✗${NC} $*" >&2; }
header(){ echo -e "\n${BOLD}=== $* ===${NC}"; }
die()   { err "$*"; exit 1; }

# Fehlerkette: vollständiger Kontext + bash -x-Angebot
on_error() {
  local ec=$1 line=$2
  echo -e "\n${RED}${BOLD}████████  INSTALLATION FEHLGESCHLAGEN  ████████${NC}" >&2
  err "Exit-Code : $ec"
  err "Befehl/Zeile: Zeile $line"
  err "Modus      : $MODE"
  [ -n "${CTID:-}" ] && err "CT-ID      : $CTID"
  echo -e "\n${YELLOW}--- Letzte 40 Zeilen Setup-Log (falls vorhanden) ---${NC}" >&2
  if [ -n "${SETUP_LOG:-}" ] && [ -f "${SETUP_LOG}" ]; then
    tail -n 40 "${SETUP_LOG}" >&2 || true
  else
    echo "(kein Setup-Log vorhanden)" >&2
  fi
  echo -e "\n${YELLOW}--- Diagnose-Hinweise ---${NC}" >&2
  echo "• Vollständiges Log mit Zeilennummern erneut erzeugen:" >&2
  echo "    bash -x \"\$0\" $* 2>&1 | tee /tmp/uvdesk-install-debug.log" >&2
  echo "• Container-Status:  pct status ${CTID:-<id>} ; pct config ${CTID:-<id>}" >&2
  echo "• In-Container-Logs: pct exec ${CTID:-<id>} -- tail -n 80 /var/log/uvdesk-setup.log" >&2
  echo "${RED}████████████████████████████████████████████${NC}" >&2
}
trap 'on_error $? $LINENO' ERR

# ---------- Argumente --------------------------------------------------------
# Grube: bash -c "$(wget -qLO - URL)" belegt $0 mit dem ersten Arg → Fallback
if [[ "${0}" == -* ]]; then set -- "${0}" "$@"; fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --update)     MODE="update"; shift ;;
    --uninstall)  MODE="uninstall"; shift ;;
    --status)     MODE="status"; shift ;;
    --id)         CTID="$2"; shift 2 ;;
    --ram)        CT_RAM="$2"; shift 2 ;;
    --disk)       CT_DISK="$2"; shift 2 ;;
    --cores)      CT_CORES="$2"; shift 2 ;;
    --hostname)   CT_HOSTNAME="$2"; shift 2 ;;
    --port)       APP_PORT="$2"; shift 2 ;;
    --bridge)     CT_BRIDGE="$2"; shift 2 ;;
    --storage)    CT_STORAGE="$2"; shift 2 ;;
    --admin-name) ADMIN_NAME="$2"; shift 2 ;;
    --admin-email) ADMIN_EMAIL="$2"; shift 2 ;;
    --admin-pass)  ADMIN_PASS="$2"; RESET_PASS=1; shift 2 ;;   # explizit ⇒ setzen
    --reset-pass) RESET_PASS=1; shift ;;   # Admin-Passwort auf --admin-pass setzen
    --yes|-y)     ASSUME_YES=1; shift ;;
    --)           shift ;;   # Standard-Trenner: "bash -c ... -- --update" belegt $0 mit "--"
    -h|--help)    sed -n '2,42p' "$0"; exit 0 ;;
    *)            die "Unbekannte Option: $1 (siehe --help)" ;;
  esac
done

# ---------- Root-Prüfung -----------------------------------------------------
if [[ $EUID -ne 0 ]]; then
  die "Dieses Script muss als root auf dem Proxmox-Host laufen (sudo -i)."
fi
command -v pct >/dev/null 2>&1 || die "pct nicht gefunden – läuft das hier auf einem Proxmox-Host?"
command -v wget >/dev/null 2>&1 || { apt-get update -qq && apt-get install -y -qq wget ca-certificates; }

# Admin-E-Mail wird in SQL-Abfragen verwendet → Format hart prüfen (kein ' möglich)
case "$ADMIN_EMAIL" in
  *\"*|*\'*) die "Ungültige Admin-E-Mail: '$ADMIN_EMAIL' (Anführungszeichen sind nicht erlaubt)." ;;
esac
if ! [[ "$ADMIN_EMAIL" =~ ^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$ ]]; then
  die "Ungültige Admin-E-Mail: '$ADMIN_EMAIL' (Format name@domain.tld nötig)."
fi

# Passwort NUR generieren, wenn keines vorgegeben wurde – ohne Pipe (SIGPIPE-Grube:
# `tr … | head -c` stirbt unter pipefail mit Exit 141). Hex = URL-sicher für DATABASE_URL.
PASS_SOURCE="neu gesetzt"
if [ -z "${ADMIN_PASS:-}" ]; then
  ADMIN_PASS="$(openssl rand -hex 12)"
fi

SETUP_LOG="/tmp/${APP_NAME}-setup.log"

# ---------- CT-Helfer --------------------------------------------------------
find_free_id() {
  local id
  id="$(pvesh get /cluster/nextid 2>/dev/null | tr -d '[:space:]')"
  if [[ "$id" =~ ^[0-9]+$ ]]; then echo "$id"; return 0; fi
  # Fallback: höchste ID + 1
  local max=100 v
  while read -r v _; do [[ "$v" =~ ^[0-9]+$ ]] && (( v > max )) && max=$v; done < <(pct list)
  echo $((max + 1))
}

# Grube 13/27: Name ist IMMER das letzte Feld; Fallback über pct config
find_ct_id_by_hostname() {
  local name="$1" id
  if [[ -n "${CTID:-}" ]]; then echo "$CTID"; return 0; fi
  while read -r id _; do
    [[ "$id" =~ ^[0-9]+$ ]] || continue
    if pct config "$id" 2>/dev/null | grep -q "^hostname: ${name}$"; then echo "$id"; return 0; fi
  done < <(pct list)
  return 1
}

# Host-Arch → Template-Arch (Grube 31a: arm64-vor-amd64-Falle)
host_arch() {
  local a; a="$(dpkg --print-architecture 2>/dev/null || uname -m)"
  case "$a" in
    x86_64|amd64) echo amd64 ;;
    aarch64|arm64) echo arm64 ;;
    *) echo "$a" ;;
  esac
}

# Storage-Listen aus pvesm (Spalte 1 = Name in allen PVE-Formaten)
storage_names() { # $1 = content-Filter (vztmpl|rootdir)
  local list=""
  list="$(pvesm status --content "$1" 2>/dev/null | awk 'NR>1 {print $1}' || true)"
  printf '%s\n' "$list"
}

# Template-Storage: der Rootfs-Storage kann KEINE vztmpl-Dateien halten
# (LVM-Thin-Fehler „contains illegal characters", Grube 86) → separat wählen.
choose_template_storage() {
  local list first
  list="$(storage_names vztmpl)"
  case $'\n'"$list"$'\n' in
    *$'\nlocal\n'*) echo "local"; return 0 ;;
  esac
  first="$(printf '%s\n' "$list" | awk 'NF {print; exit}')"
  echo "${first:-local}"
}

# Rootfs-Storage: explizit gesetztes --storage gewinnt; sonst local-lvm, sonst erster.
choose_rootfs_storage() {
  if [ -n "${CT_STORAGE:-}" ]; then echo "$CT_STORAGE"; return 0; fi
  local list first
  list="$(storage_names rootdir)"
  case $'\n'"$list"$'\n' in
    *$'\nlocal-lvm\n'*) echo "local-lvm"; return 0 ;;
  esac
  first="$(printf '%s\n' "$list" | awk 'NF {print; exit}')"
  echo "${first:-local-lvm}"
}

# Arch-bewusste Template-Wahl + Download. NUR Debian 12 (PHP 8.2):
# Debian 13 liefert PHP 8.4 – UVDesk/Symfony 5.4 ist darauf nicht freigegeben.
prepare_template() {
  local arch; arch="$(host_arch)"
  TMPL_STORAGE="$(choose_template_storage)"
  info "Host-Architektur: $arch  Template-Storage: $TMPL_STORAGE"
  local avail; avail="$(pveam list "$TMPL_STORAGE" 2>/dev/null | awk '{print $1}' | sed 's|.*/||' || true)"
  CT_TEMPLATE="$(echo "$avail" | grep -oE "debian-12-standard[^\ ]*_${arch}\.tar\.(zst|gz)" | sort -rV | head -1 || true)"
  if [ -z "$CT_TEMPLATE" ]; then
    info "Kein passendes Debian-12-Template lokal – lade debian-12-standard (${arch}) ..."
    pveam update >/dev/null 2>&1 || true
    local avail_list; avail_list="$(pveam available 2>/dev/null | awk '{print $2}' | sed 's|.*/||' || true)"
    CT_TEMPLATE="$(echo "$avail_list" | grep -oE "debian-12-standard[^\ ]*_${arch}\.tar\.(zst|gz)" | sort -rV | head -1 || true)"
    [ -n "$CT_TEMPLATE" ] || die "Kein debian-12-standard-Template (${arch}) gefunden. Storages mit vztmpl-Inhalt: $(storage_names vztmpl | tr '\n' ' ')"
    pveam download "$TMPL_STORAGE" "$CT_TEMPLATE" >/dev/null 2>&1 || die "Template-Download fehlgeschlagen: $CT_TEMPLATE"
  fi
  # Existenz prüfen (pct create akzeptiert fehlende Templates still – Grube 5)
  local avail2; avail2="$(pveam list "$TMPL_STORAGE" 2>/dev/null | awk '{print $1}' | sed 's|.*/||' || true)"
  echo "$avail2" | grep -qF "$CT_TEMPLATE" || die "Template $CT_TEMPLATE nicht im Speicher $TMPL_STORAGE."
  ok "Template: $CT_TEMPLATE"
}

wait_ct_network() {
  local id="$1" tries=60 ip
  for ((i=1; i<=tries; i++)); do
    ip="$(pct exec "$id" -- hostname -I 2>/dev/null | awk '{print $1}' || true)"
    if [[ "$ip" =~ ^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$ ]] && [[ "$ip" != 127.* ]]; then
      echo "$ip"; return 0
    fi
    sleep 2
  done
  return 1
}

# Grube 11/11a: DNS separat prüfen, 3 konsekutive Erfolge
verify_ct_dns() {
  local id="$1" host="${2:-deb.debian.org}" ok_count=0 i
  for i in 1 2 3 4 5 6; do
    if pct exec "$id" -- getent hosts "$host" >/dev/null 2>&1; then
      ok_count=$((ok_count + 1))
      [ "$ok_count" -ge 3 ] && return 0
    else
      ok_count=0
    fi
    sleep 2
  done
  warn "DNS im CT flaky – schreibe Fallback-Nameserver."
  local ns; ns="$(awk '/^nameserver/{print $2; exit}' /etc/resolv.conf)"
  pct exec "$id" -- bash -c "printf 'nameserver %s\nnameserver 1.1.1.1\nnameserver 8.8.8.8\n' '${ns:-192.168.178.1}' > /etc/resolv.conf" || true
  pct exec "$id" -- getent hosts "$host" >/dev/null 2>&1 || die "DNS im CT bleibt defekt (siehe Diagnose)."
  ok "DNS-Fallback aktiv."
}

verify_ct_started() {
  local id="$1" i
  for i in $(seq 1 15); do
    [ "$(pct status "$id" 2>/dev/null | awk '{print $2}')" = "running" ] && return 0
    sleep 2
  done
  err "CT $id ist nach 30 s nicht 'running' (Status: $(pct status "$id" 2>/dev/null))."
  err "Häufige Ursache: Template-Arch ≠ Host-Arch. Erzwinge Neu-Install:"
  echo "    pct destroy $id --purge && bash -c \"\$(wget -qLO - $ONE_LINER)\"" >&2
  die "verify_ct_started fehlgeschlagen."
}

# ---------- In-Container Setup-Script ----------------------------------------
render_inner_script() {
cat <<'INNEREOF'
#!/bin/bash
# UVDesk In-Container Setup (wird via pct exec env ... bash /root/uv-inner.sh ausgeführt)
set -Eeuo pipefail
log(){ echo "[$(date '+%H:%M:%S')] $*"; }
err(){ echo "[FEHLER] $*" >&2; }
warn_inner(){ echo "[WARNUNG] $*" >&2; }
# apt mit hartem Zeitlimit + Lock-Timeout: ein stummer Hänger ist ohne
# Fortschrittszeile nicht von Arbeit zu unterscheiden.
APT_LOG="/var/log/uvdesk-apt.log"
SETUP_CLI_LOG="/var/log/uvdesk-setup-cli.log"
: > "$APT_LOG" 2>/dev/null || true
: > "$SETUP_CLI_LOG" 2>/dev/null || true
apt_install() {
  local tag="$1"; shift
  log "apt: installiere ${tag} ..."
  if ! timeout 1500 apt-get install -y -qq --no-install-recommends \
      -o DPkg::Lock::Timeout=120 \
      -o Acquire::http::Timeout=25 -o Acquire::https::Timeout=25 \
      -o Acquire::Retries=2 \
      "$@" >>"$APT_LOG" 2>&1; then
    warn_inner "apt-Install (${tag}) fehlgeschlagen oder Timeout – letzte Logzeilen:"
    tail -n 40 "$APT_LOG" >&2 || true
    return 1
  fi
  return 0
}
trap 'echo "[FEHLER] Exit $? in Zeile $LINENO" >&2' ERR

PORT="${PORT:-8080}"
APP_DIR="/opt/uvdesk"
APP_NAME="${APP_NAME:-uvdesk}"
APP_REPO="${APP_REPO:-https://github.com/uvdesk/community-skeleton.git}"
UV_TAG="${UV_TAG:-v1.1.8}"
DB_NAME="uvdesk"
DB_USER="uvdesk"
DB_PASS="$(openssl rand -hex 16)"
ADMIN_NAME="${ADMIN_NAME:-Admin}"
ADMIN_EMAIL="${ADMIN_EMAIL:-admin@uvdesk.local}"
ADMIN_PASS="${ADMIN_PASS:-}"
RESET_PASS="${RESET_PASS:-0}"

# Live-Grube: der PATH von `pct exec` enthält /usr/local/bin nicht zwangsläufig.
# PATH nur ERGÄNZEN (nie überschreiben).
for _p in /usr/local/sbin /usr/local/bin; do
  case ":${PATH:-}:" in
    *":$_p:"*) ;;
    *) export PATH="${PATH:-}${PATH:+:}$_p" ;;
  esac
done

log "=== Basis-Pakete ==="
export DEBIAN_FRONTEND=noninteractive
export LANG=C.UTF-8 LC_ALL=C.UTF-8
log "apt: update ..."
timeout 300 apt-get update -qq \
  -o Acquire::http::Timeout=25 -o Acquire::https::Timeout=25 \
  -o Acquire::Retries=2 >>"$APT_LOG" 2>&1 || warn_inner "apt-get update mit Problemen (weiter)"
# ext-imap + ext-mailparse sind Pflicht (Composer-Plattform + UVDesk-Mailbox);
# php-intl vermeidet Symfony-Deprecations-Warnungen.
BASIS_PKGS="curl wget ca-certificates gnupg openssl php-fpm php-cli php-mysql \
php-xml php-imap php-mailparse php-mbstring php-intl php-curl php-zip php-gd \
php-bcmath mariadb-server mariadb-client nginx git unzip cron"
_apt_rc=0
# shellcheck disable=SC2086 # BASIS_PKGS ist eine bewusste Wortliste
apt_install "basis-pakete" $BASIS_PKGS || _apt_rc=$?
if [ "${_apt_rc}" != "0" ]; then
  # Live-Fall (CT 106): apt meldet Fehler, obwohl (fast) alles installiert ist –
  # ein hängender Configure-Schritt/Trigger oder Timeout am Ende. Nicht blind
  # abbrechen: erst kaputte dpkg-Zustände reparieren, dann per dpkg-Status
  # prüfen, ob die Pakete WIRKLICH fehlen. Fehlt nichts → weiterlaufen.
  warn_inner "apt-Basisblock meldete Fehler (Exit ${_apt_rc}) – versuche apt-get install -f und prüfe den dpkg-Status ..."
  timeout 600 apt-get install -f -y -qq >>"$APT_LOG" 2>&1 || true
  _missing=""
  for _pkg in $BASIS_PKGS; do
    _st="$(dpkg-query -W -f='${db:Status-Status}' "$_pkg" 2>/dev/null || true)"
    [ "$_st" = "installed" ] || _missing="$_missing $_pkg"
  done
  if [ -n "$_missing" ]; then
    err "Folgende Basis-Pakete fehlen trotz apt-Lauf:${_missing}"
    err "Letzte Zeilen aus apt-Log (${APT_LOG}):"
    tail -n 40 "$APT_LOG" >&2 || true
    exit 1
  fi
  warn_inner "Alle Basis-Pakete sind laut dpkg installiert – der apt-Exit war irreführend, weiter."
fi

# Harte Prüfung der Pflicht-Extensions (sonst stirbt composer update mit
# kryptischer Plattform-Meldung mitten im Build).
PHPVER="$(php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || echo 8.2)"
log "PHP: $(php -v 2>/dev/null | head -1 || true)"
# Ausgabe EINMAL einsammeln und per bash-Vergleich prüfen: `php -m | grep -q`
# stirbt unter pipefail gern mit 141 (grep schließt die Pipe vorzeitig → php
# bekommt SIGPIPE) und meldet fälschlich „Extension fehlt".
_phpmods="$(php -m 2>/dev/null || true)"
_phpmods_lc="$(printf '%s' "$_phpmods" | tr '[:upper:]' '[:lower:]')"
for _ext in imap mailparse mysqli pdo_mysql xml mbstring intl curl zip gd; do
  case $'\n'"$_phpmods_lc"$'\n' in
    *$'\n'"$_ext"$'\n'*) ;;
    *)
      err "PHP-Extension '${_ext}' fehlt (php${PHPVER}-${_ext} installieren)."
      err "Diagnose: php -m ; apt-get install -y php${PHPVER}-${_ext}"
      exit 1 ;;
  esac
done
log "PHP-Extensions ok (imap, mailparse, mysqli, pdo_mysql, xml, mbstring, intl, curl, zip, gd)"

log "=== PHP-FPM ==="
FPM_SVC="$(systemctl list-unit-files 'php*-fpm.service' --no-legend 2>/dev/null | awk '{print $1}' | head -1 || true)"
[ -n "$FPM_SVC" ] || FPM_SVC="php-fpm"
systemctl enable "$FPM_SVC" >/dev/null 2>&1 || true
systemctl start "$FPM_SVC" || true
PHP_SOCK=""
for _i in $(seq 1 15); do
  PHP_SOCK="$(ls /run/php/php*-fpm.sock 2>/dev/null | head -1 || true)"
  [ -n "$PHP_SOCK" ] && break
  sleep 1
done
if [ -z "$PHP_SOCK" ]; then
  PHP_SOCK="/run/php/php${PHPVER}-fpm.sock"
fi
log "PHP-FPM: ${FPM_SVC}  Socket: ${PHP_SOCK}"

# PHP-Tuning: Upstream-Docker setzt memory_limit=1024M; der UVDesk-Wizard
# verlangt max_execution_time >= 30. Uploads: UVDesk erlaubt 2 MB/Datei.
INI_DIR="/etc/php/${PHPVER}/fpm/conf.d"
mkdir -p "$INI_DIR"
cat > "$INI_DIR/99-uvdesk.ini" <<INIEOF
memory_limit = 1024M
max_execution_time = 180
upload_max_filesize = 32M
post_max_size = 32M
INIEOF
systemctl restart "$FPM_SVC" || true

log "=== MariaDB ==="
# Bestehendes DB-Passwort aus der .env übernehmen (Updates bleiben idempotent –
# sonst sperrt ein bei jedem Lauf neues Passwort die App aus der DB aus).
if [ -f "$APP_DIR/.env" ]; then
  _db_url="$(sed -n 's/^DATABASE_URL=//p' "$APP_DIR/.env" | head -1)"
  _existing_pass="$(printf '%s' "$_db_url" | sed -n 's|.*://uvdesk:\([^@]*\)@.*|\1|p')"
  if [ -n "${_existing_pass:-}" ]; then
    DB_PASS="$_existing_pass"
    log "DB-Passwort aus bestehender .env übernommen (stabil bei Updates)."
  fi
fi
systemctl enable mariadb >/dev/null 2>&1 || true
systemctl start mariadb || true
for _i in $(seq 1 30); do
  if mariadb-admin ping >/dev/null 2>&1; then break; fi
  sleep 2
done
mariadb-admin ping >/dev/null 2>&1 || { err "MariaDB startet nicht (mariadb-admin ping fehlgeschlagen)."; exit 1; }
# DB + Rolle anlegen (idempotent). Läuft als root im CT → kein sudo nötig.
if mariadb -N -B -e "SELECT 1" >/dev/null 2>&1; then
  # $(...)-Abfrage statt `| grep -q` (pipefail/SIGPIPE-sichere Variante)
  _sel="$(mariadb -N -B -e "SELECT 1 FROM mysql.user WHERE user='${DB_USER}'" 2>/dev/null || true)"
  case "$_sel" in *1*) ;; *) mariadb -e "CREATE USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}'" >/dev/null ;; esac
  _sel="$(mariadb -N -B -e "SELECT 1 FROM information_schema.schemata WHERE schema_name='${DB_NAME}'" 2>/dev/null || true)"
  case "$_sel" in *1*) ;; *) mariadb -e "CREATE DATABASE \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci" >/dev/null ;; esac
  mariadb -e "ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}'; GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost'; FLUSH PRIVILEGES" >/dev/null
fi
log "MariaDB bereit (DB ${DB_NAME})."

log "=== App-Code (${UV_TAG} aus ${APP_REPO}) ==="
mkdir -p "$(dirname "$APP_DIR")"
if [ -d "$APP_DIR/.git" ]; then
  log "Aktualisiere auf Tag ${UV_TAG} (.env wird gesichert) ..."
  cp -a "$APP_DIR/.env" /tmp/uvdesk-env.bak 2>/dev/null || true
  if ! git -C "$APP_DIR" fetch --force origin "refs/tags/${UV_TAG}:refs/tags/${UV_TAG}" >>"$APT_LOG" 2>&1; then
    git -C "$APP_DIR" fetch --tags origin >>"$APT_LOG" 2>&1 || true
  fi
  git -C "$APP_DIR" reset --hard "$UV_TAG" >>"$APT_LOG" 2>&1 \
    || { err "git reset --hard ${UV_TAG} fehlgeschlagen – letzte Logzeilen:"; tail -n 8 "$APT_LOG" >&2 || true; exit 1; }
  # Die Skeleton-.env ist getrackt und wurde vom Reset überschrieben → zurückspielen
  if [ -f /tmp/uvdesk-env.bak ]; then cp -a /tmp/uvdesk-env.bak "$APP_DIR/.env"; fi
else
  rm -rf "$APP_DIR"
  # Geht NICHT ohne die Prüfung: nackter Exit 128 ohne Meldung hilft niemandem.
  if ! git clone --depth 1 --branch "$UV_TAG" "$APP_REPO" "$APP_DIR" >>"$APT_LOG" 2>&1; then
    err "git clone (Tag ${UV_TAG}) fehlgeschlagen – Ursachen: Tag existiert nicht / DNS / Firewall."
    tail -n 8 "$APT_LOG" >&2 || true
    exit 1
  fi
  [ -d "$APP_DIR/.git" ] && [ -f "$APP_DIR/composer.json" ] || { err "Clone unvollständig (.git/composer.json fehlt)."; exit 1; }
fi
log "App bei $(git -C "$APP_DIR" rev-parse --short HEAD 2>/dev/null || echo unbekannt)"

log "=== Composer ==="
# Live-Grube: `composer --version` HÄNGT als root stumm (Prompt nach stderr).
# Alle Aufrufe: COMPOSER_ALLOW_SUPERUSER=1 + --no-interaction + timeout.
composer_ok() {
  timeout 60 env COMPOSER_ALLOW_SUPERUSER=1 composer --version \
    --no-interaction >/dev/null 2>&1
}
if command -v composer >/dev/null 2>&1 && ! composer_ok; then
  warn_inner "vorhandener Composer unbrauchbar: $(command -v composer) – wird ersetzt."
  rm -f "$(command -v composer)" 2>/dev/null || true
fi
if ! command -v composer >/dev/null 2>&1; then
  log "apt: installiere composer ..."
  apt-get install -y -qq composer unzip >>"$APT_LOG" 2>&1 || true
fi
if ! composer_ok; then
  log "apt-Composer nicht verfügbar – nutze offiziellen Installer ..."
  EXPECTED_CHECKSUM="$(php -r 'copy("https://composer.github.io/installer.sig", "php://stdout");' 2>/dev/null || true)"
  php -r "copy('https://getcomposer.org/installer', 'composer-setup.php');" 2>/dev/null || true
  if [ -f composer-setup.php ]; then
    ACTUAL_CHECKSUM="$(php -r "echo hash_file('sha384', 'composer-setup.php');" 2>/dev/null || true)"
    if [ -n "$EXPECTED_CHECKSUM" ] && [ -n "$ACTUAL_CHECKSUM" ] && [ "$EXPECTED_CHECKSUM" != "$ACTUAL_CHECKSUM" ]; then
      err "Composer-Installer-Checksumme ungültig – verwerfe Download."
      rm -f composer-setup.php
    else
      [ -n "$EXPECTED_CHECKSUM" ] || warn_inner "Signatur nicht abrufbar – prüfe Installer-Hash nicht."
      php composer-setup.php --install-dir=/usr/local/bin --filename=composer --quiet || true
      rm -f composer-setup.php
    fi
  fi
fi
if ! composer_ok; then
  log "Letzter Fallback: composer-stable.phar direkt ..."
  curl -fsSL --retry 3 --retry-delay 3 --connect-timeout 20 --max-time 300 \
    https://getcomposer.org/composer-stable.phar -o /usr/local/bin/composer.phar
  printf '#!/bin/sh\nCOMPOSER_ALLOW_SUPERUSER=1 exec php /usr/local/bin/composer.phar --no-interaction "$@"\n' > /usr/local/bin/composer
  chmod +x /usr/local/bin/composer /usr/local/bin/composer.phar
fi
if ! composer_ok; then
  err "Composer ist nicht lauffähig (apt, Installer und phar-Fallback scheiterten)."
  err "Diagnose: COMPOSER_ALLOW_SUPERUSER=1 composer --version ; php -v"
  exit 1
fi
log "composer: $(timeout 60 env COMPOSER_ALLOW_SUPERUSER=1 composer --version --no-interaction 2>/dev/null | head -1 || true)"
cd "$APP_DIR"
# Live-Fund (lokal bewiesen): Composer >= 2.10 BLOCKT nesbot/carbon (Dep von
# intervention/imagecache aus dem Skeleton) wegen Security-Advisories – die
# Auflösung scheitert, bevor ein Paket installiert wird. Upstream kennt das
# nicht; wir schalten die Blockade nur für dieses Projekt ab.
log "composer: policy.advisories.block=false (Carbon-Advisory-Blockade umgehen) ..."
env COMPOSER_ALLOW_SUPERUSER=1 composer config policy.advisories.block false >>"$APT_LOG" 2>&1 || true
# Bewusst `update` statt `install`: der Skeleton nutzt symfony/flex
# (flex-require). Frischer Clone hat kein Lock → update löst auf UND installiert.
# KEIN --no-dev: das Fixtures-Bundle wird für die Ersteinrichtung gebraucht.
log "composer update (kann einige Minuten dauern) ..."
if ! timeout 1800 env COMPOSER_ALLOW_SUPERUSER=1 COMPOSER_PROCESS_TIMEOUT=600 \
    composer update --no-interaction --no-progress \
    >>"$APT_LOG" 2>&1; then
  err "composer update fehlgeschlagen oder Timeout – letzte Logzeilen:"
  tail -n 15 "$APT_LOG" >&2 || true
  exit 1
fi
log "composer update fertig."

log "=== .env schreiben ==="
[ -f "$APP_DIR/.env" ] || { err ".env fehlt nach dem Checkout – Abbruch."; exit 1; }
# Bestehendes APP_SECRET behalten (Sessions/RememberMe bleiben gültig).
APP_SECRET_EXISTING="$(sed -n 's/^APP_SECRET=//p' "$APP_DIR/.env" | head -1)"
if [ -n "$APP_SECRET_EXISTING" ] && [ "$APP_SECRET_EXISTING" != "YOUR_APP_SECRET" ]; then
  APP_SECRET_VAL="$APP_SECRET_EXISTING"
else
  APP_SECRET_VAL="$(openssl rand -hex 32)"
fi
UV_DB_PASS="$DB_PASS" UV_APP_SECRET="$APP_SECRET_VAL" UV_MAILER_DSN="null://null" \
php -r '
$env = file_get_contents(".env");
$vals = [
  "APP_ENV" => "prod",
  "APP_DEBUG" => "false",
  "APP_SECRET" => getenv("UV_APP_SECRET"),
  "DATABASE_URL" => "mysql://uvdesk:" . getenv("UV_DB_PASS") . "@127.0.0.1:3306/uvdesk",
  "MAILER_DSN" => getenv("UV_MAILER_DSN"),
];
foreach ($vals as $k => $v) {
  if ($v === "" || $v === false) continue;
  $line = $k . "=" . $v;
  if (preg_match("/^" . preg_quote($k, "/") . "=/m", $env)) {
    $env = preg_replace("/^" . preg_quote($k, "/") . "=.*$/m", $line, $env);
  } else {
    $env .= PHP_EOL . $line;
  }
}
file_put_contents(".env", $env);
'
# Harte Prüfung: ohne diese Werte startet Symfony nicht sinnvoll.
for _k in APP_SECRET DATABASE_URL; do
  _v="$(sed -n "s/^${_k}=//p" "$APP_DIR/.env" | head -1)"
  if [ -z "$_v" ] || [ "$_v" = "YOUR_APP_SECRET" ]; then
    err ".env unvollständig: ${_k} ist leer/Platzhalter."
    exit 1
  fi
done
log ".env geschrieben (APP_ENV=prod, DATABASE_URL gesetzt)."

log "=== Verzeichnisse + Rechte ==="
mkdir -p "$APP_DIR/var/cache" "$APP_DIR/var/log" "$APP_DIR/public/assets" "$APP_DIR/public/attachments"
id www-data >/dev/null 2>&1 || useradd -r -s /usr/sbin/nologin www-data || true
chown -R www-data:www-data "$APP_DIR/var" "$APP_DIR/public/assets" "$APP_DIR/public/attachments" 2>/dev/null || true
chown root:www-data "$APP_DIR/.env" 2>/dev/null || true
chmod 0640 "$APP_DIR/.env" 2>/dev/null || true
chmod -R a+rX "$APP_DIR/public" 2>/dev/null || true

# Konsolen-Kommandos als www-data laufen lassen, damit var/cache & Logs von
# Anfang an der richtigen Ownership gehören (root-Cache = 500er für FPM).
run_console() {
  log "console: php bin/console $*"
  timeout 900 runuser -u www-data -- php bin/console "$@" >>"$SETUP_CLI_LOG" 2>&1
}

log "=== Datenbank-Schema + Fixtures (Migration-Wizard) ==="
# WICHTIG (lokal bewiesen): uvdesk_wizard:database:migrate lädt im frischen
# Fall Fixtures – DoctrineFixturesBundle ist upstream aber NUR für dev/test
# registriert → in prod endet der Wizard mit „commands defined in the
# doctrine:fixtures namespace" NICHTS. Deshalb: --env=dev für die Migration,
# danach läuft die App mit APP_ENV=prod aus der .env.
_rc=0
run_console uvdesk_wizard:database:migrate --env=dev --no-interaction || _rc=$?
if [ "${_rc:-0}" != "0" ]; then
  err "Migration fehlgeschlagen (Exit ${_rc}) – letzte Zeilen:"
  tail -n 20 "$SETUP_CLI_LOG" >&2 || true
  err "Diagnose: DB erreichbar? mariadb -u uvdesk -p<aus .env> uvdesk -e 'SELECT 1'"
  exit 1
fi
# Harte Verifikation (Grube: stiller No-Op darf nicht als Erfolg gelten):
# Rollen-Fixtures + User-Tabelle müssen da sein, sonst bleibt / der Wizard.
_role_count="$(mariadb -N -B -e "SELECT COUNT(*) FROM \`${DB_NAME}\`.uv_support_role WHERE code='ROLE_SUPER_ADMIN'" 2>/dev/null || true)"
if [ "${_role_count:-0}" != "1" ]; then
  err "Migration hat keine Rollen-Fixtures geladen (uv_support_role/ROLE_SUPER_ADMIN fehlt, Count: ${_role_count:-?})."
  err "Diagnose: php bin/console uvdesk_wizard:database:migrate --env=dev"
  exit 1
fi
log "Datenbank initialisiert (Schema + Fixtures, ROLE_SUPER_ADMIN vorhanden)."

log "=== Super-Admin (headless) ==="
# Gespeichertes Passwort gewinnt bei Updates (Anzeige = Login), außer
# --reset-pass/--admin-pass wurde explizit gegeben.
PASS_SOURCE="neu gesetzt"
if [ "$RESET_PASS" != "1" ]; then
  if [ -s /root/uvdesk-admin-pass.txt ]; then
    ADMIN_PASS="$(head -1 /root/uvdesk-admin-pass.txt)"
    PASS_SOURCE="gespeichert"
    log "Gespeichertes Admin-Passwort übernommen (Anzeige = Login)."
  fi
fi
# create-user ist idempotent: existiert der User bereits mit dieser Rolle,
# liefert er Exit 1 (accountExists) – das ist KEIN Fehler.
log "Lege Super-Admin ${ADMIN_EMAIL} an (oder überspringe, wenn vorhanden) ..."
_rc=0
run_console uvdesk_wizard:defaults:create-user ROLE_SUPER_ADMIN "$ADMIN_NAME" "$ADMIN_EMAIL" "$ADMIN_PASS" --env=prod --no-interaction || _rc=$?
if [ "${_rc}" != "0" ] && [ "${_rc}" != "1" ]; then
  err "create-user fehlgeschlagen (Exit ${_rc}) – letzte Zeilen:"
  tail -n 15 "$SETUP_CLI_LOG" >&2 || true
  exit 1
fi
# Pflicht-Verifikation: User-Instanz mit der E-Mail existiert wirklich.
_ui_count="$(mariadb -N -B -e "SELECT COUNT(*) FROM \`${DB_NAME}\`.uv_user_instance ui JOIN \`${DB_NAME}\`.uv_user u ON u.id = ui.user_id WHERE u.email='${ADMIN_EMAIL}'" 2>/dev/null || true)"
if [ "${_ui_count:-0}" = "0" ] || [ -z "${_ui_count:-}" ]; then
  err "Super-Admin '${ADMIN_EMAIL}' wurde nicht angelegt (keine User-Instanz in der DB)."
  err "Diagnose: php bin/console uvdesk_wizard:defaults:create-user ROLE_SUPER_ADMIN '<name>' '${ADMIN_EMAIL}' '<pass>' --no-interaction"
  exit 1
fi
log "Super-Admin vorhanden."

# --reset-pass: Passwort direkt in der DB ersetzen (bcrypt – vom Symfony
# `auto`-Encoder akzeptiert; lokal verifizierter Mechanismus).
if [ "$RESET_PASS" = "1" ]; then
  log "Setze Admin-Passwort für '${ADMIN_EMAIL}' zurück ..."
  cat > /tmp/uvdesk-reset-pass.php <<'PHPRESET'
<?php
$dsn = "mysql:host=127.0.0.1;dbname=" . getenv("RESET_DB_NAME") . ";charset=utf8mb4";
$pdo = new PDO($dsn, getenv("RESET_DB_USER"), getenv("RESET_DB_PASS"));
$hash = password_hash(getenv("ADMIN_PASS"), PASSWORD_BCRYPT);
$stmt = $pdo->prepare("UPDATE uv_user SET password = :hash WHERE email = :email");
$stmt->execute([":hash" => $hash, ":email" => getenv("ADMIN_EMAIL")]);
echo $stmt->rowCount() > 0 ? "PASS_SET" : "NO_ROW";
PHPRESET
  _out="$(RESET_DB_NAME="$DB_NAME" RESET_DB_USER="$DB_USER" RESET_DB_PASS="$DB_PASS" \
    ADMIN_PASS="$ADMIN_PASS" ADMIN_EMAIL="$ADMIN_EMAIL" \
    runuser -u www-data -- php /tmp/uvdesk-reset-pass.php 2>&1 || true)"
  rm -f /tmp/uvdesk-reset-pass.php
  if printf '%s' "$_out" | grep -q PASS_SET; then
    PASS_SOURCE="zurückgesetzt"
    log "Admin-Passwort gesetzt."
  elif printf '%s' "$_out" | grep -q NO_ROW; then
    err "Kein User mit E-Mail '${ADMIN_EMAIL}' gefunden – Passwort-Reset nicht möglich. Nutze --admin-email mit der Login-Adresse."
    exit 1
  else
    err "Passwort-Reset fehlgeschlagen. Ausgabe:"
    printf '%s\n' "$_out" | tail -8 >&2
    exit 1
  fi
fi
printf '%s\n' "$ADMIN_PASS" > /root/uvdesk-admin-pass.txt 2>/dev/null || true
chmod 600 /root/uvdesk-admin-pass.txt 2>/dev/null || true
printf '%s\n' "$PASS_SOURCE" > /root/uvdesk-admin-pass.source 2>/dev/null || true
log "Admin-Zugangsdaten gespeichert (/root/uvdesk-admin-pass.txt)."

log "=== Assets + Cache (prod) ==="
run_console assets:install public --env=prod --no-interaction || { err "assets:install fehlgeschlagen."; tail -n 10 "$SETUP_CLI_LOG" >&2 || true; exit 1; }
run_console cache:clear --env=prod --no-debug || { err "cache:clear fehlgeschlagen."; exit 1; }
run_console cache:warmup --env=prod --no-debug || true
chown -R www-data:www-data "$APP_DIR/var" "$APP_DIR/public/bundles" "$APP_DIR/public/assets" "$APP_DIR/public/attachments" 2>/dev/null || true

log "=== Nginx ==="
mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
cat > /etc/nginx/sites-available/uvdesk <<NGINXEOF
server {
    listen ${PORT} default_server;
    listen [::]:${PORT} default_server;
    server_name _;
    root ${APP_DIR}/public;
    index index.php;

    client_max_body_size 32M;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }

    location = /favicon.ico { access_log off; log_not_found off; }
    location = /robots.txt  { access_log off; log_not_found off; }

    location ~ \.php$ {
        include snippets/fastcgi-php.conf;
        fastcgi_pass unix:${PHP_SOCK};
        fastcgi_read_timeout 300;
    }

    location ~ /\.(?!well-known).* {
        deny all;
    }
}
NGINXEOF
ln -sf /etc/nginx/sites-available/uvdesk /etc/nginx/sites-enabled/uvdesk
rm -f /etc/nginx/sites-enabled/default
nginx -t >/dev/null
systemctl enable nginx >/dev/null 2>&1 || true
systemctl restart nginx
systemctl restart "$FPM_SVC" || true

log "=== Health-Poll ==="
_health_ok=0
for _hi in $(seq 1 45); do
  code="$(curl -s -o /dev/null -w '%{http_code}' -L "http://127.0.0.1:${PORT}/" || true)"
  if [ "$code" = "200" ]; then log "HTTP / = ${code}"; _health_ok=1; break; fi
  sleep 2
done
if [ "$_health_ok" != "1" ]; then
  err "App wurde nicht erreichbar (letzter Code: ${code:-000})"
  echo "--- var/log (letzte 30 Zeilen) ---" >&2
  tail -n 30 "$APP_DIR/var/log/prod.log" >&2 2>/dev/null || echo "(kein prod.log)" >&2
  echo "--- nginx error.log ---" >&2; tail -n 15 /var/log/nginx/error.log >&2 2>/dev/null || true
  echo "--- Rechte var/public ---" >&2
  ls -ld "$APP_DIR/var" "$APP_DIR/var/cache" "$APP_DIR/public" >&2 2>/dev/null || true
  exit 1
fi
# Browser-Sicht: Admin-Login muss antworten (nicht nur die Knowledgebase).
for _li in $(seq 1 15); do
  code="$(curl -s -o /dev/null -w '%{http_code}' -L "http://127.0.0.1:${PORT}/en/member/login" || true)"
  [ "$code" = "200" ] && break
  sleep 2
done
if [ "$code" != "200" ]; then
  err "Admin-Login /en/member/login antwortet nicht (HTTP ${code:-000}) – Knowledgebase läuft, aber der Agent-Login nicht."
  exit 1
fi
log "Admin-Login erreichbar."
log "=== Setup abgeschlossen (Port ${PORT}) ==="
INNEREOF
}

# Liest das im CT gespeicherte Admin-Passwort (Quelle der Wahrheit für die Summary)
read_back_credentials() {
  local p src
  p="$(pct exec "$CTID" -- cat /root/uvdesk-admin-pass.txt 2>/dev/null | head -1 || true)"
  src="$(pct exec "$CTID" -- cat /root/uvdesk-admin-pass.source 2>/dev/null | head -1 || true)"
  if [ -n "${p:-}" ]; then
    ADMIN_PASS="$p"
    [ -n "${src:-}" ] && PASS_SOURCE="$src"
  fi
}

# ---------- Modi -------------------------------------------------------------
run_inner() {
  local mode_label="$1"
  render_inner_script > /tmp/uv-inner.sh
  pct push "$CTID" /tmp/uv-inner.sh /root/uv-inner.sh >/dev/null
  # Grube 14: pipefail im Inner, damit der Exit-Code nicht von tee verschluckt wird.
  if ! pct exec "$CTID" -- env PORT="$APP_PORT" APP_NAME="$APP_NAME" APP_REPO="$APP_REPO" \
    UV_TAG="$UV_TAG" ADMIN_NAME="$ADMIN_NAME" ADMIN_EMAIL="$ADMIN_EMAIL" \
    ADMIN_PASS="$ADMIN_PASS" RESET_PASS="$RESET_PASS" \
    bash -c 'set -o pipefail; bash /root/uv-inner.sh 2>&1 | tee /var/log/uvdesk-setup.log'; then
    SETUP_LOG=/tmp/${APP_NAME}-ct-setup.log
    pct exec "$CTID" -- cat /var/log/uvdesk-setup.log > "$SETUP_LOG" 2>/dev/null || true
    err "--- Letzte 30 Zeilen In-Container-Log ---"
    tail -n 30 "$SETUP_LOG" >&2 2>/dev/null || true
    die "In-Container Setup (${mode_label}) fehlgeschlagen."
  fi
  read_back_credentials
  pct exec "$CTID" -- rm -f /root/uv-inner.sh >/dev/null 2>&1 || true
}

do_install() {
  header "UVDesk – Neu-Installation"
  [ -z "$CTID" ] && CTID="$(find_free_id)"
  local rootfs; rootfs="$(choose_rootfs_storage)"
  info "CT-ID: $CTID  Hostname: $CT_HOSTNAME  RAM: ${CT_RAM}MB  Disk: ${CT_DISK}GB  Cores: $CT_CORES  Rootfs: $rootfs"
  if [ "$ASSUME_YES" -eq 0 ]; then
    ans=""; read -r -p "So fortfahren? [j/N] " ans || die "Abgebrochen."
    [[ "$ans" =~ ^[jJ]$ ]] || die "Abgebrochen."
  fi

  prepare_template

  header "Erstelle Container $CTID"
  pct create "$CTID" "${TMPL_STORAGE}:vztmpl/${CT_TEMPLATE}" \
    --hostname "$CT_HOSTNAME" --cores "$CT_CORES" --memory "$CT_RAM" \
    --rootfs "${rootfs}:${CT_DISK}" --net0 "name=eth0,bridge=${CT_BRIDGE},ip=dhcp" \
    --unprivileged "$CT_UNPRIVILEGED" --features nesting=1 --onboot "$CT_ONBOOT" \
    --ostype debian --start 0
  pct start "$CTID" || die "pct start fehlgeschlagen (siehe pct config $CTID)."
  # Grube 31a: create/start kann Exit 0 trotz fehlgeschlagenem Spawn liefern → Status-Poll
  if ! verify_ct_started "$CTID"; then
    err "pct start meldete Erfolg, aber der Container läuft nicht (häufig: Template-Arch ≠ Host-Arch)."
    echo "    pct destroy $CTID --purge && bash -c \"\$(wget -qLO - $ONE_LINER)\"" >&2
    exit 1
  fi
  pct set "$CTID" --onboot "$CT_ONBOOT" >/dev/null 2>&1 || true
  ok "Container läuft."

  local ip; ip="$(wait_ct_network "$CTID")" || die "CT bekam keine IP (DHCP? Bridge $CT_BRIDGE?)."
  ok "CT-IP: $ip"
  if ! verify_ct_dns "$CTID"; then die "DNS im CT defekt (siehe Diagnose)."; fi

  header "In-Container Setup (dauert einige Minuten)"
  run_inner "Install"

  header "Verifikation"
  local svc http
  svc="$(pct exec "$CTID" -- systemctl is-active nginx 2>/dev/null || true)"
  [ "$svc" = "active" ] && ok "systemctl is-active nginx: active" || die "nginx nicht active (Status: ${svc:-unbekannt})."
  http="$(pct exec "$CTID" -- curl -s -o /dev/null -w '%{http_code}' -L "http://127.0.0.1:${APP_PORT}/en/member/login" || true)"
  [ "$http" = "200" ] && ok "HTTP /en/member/login = $http" || die "Admin-Login antwortet nicht (HTTP ${http:-000})."

  summary "$ip"
}

do_update() {
  header "UVDesk – Update"
  local id; id="$(find_ct_id_by_hostname "$CT_HOSTNAME")" || die "Kein laufender CT '$CT_HOSTNAME' gefunden. Nutze --id <N>."
  CTID="$id"
  ensure_ct_running "$CTID"
  local ip; ip="$(get_ct_ip "$CTID")" || die "Keine IP für CT $CTID."
  verify_ct_dns "$CTID" || true
  info "Update auf CT $CTID ($ip) auf Tag $UV_TAG ..."
  run_inner "Update"
  local svc; svc="$(pct exec "$CTID" -- systemctl is-active nginx 2>/dev/null || true)"
  [ "$svc" = "active" ] && ok "nginx active" || die "nginx nach Update nicht active."
  summary "$ip"
}

do_uninstall() {
  header "UVDesk – Deinstallieren"
  local id; id="$(find_ct_id_by_hostname "$CT_HOSTNAME" || true)"
  [ -z "$id" ] && [ -n "${CTID:-}" ] && id="$CTID"
  [ -z "$id" ] && { warn "Kein CT '$CT_HOSTNAME' gefunden – nichts zu tun."; return 0; }
  warn "Container $id wird ZERSTÖRT (alle Daten gehen verloren)."
  if [ "$ASSUME_YES" -eq 0 ]; then ans=""; read -r -p "Wirklich löschen? [j/N] " ans || die "Abgebrochen."; [[ "$ans" =~ ^[jJ]$ ]] || die "Abgebrochen."; fi
  pct stop "$id" >/dev/null 2>&1 || true
  pct destroy "$id" || die "pct destroy fehlgeschlagen."
  ok "Container $id entfernt."
}

do_status() {
  local id; id="$(find_ct_id_by_hostname "$CT_HOSTNAME" || true)"
  [ -z "$id" ] && [ -n "${CTID:-}" ] && id="$CTID"
  [ -z "$id" ] && die "Kein CT gefunden. Nutze --id <N>."
  local st ip svc http db
  st="$(pct status "$id" 2>/dev/null | awk '{print $2}')"
  ip="$(get_ct_ip "$id" || true)"
  echo "CT $id ($CT_HOSTNAME): ${st:-unbekannt}  IP: ${ip:-–}"
  if [ "$st" = "running" ]; then
    svc="$(pct exec "$id" -- systemctl is-active nginx 2>/dev/null || true)"
    db="$(pct exec "$id" -- systemctl is-active mariadb 2>/dev/null || true)"
    http="$(pct exec "$id" -- curl -s -o /dev/null -w '%{http_code}' -L "http://127.0.0.1:${APP_PORT}/en/member/login" 2>/dev/null || true)"
    echo "  nginx=${svc:-?}  mariadb=${db:-?}  http=${http:-?}"
    [ "${http:-000}" = "200" ] && echo "  URL: http://${ip}:${APP_PORT}"
  fi
  return 0
}

ensure_ct_running() {
  local id="$1"
  if [ "$(pct status "$id" 2>/dev/null | awk '{print $2}')" != "running" ]; then
    info "CT $id ist gestoppt – starte ihn."
    pct start "$id" || die "pct start $id fehlgeschlagen."
    wait_ct_network "$id" >/dev/null || die "CT $id bekam nach Start keine IP."
  fi
}

get_ct_ip() { wait_ct_network "$1"; }

summary() {
  local ip="$1"
  echo -e "\n${GREEN}${BOLD}╔══════════════════════════════════════════════════════════╗${NC}"
  echo -e "${GREEN}${BOLD}║  ${APP_TITLE} ist installiert und läuft!                  ║${NC}"
  echo -e "${GREEN}${BOLD}╚══════════════════════════════════════════════════════════╝${NC}"
  echo -e "  🆔 CT-ID     : ${CTID}"
  echo -e "  🌐 URL       : ${BLUE}http://${ip}:${APP_PORT}${NC}"
  echo -e "  🔗 Admin-Login: ${BLUE}http://${ip}:${APP_PORT}/en/member/login${NC}"
  echo -e "  👥 Kunden-Login: ${BLUE}http://${ip}:${APP_PORT}/en/customer/login${NC}"
  echo -e "  🔑 Benutzer  : ${ADMIN_EMAIL}"
  if [ -n "${ADMIN_PASS:-}" ]; then
    echo -e "  🔑 Passwort  : ${ADMIN_PASS}  (${PASS_SOURCE:-gespeichert})"
  else
    echo -e "  🔑 Passwort  : (unbekannt – setze es mit --update --reset-pass)"
  fi
  echo -e "     📄 Passwort-Datei im CT: /root/uvdesk-admin-pass.txt"
  echo -e "     ↳ aendern: ... -- --update --admin-pass NEUES_PASSWORT"
  echo -e "  📜 Logs      : pct exec ${CTID} -- tail -n 80 /var/log/uvdesk-setup.log"
  echo -e "  ✉️  Mailbox-Cron (nach Einrichtung einer Mailbox im Admin-UI):"
  echo -e "     * * * * * www-data cd /opt/uvdesk && php bin/console uvdesk:refresh-mailbox --no-interaction DEINE@MAILBOX"
  echo -e "  ♻️  Update    : bash -c \"\$(wget -qLO - https://raw.githubusercontent.com/HatchetMan111/UV-Desk-Server/main/install/uvdesk.sh)\" -- --update"
  echo -e "  🗑️  Deinstall: ... -- --uninstall"
  echo -e "  🔄 Reboot-Test: pct reboot ${CTID}  (danach ist die App via systemd wieder da)"
  echo ""
}

case "$MODE" in
  install)   do_install ;;
  update)    do_update ;;
  uninstall) do_uninstall ;;
  status)    do_status ;;
  *)         die "Unbekannter Modus: $MODE" ;;
esac
