#!/usr/bin/env bash
set -Eeuo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
readonly SCRIPT_DIR

# shellcheck source=lib/core.sh
source "$SCRIPT_DIR/lib/core.sh"
# shellcheck source=modules/packages.sh
source "$SCRIPT_DIR/modules/packages.sh"
# shellcheck source=modules/session.sh
source "$SCRIPT_DIR/modules/session.sh"
# shellcheck source=modules/browser.sh
source "$SCRIPT_DIR/modules/browser.sh"
# shellcheck source=modules/appearance.sh
source "$SCRIPT_DIR/modules/appearance.sh"
# shellcheck source=modules/hardware.sh
source "$SCRIPT_DIR/modules/hardware.sh"
# shellcheck source=modules/netwatch.sh
source "$SCRIPT_DIR/modules/netwatch.sh"

collect_configuration() {
  section "Telepítési beállítások"

  ASK_APT_UPDATE="$(ask_yes_no "Frissítsük az APT csomaglistát?" "y")"
  ASK_APT_UPGRADE="$(ask_yes_no "Frissítsük a már telepített csomagokat is?" "n")"
  ENABLE_WAYLAND="$(ask_yes_no "Telepítsük/biztosítsuk a labwc Wayland környezetet?" "y")"
  ENABLE_CHROMIUM="$(ask_yes_no "Telepítsük/biztosítsuk a Chromium böngészőt?" "y")"
  ENABLE_GREETD="$(ask_yes_no "Használjunk greetd kioszk-autologint a jelenlegi felhasználóval?" "n")"
  if is_yes "$ENABLE_GREETD" && ! is_yes "$ENABLE_WAYLAND"; then
    warn "A greetd kioszk-munkamenet labwc-t igényel; a Wayland modul automatikusan bekapcsolva."
    ENABLE_WAYLAND="y"
  fi

  ENABLE_BROWSER="$(ask_yes_no "Induljon automatikusan a Chromium kioszk módban?" "y")"
  if is_yes "$ENABLE_BROWSER"; then
    if ! is_yes "$ENABLE_CHROMIUM"; then
      warn "A kioszk-autostart Chromiumot igényel; a Chromium telepítése automatikusan bekapcsolva."
      ENABLE_CHROMIUM="y"
    fi
    WORK_URL="$(ask_value "Kezelőpanel URL" "$WORK_URL")"
    validate_http_url "$WORK_URL" || die "Érvénytelen kezelőpanel URL: $WORK_URL"

    ENABLE_INCOGNITO="$(ask_yes_no "Induljon a Chromium inkognitó módban?" "n")"
    ENABLE_NET_WAIT="$(ask_yes_no "Várjon hálózatra a Chromium indulás előtt?" "y")"
    if is_yes "$ENABLE_NET_WAIT"; then
      PING_HOST="$(ask_value "Hálózati ellenőrzés célpontja" "$(url_host "$WORK_URL")")"
      validate_host "$PING_HOST" || die "Érvénytelen hálózati célpont: $PING_HOST"
      NETWORK_WAIT_SECONDS="$(ask_positive_integer "Maximális hálózati várakozás másodpercben" "30")"
    fi

    ENABLE_IDLE="$(ask_yes_no "Kapcsoljuk be az inaktív KIOSK képernyőt?" "y")"
    if is_yes "$ENABLE_IDLE"; then
      IDLE_URL="$(ask_value "Inaktív KIOSK URL" "$IDLE_URL")"
      validate_http_url "$IDLE_URL" || die "Érvénytelen inaktív KIOSK URL: $IDLE_URL"
      IDLE_TIMEOUT="$(ask_positive_integer "Hány másodperc inaktivitás után váltson KIOSK nézetre?" "20")"
    fi
  else
    ENABLE_IDLE="n"
    ENABLE_NET_WAIT="n"
  fi

  ENABLE_CURSOR_HIDE="$(ask_yes_no "Rejtsük el automatikusan az egérkurzort induláskor?" "y")"
  ENABLE_WALLPAPER="$(ask_yes_no "Telepítsük az előre definiált Alu-Technika hátteret?" "y")"
  ENABLE_SPLASH="$(ask_yes_no "Telepítsük a saját, csomagfrissítéstől független Plymouth splash témát?" "y")"

  FORCE_RESOLUTION="$(ask_yes_no "Kényszerítsük a kijelzőt 1920x1080@60 módra?" "y")"
  if is_yes "$FORCE_RESOLUTION"; then
    DISPLAY_OUTPUT="$(ask_value "Wayland/DRM kijelző neve" "$(detect_display_output)")"
    validate_display_name "$DISPLAY_OUTPUT" || die "Érvénytelen kijelzőnév: $DISPLAY_OUTPUT"
    DISPLAY_MODE="$(ask_value "Kijelzőmód" "1920x1080@60")"
    validate_display_mode "$DISPLAY_MODE" || die "Érvénytelen kijelzőmód: $DISPLAY_MODE"
  fi

  ENABLE_ROTATION="$(ask_yes_no "Szükséges a kijelző elforgatása?" "n")"
  if is_yes "$ENABLE_ROTATION"; then
    DISPLAY_TRANSFORM="$(ask_choice "Kijelző tájolása" "normal" "90" "180" "270")"
    if ! is_yes "$FORCE_RESOLUTION"; then
      DISPLAY_OUTPUT="$(ask_value "Wayland/DRM kijelző neve" "$(detect_display_output)")"
      validate_display_name "$DISPLAY_OUTPUT" || die "Érvénytelen kijelzőnév: $DISPLAY_OUTPUT"
    fi
  fi

  ENABLE_HDMI_AUDIO="$(ask_yes_no "Tiltsuk le az analóg hangot, hogy a HDMI legyen az elsődleges?" "y")"
  ENABLE_CEC="$(ask_yes_no "Engedélyezzük a HDMI-CEC távirányító támogatást?" "n")"

  ENABLE_NETWATCH="$(ask_yes_no "Engedélyezzük az internet + Chromium renderer KIOSK watchdogot és a korlátozott persistent hibajournalt?" "y")"
  if is_yes "$ENABLE_NETWATCH"; then
    NETWATCH_REBOOT_MINUTES="$(ask_positive_integer "Hány perc teljes internetkimaradás után induljon újra (maximum 5)?" \
      "$MAX_NETWATCH_REBOOT_MINUTES" "$MAX_NETWATCH_REBOOT_MINUTES")"
  fi

  # A böngésző, a labwc kurzorkezelés, a swaybg és a wlr-randr mind Waylandot
  # igényel. Ne engedjünk olyan kombinációt, amely telepítés után biztosan hibás.
  if ! is_yes "$ENABLE_WAYLAND"; then
    if is_yes "$ENABLE_BROWSER" || \
      is_yes "$ENABLE_CURSOR_HIDE" || \
      is_yes "$ENABLE_WALLPAPER" || \
      is_yes "$FORCE_RESOLUTION" || \
      is_yes "$ENABLE_ROTATION"; then
      warn "A kiválasztott KIOSK funkciók Wayland/labwc környezetet igényelnek; a Wayland modul automatikusan bekapcsolva."
      ENABLE_WAYLAND="y"
    fi
  fi
}

