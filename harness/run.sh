#!/usr/bin/env bash
# =============================================================================
#  🧪 UV-Desk-Server – Mock-Harness
#  Testet install/uvdesk.sh End-to-End gegen gemockte Proxmox-Umgebung:
#   - `unshare -rm` mappt den Harness-User auf root (EUID-Prüfung des Scripts)
#   - pct/pveam/pvesm/pvesh/wget/curl/sleep als Host-Mocks (Fakebin)
#   - Inner-Mocks: apt-get, systemctl, mariadb(+admin), php, composer, git,
#     nginx, runuser … (Inner-Script läuft ECHT, Pfade auf Mock-Root umgeschrieben)
#  Usage: bash harness/run.sh [-v]   (Exit 0 = alle Cases grün)
# =============================================================================
set -u
SCRIPT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/install/uvdesk.sh"
[[ -f "$SCRIPT" ]] || { echo "✘ Installer nicht gefunden: $SCRIPT"; exit 1; }

MK=$(mktemp -d /tmp/uvdesk-harness.XXXXXX)
chmod 755 "$MK"   # uid 0 im unshare-Namespace braucht Schreibrecht auf MK
KEEP="${HARNESS_KEEP:-0}"
trap 'if [[ "$KEEP" == "1" ]]; then echo "(Behalten: $MK)"; else rm -rf "$MK"; fi' EXIT
HS="$MK/state"
HOSTBIN="$MK/bin-host"
INNERBIN="$MK/bin-inner"
CASES="$MK/cases"; mkdir -p "$HS" "$HOSTBIN" "$INNERBIN" "$CASES" \
    "$MK/etc" "$MK/opt" "$MK/root" "$MK/var/log" "$MK/tmp"
CT_IP="10.120.5.88"

PASSED=0; FAILED=0; CUR_NAME=""; CUR_DIR=""

pass() { PASSED=$((PASSED+1)); echo "  ✔ $CUR_NAME – $1"; }
fail() { FAILED=$((FAILED+1)); echo "  ✘ $CUR_NAME – $1"; [[ -n "${2:-}" ]] && echo "      ↳ $2"; }
t()    { CUR_NAME="$1"; CUR_DIR=$(mktemp -d "$CASES/case.XXXXXX"); }

assert_exit() {
    local want="$1" got="$2"
    if [[ "$got" == "$want" ]]; then pass "exit=$got (erwartet $want)"
    else fail "exit=$got, erwartet $want"; fi
}
assert_exit_ne() {
    local got="$1"
    if [[ "$got" != "0" ]]; then pass "exit=$got (erwartet != 0)"
    else fail "exit=0, erwartet != 0"; fi
}
assert_out() {
    if /bin/grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then pass "Ausgabe enthält: $1"
    else fail "Ausgabe enthält NICHT: $1"; fi
}
assert_no_out() {
    if /bin/grep -qF -- "$1" "$CUR_DIR/out.log" 2>/dev/null; then fail "Ausgabe enthält (sollte nicht): $1"
    else pass "Ausgabe enthält nicht: $1"; fi
}
assert_file() {
    if [[ -e "$1" ]]; then pass "existiert: ${1#"$MK"/}"
    else fail "fehlt: ${1#"$MK"/}"; fi
}
assert_fcontains() {
    if [[ -f "$1" ]] && /bin/grep -qF -- "$2" "$1"; then pass "${1#"$MK"/} enthält: $2"
    else fail "${1#"$MK"/} enthält NICHT: $2"; fi
}
assert_calls() { # ≥COUNT needle im Mock-Calls-Log
    local want="$1" needle="$2" got
    got=$(/bin/grep -cF -- "$needle" "$HS/calls.log" 2>/dev/null || true)
    if [[ "$got" -ge "$want" ]]; then pass "Calls ≥$want: $needle (ist $got)"
    else fail "Calls <$want: $needle (ist $got)"; fi
}
dump_case() {
    echo "---- out.log ($CUR_NAME) ----"; tail -n 60 "$CUR_DIR/out.log" 2>/dev/null
    echo "---- calls.log ----"; tail -n 30 "$HS/calls.log" 2>/dev/null
}

# ── Mock-Umgebung bauen (env -i: Profil-Funktionen wie grep→ugrep meiden) ──
realbin() { env -i /bin/sh -c "command -v $1" || { echo "✘ real binary fehlt: $1"; exit 1; }; }
link_real() {
    local dest="$1"; shift
    local b
    for b in "$@"; do ln -sf "$(realbin "$b")" "$dest/$b"; done
}
link_real "$HOSTBIN" bash sh env awk sed grep cut head tail tr od mktemp tee openssl \
    seq cat mv cp rm mkdir chmod dirname basename sort uniq readlink date printf ls touch \
    stat id du find tar hostname
ln -sf "$MK/mock-uname"  "$HOSTBIN/uname"
ln -sf "$MK/mock-wget"   "$HOSTBIN/wget"
ln -sf "$MK/mock-pct"    "$HOSTBIN/pct"
ln -sf "$MK/mock-pveam"  "$HOSTBIN/pveam"
ln -sf "$MK/mock-pvesm"  "$HOSTBIN/pvesm"
ln -sf "$MK/mock-pvesh"  "$HOSTBIN/pvesh"
ln -sf "$MK/mock-sleep"  "$HOSTBIN/sleep"
ln -sf "$MK/mock-sleep"  "$INNERBIN/sleep"

# Inner-Fakebin: nacktes Debian simulieren (KEIN curl, KEIN php, KEIN git)
link_real "$INNERBIN" bash sh env awk sed grep cut head tail tr od seq cat mv cp rm \
    mkdir chmod dirname basename sort uniq printf ls touch readlink stat uname \
    tee openssl wc ln du find tar xargs gzip gunzip date install dpkg timeout getent
