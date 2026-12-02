#!/usr/bin/env bash
# ======================================================================
#   KTS HOST  —  Pterodactyl Panel + Wings
#   Guided installer. Asks for every value first (FQDN, timezone,
#   admin account, database), then installs the panel automatically
#   with those answers — nothing to retype inside the installer.
#
#   Run as root:   sudo bash kts-pterodactyl.sh
#   From GitHub:   sudo bash <(curl -fsSL https://raw.githubusercontent.com/GoatTheGamer/Kts-Host-Guides/main/install-panel.sh)
#   Switches:      KTS_ANIM=0    turn off animations
#                  KTS_DRYRUN=1  show the settings, install nothing
#                  KTS_REPO_BASE=https://raw.githubusercontent.com/<you>/<fork>/main
#                                override the raw GitHub base used for node.sh
#
#   Supported: Debian 12 (Bookworm) / Ubuntu 24.04 LTS
# ======================================================================
set -o pipefail

# ---------------------------------------------------------------------
#  Palette / animation switches
# ---------------------------------------------------------------------
IS_TTY=0
[[ -t 0 && -t 1 ]] && IS_TTY=1

C_RESET=''; C_DIM=''; C_BOLD=''; C_CY=''; C_MG=''; C_GR=''; C_RD=''; C_YL=''; C_BL=''
if [[ $IS_TTY -eq 1 ]]; then
  C_RESET=$'\033[0m'
  C_DIM=$'\033[2;37m'
  C_BOLD=$'\033[1m'
  C_CY=$'\033[38;5;51m'
  C_MG=$'\033[38;5;201m'
  C_GR=$'\033[38;5;46m'
  C_RD=$'\033[38;5;196m'
  C_YL=$'\033[38;5;220m'
  C_BL=$'\033[38;5;45m'
fi

ANIM=0
case "${KTS_ANIM:-auto}" in
  1) ANIM=1 ;;
  0) ANIM=0 ;;
  *) [[ $IS_TTY -eq 1 ]] && ANIM=1 ;;
esac

DRYRUN=0
[[ ${KTS_DRYRUN:-0} == 1 ]] && DRYRUN=1

# ---------------------------------------------------------------------
#  Fixed values
# ---------------------------------------------------------------------
TOTAL_STEPS=5
# Single source of truth for every guide file fetched over HTTP.
# Override without editing the script: KTS_REPO_BASE='.../your-fork/main'
REPO_BASE="${KTS_REPO_BASE:-https://raw.githubusercontent.com/GoatTheGamer/Kts-Host-Guides/main}"
REPO_BASE="${REPO_BASE%/}"
WINGS_INSTALLER_URL="${REPO_BASE}/node.sh"
UPSTREAM_PANEL_INSTALLER_URL='https://raw.githubusercontent.com/pterodactyl-installer/pterodactyl-installer/master/install.sh'
PANEL_CONFIG='/etc/pterodactyl/config.yml'
PANEL_DIR='/var/www/pterodactyl'
PANEL_LOG='/var/log/kts-panel-install.log'

# Collected answers
CFG_FQDN=''
CFG_TZ='UTC'
CFG_EMAIL=''
CFG_ADMIN_EMAIL=''
CFG_ADMIN_USER='admin'
CFG_ADMIN_PASS=''
CFG_DB_NAME='panel'
CFG_DB_USER='pterodactyl'
CFG_DB_PASS=''
CFG_UFW='true'
CFG_LE='false'
CFG_TELEM='false'
CFG_WINGS_HOST=''

DOS=()
DONT=()
DSKIP=()
START_ALL=$SECONDS

# ---------------------------------------------------------------------
#  Output helpers
# ---------------------------------------------------------------------
hr() {
  printf '  %s%s%s\n' "$C_DIM" "──────────────────────────────────────────────────────────────────────" "$C_RESET"
}

say()  { printf '  %s\n' "$*"; }
dim()  { printf '  %s%s%s\n' "$C_DIM" "$*" "$C_RESET"; }
okl()  { printf '  %s✔ %s%s\n' "$C_GR" "$*" "$C_RESET"; }
badl() { printf '  %s✘ %s%s\n' "$C_RD" "$*" "$C_RESET"; }
warn() { printf '  %s! %s%s\n' "$C_YL" "$*" "$C_RESET"; }