collect_fleet_configuration() {
  ENABLE_INCOGNITO="y"
  ENABLE_WALLPAPER="n"
  DISPLAY_OUTPUT="$(detect_display_output)"
}

fleet_install_identity() {
  printf '%s\n' "$CURRENT_USER" "$DISPLAY_OUTPUT"
}

verify_fleet_install_state() {
  local pending="$1" browser_config="$2"
  if sudo test -f "$pending"; then
    [[ "$(sudo cat -- "$pending")" == "$(fleet_install_identity)" ]] ||
      die "A félbeszakadt flotta telepítés más felhasználóhoz vagy kijelzőhöz tartozik."
    if [[ -e "$browser_config" || -L "$browser_config" ]]; then
      if [[ ! -f "$browser_config" || -L "$browser_config" ]] ||
        ! cmp -s "$browser_config" <(printf '%s' "$(browser_environment_content)"); then
        die "A félbeszakadt telepítés böngészőbeállításai eltérnek a flotta profiltól."
      fi
    fi
  else
    [[ ! -e "$browser_config" && ! -L "$browser_config" ]] ||
      die "Már van kioszkbeállítás ezen a gépen. Használd az interaktív telepítőt."
  fi
}

verify_fleet_target() {
  local model config
  [[ -r /proc/device-tree/model ]] || die "A flotta profil Raspberry Pi 4-re telepíthető."
  model="$(tr -d '\0' </proc/device-tree/model)"
  [[ "$model" == *"Raspberry Pi 4"* && "$(dpkg --print-architecture)" == "arm64" ]] ||
    die "A flotta profilhoz 64 bites Raspberry Pi 4 szükséges."
  if [[ ! -f /etc/rpi-issue || ! -f "$BOOT_CONFIG" || ! -f "$BOOT_CMDLINE" ]] ||
    ! mountpoint -q "$(dirname "$BOOT_CONFIG")"; then
    die "A flotta profilhoz Raspberry Pi OS Desktop szükséges, csatolt bootpartícióval."
  fi
  # shellcheck disable=SC1091
  source /etc/os-release
  [[ "${VERSION_CODENAME:-}" == "trixie" ]] || die "A flotta profil Raspberry Pi OS Trixie rendszerhez készült."
  verify_fleet_install_state "$KIOSK_STATE_DIR/fleet-install-pending" "$KIOSK_ETC_DIR/browser.env"
  [[ "$(systemctl get-default)" == "graphical.target" ]] &&
    systemctl is-enabled --quiet lightdm.service &&
    [[ -f /usr/share/wayland-sessions/rpd-labwc.desktop ]] ||
    die "Állítsd be a Raspberry Pi Desktop labwc/Wayland munkamenetét."
  config="$(sudo /usr/sbin/lightdm --show-config 2>&1)" || die "A LightDM konfiguráció nem olvasható."
  awk -v user="$CURRENT_USER" '
    $NF == "autologin-user=" user { autologin = 1 }
    $NF == "autologin-session=rpd-labwc" { wayland = 1 }
    END { exit !(autologin && wayland) }
  ' <<<"$config" ||
    die "A Raspberry Pi Desktop automatikus bejelentkezését állítsd be a jelenlegi felhasználóhoz."
}

