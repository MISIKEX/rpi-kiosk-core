#!/usr/bin/env bash
set -Eeuo pipefail

TEST_ROOT="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
readonly TEST_ROOT
cd "$TEST_ROOT"

shell_files=(
  kiosk_setup.sh
  lib/core.sh
  modules/packages.sh
  modules/session.sh
  modules/browser.sh
  modules/appearance.sh
  modules/hardware.sh
  modules/netwatch.sh
  templates/rpi-kiosk-browser
  templates/rpi-kiosk-netwatch
  templates/plymouth/rpi-kiosk-restore-splash
  templates/cec/rpi-kiosk-cec
)

for file in "${shell_files[@]}"; do
  bash -n "$file"
done

python3 - <<'PY'
from pathlib import Path
for path in Path("templates").glob("*.py"):
    compile(path.read_text(encoding="utf-8"), str(path), "exec")
PY

if python3 templates/rpi-kiosk-chromium-health.py 70000 >/dev/null 2>&1; then
  echo "HIBA: a Chromium health-check elfogadott egy érvénytelen TCP-portot." >&2
  exit 1
fi

# Chromium may list a browser error page before the kiosk tab.
python3 - <<'PY'
from contextlib import redirect_stdout
from io import BytesIO, StringIO
import json
import runpy
from unittest.mock import MagicMock, patch

check = runpy.run_path("templates/rpi-kiosk-chromium-health.py")
targets = [
    {"type": "page", "webSocketDebuggerUrl": f"ws://127.0.0.1:9222/{index}"}
    for index in range(3)
]
page_states = [
    {"href": "chrome-error://chromewebdata/", "readyState": "complete"},
    {"href": "https://kiosk.example/loading", "readyState": "loading"},
    {"href": "https://kiosk.example/ready", "readyState": "interactive"},
]
frames = [
    (1, json.dumps({"id": 1, "result": {"result": {"value": json.dumps(state)}}}).encode())
    for state in page_states
]
connection = MagicMock()
connection.recv.return_value = b"HTTP/1.1 101 Switching Protocols\r\n\r\n"
output = StringIO()
with patch("urllib.request.urlopen", return_value=BytesIO(json.dumps(targets).encode())), \
     patch("socket.create_connection", return_value=connection) as connect, \
     patch.dict(check["main"].__globals__, {"recv_frame": MagicMock(side_effect=frames)}), \
     redirect_stdout(output):
    assert check["main"]() == 0
assert connect.call_count == len(targets)
assert output.getvalue() == "https://kiosk.example/ready\n"
PY

grep -Fq 'Storage=persistent' templates/journald/90-rpi-kiosk-persistent.conf
grep -Fq 'SystemMaxUse=64M' templates/journald/90-rpi-kiosk-persistent.conf
grep -Fq -- '--remote-debugging-address=127.0.0.1' templates/rpi-kiosk-browser
grep -Fq 'force-restart' templates/rpi-kiosk-browser
grep -Fq 'renderer_healthy' templates/rpi-kiosk-netwatch
grep -Fq 'Restart=on-failure' templates/systemd/rpi-kiosk-netwatch.service
grep -Fq 'RuntimeWatchdogSec=1m' templates/systemd/90-rpi-kiosk-watchdog.conf
grep -Fq 'RebootWatchdogSec=30s' templates/systemd/90-rpi-kiosk-watchdog.conf
grep -Fq '90-rpi-kiosk-watchdog.conf' modules/hardware.sh
grep -Fxq 'wifi.powersave=2' templates/networkmanager/99-rpi-kiosk-wifi.conf
grep -Fq 'https://github.com/MISIKEX/rpi-kiosk-core.git' README.md
grep -Fq 'README.md#gyors-telepítés' kiosk-telepites.md

# A törölt előd-repositoryk neve/URL-je ne kerülhessen vissza az aktív forrásba.
obsolete_refs=(
  "MISIKEX/rpi-kiosk-idle""-netwatch"
  "https://github.com/MISIKEX/rpi-kiosk-idle"".git"
  "https://github.com/MISIKEX/rpi-kiosk"".git"
)
for obsolete_ref in "${obsolete_refs[@]}"; do
  if grep -RInF --exclude-dir=.git -- "$obsolete_ref" .; then
    echo "HIBA: törölt KIOSK repositoryra mutató hivatkozás maradt: $obsolete_ref" >&2
    exit 1
  fi
done
[[ ! -e .gitmodules ]] || {
  echo "HIBA: a KIOSK core nem használhat Git submodule-t külső KIOSK forrásként." >&2
  exit 1
}