# getent wird durch Mock ersetzt (DNS-Modi ok/fail/flaky)
rm -f "$INNERBIN/getent"
ln -sf "$MK/mock-aptget"    "$INNERBIN/apt-get"
ln -sf "$MK/mock-systemctl" "$INNERBIN/systemctl"
ln -sf "$MK/mock-getent"    "$INNERBIN/getent"
ln -sf "$MK/mock-hostname"  "$INNERBIN/hostname"
ln -sf "$MK/mock-mariadb"   "$INNERBIN/mariadb"
ln -sf "$MK/mock-mariadb-admin" "$INNERBIN/mariadb-admin"
ln -sf "$MK/mock-dpkgquery"    "$INNERBIN/dpkg-query"
ln -sf "$MK/mock-nginx"     "$INNERBIN/nginx"
ln -sf "$MK/mock-journalctl" "$INNERBIN/journalctl"

seed_inner_tools() { # simuliert bereits installierte Tools (Update-Pfad)
    ln -sf "$MK/mock-curl"     "$INNERBIN/curl"
    ln -sf "$MK/mock-php"      "$INNERBIN/php"
    ln -sf "$MK/mock-composer" "$INNERBIN/composer"
    ln -sf "$MK/mock-git"      "$INNERBIN/git"
    ln -sf "$MK/mock-id"       "$INNERBIN/id"
    ln -sf "$MK/mock-chown"    "$INNERBIN/chown"
    ln -sf "$MK/mock-runuser"  "$INNERBIN/runuser"
}
unseed_inner_tools() {
    rm -f "$INNERBIN/curl" "$INNERBIN/php" "$INNERBIN/composer" \
          "$INNERBIN/git" "$INNERBIN/id" "$INNERBIN/chown" "$INNERBIN/runuser"
}

# ══════════════════════════ Fixtures ══════════════════════════════════════
mk_fixtures() {
    local src="$MK/fixture-repo"
    rm -rf "$src"
    mkdir -p "$src/public" "$src/config/packages" "$src/src" "$src/bin"
    printf '{\n  "name": "uvdesk/community-skeleton",\n  "require": {"php": "^7.2.5 || ^8.0"}\n}\n' > "$src/composer.json"
    printf 'APP_ENV=dev\nAPP_SECRET=YOUR_APP_SECRET\nAPP_DEBUG=true\nDATABASE_URL=mysql://db_user:db_password@127.0.0.1:3306/db_name\nUV_SESSION_COOKIE_LIFETIME=1440\nMAILER_DSN=null://null\n' > "$src/.env"
    printf '<?php\n// fixture front controller\n' > "$src/public/index.php"
    printf '<?php\n// fixture console\n' > "$src/bin/console"
    printf 'doctrine:\n    dbal:\n        driver: pdo_mysql\n' > "$src/config/packages/doctrine.yaml"
    printf '<?php\n// fixture\n' > "$src/src/Kernel.php"
}
mk_fixtures

# ══════════════════════════ Mock-Binaries ══════════════════════════════════
cat > "$MK/mock-sleep" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MK/mock-uname" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
arch="x86_64"
[[ -f "$HS/host_arch" ]] && arch=$(/bin/sed -n 's/^//p' "$HS/host_arch")
if [[ "${1:-}" == "-m" ]]; then echo "$arch"; exit 0; fi
echo "Linux harness 6.8.0 mock ${arch} GNU/Linux"
exit 0
EOF

cat > "$MK/mock-wget" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "wget $*" >> "$HS/calls.log"
url="${*: -1}"
case "$url" in
    *install/uvdesk.sh) /bin/cat "$HS/installer_src" 2>/dev/null || true ;;
    *) : ;;
esac
exit 0
EOF

cat > "$MK/mock-pvesh" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pvesh $*" >> "$HS/calls.log"
nid=$(cat "$HS/nextid" 2>/dev/null || echo 150)
echo "$nid"
exit 0
EOF

cat > "$MK/mock-pvesm" <<'EOF'
#!/usr/bin/env bash
# pvesm-Mock: status --content vztmpl|rootdir mit echten Spalten (Name zuerst)
set -u
HS="${HARNESS_STATE:?}"
echo "pvesm $*" >> "$HS/calls.log"
content=""
prev=""
for a in "$@"; do [[ "$prev" == "--content" ]] && content="$a"; prev="$a"; done
case "$content" in
    vztmpl)
        printf 'Name       Type     Status Total Size(GB) Used(GB) Available(GB) %%\n'
        if [[ -f "$HS/vztmpl_no_local" ]]; then
            printf 'backup     dir      active                 100.00      10.00         90.00    10%%\n'
        else
            printf 'local      dir      active                 100.00      10.00         90.00    10%%\n'
            printf 'backup     dir      active                 100.00      10.00         90.00    10%%\n'
        fi ;;
    rootdir)
        printf 'Name       Type     Status Total Size(GB) Used(GB) Available(GB) %%\n'
        printf 'local-lvm  lvmthin  active                  60.00       5.00         55.00     8%%\n'
        printf 'local      dir      active                 100.00      10.00         90.00    10%%\n' ;;
    *) echo "Name Type Status";;
esac
exit 0
EOF

cat > "$MK/mock-pct" <<'EOF'
#!/usr/bin/env bash
# pct-Mock: State in $HARNESS_STATE, Mock-Root = dirname davon
set -u
HS="${HARNESS_STATE:?HARNESS_STATE fehlt}"
MK="${HS%/*}"
echo "pct $*" >> "$HS/calls.log"
cmd="${1:-}"
id="${2:-}"