kv() { # kv "Label" "Value"
  printf '      %s%-14s%s %s%s%s\n' "$C_DIM" "$1" "$C_RESET" "$C_BL" "$2" "$C_RESET"
}

banner() {
  local lines=(
    '  ██╗  ██╗████████╗███████╗    ██╗  ██╗ ██████╗ ███████╗████████╗'
    '  ██║ ██╔╝╚══██╔══╝██╔════╝    ██║  ██║██╔═══██╗██╔════╝╚══██╔══╝'
    '  █████╔╝    ██║   ███████╗    ███████║██║   ██║███████╗   ██║   '
    '  ██╔═██╗    ██║   ╚════██║    ██╔══██║██║   ██║╚════██║   ██║   '
    '  ██║  ██╗   ██║   ███████║    ██║  ██║╚██████╔╝███████║   ██║   '
    '  ╚═╝  ╚═╝   ╚═╝   ╚══════╝    ╚═╝  ╚═╝ ╚═════╝ ╚══════╝   ╚═╝   '
  )
  local shading=( $'\033[38;5;51m' $'\033[38;5;45m' $'\033[38;5;39m' $'\033[38;5;33m' $'\033[38;5;27m' $'\033[38;5;21m' )
  local i
  printf '\n'
  for i in "${!lines[@]}"; do
    printf '%s%s%s\n' "${shading[$i]}" "${lines[$i]}" "$C_RESET"
    [[ $ANIM -eq 1 ]] && sleep 0.045
  done
  printf '\n  %s%sPTERODACTYL PANEL + WINGS%s %s·%s %s%s%s\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$C_RESET" "$C_CY" "guided installer" "$C_RESET"
  hr
  dim "You answer everything first. Nothing is installed until you confirm."
  printf '\n'
}

step_header() { # step_header N "TITLE"
  printf '\n'
  printf '  %s▸ STEP %s/%s%s %s%s%s\n' \
    "$C_CY" "$1" "$TOTAL_STEPS" "$C_RESET" "$C_BOLD" "$2" "$C_RESET"
  hr
}

# ---------------------------------------------------------------------
#  Prompt helpers
# ---------------------------------------------------------------------
ask_yn() { # ask_yn "question" [y|n]  -> 0 yes / 1 no
  local prompt=$1 default=${2:-n} hint ans
  # Requested automatic answers for these exact wizard questions:
  # firewall ports = yes; Let's Encrypt = no; telemetry = no.
  case "$prompt" in
    "Set up UFW firewall (opens 22, 80, 443)?")
      printf '  %s?%s %s %s%s%s y (automatic)\n' "$C_MG" "$C_RESET" "$prompt" "$C_DIM" "[Y/n]" "$C_RESET"
      return 0
      ;;
    "Configure HTTPS with Let's Encrypt? (not needed behind a Cloudflare tunnel)")
      printf '  %s?%s %s %s%s%s n (automatic)\n' "$C_MG" "$C_RESET" "$prompt" "$C_DIM" "[y/N]" "$C_RESET"
      return 1
      ;;
    "Send anonymous telemetry to the Pterodactyl project?")
      printf '  %s?%s %s %s%s%s n (automatic)\n' "$C_MG" "$C_RESET" "$prompt" "$C_DIM" "[y/N]" "$C_RESET"
      return 1
      ;;
  esac
  [[ $default == y ]] && hint='[Y/n]' || hint='[y/N]'
  while :; do
    printf '  %s?%s %s %s%s%s ' \
      "$C_MG" "$C_RESET" "$prompt" "$C_DIM" "$hint" "$C_RESET"
    read -r ans || { printf '\n'; return 1; }
    ans=${ans:-$default}
    case "${ans,,}" in
      y|yes) return 0 ;;
      n|no)  return 1 ;;
      *)     warn "Please answer y or n." ;;
    esac
  done
}