# shellcheck source=lib/core.sh
source "$TEST_ROOT/lib/core.sh"
# shellcheck source=modules/packages.sh
source "$TEST_ROOT/modules/packages.sh"
# shellcheck source=modules/hardware.sh
source "$TEST_ROOT/modules/hardware.sh"
# shellcheck source=modules/appearance.sh
source "$TEST_ROOT/modules/appearance.sh"
# shellcheck source=modules/browser.sh
source "$TEST_ROOT/modules/browser.sh"
# shellcheck source=modules/session.sh
source "$TEST_ROOT/modules/session.sh"

RUN_TMP="$(mktemp -d)"
HOME_DIR="$RUN_TMP/home"
RUN_LOG="$RUN_TMP/run.log"
mkdir -p "$HOME_DIR"
cleanup_test() {
  if [[ -n "${RPI_KIOSK_CONFIG_FILE:-}" ]]; then
    bash "$TEST_ROOT/templates/rpi-kiosk-browser" stop >/dev/null 2>&1 || true
  fi
  rm -rf -- "$RUN_TMP"
}
trap cleanup_test EXIT

assert_equals() {
  local expected="$1"
  local actual="$2"
  local message="$3"
  if [[ "$expected" != "$actual" ]]; then
    printf 'HIBA: %s\nVárt: %s\nKapott: %s\n' "$message" "$expected" "$actual" >&2
    exit 1
  fi
}

assert_count() {
  local expected="$1"
  local pattern="$2"
  local file="$3"
  local actual
  actual="$(grep -Fc "$pattern" "$file" || true)"
  assert_equals "$expected" "$actual" "$pattern előfordulása"
}

splash_fixture="$RUN_TMP/splash"
mkdir -p "$splash_fixture"/{state,theme,sbin}
for file in rpi-kiosk.plymouth rpi-kiosk.script splash.png; do
  printf 'fixture\n' >"$splash_fixture/theme/$file"
done
sed -e "s|/var/lib/rpi-kiosk|$splash_fixture/state|" \
    -e "s|/usr/share/plymouth/themes/rpi-kiosk|$splash_fixture/theme|" \
    -e "s|/usr/sbin/|$splash_fixture/sbin/|g" \
    templates/plymouth/rpi-kiosk-restore-splash >"$splash_fixture/restore"
cat >"$splash_fixture/sbin/plymouth-set-default-theme" <<'EOF'
#!/bin/sh
fixture="$(dirname "$0")/.."
if [ "$#" -eq 0 ]; then
  cat "$fixture/theme-name"
else
  printf '%s\n' "$1" >"$fixture/theme-name"
fi
EOF
cat >"$splash_fixture/sbin/update-initramfs" <<'EOF'
#!/bin/sh
fixture="$(dirname "$0")/.."
test "$*" = '-u -k all' || exit 2
test "$(cat "$fixture/theme-name")" = rpi-kiosk || exit 2
test ! -f "$fixture/fail-build" || exit 1
printf 'rebuilt\n' >>"$fixture/builds"
EOF
chmod +x "$splash_fixture/restore" "$splash_fixture/sbin/"*
hook="$(sed -n "s|^post-invoke=||p" templates/plymouth/99-rpi-kiosk-splash)"
hook="${hook//\/usr\/local\/bin\/rpi-kiosk-restore-splash/$splash_fixture\/restore}"
printf 'pix\n' >"$splash_fixture/theme-name"
sh -c "$hook"
assert_equals pix "$(<"$splash_fixture/theme-name")" "Kikapcsolt splash téma"
touch "$splash_fixture/state/splash-managed"
DPKG_ROOT="$splash_fixture" sh -c "$hook"
DPKG_HOOK_ACTION=unpack sh -c "$hook"
assert_equals pix "$(<"$splash_fixture/theme-name")" "A másik gyökér és az unpack kihagyása"
DPKG_HOOK_ACTION=configure sh -c "$hook"
assert_equals rpi-kiosk "$(<"$splash_fixture/theme-name")" "A csomagfrissítés felülírásának javítása"
sh -c "$hook"
assert_count 1 rebuilt "$splash_fixture/builds"
printf 'pix\n' >"$splash_fixture/theme-name"
touch "$splash_fixture/fail-build"
if sh -c "$hook"; then
  echo "HIBA: a splash-védelem sikeresnek jelezte a hibás initramfs-építést." >&2
  exit 1
fi
test -f "$splash_fixture/state/splash-rebuild-pending"
rm -- "$splash_fixture/fail-build"
sh -c "$hook"
assert_count 2 rebuilt "$splash_fixture/builds"
test ! -e "$splash_fixture/state/splash-rebuild-pending"