case "$cmd" in
    list)
        printf 'VMID       Status     Lock Name\n'
        [[ -s "$HS/ct_list" ]] && cat "$HS/ct_list"
        exit 0 ;;
    status)
        f="$HS/ct_${id}.status"
        [[ -f "$f" ]] || exit 2
        echo "status: $(cat "$f")"; exit 0 ;;
    create)
        echo "pct create $*" >> "$HS/calls.log"
        if [[ -f "$HS/create_fail" ]]; then echo "mock: create fehlgeschlagen" >&2; exit 255; fi
        local_id="${2:-}"
        tmpl="${3:-}"
        tmpl_base="${tmpl##*/}"
        if [[ ! -f "$HS/templates/$tmpl_base" ]]; then
            echo "mock: Template $tmpl nicht vorhanden" >&2; exit 2
        fi
        { echo "TEMPLATE=$tmpl"; echo "ARGS=$*"; } > "$HS/ct_${local_id}.create"
        hostname="ct-$local_id"
        prev=""
        for a in "${@:4}"; do
            if [[ "$prev" == "--hostname" ]]; then hostname="$a"; fi
            prev="$a"
        done
        echo "$hostname" > "$HS/ct_${local_id}.hostname"
        if [[ -f "$HS/create_start_fail" ]]; then
            echo "$local_id stopped $hostname" >> "$HS/ct_list"
            echo "stopped" > "$HS/ct_${local_id}.status"
            exit 0
        fi
        echo "$local_id running $hostname" >> "$HS/ct_list"
        echo "running" > "$HS/ct_${local_id}.status"
        exit 0 ;;
    start)
        if [[ -f "$HS/start_fail" ]]; then echo "mock: Start fehlgeschlagen" >&2; exit 255; fi
        if [[ -f "$HS/create_start_fail" ]]; then
            echo "stopped" > "$HS/ct_${id}.status"
            /bin/sed -i "s|^$id .*|$id stopped $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
            exit 0
        fi
        [[ -f "$HS/ct_${id}.status" ]] || { echo "mock: CT $id unbekannt" >&2; exit 2; }
        echo "running" > "$HS/ct_${id}.status"
        /bin/sed -i "s|^$id .*|$id running $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
        exit 0 ;;
    stop)
        [[ -f "$HS/ct_${id}.status" ]] || { echo "mock: CT $id unbekannt" >&2; exit 2; }
        echo "stopped" > "$HS/ct_${id}.status"
        /bin/sed -i "s|^$id .*|$id stopped $(cat "$HS/ct_${id}.hostname" 2>/dev/null || echo ct-$id)|" "$HS/ct_list"
        exit 0 ;;
    destroy)
        /bin/sed -i "/^$id /d" "$HS/ct_list"
        rm -f "$HS/ct_${id}".status "$HS/ct_${id}".create "$HS/ct_${id}.hostname"
        exit 0 ;;
    push)
        src="${3:-}"; dst="${4:-}"
        mkdir -p "$MK$(dirname "$dst")"
        /bin/sed -e "s|/tmp/|$MK/tmp/|g" -e "s|/etc/|$MK/etc/|g" \
            -e "s|/usr/share|$MK/usr/share|g" -e "s|/usr/local|$MK/usr/local|g" \
            -e "s|/opt/uvdesk|$MK/opt/uvdesk|g" \
            -e "s|/root/|$MK/root/|g" \
            -e "s|/var/log|$MK/var/log|g" -e "s|/run/php|$MK/run/php|g" \
            "$src" > "$MK$dst"
        chmod 755 "$MK$dst" 2>/dev/null || true
        echo "pct push $id $src $dst" >> "$HS/calls.log"
        exit 0 ;;
    exec)
        args=("${@:3}")
        if [[ "${args[0]:-}" == "--" ]]; then args=("${args[@]:1}"); fi
        envs=()
        if [[ "${args[0]:-}" == "env" ]]; then
            args=("${args[@]:1}")
            while [[ "${args[0]:-}" == *=* ]]; do envs+=("${args[0]}"); args=("${args[@]:1}"); done
        fi
        if [[ "${args[0]:-}" == "bash" && "${args[1]:-}" == "-c" ]]; then
            if [[ -f "$HS/exec_fail" ]]; then echo "mock: exec erzwingt Fehler" >&2; exit 255; fi
            if [[ ! -f "$HS/ct_${id}.status" || "$(cat "$HS/ct_${id}.status" 2>/dev/null)" != "running" ]]; then
                echo "mock: CT $id läuft nicht" >&2; exit 255
            fi
            INNERBIN="$MK/bin-inner"
            inner_cmd="${args[2]:-}"
            inner_cmd="${inner_cmd//\/tmp\//$MK/tmp/}"
            inner_cmd="${inner_cmd//\/usr\/share/$MK/usr/share}"
            inner_cmd="${inner_cmd//\/usr\/local/$MK/usr/local}"
            inner_cmd="${inner_cmd//\/root\//$MK/root/}"
            inner_cmd="${inner_cmd//\/var\/log/$MK/var/log}"
            inner_cmd="${inner_cmd//\/etc\//$MK/etc/}"
            inner_cmd="${inner_cmd//\/opt\/uvdesk/$MK/opt/uvdesk}"
            inner_cmd="${inner_cmd//\/run\/php/$MK/run/php}"
            echo "pct exec $id bash -c (inner)" >> "$HS/calls.log"
            exec env -i PATH="$INNERBIN:$MK/usr/local/bin:/usr/bin:/bin" \
                HARNESS_STATE="$HS" MKROOT="$MK" \
                HOME=/root TERM=dumb LANG=C.UTF-8 \
                ${envs[@]+"${envs[@]}"} \
                bash -c "$inner_cmd"
        fi
        if [[ -f "$HS/exec_fail" ]]; then echo "mock: exec erzwingt Fehler" >&2; exit 255; fi
        if [[ ! -f "$HS/ct_${id}.status" || "$(cat "$HS/ct_${id}.status" 2>/dev/null)" != "running" ]]; then
            echo "mock: CT $id läuft nicht" >&2
            echo "pct exec $id (ABGELEHNT – CT gestoppt)" >> "$HS/calls.log"
            exit 255
        fi
        INNERBIN="$MK/bin-inner"
        rewrite_path() {
            local a="$1"
            a="${a//\/opt\/uvdesk/$MK/opt/uvdesk}"
            a="${a//\/usr\/share/$MK/usr/share}"
            a="${a//\/usr\/local/$MK/usr/local}"
            a="${a//\/root\//$MK/root/}"
            a="${a//\/var\/log/$MK/var/log}"
            a="${a//\/etc\//$MK/etc/}"
            a="${a//\/tmp\//$MK/tmp/}"
            a="${a//\/run\/php/$MK/run/php}"
            printf '%s' "$a"
        }
        newargs=()
        for a in "${args[@]}"; do newargs+=("$(rewrite_path "$a")"); done
        newenvs=()
        for a in ${envs[@]+"${envs[@]}"}; do newenvs+=("$(rewrite_path "$a")"); done
        exec env -i PATH="$INNERBIN:$MK/usr/local/bin:/usr/bin:/bin" \
            HARNESS_STATE="$HS" MKROOT="$MK" \
            HOME=/root TERM=dumb LANG=C.UTF-8 \
            ${newenvs[@]+"${newenvs[@]}"} \
            "${newargs[@]}"
        ;;
    config)
        if [[ ! -f "$HS/ct_${id}.hostname" ]]; then echo "mock: CT $id unbekannt" >&2; exit 2; fi
        printf 'arch: amd64\ncores: 2\nhostname: %s\nonboot: 1\nunprivileged: 1\nfeatures: nesting=1\n' "$(cat "$HS/ct_${id}.hostname")"
        exit 0 ;;
    set) exit 0 ;;
    enter|rollback|clone|resume|suspend|reboot|snapshot|delvolume|mount|resize|move|reindex)
        exit 0 ;;
    *)
        echo "mock-pct: unbekannter Befehl $cmd" >&2; exit 1 ;;