ask_value() { # ask_value "question" ["default"] -> answer on stdout
  local prompt=$1 default=${2:-} ans
  while :; do
    if [[ -n $default ]]; then
      printf '  %s?%s %s %s[%s]%s ' \
        "$C_MG" "$C_RESET" "$prompt" "$C_DIM" "$default" "$C_RESET" >&2
    else
      printf '  %s?%s %s ' "$C_MG" "$C_RESET" "$prompt" >&2
    fi
    read -r ans || return 1
    ans=${ans:-$default}
    if [[ -n $ans ]]; then
      printf '%s' "$ans"
      return 0
    fi
    warn "This one is required — type a value and press Enter." >&2
  done
}

ask_secret() { # ask_secret "question" -> answer on stdout, not echoed
  local prompt=$1 ans
  printf '  %s?%s %s %s(hidden)%s ' \
    "$C_MG" "$C_RESET" "$prompt" "$C_DIM" "$C_RESET" >&2
  if ! IFS= read -r -s ans; then
    printf '\n' >&2
    return 1
  fi
  printf '\n' >&2
  printf '%s' "$ans"
}

# ---------------------------------------------------------------------
#  Validators (mirror the installer's own rules)
# ---------------------------------------------------------------------
valid_host() {
  local h=$1
  [[ $h == *.* && $h =~ ^[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?(\.[A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?)+$ ]]
}

valid_email() {
  [[ $1 =~ ^[A-Za-z0-9_+-]+(\.[A-Za-z0-9_+-]+)*@([A-Za-z0-9]([A-Za-z0-9-]{0,61}[A-Za-z0-9])?\.)+[A-Za-z]{2,63}$ ]]
}

valid_tz() {
  [[ $1 == UTC || -e /usr/share/zoneinfo/$1 ]]
}

valid_db_id() {
  [[ $1 =~ ^[A-Za-z0-9_]{1,64}$ ]]
}

valid_db_pass() {
  [[ -n $1 && $1 != *"'"* && $1 != *'"'* && $1 != *\\* && $1 != *'$'* && ! $1 =~ [[:cntrl:]] ]]
}

valid_admin_user() {
  [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9_.-]+[A-Za-z0-9]$ && ${#1} -le 191 ]]
}

valid_admin_pass() {
  [[ ${#1} -ge 8 && ! $1 =~ [[:cntrl:]] && $1 =~ [^[:space:]] ]]
}

gen_db_pass() {
  local p=''
  # Read a fixed slice of /dev/urandom each round instead of streaming the
  # infinite device into `head`, which closes the pipe early and makes tr
  # abort with "tr: write error: Broken pipe".
  while [[ ${#p} -lt 32 ]]; do
    p+=$(head -c 512 /dev/urandom | LC_ALL=C tr -dc 'A-Za-z0-9')
  done
  printf '%s' "${p:0:32}"
}

# Download a shell script to a file and only then run it. Never pipe curl
# straight into bash: a 404 or an HTML error page would be executed as code
# and show up as "/dev/fd/63: line 1: 404:: command not found".
fetch_script() { # fetch_script "URL" "/path/to/save"
  local url=$1 dest=$2 first
  if ! curl -fsSL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 300 \
    "$url" -o "$dest"; then
    badl "Could not download: $url"
    dim  "Check the base URL (KTS_REPO_BASE='${REPO_BASE}') and that the file exists on that branch."
    return 1
  fi
  if [[ ! -s $dest ]]; then
    badl "Downloaded file is empty: $url"
    return 1
  fi
  first=$(head -n 1 "$dest")
  if [[ $first != '#!'* ]]; then
    badl "That URL did not return a script — got: ${first:0:80}"
    dim  "Wrong base URL or branch. Fix KTS_REPO_BASE, do not run the downloaded file."
    return 1
  fi
  return 0
}

# ---------------------------------------------------------------------
#  CONFIGURATION WIZARD — everything is asked here, up front
# ---------------------------------------------------------------------
wizard() {
  printf '\n'
  printf '  %s%sCONFIGURATION%s %s·%s %sanswer once, the installer gets it automatically%s\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$C_RESET" "$C_DIM" "$C_RESET"
  hr

  # --- panel domain ---
  local v
  while :; do
    v=$(ask_value "Panel domain / FQDN (e.g. panel.yourdomain.com)") || exit 1
    if valid_host "$v"; then CFG_FQDN=$v; break; fi
    warn "Not a valid domain. Use hostname form only, e.g. panel.example.com (no http://)."
  done
  local base=${CFG_FQDN#*.}

  # --- timezone ---
  while :; do
    v=$(ask_value "Timezone (PHP name, e.g. UTC, Asia/Kolkata, Europe/London)" "UTC") || exit 1
    if valid_tz "$v"; then CFG_TZ=$v; break; fi
    warn "Unknown timezone. Try UTC, Asia/Kolkata, Europe/London, America/New_York…"
  done

  # --- contact email ---
  while :; do
    v=$(ask_value "Contact email (used for the panel + certificates)") || exit 1
    if valid_email "$v"; then CFG_EMAIL=$v; break; fi
    warn "That isn't a valid email address."
  done

  # --- admin account: email, username, password only ---
  printf '\n'
  dim "Admin account (the login you will use on the panel):"
  while :; do
    v=$(ask_value "Admin email (Gmail etc.)" "$CFG_EMAIL") || exit 1
    if valid_email "$v"; then CFG_ADMIN_EMAIL=$v; break; fi
    warn "That isn't a valid email address."
  done
  while :; do
    v=$(ask_value "Admin username" "admin") || exit 1
    if valid_admin_user "$v"; then CFG_ADMIN_USER=$v; break; fi
    warn "3-191 characters; letters, numbers, dot, dash, underscore; must start and end with a letter or number."
  done
  local p1 p2
  while :; do
    p1=$(ask_secret "Admin password (min 8 characters)") || exit 1
    if ! valid_admin_pass "$p1"; then
      warn "At least 8 characters, and not blank/spaces only."
      continue
    fi
    p2=$(ask_secret "Repeat admin password") || exit 1
    if [[ $p1 == "$p2" ]]; then CFG_ADMIN_PASS=$p1; break; fi
    warn "The two passwords did not match — try again."
  done

  # --- database ---
  printf '\n'
  dim "Panel database (created for you — you don't need one first):"
  while :; do
    v=$(ask_value "Database name" "panel") || exit 1
    if valid_db_id "$v"; then CFG_DB_NAME=$v; break; fi
    warn "Letters, numbers and underscore only (max 64)."
  done
  while :; do
    v=$(ask_value "Database username" "pterodactyl") || exit 1
    if valid_db_id "$v"; then CFG_DB_USER=$v; break; fi
    warn "Letters, numbers and underscore only (max 64)."
  done
  while :; do
    v=$(ask_secret "Database password (leave empty to auto-generate)") || exit 1
    if [[ -z $v ]]; then
      CFG_DB_PASS=$(gen_db_pass)
      okl "Generated a 32-character database password"
      break
    fi
    if valid_db_pass "$v"; then CFG_DB_PASS=$v; break; fi
    warn "No quotes, backslashes or \$ signs; cannot be blank."
  done

  # --- options ---
  printf '\n'
  if ask_yn "Set up UFW firewall (opens 22, 80, 443)?" y; then CFG_UFW='true'; else CFG_UFW='false'; fi
  if ask_yn "Configure HTTPS with Let's Encrypt? (not needed behind a Cloudflare tunnel)" n; then
    CFG_LE='true'
  else
    CFG_LE='false'
  fi
  if ask_yn "Send anonymous telemetry to the Pterodactyl project?" n; then CFG_TELEM='true'; else CFG_TELEM='false'; fi

  # --- wings public hostname ---
  printf '\n'
  while :; do
    v=$(ask_value "Wings public hostname for the Cloudflare tunnel" "wings.${base}") || exit 1
    if valid_host "$v"; then CFG_WINGS_HOST=$v; break; fi
    warn "Not a valid hostname, e.g. wings.${base}"
  done

  show_config
}

show_config() {
  printf '\n'
  hr
  printf '  %s%sREVIEW%s\n\n' "$C_BOLD" "$C_CY" "$C_RESET"
  kv "Panel domain"   "$CFG_FQDN"
  kv "Timezone"       "$CFG_TZ"
  kv "Contact email"  "$CFG_EMAIL"
  kv "Admin email"    "$CFG_ADMIN_EMAIL"
  kv "Admin username" "$CFG_ADMIN_USER"
  kv "Admin password" "$(printf '%*s' "${#CFG_ADMIN_PASS}" '' | tr ' ' '*') (${#CFG_ADMIN_PASS} characters)"
  kv "Database"       "$CFG_DB_NAME / $CFG_DB_USER"
  kv "DB password"    "(hidden, ${#CFG_DB_PASS} characters)"
  kv "Firewall (UFW)" "$CFG_UFW"
  kv "Let's Encrypt"  "$CFG_LE"
  kv "Telemetry"      "$CFG_TELEM"
  kv "Wings host"     "$CFG_WINGS_HOST"
  printf '\n'
  hr
  if ! ask_yn "Use these settings and start the install?" y; then
    dim "Nothing was changed. Bye."
    exit 0
  fi
  if [[ $DRYRUN -eq 1 ]]; then
    printf '\n'
    warn "KTS_DRYRUN=1 — settings accepted, nothing will be installed."
  fi
}

# ---------------------------------------------------------------------
#  STEP 1 — Panel installation (unattended, uses the answers above)
# ---------------------------------------------------------------------
panel_install() {
  local installer_sh tag

  if [[ $DRYRUN -eq 1 ]]; then
    say "Dry run — would install the panel with:"
    kv "FQDN"          "$CFG_FQDN"
    kv "timezone"      "$CFG_TZ"
    kv "MYSQL_DB"      "$CFG_DB_NAME"
    kv "MYSQL_USER"    "$CFG_DB_USER"
    kv "email"         "$CFG_EMAIL"
    kv "user_email"    "$CFG_ADMIN_EMAIL"
    kv "user_username" "$CFG_ADMIN_USER"
    kv "firewall"      "$CFG_UFW"
    kv "letsencrypt"   "$CFG_LE"
    return 0
  fi

  dim "Fetching upstream Pterodactyl installer…"
  : > "$PANEL_LOG"
  if ! fetch_script "$UPSTREAM_PANEL_INSTALLER_URL" /tmp/kts-panel-installer.sh; then
    badl "Could not download the upstream installer. Check network and URL."
    printf '%s\n' "Download failed at $(date -Is)" >> "$PANEL_LOG"
    return 1
  fi

  # Pass KTS values as environment variables where supported by the upstream installer.
  export FQDN="$CFG_FQDN"
  export timezone="$CFG_TZ"
  export telemetry="$CFG_TELEM"
  export MYSQL_DB="$CFG_DB_NAME"
  export MYSQL_USER="$CFG_DB_USER"
  export MYSQL_PASSWORD="$CFG_DB_PASS"
  export email="$CFG_EMAIL"
  export user_email="$CFG_ADMIN_EMAIL"
  export user_username="$CFG_ADMIN_USER"
  export user_firstname="$CFG_ADMIN_USER"
  export user_lastname="$CFG_ADMIN_USER"
  export user_password="$CFG_ADMIN_PASS"
  export CONFIGURE_FIREWALL="$CFG_UFW"
  export CONFIGURE_LETSENCRYPT="$CFG_LE"
  export ASSUME_SSL='false'
  export PANEL_MAJOR_VERSION='1'

  printf '\n'
  dim "Installing — this takes a while. Full log: $PANEL_LOG"
  printf '\n'
  bash -e -o pipefail /tmp/kts-panel-installer.sh 2>&1 | tee -a "$PANEL_LOG"
  local rc=${PIPESTATUS[0]}
  rm -f /tmp/kts-panel-installer.sh
  return "$rc"
}

step_panel() {
  step_header 1 "PANEL INSTALLATION"

  if [[ -d $PANEL_DIR ]]; then
    warn "A panel installation already exists at $PANEL_DIR."
    if ! ask_yn "Continue with the rest of the guide and skip reinstalling?" y; then
      DSKIP+=("Panel installation (already installed)")
      return 0
    fi
    DOS+=("Panel installation (existing)")
    return 0
  fi

  say "Installed automatically with the values you just entered:"
  kv "Domain"     "$CFG_FQDN"
  kv "Admin"      "$CFG_ADMIN_USER <$CFG_ADMIN_EMAIL>"
  kv "Database"   "$CFG_DB_NAME / $CFG_DB_USER"
  kv "Timezone"   "$CFG_TZ"
  printf '\n'
  if ! ask_yn "Install the panel now?" y; then
    DSKIP+=("Panel installation")
    dim "Skipped."
    return 0
  fi

  if panel_install; then
    okl "Panel installer finished"
    DOS+=("Panel installation")
  else
    badl "Panel installer failed — see $PANEL_LOG"
    DONT+=("Panel installation")
  fi
}

# ---------------------------------------------------------------------
#  STEP 2 — Panel tunnel
# ---------------------------------------------------------------------
step_panel_tunnel() {
  step_header 2 "PANEL TUNNEL (Cloudflare Zero Trust)"

  local sub='panel' rest='yourdomain.com'
  if [[ $CFG_FQDN == *.* ]]; then
    sub=${CFG_FQDN%%.*}
    rest=${CFG_FQDN#*.}
  fi

  say "Cloudflare Zero Trust → Networks → Tunnels → Public Hostnames"
  printf '\n'
  kv "Subdomain" "$sub"
  kv "Domain"    "$rest"
  kv "Type"      "HTTP"
  kv "URL"       "localhost:80"
  printf '\n'

  if ! ask_yn "Have you created this public hostname?" n; then
    dim "Create it in the Cloudflare dashboard, then answer y next time."
    DSKIP+=("Panel tunnel")
    return 0
  fi
  printf '\n'
  if ask_yn "Does https://$CFG_FQDN load the panel?" y; then
    DOS+=("Panel tunnel")
    okl "Panel tunnel — completed"
  else
    DONT+=("Panel tunnel")
    badl "Panel tunnel — not working yet"
  fi
}

# ---------------------------------------------------------------------
#  STEP 3 — Wings tunnel
# ---------------------------------------------------------------------
step_wings_tunnel() {
  step_header 3 "WINGS TUNNEL (Cloudflare Zero Trust)"

  local wsub='wings' wrest='yourdomain.com'
  if [[ $CFG_WINGS_HOST == *.* ]]; then
    wsub=${CFG_WINGS_HOST%%.*}
    wrest=${CFG_WINGS_HOST#*.}
  fi

  say "Add another Public Hostname in the same tunnel:"
  printf '\n'
  kv "Subdomain" "$wsub"
  kv "Domain"    "$wrest"
  kv "Type"      "HTTPS"
  kv "URL"       "localhost:8080"
  printf '\n'
  dim "Disable TLS Certificate Verification if Cloudflare asks."
  printf '\n'

  if ! ask_yn "Have you created the Wings public hostname?" n; then
    dim "Create it in the Cloudflare dashboard, then answer y next time."
    DSKIP+=("Wings tunnel")
    return 0
  fi
  printf '\n'
  if ask_yn "Does $CFG_WINGS_HOST respond through the tunnel?" y; then
    DOS+=("Wings tunnel")
    okl "Wings tunnel — completed"
  else
    DONT+=("Wings tunnel")
    badl "Wings tunnel — not working yet"
  fi
}

# ---------------------------------------------------------------------
#  STEP 4 — Location + Wings installation
# ---------------------------------------------------------------------
step_wings() {
  step_header 4 "LOCATION + WINGS INSTALLATION"

  say "First, in the Panel: Admin → Locations → Create Location."
  printf '\n'
  if ! ask_yn "Have you created a location in the Panel?" n; then
    dim "Create it in the panel first, then re-run — Wings needs it."
    DSKIP+=("Wings installation")
    return 0
  fi
  DOS+=("Location created")

  printf '\n'
  say "Command that will be run:"
  kv "" "curl -fsSL ${WINGS_INSTALLER_URL} -o /tmp/kts-wings-installer.sh && bash /tmp/kts-wings-installer.sh"
  printf '\n'
  say "Answer the installer in this order:"
  kv "1" "3"
  kv "2" "2"
  kv "3" "Enter"
  kv "4" "3"
  kv "5" "A"
  kv "6" "2"
  kv "7" "Y"
  kv "8" "node number (usually 1)"
  printf '\n'
  dim "The node's config token comes from Panel → Nodes → Configuration —"
  dim "copy it when the installer asks (that part can't be pre-answered)."
  printf '\n'

  if ! ask_yn "Run the Wings installer now?" y; then
    DSKIP+=("Wings installation")
    dim "Skipped. Run it later: curl -fsSL ${WINGS_INSTALLER_URL} -o /tmp/kts-wings-installer.sh && bash /tmp/kts-wings-installer.sh"
    return 0
  fi

  printf '\n'
  local rc=0
  if fetch_script "$WINGS_INSTALLER_URL" /tmp/kts-wings-installer.sh; then
    bash /tmp/kts-wings-installer.sh
    rc=$?
    rm -f /tmp/kts-wings-installer.sh
  else
    rc=1
    badl "Wings installer not started — the URL above did not return a script."
  fi
  printf '\n'
  [[ $rc -ne 0 ]] && warn "Installer exited with code $rc."
  if ask_yn "Did Wings install successfully?" y; then
    DOS+=("Wings installation")
    okl "Wings installation — completed"
  else
    DONT+=("Wings installation")
    badl "Wings installation — not completed"
  fi
}

# ---------------------------------------------------------------------
#  STEP 5 — Wings remote fix
# ---------------------------------------------------------------------
step_wings_fix() {
  step_header 5 "WINGS REMOTE FIX"

  dim "config.yml must point at the PANEL domain (${CFG_FQDN}), not the Wings host."
  printf '\n'

  if [[ ! -f $PANEL_CONFIG ]]; then
    badl "$PANEL_CONFIG not found — Wings is not installed yet."
    DONT+=("Wings remote fix (config.yml missing)")
    return 0
  fi

  say "Commands that will be run:"
  printf '      %s%s%s\n' "$C_BL" "cp ${PANEL_CONFIG} ${PANEL_CONFIG}.backup" "$C_RESET"
  printf '      %s%s%s\n' "$C_BL" "sed -i \"s|^remote:.*|remote: 'https://${CFG_FQDN}'|\" ${PANEL_CONFIG}" "$C_RESET"
  printf '      %s%s%s\n' "$C_BL" "systemctl restart wings" "$C_RESET"
  printf '\n'
  say "Current remote line:"
  printf '      %s%s%s\n\n' "$C_DIM" "$(grep -m1 '^remote:' "$PANEL_CONFIG" 2>/dev/null || echo '(none found)')" "$C_RESET"

  if ! ask_yn "Apply the fix and restart Wings now?" y; then
    DSKIP+=("Wings remote fix")
    dim "Skipped."
    return 0
  fi

  printf '\n'
  if [[ $DRYRUN -eq 1 ]]; then
    dim "Dry run — not touching the file or restarting Wings."
    return 0
  fi

  if [[ ! -f ${PANEL_CONFIG}.backup ]]; then
    cp "$PANEL_CONFIG" "${PANEL_CONFIG}.backup" && okl "Backup: ${PANEL_CONFIG}.backup"
  else
    dim "Backup already exists, keeping it."
  fi

  if sed -i "s|^remote:.*|remote: 'https://${CFG_FQDN}'|" "$PANEL_CONFIG"; then
    okl "remote set to https://${CFG_FQDN}"
  else
    badl "sed failed."
    DONT+=("Wings remote fix (sed failed)")
    return 0
  fi

  printf '\n'
  systemctl restart wings
  local rc=$?
  if [[ $rc -eq 0 ]]; then
    okl "wings restarted"
  else
    warn "systemctl restart wings exited with code $rc — check: systemctl status wings"
  fi
  printf '\n'
  if ask_yn "Did Wings come back up (systemctl status wings)?" y; then
    DOS+=("Wings remote fix")
    okl "Wings remote fix — completed"
  else
    DONT+=("Wings remote fix")
    badl "Wings remote fix — not confirmed"
  fi
}

# ---------------------------------------------------------------------
#  Final summary
# ---------------------------------------------------------------------
final_summary() {
  local total=$((SECONDS - START_ALL)) i
  printf '\n'
  hr
  printf '  %s%sINSTALLATION SUMMARY%s  %s(%ss)%s\n\n' \
    "$C_BOLD" "$C_MG" "$C_RESET" "$C_DIM" "$total" "$C_RESET"
  if [[ $DRYRUN -eq 1 ]]; then
    printf '  %sDRY RUN — the list below is what WOULD have happened.%s\n\n' "$C_YL" "$C_RESET"
  fi

  if [[ ${#DOS[@]} -gt 0 ]]; then
    printf '  %sCOMPLETED%s\n' "$C_GR" "$C_RESET"
    for i in "${DOS[@]}"; do printf '    %s✔ %s%s\n' "$C_GR" "$i" "$C_RESET"; done
    printf '\n'
  fi
  if [[ ${#DONT[@]} -gt 0 ]]; then
    printf '  %sNOT COMPLETED%s\n' "$C_RD" "$C_RESET"
    for i in "${DONT[@]}"; do printf '    %s✘ %s%s\n' "$C_RD" "$i" "$C_RESET"; done
    printf '\n'
  fi
  if [[ ${#DSKIP[@]} -gt 0 ]]; then
    printf '  %sSKIPPED%s\n' "$C_YL" "$C_RESET"
    for i in "${DSKIP[@]}"; do printf '    %s· %s%s\n' "$C_YL" "$i" "$C_RESET"; done
    printf '\n'
  fi

  hr
  kv "Panel URL"      "https://$CFG_FQDN"
  kv "Admin login"    "$CFG_ADMIN_USER <$CFG_ADMIN_EMAIL>"
  kv "Wings host"     "$CFG_WINGS_HOST"
  kv "DB name / user" "$CFG_DB_NAME / $CFG_DB_USER"
  printf '\n'
  dim "Passwords are not shown here — they are the ones you typed."
  dim "Install log: $PANEL_LOG"
  printf '\n'
  hr

  if [[ $DRYRUN -eq 1 ]]; then
    printf '  %sDry run complete — nothing was installed.%s\n\n' "$C_YL" "$C_RESET"
    exit 0
  fi

  if [[ ${#DONT[@]} -eq 0 && ${#DSKIP[@]} -eq 0 ]]; then
    printf '  %s%s🎉 PANEL + WINGS READY%s\n' "$C_BOLD" "$C_GR" "$C_RESET"
    printf '  %sKTS HOST — Powering Your Hosting Journey%s\n\n' "$C_DIM" "$C_RESET"
    exit 0
  fi
  printf '  %sReview the items marked NOT COMPLETED / SKIPPED above, then re-run.%s\n' "$C_YL" "$C_RESET"
  printf '  %sKTS HOST — Powering Your Hosting Journey%s\n\n' "$C_DIM" "$C_RESET"
  exit 1
}

# ---------------------------------------------------------------------
#  Main
# ---------------------------------------------------------------------
main() {
  if [[ $IS_TTY -eq 0 ]]; then
    printf 'This installer needs a real terminal (it asks questions and runs interactive installers).\n' >&2
    printf 'Run it directly:  sudo bash %s\n' "$0" >&2
    exit 1
  fi

  if [[ ${EUID:-$(id -u)} -ne 0 ]]; then
    printf '%sThis script must run as root. Try: sudo bash %s%s\n' "$C_RD" "$0" "$C_RESET" >&2
    exit 1
  fi

  banner
  dim "Supported: Debian 12 (Bookworm) · Ubuntu 24.04 LTS"
  dim "VPS: 2+ vCPU · 2 GB RAM min (4 GB recommended) · 10+ GB SSD"
  printf '\n'

  wizard

  step_panel
  step_panel_tunnel
  step_wings_tunnel
  step_wings
  step_wings_fix
  final_summary
}

main "$@"