validate_http_url "http://192.168.1.20:18006"
validate_http_url "https://kiosk.example.local/path?a=1"
assert_equals "192.168.1.20" "$(url_host "http://192.168.1.20:18006/app")" "URL host kinyerése"
if validate_http_url "javascript:alert(1)"; then
  echo "HIBA: veszélyes URL átment a validáción." >&2
  exit 1
fi

# A renderer-watchdog Python függősége akkor is kerüljön a csomaglistába,
# ha a kurzorelrejtés ki van kapcsolva.
package_available() { return 0; }
ENABLE_WAYLAND="n"
ENABLE_CHROMIUM="n"
ENABLE_BROWSER="y"
ENABLE_IDLE="n"
ENABLE_WALLPAPER="n"
ENABLE_CURSOR_HIDE="n"
ENABLE_SPLASH="n"
ENABLE_CEC="n"
ENABLE_NETWATCH="y"
ENABLE_NET_WAIT="n"
ENABLE_GREETD="n"
build_package_list
package_list="$(printf '%s\n' "${INSTALL_PACKAGES[@]}")"
grep -Fxq 'python3' <<<"$package_list"
grep -Fxq 'chromium' <<<"$package_list"
grep -Fxq 'curl' <<<"$package_list"
grep -Fxq 'gir1.2-gtklayershell-0.1' <<<"$package_list"
assert_count 1 'systemctl --user start rpi-kiosk-offline.service &' <(build_labwc_autostart_content)
ENABLE_NETWATCH="n"
assert_count 0 'rpi-kiosk-offline.service' <(build_labwc_autostart_content)
ENABLE_NETWATCH="y"

managed_file="$RUN_TMP/autostart"
cat >"$managed_file" <<'EOF'
eredeti sor
#KIOSKPARANCS_BEGIN
régi kioszk sor
#KIOSKPARANCS_END
EOF

update_managed_block "$managed_file" "első új sor" n 0644
update_managed_block "$managed_file" "második új sor" n 0644
assert_count 1 "$MANAGED_BEGIN" "$managed_file"
assert_count 1 "$MANAGED_END" "$managed_file"
assert_count 0 "$LEGACY_BEGIN" "$managed_file"
assert_count 0 "első új sor" "$managed_file"
assert_count 1 "második új sor" "$managed_file"
assert_count 1 "eredeti sor" "$managed_file"
ensure_autostart_shebang "$managed_file"
assert_equals "#!/bin/sh" "$(head -n 1 "$managed_file")" "labwc autostart shebang"
[[ -x "$managed_file" ]] || {
  echo "HIBA: a labwc autostart tesztfájl nem végrehajtható." >&2
  exit 1
}
printf '%s\n' "$MANAGED_BEGIN" "érintetlen beállítás" >"$managed_file"
cp "$managed_file" "$RUN_TMP/unclosed-block"
if (update_managed_block "$managed_file" "új tartalom" n 0644) >/dev/null 2>&1; then
  echo "HIBA: a telepítő elfogadott egy lezáratlan kezelt blokkot." >&2
  exit 1
fi
cmp "$RUN_TMP/unclosed-block" "$managed_file"

malformed_autostart="$HOME_DIR/.config/labwc/autostart"
mkdir -p "$(dirname "$malformed_autostart")"
cp "$managed_file" "$malformed_autostart"
if (apply_labwc_autostart) >/dev/null 2>&1; then
  echo "HIBA: a telepítő elfogadott egy lezáratlan labwc autostart blokkot." >&2
  exit 1
fi
cmp "$managed_file" "$malformed_autostart"

printf '#!/bin/sh\nswayidle timeout 600 "wlopm --off HDMI-A-1" &\n' >"$malformed_autostart"
(
  ENABLE_BROWSER="n"
  apply_labwc_autostart
) >/dev/null
assert_count 1 'swayidle timeout 600 "wlopm --off HDMI-A-1"' "$malformed_autostart"

bad_cmdline="$RUN_TMP/bad-cmdline.txt"
printf '\nroot=PARTUUID=example rootwait rw\n' >"$bad_cmdline"
cp "$bad_cmdline" "$RUN_TMP/bad-cmdline-original"
if (
  BOOT_CMDLINE="$bad_cmdline"
  sudo() {
    [[ "$1" == "cat" || "$1" == "tee" ]] || return 1
    [[ "$2" == "$bad_cmdline" ]] || return 1
    "$@"
  }
  apply_cmdline_settings
) >/dev/null 2>&1; then
  echo "HIBA: a telepítő elfogadott egy hibás cmdline.txt fájlt." >&2
  exit 1