esac
EOF

cat > "$MK/mock-pveam" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "pveam $*" >> "$HS/calls.log"
TMPL="local:vztmpl/debian-12-standard_12.7-1_amd64.tar.zst"
TMPL_ARM="local:vztmpl/debian-12-standard_12.7-1_arm64.tar.zst"
have_arm() { [[ -f "$HS/arm64_only" || -f "$HS/arm64_too" ]]; }
case "${1:-}" in
    list)
        if [[ -f "$HS/template_downloaded" && ! -f "$HS/pveam_empty" ]]; then
            if [[ -f "$HS/arm64_only" ]]; then echo "$TMPL_ARM  999"; else echo "$TMPL  123456789"; fi
            have_arm && [[ ! -f "$HS/arm64_only" ]] && echo "$TMPL_ARM  999"
        fi
        exit 0 ;;
    available)
        if [[ ! -f "$HS/pveam_empty" ]]; then
            if [[ -f "$HS/arm64_only" ]]; then echo "system          $TMPL_ARM  999"; else echo "system          $TMPL  123456789"; fi
            have_arm && [[ ! -f "$HS/arm64_only" ]] && echo "system          $TMPL_ARM  999"
        fi
        exit 0 ;;
    update)   exit 0 ;;
    download)
        mkdir -p "$HS/templates"
        tname="${3##*/}"
        touch "$HS/templates/$tname"
        touch "$HS/template_downloaded"
        exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-curl" <<'EOF'
#!/usr/bin/env bash
# curl-Mock: Health → 200/000 je nach Lever
set -u
HS="${HARNESS_STATE:?}"
url=""
for a in "$@"; do case "$a" in http://*|https://*) url="$a" ;; esac; done
echo "curl $*" >> "$HS/calls.log" 2>/dev/null || true
case "$url" in
    http://127.0.0.1:*/*|http://localhost:*/*)
        code="200"
        if [[ -f "$HS/fail_health" ]]; then code="000"; fi
        echo "$code"; [[ "$code" == "200" ]] && exit 0 || exit 7 ;;
esac
exit 0
EOF

cat > "$MK/mock-systemctl" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
MK="${HS%/*}"
echo "systemctl $*" >> "$HS/calls.log"
unitdir="$MK/etc/systemd/system"
case "${1:-}" in
    daemon-reload) exit 0 ;;
    list-unit-files)
        echo "php8.2-fpm.service enabled"
        echo "nginx.service enabled"
        echo "mariadb.service enabled"
        exit 0 ;;
    enable) mkdir -p "$unitdir"; echo "${2:-}" >> "$HS/enabled_units"; exit 0 ;;
    start|restart)
        for u in "${@:2}"; do
            ub="${u%.service}"
            case "$ub" in
                nginx|php8.2-fpm|mariadb|php-fpm)
                    [[ -f "$unitdir/$ub.service" ]] || { echo "mock: unit $ub fehlt" >&2; exit 1; }
                    touch "$HS/${ub}_active" ;;
            esac
        done
        exit 0 ;;
    stop) for u in "${@:2}"; do rm -f "$HS/${u%.service}_active"; done; exit 0 ;;
    is-active)
        svc="${2:-}"; svc="${svc%.service}"
        if [[ -f "$HS/${svc}_active" ]]; then echo "active"; exit 0; fi
        echo "inactive"; exit 3 ;;
    status) echo "mock: ${2:-} active-ish"; exit 0 ;;
    *) exit 0 ;;
esac
EOF

