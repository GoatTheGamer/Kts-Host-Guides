#!/usr/bin/env bash
# ==============================================================================
#  KTS HOST  ::  PREMIUM PTERODACTYL PANEL INSTALLER
# ------------------------------------------------------------------------------
#  Installs a complete, ready-to-use Pterodactyl PANEL on a fresh VPS.
#  No node, no wings, no API key — just the control panel.
#
#  What it does, in order:
#    1. Pre-flight (root, OS, arch, RAM, network)
#    2. Asks for the panel FQDN + TLS mode
#    3. Asks for the admin account (email / username / password)
#    4. Installs PHP 8.3, MariaDB, Redis, nginx, composer
#    5. Creates the panel database + a dedicated db user
#    6. Downloads the latest panel release
#    7. composer install
#    8. Writes .env (brand name, URL, redis, db) + application key
#    9. Migrates + seeds the database and creates the admin user
#   10. nginx vhost + Let's Encrypt or self-signed TLS
#   11. Queue worker + scheduler cron + php-fpm
#   12. Health check, then prints a summary card with all credentials
#
#  RUN:
#      chmod +x pterodactyl-kts-panel-installer.sh
#      sudo ./pterodactyl-kts-panel-installer.sh
#
#  Overrides:
#      KTS_BRAND="KTS Host"  KTS_PANEL_DIR=/var/www/pterodactyl
#      KTS_PHP_VER=8.3       KTS_NO_ANIM=1
# ==============================================================================

set -Eeuo pipefail

# ------------------------------- TUNABLES ------------------------------------
PANEL_DIR="${KTS_PANEL_DIR:-/var/www/pterodactyl}"
PHP_VER="${KTS_PHP_VER:-8.3}"
PHP_BIN=""
ANIM="${KTS_NO_ANIM:-0}"
DB_NAME="${KTS_DB_NAME:-pterodactyl}"
DB_USER="${KTS_DB_USER:-pterodactyl}"
CRED_FILE="${KTS_CRED_FILE:-/root/kts-panel-credentials.txt}"

# -------------------------------- BRANDING -----------------------------------
BRAND="${KTS_BRAND:-KTS Host}"
BRAND_UP="${BRAND^^}"
BRAND_TAG="${KTS_BRAND_TAG:-panel installer}"

# ------------------------------- PALETTE -------------------------------------
if [[ -t 1 ]]; then
  R=$'\033[0m'; B=$'\033[1m'; D=$'\033[2m'
  NB=$'\033[38;5;27m'; BL=$'\033[38;5;39m'; IB=$'\033[38;5;75m'
  CY=$'\033[38;5;51m'; GR=$'\033[38;5;46m'; MG=$'\033[38;5;44m'
  YL=$'\033[38;5;226m'; RD=$'\033[38;5;196m'
else
  R=""; B=""; D=""; NB=""; BL=""; IB=""; CY=""; GR=""; MG=""; YL=""; RD=""
fi

BOX_INNER=63
RULE=$(printf '─%.0s' $(seq 1 "$BOX_INNER"))

cleanup_term() { tput cnorm 2>/dev/null || true; }
trap cleanup_term EXIT

# prompts read from the terminal even when the script itself is piped
TTY_SRC="/dev/stdin"
if { : </dev/tty; } 2>/dev/null; then TTY_SRC="/dev/tty"; fi

say()  { printf '%s\n' "$*"; }
ok()   { printf '   %s✔%s  %s\n' "$GR" "$R" "$*"; }
warn() { printf '   %s▲%s  %s\n' "$YL" "$R" "$*"; }
fail() { printf '   %s✖%s  %s\n' "$RD" "$R" "$*"; }
die()  {
  fail "$*"
  say ""
  printf '  %s%s✖ ABORTED%s  %snothing further was changed — re-run when ready.%s\n' \
    "$RD" "$B" "$R" "$D" "$R"
  exit 1
}
hr() { printf '  %s%s%s\n' "$D" "$RULE" "$R"; }