fi
cmp "$bad_cmdline" "$RUN_TMP/bad-cmdline-original"

sed -n -e '/^fleet_install_identity() {$/,/^}$/p' \
       -e '/^verify_fleet_install_state() {$/,/^}$/p' \
       "$TEST_ROOT/kiosk_setup.sh" >"$RUN_TMP/fleet-state-functions"
(
  # shellcheck disable=SC1091
  source "$RUN_TMP/fleet-state-functions"
  # Called by the sourced verify_fleet_install_state.
  # shellcheck disable=SC2329
  sudo() { "$@"; }
  CURRENT_USER="fixture-user"
  DISPLAY_OUTPUT="HDMI-A-1"
  pending="$RUN_TMP/fleet-pending"
  browser_config="$RUN_TMP/fleet-browser.env"
  verify_fleet_install_state "$pending" "$browser_config"
  printf '%s' "$(browser_environment_content)" >"$browser_config"
  if (verify_fleet_install_state "$pending" "$browser_config") 2>/dev/null; then
    echo "HIBA: a flotta profil elfogadott egy meglévő kioszkbeállítást." >&2
    exit 1
  fi
  fleet_install_identity >"$pending"
  verify_fleet_install_state "$pending" "$browser_config"
  printf '\nWORK_URL=https://custom.example\n' >>"$browser_config"
  if (verify_fleet_install_state "$pending" "$browser_config") 2>/dev/null; then
    echo "HIBA: a megismételt flotta telepítés elfogadott egy eltérő böngészőbeállítást." >&2
    exit 1
  fi
)

# Fake sudo and systemctl stay inside this fixture.
# shellcheck disable=SC2329,SC2032
(
  has_state_flag() { [[ "$1" == "greetd-managed" ]]; }
  sudo() {
    case "$*" in
      'systemctl disable greetd.service') return 0 ;;
      'systemctl enable lightdm.service') return 23 ;;
      'systemctl enable greetd.service') : >"$RUN_TMP/greetd-restored" ;;
      *) return 1 ;;
    esac
  }
  systemctl() { [[ "$*" == "cat lightdm.service" ]]; }
  remove_root_file() { : >"$RUN_TMP/greetd-state-removed"; }
  remove_state_flag() { : >"$RUN_TMP/greetd-state-removed"; }
  if disable_managed_greetd_session >/dev/null 2>&1; then
    echo "HIBA: a telepítő sikeresnek jelezte a sikertelen LightDM-visszaállítást." >&2
    exit 1
  fi
  test -f "$RUN_TMP/greetd-restored"
  test ! -e "$RUN_TMP/greetd-state-removed"
)

if (ask_yes_no "Alkalmazzuk?" y </dev/null) >/dev/null 2>&1; then
  echo "HIBA: a telepítő a válasz hiányát jóváhagyásként értelmezte." >&2
  exit 1
fi
assert_equals y "$(ask_yes_no "Alkalmazzuk?" y <<< '')" "Enter választja az alapértéket"

mkdir -p "$HOME_DIR/.config/labwc"
rc_xml="$HOME_DIR/.config/labwc/rc.xml"
cat >"$rc_xml" <<'EOF'
<labwc_config><keyboard>
  <keybind key="W-h"><action name="Close"/></keybind>
  <keybind key="W-x"><action name="HideCursor"/></keybind>
  <keybind key="W-h"><action name="HideCursor"/></keybind>
</keyboard></labwc_config>
EOF
update_labwc_cursor_binding disable
assert_count 1 '<keybind key="W-h"><action name="Close"/></keybind>' "$rc_xml"
assert_count 1 '<keybind key="W-x"><action name="HideCursor"/></keybind>' "$rc_xml"
assert_count 0 '<keybind key="W-h"><action name="HideCursor"/></keybind>' "$rc_xml"
update_labwc_cursor_binding enable
cp "$rc_xml" "$RUN_TMP/cursor-first"
update_labwc_cursor_binding enable
cmp "$rc_xml" "$RUN_TMP/cursor-first"

line="root=/dev/mmcblk0p2 quiet video=HDMI-A-1:1280x720@60 splash"
line="$(cmdline_without_key "$line" video)"
assert_equals "root=/dev/mmcblk0p2 quiet splash" "$line" "video kulcs eltávolítása"
line="$(cmdline_without_exact_token "$line" splash)"
assert_equals "root=/dev/mmcblk0p2 quiet" "$line" "pontos token eltávolítása"
line="$(cmdline_append_token "$line" "video=HDMI-A-1:1920x1080@60")"
assert_equals \
  "root=/dev/mmcblk0p2 quiet video=HDMI-A-1:1920x1080@60" \
  "$line" \
  "token hozzáadása"