cat > "$MK/mock-aptget" <<'EOF'
#!/usr/bin/env bash
# apt-Mock: installiert curl/php/git/composer/runuser in die Inner-Fakebin
# und legt Unit-Dateien + FPM-Socket wie die echten Pakete an.
set -u
HS="${HARNESS_STATE:?}"
MK="${HS%/*}"
INNERBIN_DIR="$MK/bin-inner"
echo "apt-get $*" >> "$HS/calls.log"
if [[ "${1:-}" == "install" ]]; then
    for a in "$@"; do
        case "$a" in
            curl)
                [[ -e "$INNERBIN_DIR/curl" ]] || ln -sf "$MK/mock-curl" "$INNERBIN_DIR/curl" ;;
            git)
                [[ -e "$INNERBIN_DIR/git" ]] || ln -sf "$MK/mock-git" "$INNERBIN_DIR/git" ;;
            composer)
                [[ -e "$INNERBIN_DIR/composer" ]] || ln -sf "$MK/mock-composer" "$INNERBIN_DIR/composer" ;;
            mariadb-server|mariadb-client)
                [[ -e "$INNERBIN_DIR/mariadb" ]] || ln -sf "$MK/mock-mariadb" "$INNERBIN_DIR/mariadb"
                [[ -e "$INNERBIN_DIR/mariadb-admin" ]] || ln -sf "$MK/mock-mariadb-admin" "$INNERBIN_DIR/mariadb-admin" ;;
            php*)
                for t in php curl git id chown runuser; do
                    [[ -e "$INNERBIN_DIR/$t" ]] || ln -sf "$MK/mock-$t" "$INNERBIN_DIR/$t"
                done
                mkdir -p "$MK/usr/local/bin"
                unitdir="$MK/etc/systemd/system"
                mkdir -p "$unitdir" "$MK/run/php"
                for u in nginx php8.2-fpm mariadb; do
                    [[ -f "$unitdir/$u.service" ]] || printf '[Unit]\nDescription=mock %s\n' "$u" > "$unitdir/$u.service"
                done
                : > "$MK/run/php/php8.2-fpm.sock" ;;
        esac
    done
    # Lever: Basis-Block installiert alles, meldet aber Fehler (Live-Fall CT 106)
    if [[ -f "$HS/apt_fail_once" && ! -f "$HS/apt_failed_done" ]]; then
        for a in "$@"; do
            if [[ "$a" == "php-mailparse" ]]; then touch "$HS/apt_failed_done"; exit 1; fi
        done
    fi
fi
exit 0
EOF

cat > "$MK/mock-dpkgquery" <<'EOF'
#!/usr/bin/env bash
# dpkg-query-Mock: Status je Paket; Datei $HS/dpkg_missing = Pakete NICHT installiert
set -u
HS="${HARNESS_STATE:?}"
echo "dpkg-query $*" >> "$HS/calls.log"
pkg="${*: -1}"
if [[ -f "$HS/dpkg_missing" ]] && /bin/grep -Fxq -- "$pkg" "$HS/dpkg_missing"; then
    echo "config-files"
else
    echo "installed"
fi
exit 0
EOF

cat > "$MK/mock-runuser" <<'EOF'
#!/usr/bin/env bash
# runuser-Mock: -u <user> -- <cmd...> → cmd direkt ausführen
set -u
HS="${HARNESS_STATE:?}"
echo "runuser $*" >> "$HS/calls.log"
args=("$@")
if [[ "${args[0]:-}" == "-u" ]]; then args=("${args[@]:2}"); fi
if [[ "${args[0]:-}" == "--" ]]; then args=("${args[@]:1}"); fi
exec "${args[@]}"
EOF

cat > "$MK/mock-git" <<'EOF'
#!/usr/bin/env bash
# git-Mock: clone → Fixture-Repo an Zielpfad kopieren; fetch/reset → ok
set -u
HS="${HARNESS_STATE:?}"
MK="${HS%/*}"
echo "git $*" >> "$HS/calls.log"
case "${1:-}" in
    clone)
        dst="${*: -1}"
        [[ -n "$dst" ]] || exit 1
        mkdir -p "$dst"
        cp -a "$MK/fixture-repo/." "$dst/" 2>/dev/null || true
        mkdir -p "$dst/.git"
        echo "ref: refs/tags/v1.1.8" > "$dst/.git/HEAD"
        exit 0 ;;
    -C)
        if [[ "${3:-}" == "rev-parse" ]]; then echo "abc1234"; exit 0; fi
        exit 0 ;;
    fetch|reset) exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-mariadb" <<'EOF'
#!/usr/bin/env bash
# mariadb-Mock: Verifikations-Queries je nach Lever beantworten, sonst ok
set -u
HS="${HARNESS_STATE:?}"
echo "mariadb $*" >> "$HS/calls.log"
for a in "$@"; do
    case "$a" in
        *uv_support_role*)
            [[ -f "$HS/db_fail" ]] && echo "0" || echo "1"; exit 0 ;;
        *uv_user_instance*)
            [[ -f "$HS/user_missing" ]] && echo "0" || echo "1"; exit 0 ;;
        *"SELECT 1"*) echo "0"; exit 0 ;;
    esac
done
exit 0
EOF

cat > "$MK/mock-mariadb-admin" <<'EOF'
#!/usr/bin/env bash
set -u
echo "mariadb-admin $*" >> "${HARNESS_STATE:?}/calls.log"
echo "mysqld is alive"
exit 0
EOF

cat > "$MK/mock-nginx" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
echo "nginx $*" >> "$HS/calls.log"
exit 0
EOF

cat > "$MK/mock-php" <<'EOF'
#!/usr/bin/env bash
# php-Mock: bin/console (Wizard/Assets/Cache), -v, -m, -r-Snippets, Reset-Script
set -u
HS="${HARNESS_STATE:?}"
MK="${HS%/*}"
echo "php $*" >> "$HS/calls.log"

if [[ "${1:-}" == "bin/console" ]]; then
    case "${2:-}" in
        uvdesk_wizard:database:migrate)
            touch "$HS/migrated"
            [[ -f "$HS/migrate_fail" ]] && { echo "mock: migrate Fehler" >&2; exit 1; }
            echo "Fresh installation complete." ;;
        uvdesk_wizard:defaults:create-user)
            touch "$HS/user_created"
            [[ -f "$HS/user_exists" ]] && exit 1
            echo "User created." ;;
        assets:install)
            mkdir -p public/bundles/uvdeskcoreframework
            echo "assets ok" ;;
        cache:clear|cache:warmup) echo "cache ok" ;;
        *) : ;;
    esac
    exit 0