show_plan() {
  section "Összegzés"
  print_choice "APT csomaglista frissítés" "$ASK_APT_UPDATE"
  print_choice "Telepített csomagok frissítése" "$ASK_APT_UPGRADE"
  print_choice "labwc / Wayland" "$ENABLE_WAYLAND"
  print_choice "Chromium" "$ENABLE_CHROMIUM"
  print_choice "greetd autologin" "$ENABLE_GREETD"
  print_choice "Chromium kioszk autostart" "$ENABLE_BROWSER"
  if is_yes "$ENABLE_BROWSER"; then
    info "Kezelőpanel: $WORK_URL"
    print_choice "Inaktív KIOSK nézet" "$ENABLE_IDLE"
    if is_yes "$ENABLE_IDLE"; then
      info "Inaktív oldal: $IDLE_URL (${IDLE_TIMEOUT} mp)"
    fi
    print_choice "Inkognitó mód" "$ENABLE_INCOGNITO"
    if is_yes "$ENABLE_NET_WAIT"; then
      info "Hálózatra várás induláskor: legfeljebb $NETWORK_WAIT_SECONDS mp ($PING_HOST)"
    fi
  fi
  print_choice "Kurzor automatikus elrejtése" "$ENABLE_CURSOR_HIDE"
  print_choice "Alu-Technika háttér" "$ENABLE_WALLPAPER"
  print_choice "Saját Plymouth splash téma" "$ENABLE_SPLASH"
  print_choice "1080p kijelzőmód" "$FORCE_RESOLUTION"
  if is_yes "$FORCE_RESOLUTION"; then
    info "Kijelző: $DISPLAY_OUTPUT ($DISPLAY_MODE)"
  fi
  print_choice "HDMI-hang elsődlegessé tétele" "$ENABLE_HDMI_AUDIO"
  print_choice "HDMI-CEC" "$ENABLE_CEC"
  print_choice "Internet + Chromium KIOSK watchdog" "$ENABLE_NETWATCH"
}

apply_configuration() {
  acquire_sudo
  if is_yes "$1"; then
    verify_fleet_target
  fi
  apply_package_changes
  prepare_managed_directories
  if is_yes "$1"; then
    write_root_content "$KIOSK_STATE_DIR/fleet-install-pending" 0600 "$(fleet_install_identity)"
  fi

  apply_session_module
  apply_browser_module
  apply_appearance_module
  apply_hardware_module
  apply_netwatch_module
  apply_labwc_autostart

  verify_installation
  remove_state_flag "fleet-install-pending"
  rm -f -- "$HOME_DIR/rpi-kiosk-install-error.log"
}

main() {
  local fleet="n" plan_only="n" confirmation arg
  for arg in "$@"; do
    case "$arg" in
      --fleet) fleet="y" ;;
      --plan) plan_only="y" ;;
      -h|--help)
        printf 'Használat: bash kiosk_setup.sh [--fleet] [--plan]\n'
        return 0
        ;;
      *) die "Ismeretlen kapcsoló: $arg" ;;
    esac
  done
  init_runtime
  banner
  preflight
  if is_yes "$fleet"; then
    info "Flotta profil új Raspberry Pi OS Desktop géphez."
    collect_fleet_configuration
  else
    collect_configuration
  fi
  show_plan
  if is_yes "$plan_only"; then
    return 0
  fi

  confirmation="$(ask_yes_no "Alkalmazzuk ezeket a beállításokat?" "y")"
  if ! is_yes "$confirmation"; then
    info "A telepítés módosítás nélkül megszakítva."
    return 0
  fi

  apply_configuration "$fleet"

  section "Kész"
  success "A kioszk telepítése és ellenőrzése sikeresen befejeződött."
  confirmation="$(ask_yes_no "Indítsuk újra most a Raspberry Pi-t?" "y")"
  if is_yes "$confirmation"; then
    success "Újraindítás..."
    sudo systemctl reboot
  else
    warn "A grafikus és boot-beállítások érvényesítéséhez indítsd újra később a gépet."
  fi
}

main "$@"