line="$(cmdline_append_token "$line" "consoleblank=600")"
line="$(cmdline_without_key "$line" consoleblank)"
line="$(cmdline_append_token "$line" "consoleblank=0")"
assert_equals \
  "root=/dev/mmcblk0p2 quiet video=HDMI-A-1:1920x1080@60 consoleblank=0" \
  "$line" \
  "konzolblankolás felülírása"
legacy_console_line="root=/dev/mmcblk0p2 console=tty3 quiet"
legacy_console_line="$(cmdline_without_exact_token "$legacy_console_line" "console=tty3")"
legacy_console_line="$(cmdline_append_token "$legacy_console_line" "console=tty1")"
assert_equals \
  "root=/dev/mmcblk0p2 quiet console=tty1" \
  "$legacy_console_line" \
  "régi tty3 konzol migrációja"

imager_line="root=/dev/mmcblk0p2 quiet ds=nocloud;i=rpi-imager-123456 console=tty1"
imager_line="$(cmdline_without_prefix "$imager_line" "ds=nocloud;i=rpi-imager-")"
assert_equals \
  "root=/dev/mmcblk0p2 quiet console=tty1" \
  "$imager_line" \
  "Raspberry Pi Imager NoCloud bootmaradvány eltávolítása"

# A Chromium-vezérlő integrációs tesztje egy izolált, alvó próbafolyamattal.
# A Raspberry Pi Chromium a saját argv-ját egyetlen folyamattitulussá alakíthatja.
sed -n '/^kiosk_arguments_match() {$/,/^}$/p' "$TEST_ROOT/templates/rpi-kiosk-browser" >"$RUN_TMP/browser-argument-check"
# shellcheck disable=SC1091
source "$RUN_TMP/browser-argument-check"
printf '/usr/lib/chromium/chromium --kiosk --user-data-dir=/profiles/idle --incognito\0' >"$RUN_TMP/cmdline"
kiosk_arguments_match "$RUN_TMP/cmdline" /profiles/idle /usr/lib/chromium/chromium
kiosk_arguments_match "$RUN_TMP/cmdline" /profiles/idle "/usr/lib/chromium/chromium (deleted)"
if kiosk_arguments_match "$RUN_TMP/cmdline" /profiles/id /usr/lib/chromium/chromium; then
  echo "HIBA: a böngészővezérlő összekeverte a hasonló nevű profilokat." >&2
  exit 1
fi

fake_chromium="$RUN_TMP/fake-chromium"
cat >"$fake_chromium" <<'EOF'
#!/usr/bin/env bash
if [[ "${KIOSK_TEST_IDLE_CRASH:-}" == "yes" && "${*: -1}" == */idle ]]; then
  sleep 0.3
  exit 1
fi
trap 'exit 0' TERM INT
while true; do sleep 1; done
EOF
chmod +x "$fake_chromium"

if ! command -v flock >/dev/null 2>&1 || ! command -v setsid >/dev/null 2>&1; then
  mkdir -p "$RUN_TMP/test-bin"
fi
if ! command -v flock >/dev/null 2>&1; then
  cat >"$RUN_TMP/test-bin/flock" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$RUN_TMP/test-bin/flock"
fi
if ! command -v setsid >/dev/null 2>&1; then
  cat >"$RUN_TMP/test-bin/setsid" <<'EOF'
#!/usr/bin/env bash
exec "$@"
EOF
  chmod +x "$RUN_TMP/test-bin/setsid"
fi
if [[ -d "$RUN_TMP/test-bin" ]]; then
  PATH="$RUN_TMP/test-bin:$PATH"
  export PATH
fi

RPI_KIOSK_CONFIG_FILE="$RUN_TMP/browser.env"
XDG_RUNTIME_DIR="$RUN_TMP/runtime"
XDG_STATE_HOME="$RUN_TMP/state"
export RPI_KIOSK_CONFIG_FILE XDG_RUNTIME_DIR XDG_STATE_HOME
cat >"$RPI_KIOSK_CONFIG_FILE" <<EOF
WORK_URL=http://127.0.0.1/work
IDLE_URL=http://127.0.0.1/idle
IDLE_ENABLED=y
INCOGNITO_MODE=n
WAIT_FOR_NETWORK=n
PING_HOST=127.0.0.1
NETWORK_WAIT_SECONDS=2
WORK_DEBUG_PORT=9222
IDLE_DEBUG_PORT=9223
CHROMIUM_BIN=$fake_chromium
EOF