# ---------------------------- BOXED TEXT LINES -------------------------------
_bline() { # <text> [colour]
  local t=$1 c=${2:-$R} pad
  pad=$(( BOX_INNER - 3 - ${#t} ))
  (( pad < 0 )) && pad=0
  printf '  %s│%s %s%s%s%*s %s│%s\n' "$NB" "$R" "$c" "$t" "$R" "$pad" "" "$NB" "$R"
}
box_top() { printf '\n  %s╭%s╮%s\n' "$NB" "$RULE" "$R"; }
box_mid() { printf '  %s├%s┤%s\n' "$NB" "$RULE" "$R"; }
box_bot() { printf '  %s╰%s╯%s\n' "$NB" "$RULE" "$R"; }

# ---------------------------- SECTION HEADERS --------------------------------
STEP_N=0
STEP_TOTAL=12
step() { # <title>
  STEP_N=$((STEP_N + 1))
  if (( STEP_N > STEP_TOTAL )); then STEP_TOTAL=$STEP_N; fi
  printf '\n  %s▌%s %s%02d%s/%s%02d%s  %s%s%s\n' \
    "$BL" "$R" "$D" "$STEP_N" "$R" "$D" "$STEP_TOTAL" "$R" "$IB$B" "${1^^}" "$R"
  printf '  %s▌%s  %s%s%s\n' "$BL" "$R" "$D" "$RULE" "$R"
}
kv() { # <label> <value> [value colour]
  printf '  %s▌%s   %s%-10s%s %s%s%s\n' "$BL" "$R" "$D" "$1" "$R" "${3:-$CY}" "$2" "$R"
}

# ------------------------- PREMIUM ANIMATION BITS ----------------------------
banner() {
  local art=(
    '██╗  ██╗████████╗███████╗'
    '██║ ██╔╝╚══██╔══╝██╔════╝'
    '█████╔╝    ██║   ███████╗'
    '██╔═██╗    ██║   ╚════██║'
    '██║  ██╗   ██║   ███████║'
    '╚═╝  ╚═╝   ╚═╝   ╚══════╝'
  )
  local grad=("$NB" "$BL" "$IB" "$CY" "$IB" "$BL") i
  clear 2>/dev/null || true
  say ""
  for i in "${!art[@]}"; do
    printf '  %s%s%s\n' "${grad[$((i % ${#grad[@]}))]}" "${art[$i]}" "$R"
    [[ "$ANIM" == "1" ]] || sleep 0.04
  done
  say ""
  box_top
  _bline "${BRAND_UP}  ·  ${BRAND_TAG^^}" "$B$CY"
  _bline "php 8.3  ·  mariadb  ·  redis  ·  nginx  ·  tls" "$D"
  box_bot
}

boot_anim() {
  local line
  for line in \
    "reading the operating system" \
    "probing the package manager" \
    "preparing the web server" \
    "warming the database engine" \
    "unfolding the installer"
  do
    printf '   %s✓%s  %s%s%s\n' "$GR" "$R" "$D" "$line" "$R"
    [[ "$ANIM" == "1" ]] || sleep 0.10
  done
  say ""
}

spin() {
  local msg=$1; shift
  local log rc=0 start=$SECONDS
  log=$(mktemp)

  if [[ "$ANIM" == "1" ]]; then
    if "$@" >"$log" 2>&1; then rc=0; else rc=$?; fi
  else
    "$@" >"$log" 2>&1 &
    local pid=$! frames=('⠋' '⠙' '⠹' '⠸' '⠼' '⠴' '⠦' '⠧' '⠇' '⠏') i=0
    tput civis 2>/dev/null || true
    while kill -0 "$pid" 2>/dev/null; do
      printf '\r  %s%s%s  %s%s%s' "${frames[$((i % 10))]}" "$CY" "$R" "$msg" "$R" $'\033[K'
      i=$((i + 1)); sleep 0.08
    done
    wait "$pid" || rc=$?
    tput cnorm 2>/dev/null || true
    printf '\r\033[K'
  fi

  if [[ $rc -eq 0 ]]; then
    ok "${msg} ${D}($((SECONDS - start))s)${R}"
  else
    fail "$msg"
    sed 's/^/      /' "$log" | tail -n 15
  fi
  rm -f "$log"
  return "$rc"
}

bar() { # <percent> [label]
  local pct=$1 label=${2:-} width=38 filled i out="" grad
  (( pct > 100 )) && pct=100
  (( pct < 0 )) && pct=0
  filled=$(( pct * width / 100 ))
  for ((i = 0; i < width; i++)); do
    if (( i < filled )); then out+="█"; else out+="░"; fi
  done
  grad="$GR"; (( pct < 60 )) && grad="$IB"; (( pct < 25 )) && grad="$BL"
  printf '  %s%s%s %3d%%  %s%s%s\n' "$grad" "$out" "$R" "$pct" "$D" "$label" "$R"
}

# ------------------------------- HELPERS -------------------------------------
need_root() {
  [[ ${EUID:-$(id -u)} -eq 0 ]] || die "Run me as root:  sudo ./$(basename "$0")"
}

have() { command -v "$1" >/dev/null 2>&1; }

# Prompt UI:  TITLE / hint line / default / >> cursor
# Everything except the answer goes to stderr, so "var=$(ask ...)" stays clean.
_prompt_head() { # <title> <hint> <default>
  local title=$1 hint=${2:-} def=${3:-}
  {
    printf '\n  %s▌%s %s%s%s\n' "$BL" "$R" "$IB$B" "$title" "$R"
    if [[ -n "$hint" ]]; then
      printf '  %s▌%s  %s%s%s\n' "$BL" "$R" "$D" "$hint" "$R"
    fi
    if [[ -n "$def" ]]; then
      printf '  %s▌%s  %senter = %s%s%s\n' "$BL" "$R" "$D" "$CY" "$def" "$R"
    fi
  } >&2
}

ask() { # ask <title> <hint> [default]
  local title=$1 hint=${2:-} def=${3:-} ans
  _prompt_head "$title" "$hint" "$def"
  printf '  %s▌%s  %s%s>>%s ' "$BL" "$R" "$CY" "$B" "$R" >&2
  read -r ans <"$TTY_SRC" || ans=""
  printf '%s' "${ans:-$def}"
}

ask_secret() { # ask_secret <title> <hint> [default]
  local title=$1 hint=${2:-} def=${3:-} ans
  _prompt_head "$title" "$hint" ""
  printf '  %s▌%s  %s%s>>%s %s(hidden)%s ' "$BL" "$R" "$CY" "$B" "$R" "$D" "$R" >&2
  read -rs ans <"$TTY_SRC" || ans=""
  printf '\n' >&2
  printf '%s' "${ans:-$def}"
}

confirm() { # confirm <title> <question> [default]
  local title=$1 question=${2:-} def=${3:-n} ans hint
  if [[ $def == y ]]; then hint='Y/n'; else hint='y/N'; fi
  _prompt_head "$title" "$question" ""
  printf '  %s▌%s  %s%s>>%s %s[%s]%s ' "$BL" "$R" "$CY" "$B" "$R" "$D" "$hint" "$R" >&2
  read -r ans <"$TTY_SRC" || ans=""
  ans=${ans:-$def}
  [[ ${ans,,} == y || ${ans,,} == yes ]]
}

# alphanumeric only: safe inside .env, SQL and systemd
gen_pass() {
  local s
  s=$(openssl rand -hex 32)
  printf '%s' "${s:0:24}"
}

setenv() { # <file> <key> <value>
  local f=$1 k=$2 v=$3 tmp
  tmp=$(mktemp)
  if grep -qE "^[[:space:]]*${k}=" "$f"; then
    sed "s|^[[:space:]]*${k}=.*|${k}=${v}|" "$f" >"$tmp" && mv "$tmp" "$f"
  else
    rm -f "$tmp"
    printf '%s=%s\n' "$k" "$v" >>"$f"
  fi
}

pkg_install() {
  if have apt-get; then
    apt-get install -y -o Dpkg::Options::=--force-confold "$@"
  elif have dnf; then
    dnf install -y "$@"
  elif have yum; then
    yum install -y "$@"
  else
    return 1
  fi
}

php_mm() { php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || echo "0.0"; }

detect_php() {
  local v
  for v in 8.3 8.2 8.4; do
    if have "php${v}"; then PHP_VER="$v"; PHP_BIN="php${v}"; return 0; fi
  done
  if have php; then
    PHP_VER=$(php_mm)
    PHP_BIN="php"
    return 0
  fi
  return 1
}

# ------------------------------ MAIN FLOW ------------------------------------

banner
boot_anim

step "PRE-FLIGHT"
need_root
export DEBIAN_FRONTEND=noninteractive

if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  . /etc/os-release
  OS_NAME="${PRETTY_NAME:-${ID:-unknown}}"
else
  OS_NAME="unknown"
fi
kv "os" "$OS_NAME"
kv "arch" "$(uname -m)"
kv "memory" "$(awk '/MemTotal/ {printf "%d MB", $2/1024}' /proc/meminfo 2>/dev/null || echo n/a)"
kv "disk" "$(df -Pm / 2>/dev/null | awk 'NR==2 {printf "%d MB free", $4}' || echo n/a)"

spin "Installing base tools" pkg_install curl tar unzip git ca-certificates openssl jq \
  || warn "Some base tools could not be installed — continuing."

have curl || die "curl is required and could not be installed."
have tar  || die "tar is required and could not be installed."

spin "Checking outbound connectivity" curl -fsSL --max-time 20 -o /dev/null \
  https://github.com/pterodactyl/panel || die "This machine cannot reach github.com — check DNS/firewall."

if [[ -f "$PANEL_DIR/artisan" ]]; then
  warn "An existing panel was found at ${PANEL_DIR}"
  if ! confirm "EXISTING INSTALL" "Overwrite it with a fresh panel? (the database is kept)" n; then
    warn "Cancelled. Nothing was changed."
    exit 0
  fi
  ok "Continuing — the old files will be backed up."
fi

# ==============================================================================
step "PANEL DETAILS"
FQDN=$(ask "PANEL FQDN" "e.g. panel.example.com" "")
FQDN=${FQDN#http://}; FQDN=${FQDN#https://}; FQDN=${FQDN%/}
[[ -n "$FQDN" ]] || die "The panel FQDN is required."

TZ_IN=$(ask "TIMEZONE" "e.g. UTC, Europe/London, Asia/Kolkata" "UTC")
[[ -n "$TZ_IN" ]] || TZ_IN="UTC"

say ""
say "  ${D}How should the panel be served?${R}"
say "   ${CY}1${R}  Let's Encrypt  ${D}(free, trusted, needs DNS + port 80)${R}"
say "   ${CY}2${R}  Self-signed    ${D}(works immediately, browser warning)${R}"
say "   ${CY}3${R}  Plain http     ${D}(no TLS at all)${R}"
TLS_MODE=$(ask "TLS MODE" "1, 2 or 3" "1")
case "$TLS_MODE" in
  2) TLS_MODE=self; TLS_SCHEME="https" ;;
  3) TLS_MODE=none; TLS_SCHEME="http" ;;
  *) TLS_MODE=le;   TLS_SCHEME="https" ;;
esac
ok "TLS: ${TLS_MODE}  ·  URL: ${TLS_SCHEME}://${FQDN}"

box_top
_bline "PLANNED INSTALL" "$B$IB"
box_mid
_bline "brand       ${BRAND}"
_bline "fqdn        ${FQDN}"
_bline "tls         ${TLS_MODE}"
_bline "timezone    ${TZ_IN}"
_bline "directory   ${PANEL_DIR}"
_bline "engine      php ${PHP_VER}  ·  mariadb  ·  redis  ·  nginx"
box_bot

# ==============================================================================
step "ADMIN ACCOUNT"
ADMIN_EMAIL=$(ask "ADMIN EMAIL" "login for the panel owner" "")
[[ "$ADMIN_EMAIL" == *@*.* ]] || die "That does not look like an email address."
ADMIN_USER=$(ask "ADMIN USERNAME" "letters, numbers, no spaces" "admin")
ADMIN_FIRST=$(ask "FIRST NAME" "shown in the panel" "KTS")
ADMIN_LAST=$(ask "LAST NAME" "shown in the panel" "Host")
GENERATED_PASS=0
if confirm "ADMIN PASSWORD" "Generate a strong random password?" y; then
  ADMIN_PASS=$(gen_pass)
  GENERATED_PASS=1
  ok "Password generated ${D}(shown at the end)${R}"
else
  ADMIN_PASS=$(ask_secret "ADMIN PASSWORD" "at least 8 characters — it is hidden while you type" "")
  (( ${#ADMIN_PASS} >= 8 )) || die "Password must be at least 8 characters."
fi

say ""
if ! confirm "START INSTALL" "Begin installing the panel now?" y; then
  warn "Cancelled. Nothing was changed."
  exit 0
fi

# ==============================================================================
step "SYSTEM PACKAGES"
bar 8 "preparing repositories"
if have apt-get; then
  pkg_install software-properties-common gnupg lsb-release apt-transport-https >/dev/null 2>&1 || true
  if have add-apt-repository; then
    spin "Adding the PHP repository (ondrej/php)" \
      env LC_ALL=C.UTF-8 add-apt-repository -y ppa:ondrej/php || \
      warn "PHP PPA unavailable — will use distribution packages."
  fi
  if [[ ! -s /etc/apt/sources.list.d/sury-php.list ]] && have lsb_release; then
    if spin "Adding the PHP repository (sury)" bash -c \
      'curl -fsSL https://packages.sury.org/php/apt.gpg -o /usr/share/keyrings/sury-php.gpg &&
       echo "deb [signed-by=/usr/share/keyrings/sury-php.gpg] https://packages.sury.org/php/ $(lsb_release -sc) main" > /etc/apt/sources.list.d/sury-php.list'; then
      ok "sury repository added"
    else
      warn "sury repository unavailable — using whatever PHP the distro ships."
    fi
  fi
  spin "Refreshing package lists" apt-get update -qq || warn "apt update reported errors."
elif have dnf; then
  RHEL_REL=$(rpm -E %rhel 2>/dev/null || echo 9)
  spin "Adding the Remi PHP repository" dnf install -y \
    "https://rpms.remirepo.net/enterprise/remi-release-${RHEL_REL}.rpm" || \
    warn "Remi repository unavailable — using distribution packages."
  dnf module reset -y php >/dev/null 2>&1 || true
  dnf module enable -y "php:remi-${PHP_VER}" >/dev/null 2>&1 || true
else
  die "Unsupported package manager. Debian/Ubuntu or RHEL/Rocky/Alma are required."
fi

bar 22 "installing php, mariadb, redis, nginx"
if have apt-get; then
  PKGS=(
    "php${PHP_VER}" "php${PHP_VER}-cli" "php${PHP_VER}-common" "php${PHP_VER}-gd"
    "php${PHP_VER}-mysql" "php${PHP_VER}-mbstring" "php${PHP_VER}-bcmath"
    "php${PHP_VER}-xml" "php${PHP_VER}-fpm" "php${PHP_VER}-curl" "php${PHP_VER}-zip"
    mariadb-server nginx redis-server
  )
else
  PKGS=(
    php-cli php-common php-gd php-mysqlnd php-mbstring php-bcmath php-xml
    php-fpm php-curl php-zip mariadb-server nginx redis
  )
fi

if ! spin "Installing $((${#PKGS[@]})) packages" pkg_install "${PKGS[@]}"; then
  warn "PHP ${PHP_VER} packages were not all available — retrying with the distro default PHP."
  PHP_VER=""
  if have apt-get; then
    PKGS=(php-cli php-common php-gd php-mysql php-mbstring php-bcmath php-xml php-fpm php-curl php-zip mariadb-server nginx redis-server)
  fi
  spin "Installing with distro PHP" pkg_install "${PKGS[@]}" || die "Package installation failed."
fi

detect_php || die "PHP is still missing after installation. Install PHP 8.3 and re-run."
ok "PHP $(php_mm) (${PHP_BIN})"
case "$(php_mm)" in
  8.2|8.3|8.4) : ;;
  *) warn "PHP $(php_mm) is not a version the panel is tested on — 8.3 is recommended." ;;
esac

# optional extras never block the install
pkg_install "php${PHP_VER}-intl" >/dev/null 2>&1 || true
have composer || {
  spin "Installing composer" bash -c \
    'curl -fsSL https://getcomposer.org/installer -o /tmp/composer-setup.php && php /tmp/composer-setup.php --install-dir=/usr/local/bin --filename=composer' \
    || die "Composer could not be installed."
}
ok "composer $(composer --version 2>/dev/null | awk '{print $3}')"

# php limits: the panel handles egg and icon uploads
INI_DIR="/etc/php/${PHP_VER}/fpm/conf.d"
if [[ -d "$INI_DIR" ]]; then
  cat >"${INI_DIR}/99-kts-panel.ini" <<'INI'
memory_limit = 512M
upload_max_filesize = 100M
post_max_size = 100M
max_execution_time = 120
INI
  ok "PHP limits raised for egg uploads"
fi

FPM_SVC="php${PHP_VER}-fpm"
[[ -d "/etc/php/${PHP_VER}/fpm" ]] || FPM_SVC="php-fpm"
FPM_SOCK="/run/php/php${PHP_VER}-fpm.sock"
[[ "$FPM_SVC" == "php-fpm" ]] && FPM_SOCK="/run/php-fpm/www.sock"

WEB_USER="www-data"
id -u "$WEB_USER" >/dev/null 2>&1 || WEB_USER="apache"

spin "Starting mariadb + redis" bash -c '
  systemctl enable --now mariadb 2>/dev/null || systemctl enable --now mysql 2>/dev/null || true
  systemctl enable --now redis-server 2>/dev/null || systemctl enable --now redis 2>/dev/null || true
' || warn "Some services did not start automatically."

bar 45 "dependencies ready"

# ==============================================================================
step "MARIADB + DATABASE"
MYSQL_CNF=/root/.kts-mysql-root.cnf
MYSQL_CMD=(mysql -u root)
MYSQL_PW=""

if "${MYSQL_CMD[@]}" -e 'SELECT 1' >/dev/null 2>&1; then
  ok "Database reachable as root (socket auth)"
else
  MYSQL_PW=$(ask_secret "DB ROOT PASSWORD" "the mariadb root password on this machine" "")
  umask 077
  printf '[client]\nuser=root\npassword=%s\n' "$MYSQL_PW" >"$MYSQL_CNF"
  umask 022
  MYSQL_CMD=(mysql --defaults-extra-file="$MYSQL_CNF")
  "${MYSQL_CMD[@]}" -e 'SELECT 1' >/dev/null 2>&1 \
    || die "Cannot log into mariadb as root. Check: systemctl status mariadb"
  ok "Database reachable as root (password auth)"
fi

DB_PASS=$(gen_pass)
SQL_FILE=$(mktemp /tmp/kts-db.XXXXXX.sql)
cat >"$SQL_FILE" <<SQL
CREATE DATABASE IF NOT EXISTS \`${DB_NAME}\` CHARACTER SET utf8mb4 COLLATE utf8mb4_unicode_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASS}';
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'127.0.0.1' WITH GRANT OPTION;
GRANT ALL PRIVILEGES ON \`${DB_NAME}\`.* TO '${DB_USER}'@'localhost' WITH GRANT OPTION;
FLUSH PRIVILEGES;
SQL

create_db() { "${MYSQL_CMD[@]}" <"$SQL_FILE"; }

if spin "Creating database ${DB_NAME} and user ${DB_USER}" create_db; then
  ok "Database: ${DB_NAME}  ·  user: ${DB_USER}"
else
  rm -f "$SQL_FILE"
  die "Could not create the panel database."
fi
rm -f "$SQL_FILE"

bar 55 "database ready"

# ==============================================================================
step "PANEL SOURCE"
PANEL_VERSION="latest"
if have jq; then
  PANEL_VERSION=$(curl -fsSL --max-time 20 \
    https://api.github.com/repos/pterodactyl/panel/releases/latest 2>/dev/null \
    | jq -r '.tag_name // "latest"' 2>/dev/null || echo "latest")
fi

if [[ -d "$PANEL_DIR" ]]; then
  spack="/root/pterodactyl-backup-$(date +%Y%m%d-%H%M%S).tar.gz"
  if spin "Backing up the existing panel files" tar -czf "$spack" -C "$(dirname "$PANEL_DIR")" "$(basename "$PANEL_DIR")"; then
    ok "Backup: ${spack}"
  else
    warn "Backup failed — continuing anyway."
    rm -f "$spack"
  fi
fi

spin "Downloading panel ${PANEL_VERSION}" bash -c "
  set -e
  rm -rf '${PANEL_DIR}'
  mkdir -p '${PANEL_DIR}'
  cd '${PANEL_DIR}'
  curl -fsSL -o panel.tar.gz https://github.com/pterodactyl/panel/releases/latest/download/panel.tar.gz
  tar -xzf panel.tar.gz
  rm -f panel.tar.gz
" || die "Could not download the panel release."

[[ -f "$PANEL_DIR/artisan" ]] || die "The download did not contain the panel sources."
ok "Panel source: ${PANEL_DIR}  ${D}(${PANEL_VERSION})${R}"

chmod -R 755 "$PANEL_DIR/storage" "$PANEL_DIR/bootstrap/cache" 2>/dev/null || true
chown -R "$WEB_USER:$WEB_USER" "$PANEL_DIR" 2>/dev/null || true

bar 65 "source in place"

# ==============================================================================
step "COMPOSER INSTALL"
spin "Installing php dependencies (this can take a few minutes)" bash -c "
  cd '${PANEL_DIR}'
  COMPOSER_ALLOW_SUPERUSER=1 composer install --no-dev --optimize-autoloader --no-interaction
" || die "composer install failed. Run 'cd ${PANEL_DIR} && composer install' to see why."

bar 74 "php dependencies installed"

# ==============================================================================
step "ENVIRONMENT FILE"
ENVF="$PANEL_DIR/.env"
[[ -f "$PANEL_DIR/.env.example" ]] || die "The panel sources have no .env.example."
cp -f "$PANEL_DIR/.env.example" "$ENVF"

setenv "$ENVF" APP_NAME  "\"${BRAND}\""
setenv "$ENVF" APP_ENV   "production"
setenv "$ENVF" APP_DEBUG "false"
setenv "$ENVF" APP_URL   "\"${TLS_SCHEME}://${FQDN}\""
setenv "$ENVF" APP_TIMEZONE "${TZ_IN}"
setenv "$ENVF" APP_LOCALE "en"
setenv "$ENVF" DB_CONNECTION "mysql"
setenv "$ENVF" DB_HOST   "127.0.0.1"
setenv "$ENVF" DB_PORT   "3306"
setenv "$ENVF" DB_DATABASE "$DB_NAME"
setenv "$ENVF" DB_USERNAME "$DB_USER"
setenv "$ENVF" DB_PASSWORD "\"${DB_PASS}\""
setenv "$ENVF" CACHE_DRIVER "redis"
setenv "$ENVF" CACHE_STORE  "redis"
setenv "$ENVF" SESSION_DRIVER "redis"
setenv "$ENVF" QUEUE_CONNECTION "redis"
setenv "$ENVF" REDIS_HOST "127.0.0.1"
setenv "$ENVF" REDIS_PASSWORD "null"
setenv "$ENVF" REDIS_PORT "6379"
setenv "$ENVF" MAIL_MAILER "log"
chmod 640 "$ENVF"
chown "$WEB_USER:$WEB_USER" "$ENVF" 2>/dev/null || true
ok "Environment written  ${D}(redis cache · redis session · redis queue)${R}"

PHPQ=$(command -v "$PHP_BIN")
spin "Generating the application key" bash -c "cd '${PANEL_DIR}' && '${PHPQ}' artisan key:generate --force" \
  || die "Could not generate the application key."
if grep -qE '^APP_KEY=base64:.+' "$ENVF"; then
  ok "APP_KEY generated"
else
  die "APP_KEY is empty — the panel will not boot."
fi

bar 82 "environment ready"

# ==============================================================================
step "MIGRATE + ADMIN USER"
spin "Migrating and seeding the database" bash -c \
  "cd '${PANEL_DIR}' && '${PHPQ}' artisan migrate --seed --force --no-interaction" \
  || die "Database migration failed. Check the mariadb user '${DB_USER}' and its password."

spin "Creating the admin user ${ADMIN_USER}" bash -c \
  "cd '${PANEL_DIR}' && '${PHPQ}' artisan p:user:make \
     --email='${ADMIN_EMAIL}' \
     --username='${ADMIN_USER}' \
     --name-first='${ADMIN_FIRST}' \
     --name-last='${ADMIN_LAST}' \
     --password='${ADMIN_PASS}' \
     --admin=1 --no-interaction" \
  || warn "The admin user could not be created automatically — run: php artisan p:user:make"

bar 88 "panel is populated"

# ==============================================================================
step "WEB SERVER + TLS"
NGINX_CONF="/etc/nginx/sites-available/${FQDN}"
TLS_CERT="/etc/ssl/kts-panel/fullchain.pem"
TLS_KEY="/etc/ssl/kts-panel/privkey.pem"

write_nginx() { # <tls 0|1>
  local tls=${1:-0}
  mkdir -p /etc/nginx/sites-available /etc/nginx/sites-enabled
  {
    printf 'server {\n'
    printf '    listen 80;\n    listen [::]:80;\n'
    if (( tls )); then
      printf '    listen 443 ssl http2;\n    listen [::]:443 ssl http2;\n'
      printf '    ssl_certificate     %s;\n' "$TLS_CERT"
      printf '    ssl_certificate_key %s;\n' "$TLS_KEY"
      printf '    ssl_protocols TLSv1.2 TLSv1.3;\n'
      printf '    ssl_session_cache shared:SSL:10m;\n'
    fi
    printf '    server_name %s;\n' "$FQDN"
    cat <<NGINX

    root ${PANEL_DIR}/public;
    index index.php;
    charset utf-8;

    location / {
        try_files \$uri \$uri/ /index.php?\$query_string;
    }
    location = /favicon.ico { access_log off; log_not_found off; }
    location = /robots.txt  { access_log off; log_not_found off; }

    access_log off;
    error_log  /var/log/nginx/${FQDN}-error.log error;

    sendfile off;
    client_max_body_size 100m;

    location ~ \.php\$ {
        fastcgi_split_path_info ^(.+\.php)(/.+)\$;
        fastcgi_pass unix:${FPM_SOCK};
        fastcgi_index index.php;
        include fastcgi_params;
        fastcgi_param SCRIPT_FILENAME \$document_root\$fastcgi_script_name;
        fastcgi_param HTTP_PROXY "";
        fastcgi_intercept_errors off;
        fastcgi_buffer_size 16k;
        fastcgi_buffers 4 16k;
    }

    location ~ /\.ht { deny all; }
}
NGINX
  } >"$NGINX_CONF"
}

USE_TLS=0
case "$TLS_MODE" in
  le)
    spin "Installing certbot" pkg_install certbot python3-certbot-nginx \
      || die "certbot could not be installed."
    write_nginx 0
    ln -sfn "$NGINX_CONF" "/etc/nginx/sites-enabled/${FQDN}"
    nginx -t >/dev/null 2>&1 || die "nginx rejected the generated config: nginx -t"
    systemctl reload nginx >/dev/null 2>&1 || systemctl restart nginx >/dev/null 2>&1 || true
    if spin "Requesting the certificate for ${FQDN}" \
      certbot --nginx -d "$FQDN" --non-interactive --agree-tos --redirect \
        -m "$ADMIN_EMAIL" --no-eff-email; then
      USE_TLS=1
      ok "Trusted certificate installed — https with auto-renew"
    else
      warn "Let's Encrypt failed (DNS not pointed yet, or port 80 closed)."
      warn "Falling back to a self-signed certificate so the panel still works."
      TLS_MODE="self"
    fi
    ;;
esac

if [[ "$TLS_MODE" == "self" ]]; then
  spin "Creating a self-signed certificate" bash -c "
    umask 077
    mkdir -p /etc/ssl/kts-panel
    openssl req -x509 -nodes -newkey rsa:4096 -days 3650 \
      -keyout '${TLS_KEY}' -out '${TLS_CERT}' \
      -subj '/C=NA/ST=NA/L=NA/O=${BRAND}/CN=${FQDN}' \
      -addext 'subjectAltName=DNS:${FQDN}' >/dev/null 2>&1
  " || die "Could not create the self-signed certificate."
  USE_TLS=1
  ok "Self-signed certificate created for ${FQDN}"
fi

if (( USE_TLS )) && [[ "$TLS_MODE" != "le" ]]; then
  write_nginx 1
fi
if [[ "$TLS_MODE" == "none" ]]; then
  write_nginx 0
fi

ln -sfn "$NGINX_CONF" "/etc/nginx/sites-enabled/${FQDN}"
rm -f /etc/nginx/sites-enabled/default 2>/dev/null || true
spin "Testing the nginx config" nginx -t || die "nginx config test failed: nginx -t"
spin "Enabling nginx + php-fpm" bash -c "
  systemctl enable --now nginx
  systemctl enable --now ${FPM_SVC}
  systemctl reload nginx || systemctl restart nginx
" || die "nginx or php-fpm failed to start."

if have ufw && ufw status 2>/dev/null | grep -q "Status: active"; then
  ufw allow 'Nginx Full' >/dev/null 2>&1 || true
  ok "ufw: ports 80 and 443 opened"
fi
if have firewall-cmd && systemctl is-active firewalld >/dev/null 2>&1; then
  firewall-cmd --permanent --add-service=http >/dev/null 2>&1 || true
  firewall-cmd --permanent --add-service=https >/dev/null 2>&1 || true
  firewall-cmd --reload >/dev/null 2>&1 || true
  ok "firewalld: ports 80 and 443 opened"
fi

bar 94 "web server live"

# ==============================================================================
step "SERVICES + CRON"
cat >/etc/systemd/system/pteroq.service <<UNIT
[Unit]
Description=Pterodactyl Queue Worker
After=redis-server.service

[Service]
User=${WEB_USER}
Group=${WEB_USER}
Restart=always
RestartSec=5s
ExecStart=${PHPQ} ${PANEL_DIR}/artisan queue:work --queue=high,standard,low --sleep=3 --tries=3 --max-time=3600

[Install]
WantedBy=multi-user.target
UNIT

cat >/etc/cron.d/pterodactyl <<CRON
# Pterodactyl scheduler
* * * * * ${WEB_USER} cd ${PANEL_DIR} && ${PHPQ} artisan schedule:run >> /dev/null 2>&1
CRON
chmod 644 /etc/cron.d/pterodactyl

spin "Starting the queue worker" bash -c "
  systemctl daemon-reload
  systemctl enable --now pteroq.service
" || warn "The queue worker did not start — check: journalctl -u pteroq -n 30"

chown -R "$WEB_USER:$WEB_USER" "$PANEL_DIR" 2>/dev/null || true
spin "Clearing and rebuilding caches" bash -c \
  "cd '${PANEL_DIR}' && '${PHPQ}' artisan optimize:clear && '${PHPQ}' artisan optimize" \
  || warn "artisan optimize reported an error — the panel may still work."

bar 98 "services running"

# ==============================================================================
step "HEALTH CHECK"
PROBE="http://127.0.0.1/"
CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 10 -H "Host: ${FQDN}" "$PROBE" 2>/dev/null || true)
if [[ "$CODE" =~ ^(200|301|302)$ ]]; then
  ok "nginx answered with HTTP ${CODE}"
else
  warn "nginx answered with HTTP ${CODE:-nothing} — check: nginx -t && journalctl -u nginx -n 30"
fi

if systemctl is-active --quiet pteroq.service; then
  ok "Queue worker is running"
else
  warn "Queue worker is not running — check: journalctl -u pteroq -n 30"
fi

PANEL_REAL_SCHEME="$TLS_SCHEME"
(( USE_TLS )) && PANEL_REAL_SCHEME="https"
[[ "$TLS_MODE" == "none" ]] && PANEL_REAL_SCHEME="http"
PANEL_URL="${PANEL_REAL_SCHEME}://${FQDN}"

umask 077
{
  printf '%s — Pterodactyl Panel credentials\n' "$BRAND"
  printf 'created: %s\n\n' "$(date -u '+%Y-%m-%d %H:%M:%S UTC')"
  printf 'Panel URL      : %s\n' "$PANEL_URL"
  printf 'Admin email    : %s\n' "$ADMIN_EMAIL"
  printf 'Admin username : %s\n' "$ADMIN_USER"
  printf 'Admin password : %s\n' "$ADMIN_PASS"
  printf '\nDatabase       : %s\n' "$DB_NAME"
  printf 'DB user        : %s\n' "$DB_USER"
  printf 'DB password    : %s\n' "$DB_PASS"
  printf '\nPanel path     : %s\n' "$PANEL_DIR"
  printf 'Run as         : %s\n' "$WEB_USER"
  printf '\nKeep this file private. Delete it once the password is saved elsewhere.\n'
} >"$CRED_FILE"
chmod 600 "$CRED_FILE"
umask 022

bar 100 "panel installed"

box_top
_bline "PANEL READY" "$B$GR"
box_mid
_bline "url         ${PANEL_URL}" "$CY"
_bline "login       ${ADMIN_EMAIL}" "$CY"
_bline "username    ${ADMIN_USER}"
if (( GENERATED_PASS )); then
  _bline "password    ${ADMIN_PASS}" "$B$YL"
else
  _bline "password    (the one you entered)"
fi
_bline "tls         ${TLS_MODE}"
_bline "saved to    ${CRED_FILE}" "$D"
box_bot

say ""
ok "Open ${CY}${PANEL_URL}${R} and sign in."
say "  ${D}·${R} queue worker  ${D}systemctl status pteroq${R}"
say "  ${D}·${R} php errors    ${D}tail -f ${PANEL_DIR}/storage/logs/laravel.log${R}"
say "  ${D}·${R} next step     ${D}add a node, or run the KTS node builder${R}"
say ""