fi

# Passwort-Reset-Script (php /tmp/uvdesk-reset-pass.php)
case "${*: -1}" in
    *uvdesk-reset-pass.php*)
        touch "$HS/reset_done"
        if [[ -f "$HS/reset_fail" ]]; then echo "NO_ROW"; else echo "PASS_SET"; fi
        exit 0 ;;
esac

if [[ "${1:-}" == "-v" ]]; then echo "PHP 8.2.27 (cli) (mock)"; exit 0; fi

if [[ "${1:-}" == "-m" ]]; then
    if [[ -f "$HS/ext_missing_imap" ]]; then
        printf 'mysqli\npdo_mysql\nxml\nmbstring\nintl\ncurl\nzip\ngd\nmailparse\n'
    else
        printf 'imap\nmailparse\nmysqli\nPDO\npdo_mysql\nxml\nmbstring\nintl\ncurl\nzip\ngd\n'
    fi
    exit 0
fi

if [[ "${1:-}" == "-r" || "${1:-}" == "-d" ]]; then
    arg="${*: -1}"
    case "$arg" in
        *installer.sig*)  echo "f00dfeedcafe" ;;
        *hash_file*)      echo "f00dfeedcafe" ;;
        *PHP_MAJOR_VERSION*) echo "8.2" ;;
        *password_hash*)  echo '$2y$10$mockmockmockmockmockmock';;
        *"UV_DB_PASS"*|*"UV_APP_SECRET"*|*'"DATABASE_URL"'*)
            {
              echo "APP_ENV=prod"
              echo "APP_DEBUG=false"
              echo "APP_SECRET=${UV_APP_SECRET:-}"
              echo "DATABASE_URL=mysql://uvdesk:${UV_DB_PASS:-}@127.0.0.1:3306/uvdesk"
              echo "MAILER_DSN=${UV_MAILER_DSN:-null://null}"
            } > .env
            ;;
        *"copy("*)  : > composer-setup.php ;;
        *) : ;;
    esac
    exit 0
fi

if [[ "${1:-}" == "composer-setup.php" ]]; then
    [[ -e "$MK/bin-inner/composer" ]] || ln -sf "$MK/mock-composer" "$MK/bin-inner/composer"
    exit 0
fi
exit 0
EOF

cat > "$MK/mock-composer" <<'EOF'
#!/usr/bin/env bash
# composer-Mock: ohne COMPOSER_ALLOW_SUPERUSER verweigern (wie das Original)
set -u
HS="${HARNESS_STATE:?}"
echo "composer $*" >> "$HS/calls.log"
if [[ -z "${COMPOSER_ALLOW_SUPERUSER:-}" ]]; then
    echo "Do not run Composer as root/super user!" >&2
    exit 1
fi
case "${1:-}" in
    --version) echo "Composer version 2.11.4 (mock)"; exit 0 ;;
    config)    exit 0 ;;
    update)
        [[ -f "$HS/composer_fail" ]] && { echo "mock: composer update Fehler" >&2; exit 1; }
        touch "$HS/composer_updated"
        : > composer.lock
        exit 0 ;;
    install)   exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-getent" <<'EOF'
#!/usr/bin/env bash
# DNS-Mock: ok | fail | flaky | fail_then_ok
set -u
HS="${HARNESS_STATE:?}"
MK="${HS%/*}"
if [[ -f "$MK/etc/resolv.conf" ]] && /bin/grep -q 'nameserver 1.1.1.1' "$MK/etc/resolv.conf"; then
    exit 0
fi
mode="ok"
[[ -f "$HS/getent_mode" ]] && mode=$(/bin/sed -n 's/^getent_mode=//p' "$HS/getent_mode")
case "$mode" in
    ok) exit 0 ;;
    fail) exit 2 ;;
    flaky)
        n=$(cat "$HS/getent_count" 2>/dev/null || echo 0)
        n=$((n+1)); echo "$n" > "$HS/getent_count"
        if [[ $((n % 3)) -eq 0 ]]; then exit 2; fi
        exit 0 ;;
    fail_then_ok)
        n=$(cat "$HS/getent_count" 2>/dev/null || echo 0)
        n=$((n+1)); echo "$n" > "$HS/getent_count"
        [[ "$n" -le 6 ]] && exit 2
        exit 0 ;;
esac
exit 0
EOF

cat > "$MK/mock-hostname" <<'EOF'
#!/usr/bin/env bash
set -u
HS="${HARNESS_STATE:?}"
if [[ -f "$HS/no_ip" ]]; then exit 0; fi
IP=$(cat "$HS/ct_ip" 2>/dev/null || echo "10.120.5.88")
if [[ "${1:-}" == "-I" ]]; then printf '%s 2601:db8::1 \n' "$IP"; exit 0; fi
echo "uv-email-desk"; exit 0
EOF

cat > "$MK/mock-id" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "www-data" ]]; then echo "uid=33(www-data)"; exit 0; fi
exit 0
EOF

cat > "$MK/mock-chown" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

cat > "$MK/mock-journalctl" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF

chmod +x "$MK"/mock-* "$MK"/bin-host/* "$MK"/bin-inner/* 2>/dev/null

# ── Runner ─────────────────────────────────────────────────────────────────
reset_state() {
    rm -rf "$HS" "${MK:?}/opt" "${MK:?}/etc" "${MK:?}/root" "${MK:?}/var/log" "${MK:?}/tmp" \
        "${MK:?}/usr" "${MK:?}/run"
    mkdir -p "$HS" "$HS/templates" "$MK/etc/systemd/system" "$MK/opt" "$MK/root" \
        "$MK/var/log" "$MK/tmp" "$MK/usr/share" "$MK/usr/local/bin" "$MK/run/php" \
        "$MK/etc/nginx/sites-available" "$MK/etc/nginx/sites-enabled"
    echo "$CT_IP" > "$HS/ct_ip"
    echo "150" > "$HS/nextid"
    : > "$HS/ct_list"
    echo "getent_mode=ok" > "$HS/getent_mode"
    cp "$SCRIPT" "$HS/installer_src"
    # Standard: amd64-Template liegt im Cache (wie auf einem eingerichteten Host)
    touch "$HS/templates/debian-12-standard_12.7-1_amd64.tar.zst"
    touch "$HS/template_downloaded"
    unseed_inner_tools
}
run_installer() {
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 < /dev/null )
    echo $?
}
run_installer_bash_c() { # simuliert: bash -c "$(wget …)" -- --update → $0 = "--"
    local content
    content="$(cat "$SCRIPT")"
    ( unshare -rm env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash -c "$content" -- "$@" > "$CUR_DIR/out.log" 2>&1 < /dev/null )
    echo $?
}
run_installer_nonroot() {
    ( env -i PATH="$HOSTBIN:/usr/sbin:/usr/bin:/sbin:/bin" \
        HARNESS_STATE="$HS" HOME=/root TERM=dumb LANG=C.UTF-8 \
        bash "$SCRIPT" "$@" > "$CUR_DIR/out.log" 2>&1 < /dev/null )
    echo $?
}
seed_ct() { # laufender CT mit installiertem UVDesk-Stack
    reset_state
    echo "150 running uv-email-desk" > "$HS/ct_list"
    echo "running" > "$HS/ct_150.status"
    echo "uv-email-desk" > "$HS/ct_150.hostname"
    mkdir -p "$MK/opt/uvdesk/.git" "$MK/opt/uvdesk/public" "$MK/opt/uvdesk/bin" \
        "$MK/opt/uvdesk/var" "$MK/etc/systemd/system" "$MK/var/log" "$MK/run/php"
    printf '[Unit]\nDescription=mock\n' > "$MK/etc/systemd/system/nginx.service"
    touch "$HS/nginx_active" "$HS/mariadb_active"
    printf 'APP_ENV=prod\nAPP_DEBUG=false\nAPP_SECRET=seededsecret1234567890abcdef\nDATABASE_URL=mysql://uvdesk:SEEDEDDBPASS0123abcd@127.0.0.1:3306/uvdesk\nMAILER_DSN=null://null\n' > "$MK/opt/uvdesk/.env"
    printf '{}\n' > "$MK/opt/uvdesk/composer.json"
    printf '<?php\n' > "$MK/opt/uvdesk/bin/console"
    printf 'SEEDED-ADMIN-PASS\n' > "$MK/root/uvdesk-admin-pass.txt"
    printf 'gespeichert\n' > "$MK/root/uvdesk-admin-pass.source"
    chmod 600 "$MK/root/uvdesk-admin-pass.txt"
    seed_inner_tools
}
seed_template_arm_too() {
    touch "$HS/templates/debian-12-standard_12.7-1_arm64.tar.zst"
    touch "$HS/arm64_too"
}

# ══════════════════════════ Cases ════════════════════════════════════════
# 1) Install happy
t "install-happy"; reset_state
EC=$(run_installer --yes)
assert_exit 0 "$EC"
assert_out "http://$CT_IP:8080/en/member/login"
assert_out "Benutzer  : admin@uvdesk.local"
assert_out "Admin-Login erreichbar"
assert_calls 1 "composer config policy.advisories.block false"
assert_calls 1 "composer update --no-interaction"
assert_calls 1 "uvdesk_wizard:database:migrate --env=dev --no-interaction"
assert_calls 1 "uvdesk_wizard:defaults:create-user ROLE_SUPER_ADMIN"
assert_calls 1 "assets:install public --env=prod"
assert_fcontains "$MK/opt/uvdesk/.env" "APP_ENV=prod"
assert_fcontains "$MK/opt/uvdesk/.env" "DATABASE_URL=mysql://uvdesk:"
assert_fcontains "$MK/etc/nginx/sites-available/uvdesk" "root $MK/opt/uvdesk/public"
assert_file "$MK/root/uvdesk-admin-pass.txt"
assert_file "$HS/migrated"

# 2) Arch-Falle: beide Templates da → amd64 muss gewählt werden
t "install-beide-arch"; reset_state; seed_template_arm_too
EC=$(run_installer --yes)
assert_exit 0 "$EC"
assert_fcontains "$HS/ct_150.create" "_amd64.tar.zst"

# 3) Spawn-Fail nach create
t "install-spawn-fail"; reset_state; touch "$HS/create_start_fail"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "verify_ct_started fehlgeschlagen"
assert_out "pct destroy 150 --purge"

# 4) Migration scheitert
t "install-migrate-fail"; reset_state; touch "$HS/migrate_fail"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "Migration fehlgeschlagen (Exit 1)"

# 5) Fehlende PHP-Extension imap
t "install-ext-fehlt"; reset_state; touch "$HS/ext_missing_imap"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "Extension 'imap' fehlt"

# 6) Health schlägt fehl
t "install-health-fail"; reset_state; touch "$HS/fail_health"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "App wurde nicht erreichbar"

# 7) Update auf bestehendem CT (Passwort aus Datei, DB-Passwort stabil)
t "update-existing"; seed_ct
EC=$(run_installer --update)
assert_exit 0 "$EC"
assert_out "SEEDED-ADMIN-PASS"
assert_out "gespeichert"
assert_calls 1 "reset --hard v1.1.8"
assert_fcontains "$MK/opt/uvdesk/.env" "uvdesk:SEEDEDDBPASS0123abcd@"

# 8) Update mit --reset-pass
t "update-reset-pass"; seed_ct
EC=$(run_installer --update --reset-pass --admin-pass NEUESPASS123)
assert_exit 0 "$EC"
assert_out "NEUESPASS123"
assert_file "$HS/reset_done"
assert_fcontains "$MK/root/uvdesk-admin-pass.txt" "NEUESPASS123"

# 9) Update: User existiert schon (create-user Exit 1) → trotzdem Erfolg
t "update-user-exists"; seed_ct; touch "$HS/user_exists"
EC=$(run_installer --update)
assert_exit 0 "$EC"
assert_out "UVDesk ist installiert und läuft"

# 10) Update auf gestopptem CT → wird gestartet
t "update-stopped"; seed_ct
echo "stopped" > "$HS/ct_150.status"
sed -i 's|^150 .*|150 stopped uv-email-desk|' "$HS/ct_list"
EC=$(run_installer --update)
assert_exit 0 "$EC"
assert_calls 1 "pct start 150"

# 11) Update mit unbekannter --id
t "update-unknown-id"; seed_ct
EC=$(run_installer --update --id 999)
assert_exit_ne "$EC"
assert_out "pct start 999 fehlgeschlagen"

# 12) Status laufend
t "status-running"; seed_ct
EC=$(run_installer --status)
assert_exit 0 "$EC"
assert_out "CT 150 (uv-email-desk): running"
assert_out "nginx=active"
assert_out "mariadb=active"

# 13) Status gestoppt → kein Abbruch
t "status-stopped"; seed_ct
echo "stopped" > "$HS/ct_150.status"
sed -i 's|^150 .*|150 stopped uv-email-desk|' "$HS/ct_list"
EC=$(run_installer --status)
assert_exit 0 "$EC"
assert_out "stopped"

# 14) Uninstall mit --yes
t "uninstall-yes"; seed_ct
EC=$(run_installer --uninstall --yes)
assert_exit 0 "$EC"
assert_out "entfernt"
assert_calls 1 "pct destroy 150"

# 15) Uninstall ohne Bestätigung (EOF auf stdin) → Abbruch
t "uninstall-abort"; seed_ct
EC=$(run_installer --uninstall)
assert_exit_ne "$EC"
assert_out "Abgebrochen"

# 16) --help
t "help"; reset_state
EC=$(run_installer --help)
assert_exit 0 "$EC"
assert_out "UVDesk Proxmox LXC Installer"

# 17) Unbekannte Option
t "unknown-option"; reset_state
EC=$(run_installer --quatsch)
assert_exit_ne "$EC"
assert_out "Unbekannte Option"

# 18) Echter Einzeiler: bash -c "..." -- --status ($0-Fallback + --Trenner)
t "bash-c-form"; seed_ct
EC=$(run_installer_bash_c --status)
assert_exit 0 "$EC"
assert_out "CT 150 (uv-email-desk): running"

# 19) Nicht-root → Abbruch
t "nonroot"; reset_state
EC=$(run_installer_nonroot --yes)
assert_exit_ne "$EC"
assert_out "als root"

# 20) Install mit eigenem Port/Passwort/E-Mail
t "install-custom"; reset_state
EC=$(run_installer --yes --port 8090 --admin-pass GEHEIM123 --admin-email chef@firma.local)
assert_exit 0 "$EC"
assert_out "http://$CT_IP:8090/en/member/login"
assert_out "GEHEIM123"
assert_out "chef@firma.local"

# 21) Flaky DNS → Fallback, Install läuft trotzdem
t "install-dns-flaky"; reset_state
printf 'getent_mode=flaky\n' > "$HS/getent_mode"
EC=$(run_installer --yes)
assert_exit 0 "$EC"
assert_out "DNS-Fallback aktiv"

# 22) Kein Template vorhanden → klare Meldung
t "install-no-template"; reset_state
touch "$HS/pveam_empty"
rm -f "$HS/templates/"* "$HS/template_downloaded"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "Kein debian-12-standard-Template"

# 23) pct create schlägt fehl → Fehlerkette
t "install-create-fail"; reset_state; touch "$HS/create_fail"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "INSTALLATION FEHLGESCHLAGEN"

# 24) Ungültige Admin-E-Mail → sofortiger Abbruch
t "bad-email"; reset_state
EC=$(run_installer --yes --admin-email kein-email)
assert_exit_ne "$EC"
assert_out "Ungültige Admin-E-Mail"

# 25) Template-Storage ohne "local" → erster vztmpl-Storage gewinnt
t "install-tmpl-storage"; reset_state; touch "$HS/vztmpl_no_local"
EC=$(run_installer --yes)
assert_exit 0 "$EC"
assert_fcontains "$HS/ct_150.create" "TEMPLATE=backup:vztmpl/debian-12-standard"

# 26) apt lügt: Basis-Exit != 0, aber dpkg sagt „alles installiert" → weiterlaufen
t "install-apt-luegt"; reset_state; touch "$HS/apt_fail_once"
EC=$(run_installer --yes)
assert_exit 0 "$EC"
assert_out "apt-Exit war irreführend"
assert_calls 1 "install -f"

# 27) apt-Fehler ist echt: mariadb-server fehlt laut dpkg → Abbruch mit Liste
t "install-apt-echt-fehler"; reset_state; touch "$HS/apt_fail_once"
printf 'mariadb-server\n' > "$HS/dpkg_missing"
EC=$(run_installer --yes)
assert_exit_ne "$EC"
assert_out "Folgende Basis-Pakete fehlen"
assert_out "mariadb-server"

echo ""
echo "══════════════════════════════════════════════════════"
echo "  UVDesk-Harness: $PASSED bestanden, $FAILED fehlgeschlagen"
echo "══════════════════════════════════════════════════════"
[[ "$FAILED" -eq 0 ]] && exit 0 || exit 1