bash "$TEST_ROOT/templates/rpi-kiosk-browser" work
work_pid="$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-work.pid")"
kill -0 "$work_pid"
grep -zFxq -- '--remote-debugging-address=127.0.0.1' "/proc/$work_pid/cmdline"
grep -zFxq -- '--remote-debugging-port=9222' "/proc/$work_pid/cmdline"

work_state="$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-state")"
if KIOSK_TEST_IDLE_CRASH=yes bash "$TEST_ROOT/templates/rpi-kiosk-browser" idle >/dev/null 2>&1; then
  echo "HIBA: a leállt idle Chromium sikeresnek jelzett váltást." >&2
  exit 1
fi
kill -0 "$work_pid"
assert_equals "$work_state" "$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-state")" "Az előző nézet megmarad sikertelen induláskor"

bash "$TEST_ROOT/templates/rpi-kiosk-browser" idle
idle_pid="$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-idle.pid")"
kill -0 "$idle_pid"
grep -zFxq -- '--remote-debugging-port=9223' "/proc/$idle_pid/cmdline"
if kill -0 "$work_pid" 2>/dev/null; then
  echo "HIBA: a work Chromium-folyamat nem állt le idle váltáskor." >&2
  exit 1
fi

bash "$TEST_ROOT/templates/rpi-kiosk-browser" work
second_work_pid="$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-work.pid")"
kill -0 "$second_work_pid"
if kill -0 "$idle_pid" 2>/dev/null; then
  echo "HIBA: az idle Chromium-folyamat nem állt le work váltáskor." >&2
  exit 1
fi

bash "$TEST_ROOT/templates/rpi-kiosk-browser" force-restart
restarted_work_pid="$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-work.pid")"
kill -0 "$restarted_work_pid"
if [[ "$restarted_work_pid" == "$second_work_pid" ]]; then
  echo "HIBA: a force-restart nem indított új Chromium-folyamatot." >&2
  exit 1
fi
if kill -0 "$second_work_pid" 2>/dev/null; then
  echo "HIBA: a régi Chromium-folyamat force-restart után is fut." >&2
  exit 1
fi

bash "$TEST_ROOT/templates/rpi-kiosk-browser" stop
if kill -0 "$restarted_work_pid" 2>/dev/null; then
  echo "HIBA: a work Chromium-folyamat stop után is fut." >&2
  exit 1
fi

mkdir -p "$RUN_TMP/no-network"
cat >"$RUN_TMP/no-network/ping" <<'EOF'
#!/bin/sh
printf 'ping\n' >>"$KIOSK_TEST_PING_LOG"
sleep 30
exit 1
EOF
chmod +x "$RUN_TMP/no-network/ping"
export KIOSK_TEST_PING_LOG="$RUN_TMP/network-probes"
sed -i 's/^WAIT_FOR_NETWORK=n$/WAIT_FOR_NETWORK=y/' "$RPI_KIOSK_CONFIG_FILE"
PATH="$RUN_TMP/no-network:$PATH" timeout -k 2s 6s bash "$TEST_ROOT/templates/rpi-kiosk-browser" work 2>"$RUN_TMP/network-wait.log"
assert_count 1 'nincs hálózat 2 másodperc után' "$RUN_TMP/network-wait.log"
PATH="$RUN_TMP/no-network:$PATH" bash "$TEST_ROOT/templates/rpi-kiosk-browser" idle
previous_idle_pid="$(<"$XDG_RUNTIME_DIR/rpi-kiosk/browser-idle.pid")"
sed -i 's/^IDLE_ENABLED=y$/IDLE_ENABLED=n/' "$RPI_KIOSK_CONFIG_FILE"
PATH="$RUN_TMP/no-network:$PATH" bash "$TEST_ROOT/templates/rpi-kiosk-browser" force-restart
grep -q '^work:' "$XDG_RUNTIME_DIR/rpi-kiosk/browser-state"
if kill -0 "$previous_idle_pid" 2>/dev/null; then
  echo "HIBA: a letiltott idle Chromium a helyreállítás után is fut." >&2
  exit 1
fi
assert_count 1 'ping' "$KIOSK_TEST_PING_LOG"
bash "$TEST_ROOT/templates/rpi-kiosk-browser" stop
sed -i -e 's/^IDLE_ENABLED=n$/IDLE_ENABLED=y/' \
       -e 's/^WAIT_FOR_NETWORK=y$/WAIT_FOR_NETWORK=n/' "$RPI_KIOSK_CONFIG_FILE"

cp "$RPI_KIOSK_CONFIG_FILE" "$RUN_TMP/browser-good.env"
sed -i 's/WORK_DEBUG_PORT=9222/WORK_DEBUG_PORT=70000/' "$RPI_KIOSK_CONFIG_FILE"
if bash "$TEST_ROOT/templates/rpi-kiosk-browser" work >/dev/null 2>&1; then
  echo "HIBA: a böngészővezérlő elfogadott egy 65535 feletti debug portot." >&2
  exit 1
fi
cp "$RUN_TMP/browser-good.env" "$RPI_KIOSK_CONFIG_FILE"
sed -i 's/IDLE_DEBUG_PORT=9223/IDLE_DEBUG_PORT=9222/' "$RPI_KIOSK_CONFIG_FILE"
if bash "$TEST_ROOT/templates/rpi-kiosk-browser" work >/dev/null 2>&1; then
  echo "HIBA: a böngészővezérlő elfogadott két azonos debug portot." >&2
  exit 1
fi
cp "$RUN_TMP/browser-good.env" "$RPI_KIOSK_CONFIG_FILE"

netwatch_config="$RUN_TMP/netwatch.env"
cat >"$netwatch_config" <<EOF
CHECK_INTERVAL_SECONDS=30
REBOOT_AFTER_MINUTES=20
PING_TARGETS='1.1.1.1 8.8.8.8'
HTTP_CHECK_URL=https://connectivitycheck.gstatic.com/generate_204
BROWSER_USER=$(id -un)
BROWSER_WATCHDOG_ENABLED=n
BROWSER_FAIL_CHECKS=3
BROWSER_RESTART_FAILURE_LIMIT=3
BROWSER_RESTART_SETTLE_SECONDS=12
WORK_URL=http://127.0.0.1/work
IDLE_URL=http://127.0.0.1/idle
WORK_DEBUG_PORT=9222
IDLE_DEBUG_PORT=9222
EOF
if RPI_KIOSK_NETWATCH_CONFIG_FILE="$netwatch_config" \
  bash "$TEST_ROOT/templates/rpi-kiosk-netwatch" >/dev/null 2>&1; then
  echo "HIBA: a watchdog elfogadott két azonos debug portot." >&2
  exit 1
fi

# Simulált monoton óra és helyettesített systemctl, valódi reboot nélkül.
net_test="$RUN_TMP/netwatch-fixture"
mkdir -p "$net_test"
sed -e "s|/proc/uptime|$net_test/uptime|" \
    -e "s|/usr/bin/systemctl|$net_test/systemctl|" \
    "$TEST_ROOT/templates/rpi-kiosk-netwatch" >"$net_test/watch"
cat >"$net_test/ping" <<'EOF'
#!/bin/bash
read -r now _ <"$NET_TEST/uptime"
[[ "$now" -ge "$NET_UP_FROM" && "$now" -lt "$NET_UP_UNTIL" ]]
EOF
cat >"$net_test/curl" <<'EOF'
#!/bin/sh
exit 1
EOF
cat >"$net_test/sleep" <<'EOF'
#!/bin/bash
read -r now _ <"$NET_TEST/uptime"
if ((now > 500)); then
  kill -TERM "$PPID"
  exit 1
fi
printf '%s 0\n' "$((now + $1))" >"$NET_TEST/uptime"
EOF
cat >"$net_test/logger" <<'EOF'
#!/bin/bash
printf '%s\n' "${*: -1}" >>"$NET_TEST/log"
if [[ -f "${RUNTIME_DIRECTORY:-}/network-ready" ]]; then
  printf 'network-ready\n' >>"$NET_TEST/log"
fi
EOF
cat >"$net_test/systemctl" <<'EOF'
#!/bin/bash
read -r now _ <"$NET_TEST/uptime"
printf '%s %s\n' "$now" "$*" >>"$NET_TEST/reboots"
EOF
chmod +x "$net_test/"{ping,curl,sleep,logger,systemctl}
sed -i 's/^IDLE_DEBUG_PORT=9222/IDLE_DEBUG_PORT=9223/' "$netwatch_config"
printf '0 0\n' >"$net_test/uptime"
PATH="$net_test:$PATH" NET_TEST="$net_test" NET_UP_FROM=0 NET_UP_UNTIL=0 \
  RPI_KIOSK_NETWATCH_CONFIG_FILE="$netwatch_config" timeout 10s bash "$net_test/watch"
assert_equals '300 --force reboot' "$(<"$net_test/reboots")" "Régi 20 perces beállítás ötpereces felső határa"

sed -i 's/^REBOOT_AFTER_MINUTES=20/REBOOT_AFTER_MINUTES=1/' "$netwatch_config"
printf '0 0\n' >"$net_test/uptime"
: >"$net_test/reboots"
: >"$net_test/log"
mkdir "$net_test/state"
PATH="$net_test:$PATH" NET_TEST="$net_test" NET_UP_FROM=30 NET_UP_UNTIL=60 \
  RUNTIME_DIRECTORY="$net_test/state" \
  RPI_KIOSK_NETWATCH_CONFIG_FILE="$netwatch_config" timeout 10s bash "$net_test/watch"
assert_count 1 "Az internetkapcsolat helyreállt." "$net_test/log"
assert_count 1 "network-ready" "$net_test/log"
test ! -e "$net_test/state/network-ready"
assert_equals '120 --force reboot' "$(<"$net_test/reboots")" "A rövid helyreállás lenullázza a visszaszámlálást"

sed -i 's/^BROWSER_WATCHDOG_ENABLED=n/BROWSER_WATCHDOG_ENABLED=y/' "$netwatch_config"
mkfifo "$net_test/renderer-block"
# NET_TEST is resolved by the generated fixture, not by sed.
# shellcheck disable=SC2016
sed '/^watch_browser() {$/a\  : >"$NET_TEST/renderer-entered"\n  read -r _ <"$NET_TEST/renderer-block"' \
  "$net_test/watch" >"$net_test/blocked-watch"
printf '0 0\n' >"$net_test/uptime"
: >"$net_test/reboots"
PATH="$net_test:$PATH" NET_TEST="$net_test" NET_UP_FROM=0 NET_UP_UNTIL=0 \
  RPI_KIOSK_NETWATCH_CONFIG_FILE="$netwatch_config" timeout 10s bash "$net_test/blocked-watch"
test -f "$net_test/renderer-entered"
assert_equals '60 --force reboot' "$(<"$net_test/reboots")" "A beragadt renderer nem késlelteti a hálózati watchdogot"

# A weboldal ellenőrzését elkülönítve futtatjuk a helyi overlay két állapotjelzőjéhez.
sed '/^browser_pid=""$/,$d' "$TEST_ROOT/templates/rpi-kiosk-netwatch" >"$net_test/browser-watch-functions"
# The overrides below are called by the sourced watch_browser.
# shellcheck disable=SC2329
(
  export RPI_KIOSK_NETWATCH_CONFIG_FILE="$netwatch_config" RUNTIME_DIRECTORY="$net_test/state"
  # shellcheck disable=SC1091
  source "$net_test/browser-watch-functions"
  step=0
  fixture_mode=work
  graphical_session_ready() { return 0; }
  current_mode() { printf '%s\n' "$fixture_mode"; }
  renderer_healthy() {
    if ((step == 8)); then
      printf '%s\n' "$1" >>"$RUNTIME_DIRECTORY/mode-probes"
      fixture_mode=idle
    fi
    ((step == 1))
  }
  site_available() { ((step < 2 || step >= 7)); }
  restart_browser() {
    printf 'restart\n' >>"$RUNTIME_DIRECTORY/browser-restarted"
    ((step == 7))
  }
  log_message() { :; }
  sleep() {
    case "$step" in
      0|[2-6])
        test ! -e "$RUNTIME_DIRECTORY/site-ready"
        test ! -e "$RUNTIME_DIRECTORY/browser-restarted"
        ;;
      1|[7-9]) test -f "$RUNTIME_DIRECTORY/site-ready" ;;
      10) test ! -e "$RUNTIME_DIRECTORY/site-ready" ;;
    esac
    if ((step == 7)); then
      assert_count 1 'restart' "$RUNTIME_DIRECTORY/browser-restarted"
    elif ((step == 8)); then
      assert_equals $'work\nidle' "$(<"$RUNTIME_DIRECTORY/mode-probes")" "Nézetváltáskor az új renderert vizsgálja"
    elif ((step == 10)); then
      assert_count 2 'restart' "$RUNTIME_DIRECTORY/browser-restarted"
      exit 0
    fi
    step=$((step + 1))
  }
  watch_browser
)

if { run_step "szándékosan hibás tesztlépés" bash -c 'exit 23'; } 2>/dev/null; then
  echo "HIBA: run_step elnyelte a hibás kilépési kódot." >&2
  exit 1
fi

printf 'Minden telepítőteszt sikeres.\n'
