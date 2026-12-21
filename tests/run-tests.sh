#!/usr/bin/env bash
# ==============================================================================
# Exercises a built add-on image with mocked /data/options.json files.
#
#   tests/run-tests.sh <image>
#
# For every fixture in tests/fixtures it renders the config inside the image,
# checks that every option decodes back unchanged (tests/check_toml.py), that
# `telegraf config check` accepts it, and that rendering twice gives the same
# bytes. It then runs `telegraf --test` once to separate config-parse failures
# (fatal) from runtime collection errors (expected without the hardware), and
# boots the real s6 init twice in one container to prove restarts do not grow
# the config. Set DOCKER="sudo -n docker" if docker needs sudo.
# ==============================================================================
set -euo pipefail

readonly IMAGE="${1:?usage: $0 <image>}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
readonly HERE
read -r -a DOCKER <<<"${DOCKER:-docker}"
WORK="$(mktemp -d)"
readonly WORK
trap 'rm -rf "${WORK}"' EXIT
failures=0

pass() { printf 'PASS  %s\n' "$*"; }
fail() { printf 'FAIL  %s\n' "$*"; failures=$((failures + 1)); }
# check <description> <command...>: PASS/FAIL on the command's status.
check() {
  local description="$1"
  shift
  if "$@"; then pass "${description}"; else fail "${description}"; fi
}

# Runs a shell snippet in the image with the fixture mounted as the options.
in_image() {
  local fixture="$1"
  shift
  "${DOCKER[@]}" run --rm \
    -e TEST_LABEL='server "one"' \
    -v "${fixture}:/data/options.json:ro" \
    -v "${HERE}/share:/share:ro" --workdir /share \
    --entrypoint /bin/bash "${IMAGE}" -c "$@"
}

for fixture in "${HERE}"/fixtures/*.json; do
  name="$(basename "${fixture}" .json)"
  out="${WORK}/${name}"
  mkdir -p "${out}"

  # <fixture>.error holds the message rendering must fail with.
  if [[ -f "${fixture%.json}.error" ]]; then
    expected="$(<"${fixture%.json}.error")"
    if in_image "${fixture}" render-telegraf-config >"${out}/log" 2>&1; then
      fail "${name}: rendering should fail with: ${expected}"
    elif grep -qF -- "${expected}" "${out}/log"; then
      pass "${name}: refused with: ${expected}"
    else
      fail "${name}: failed for the wrong reason"; cat "${out}/log"
    fi
    continue
  fi

  # Render twice in one container; print both files separated by a marker.
  if ! in_image "${fixture}" '
      set -e
      render-telegraf-config 2>/dev/null
      cat /etc/telegraf/telegraf.conf
      echo "@@SECOND@@"
      render-telegraf-config 2>/dev/null
      cat /etc/telegraf/telegraf.conf
      echo "@@MODE@@"
      stat -c %a /etc/telegraf/telegraf.conf' >"${out}/both" 2>"${out}/err"; then
    fail "${name}: render or telegraf config check failed"
    cat "${out}/err"
    continue
  fi
  sed '/^@@SECOND@@$/,$d' "${out}/both" >"${out}/telegraf.conf"
  sed '1,/^@@SECOND@@$/d; /^@@MODE@@$/,$d' "${out}/both" >"${out}/second.conf"
  mode="$(sed '1,/^@@MODE@@$/d' "${out}/both")"
  pass "${name}: rendered $(wc -l <"${out}/telegraf.conf") lines, telegraf config check OK"

  if cmp -s "${out}/telegraf.conf" "${out}/second.conf"; then
    pass "${name}: second render is byte-identical"
  else
    fail "${name}: second render differs"
  fi
  check "${name}: config file mode is 600 (got ${mode})" test "${mode}" = 600

  if python3 "${HERE}/check_toml.py" "${fixture}" "${out}/telegraf.conf" >"${out}/rt"; then
    pass "${name}: $(tail -n1 "${out}/rt")"
  else
    fail "${name}: option round-trip"; cat "${out}/rt"
  fi

  # One gather cycle. A config problem stops Telegraf before "Starting
  # Telegraf"; plugin errors after that are runtime (no hardware/servers here).
  rc=0
  in_image "${fixture}" \
    'render-telegraf-config 2>/dev/null && timeout 60 telegraf --config /etc/telegraf/telegraf.conf --test --test-wait 0' \
    >"${out}/test.out" 2>"${out}/test.err" || rc=$?
  metrics="$(grep -c '^> ' "${out}/test.out" || true)"
  # 124/137: timeout killed a hung collection. Plugin errors exit 1 (allowed).
  if ((rc == 124 || rc == 137 || rc > 128)); then
    fail "${name}: telegraf --test hung or was killed (exit ${rc})"
    cat "${out}/test.err"
  elif ((metrics == 0)); then
    fail "${name}: telegraf --test produced no metrics"
    cat "${out}/test.err"
  elif grep -q "Starting Telegraf" "${out}/test.err"; then
    runtime="$(grep -E ' E! ' "${out}/test.err" | sed -E 's/^[^ ]+ E! //' | sort -u | tr '\n' ';' || true)"
    pass "${name}: telegraf --test loaded config, ${metrics} metrics${runtime:+; runtime errors: ${runtime}}"
  else
    fail "${name}: telegraf --test could not load the config"
    cat "${out}/test.err"
  fi
done

# Vary one IPMI field at a time so a different invalid field cannot mask a failure.
while read -r field value; do
  # shellcheck disable=SC2016 # $1 and $2 belong to bash in the container.
  if in_image "${HERE}/fixtures/ipmi_special.json" '
      jq ".ipmi_sensor.$1 = $2" /data/options.json >/tmp/options.json &&
      TELEGRAF_OPTIONS=/tmp/options.json render-telegraf-config' \
      bash "${field}" "${value}" >"${WORK}/ipmi.log" 2>&1; then
    fail "ipmi_sensor.${field}: accepted ${value}"
  elif grep -qF "ipmi_sensor.${field}" "${WORK}/ipmi.log"; then
    pass "ipmi_sensor.${field}: refused ${value}"
  else
    fail "ipmi_sensor.${field}: wrong error for ${value}"; cat "${WORK}/ipmi.log"
  fi
done <<'EOF'
server_protocol "l@an"
server_protocol "l(an"
server_protocol "l)an"
server_ip "h@ost"
server_ip "h)ost"
server_user_id "a\u0000b"
server_password "a\u0000b"
server_protocol "a\u0000b"
server_ip "a\u0000b"
EOF

# interval: Telegraf's config check passes a zero or negative interval,
# then the agent exits; the add-on refuses it first.
while read -r value; do
  # shellcheck disable=SC2016 # $1 belongs to bash in the container.
  if in_image "${HERE}/fixtures/defaults.json" '
      jq ".interval = $1" /data/options.json >/tmp/options.json &&
      TELEGRAF_OPTIONS=/tmp/options.json render-telegraf-config' \
      bash "${value}" >"${WORK}/interval.log" 2>&1; then
    fail "interval: accepted ${value}"
  elif grep -qF "ERROR: interval " "${WORK}/interval.log"; then
    pass "interval: refused ${value}"
  else
    fail "interval: wrong error for ${value}"; cat "${WORK}/interval.log"
  fi
done <<'EOF'
"-5s"
"0"
"0h0m0s"
"0.0000000001s"
"0d"
"10 s"
"abc"
EOF

# Installs that never set interval (absent or empty) render exactly the
# shipped default, 10s.
# shellcheck disable=SC2016 # jq programs, not shell.
if in_image "${HERE}/fixtures/defaults.json" '
    set -e
    render-telegraf-config 2>/dev/null
    want="$(sha256sum </etc/telegraf/telegraf.conf)"
    grep -qx "  interval = \"10s\"" /etc/telegraf/telegraf.conf
    for change in "del(.interval)" ".interval = \"\""; do
      jq "${change}" /data/options.json >/tmp/options.json
      TELEGRAF_OPTIONS=/tmp/options.json render-telegraf-config 2>/dev/null
      [[ "$(sha256sum </etc/telegraf/telegraf.conf)" == "${want}" ]] || { echo "differs: ${change}"; exit 1; }
    done' >"${WORK}/unset.log" 2>&1; then
  pass "interval: unset or empty renders the 10s default byte-identically"
else
  fail "interval: unset interval changes the config"; cat "${WORK}/unset.log"
fi

# Thermal zones: one [[inputs.file]] per zone that has a temp file.
mkdir -p "${WORK}/thermal/thermal_zone0" "${WORK}/thermal/thermal_zone1" "${WORK}/thermal/cooling_device0"
echo 42000 >"${WORK}/thermal/thermal_zone0/temp"
echo 51000 >"${WORK}/thermal/thermal_zone1/temp"
mkdir -p "${WORK}/data"
cp "${HERE}/fixtures/everything.json" "${WORK}/data/options.json"
"${DOCKER[@]}" run --rm \
  -v "${WORK}/data:/data" \
  -v "${WORK}/thermal:/fake-thermal:ro" -e TELEGRAF_THERMAL_ROOT=/fake-thermal \
  --entrypoint /bin/bash "${IMAGE}" -c '
    render-telegraf-config 2>/dev/null
    telegraf --config /etc/telegraf/telegraf.conf --test --input-filter file:disk 2>/dev/null' \
  >"${WORK}/thermal.out" || true
check "thermal: thermal_zone0 reported as 42000" grep -q '^> thermal_zone0,.*value=42000i' "${WORK}/thermal.out"
check "thermal: thermal_zone1 reported as 51000" grep -q '^> thermal_zone1,.*value=51000i' "${WORK}/thermal.out"
check "disk: reports the /data mount" grep -q '^> disk,.*path=/data ' "${WORK}/thermal.out"

# Sensors: the input is only rendered when the machine has hwmon chips.
mkdir -p "${WORK}/hwmon-empty" "${WORK}/hwmon-chip/hwmon0"
for case in empty chip; do
  "${DOCKER[@]}" run --rm \
    -v "${WORK}/data:/data" \
    -v "${WORK}/hwmon-${case}:/fake-hwmon:ro" -e TELEGRAF_HWMON_ROOT=/fake-hwmon \
    --entrypoint /bin/bash "${IMAGE}" -c 'render-telegraf-config >/dev/null 2>&1 && cat /etc/telegraf/telegraf.conf' \
    >"${WORK}/hwmon-${case}.conf" || true
done
# shellcheck disable=SC2016 # $1 belongs to bash -c.
check "sensors: no [[inputs.sensors]] without hwmon chips" \
  bash -c '[[ -s "$1" ]] && ! grep -q "^\[\[inputs.sensors\]\]" "$1"' _ "${WORK}/hwmon-empty.conf"
check "sensors: [[inputs.sensors]] rendered with a hwmon chip" grep -q '^\[\[inputs.sensors\]\]' "${WORK}/hwmon-chip.conf"

# extra_conf is used byte for byte: with a file named "e.conf<newline>" (the
# only output) next to "e.conf" (a conflicting [agent]), the first must load.
# shellcheck disable=SC2016 # runs in the container.
if in_image "${HERE}/fixtures/defaults.json" '
    set -e
    printf "[[outputs.discard]]\n" >"/tmp/e.conf
"
    printf "[agent]\n" >/tmp/e.conf
    jq ".influxDB.enabled = false | .extra_conf = \"/tmp/e.conf\n\"" /data/options.json >/tmp/options.json
    TELEGRAF_OPTIONS=/tmp/options.json render-telegraf-config 2>&1
    grep -qx "\[\[outputs.discard\]\]" /etc/telegraf/telegraf.conf' >"${WORK}/extra-nl.log" 2>&1; then
  pass "extra_conf: path ending in a newline loads that exact file"
else
  fail "extra_conf: path ending in a newline"; cat "${WORK}/extra-nl.log"
fi

# The log names the configuration source, so users can tell which one loaded.
for fixture in defaults extra_conf custom_conf custom_conf_ignores_extra; do
  in_image "${HERE}/fixtures/${fixture}.json" 'render-telegraf-config 2>&1 >/dev/null' \
    >"${WORK}/source-${fixture}.log" || true
done
check "log: options-only start says the config is generated" grep -qF \
  "Generated the configuration from the add-on options" "${WORK}/source-defaults.log"
check "log: extra_conf start names the appended file" grep -qF \
  "Appended /share/extra.conf to the generated configuration" "${WORK}/source-extra_conf.log"
check "log: custom_conf start names the file" grep -qF \
  "Using custom configuration /share/telegraf.conf" "${WORK}/source-custom_conf.log"
# shellcheck disable=SC2016 # $1 belongs to bash -c.
check "log: custom_conf without extra_conf does not mention it" \
  bash -c '[[ -s "$1" ]] && ! grep -qF extra_conf "$1"' _ "${WORK}/source-custom_conf.log"
check "log: custom_conf start says extra_conf is ignored" grep -qF \
  "extra_conf is ignored while custom_conf is enabled" "${WORK}/source-custom_conf_ignores_extra.log"
# SNMP: MIBs copied to /share/snmp/mibs resolve, next to net-snmp's defaults.
mib="$(in_image "${HERE}/fixtures/defaults.json" \
  'snmptranslate -On -m ADDON-TEST-MIB ADDON-TEST-MIB::addonTest 2>/dev/null' || true)"
check "snmp: MIB in /share/snmp/mibs resolves (got ${mib})" test "${mib}" = .1.3.6.1.4.1.99999

# Supervisor mounts the host's /run/udev only when the add-on asks for it, and
# diskio needs it to resolve disk names.
check "config.yaml: udev: true" grep -qx 'udev: true' "${HERE}/../telegraf/config.yaml"

# A 1.x metrics_path with characters Go's router treats as syntax (space,
# braces, percent) is still served at that literal path, as Telegraf 1.26 did.
# shellcheck disable=SC2016 # $1 belongs to bash in the container.
served="$(in_image "${HERE}/fixtures/prometheus_special.json" '
    render-telegraf-config 2>/dev/null || exit 1
    telegraf --config /etc/telegraf/telegraf.conf >/dev/null 2>&1 &
    for _ in $(seq 30); do
      curl -fsS "http://127.0.0.1:9273$1" 2>/dev/null | grep -m1 "^mem_" && exit 0
      sleep 1
    done
    exit 1' bash '/metrics%20page%7Bx%7D%25' || true)"
check "prometheus: metrics_path \"metrics page{x}%\" serves metrics at that literal path" test -n "${served}"

# Boot the real s6-overlay init next to a mock Supervisor API, restart the same
# container, and compare the rendered configs.
readonly MOCK_IMAGE="${MOCK_IMAGE:-python:3.13-alpine}"
net="telegraf-test-$$"
"${DOCKER[@]}" network create "${net}" >/dev/null
cleanup_boot() {
  "${DOCKER[@]}" rm -f "${net}-supervisor" >/dev/null 2>&1 || true
  "${DOCKER[@]}" network rm "${net}" >/dev/null 2>&1 || true
}
trap 'cleanup_boot; rm -rf "${WORK}"' EXIT

# boot <fixture>: start the add-on with s6 and the mock Supervisor; prints the id.
boot() {
  "${DOCKER[@]}" rm -f "${net}-supervisor" >/dev/null 2>&1 || true
  "${DOCKER[@]}" run -d --name "${net}-supervisor" --network "${net}" \
    --network-alias supervisor \
    -v "$1:/data/options.json:ro" \
    -v "${HERE}/mock_supervisor.py:/mock.py:ro" \
    "${MOCK_IMAGE}" python3 /mock.py >/dev/null
  local _
  for _ in $(seq 30); do
    "${DOCKER[@]}" exec "${net}-supervisor" python3 -c \
      'import urllib.request; urllib.request.urlopen("http://127.0.0.1/info")' \
      2>/dev/null && break
    sleep 1
  done
  # Supervisor 2026.12+ no longer grants these by default.
  "${DOCKER[@]}" run -d --network "${net}" \
    --cap-drop NET_RAW --cap-drop MKNOD --cap-drop AUDIT_WRITE --cap-drop SETFCAP \
    -e SUPERVISOR_TOKEN=test \
    -v "${HERE}/share:/share:ro" \
    -v "$1:/data/options.json:ro" "${IMAGE}"
}

cid="$(boot "${HERE}/fixtures/prometheus_relative.json")"
sleep 10
"${DOCKER[@]}" exec "${cid}" sha256sum /etc/telegraf/telegraf.conf >"${WORK}/boot1"
"${DOCKER[@]}" restart -t 20 "${cid}" >/dev/null
sleep 10
"${DOCKER[@]}" exec "${cid}" sha256sum /etc/telegraf/telegraf.conf >"${WORK}/boot2"
running=no
"${DOCKER[@]}" exec "${cid}" pgrep -x telegraf >/dev/null && running=yes
metrics=no
for _ in $(seq 30); do
  if "${DOCKER[@]}" exec "${cid}" curl -fsS http://127.0.0.1:9273/metrics 2>/dev/null \
    | grep '^cpu_usage_idle' >/dev/null; then # not -q: SIGPIPE + pipefail
    metrics=yes
    break
  fi
  sleep 1
done
"${DOCKER[@]}" stop -t 20 "${cid}" >/dev/null
"${DOCKER[@]}" logs "${cid}" >"${WORK}/boot.log" 2>&1
exit_code="$("${DOCKER[@]}" inspect -f '{{.State.ExitCode}}' "${cid}")"
"${DOCKER[@]}" rm "${cid}" >/dev/null

starts="$(grep -c 'Starting Telegraf\.\.\.' "${WORK}/boot.log" || true)"
check "s6 boot: config identical after container restart ($(cut -c1-12 "${WORK}/boot1"))" \
  cmp -s "${WORK}/boot1" "${WORK}/boot2"
check "s6 boot: telegraf running after restart" test "${running}" = yes
check "s6 boot: metrics_path=metrics serves metrics at :9273/metrics" test "${metrics}" = yes
check "s6 boot: service started once per boot (${starts} starts in 2 boots)" test "${starts}" -eq 2
check "s6 boot: clean stop exits 0 (got ${exit_code})" test "${exit_code}" = 0
((failures)) && cat "${WORK}/boot.log"

# A broken config must halt the container with a non-zero code, not loop.
cid="$(boot "${HERE}/fixtures/no_output.json")"
rc="$(timeout 60 "${DOCKER[@]}" wait "${cid}" || echo timeout)"
"${DOCKER[@]}" logs "${cid}" >"${WORK}/fail.log" 2>&1
"${DOCKER[@]}" rm -f "${cid}" >/dev/null
check "s6 failure: broken config stops the container (exit ${rc})" \
  test "${rc}" != timeout -a "${rc}" != 0
check "s6 failure: reason is in the log" grep -q "No output is enabled" "${WORK}/fail.log"

# Telegraf failing after a valid config check must halt the container with
# Telegraf's exit code (finish script), not restart-loop.
cid="$(boot "${HERE}/fixtures/custom_conf_crash.json")"
rc="$(timeout 60 "${DOCKER[@]}" wait "${cid}" || echo timeout)"
"${DOCKER[@]}" logs "${cid}" >"${WORK}/crash.log" 2>&1
"${DOCKER[@]}" rm -f "${cid}" >/dev/null
starts="$(grep -c 'Starting Telegraf\.\.\.' "${WORK}/crash.log" || true)"
check "s6 failure: telegraf runtime failure halts the container (exit ${rc})" \
  test "${rc}" != timeout -a "${rc}" != 0
check "s6 failure: no restart loop (${starts} start)" test "${starts}" -eq 1

# A signal-killed Telegraf (e.g. OOM) is restarted in place by s6.
cid="$(boot "${HERE}/fixtures/prometheus.json")"
pid1=""
for _ in $(seq 30); do
  pid1="$("${DOCKER[@]}" exec "${cid}" pgrep -x telegraf || true)"
  [[ -n "${pid1}" ]] && break
  sleep 1
done
killed=no
[[ -n "${pid1}" ]] && "${DOCKER[@]}" exec "${cid}" kill -KILL "${pid1}" && killed=yes
pid2=""
for _ in $(seq 30); do
  pid2="$("${DOCKER[@]}" exec "${cid}" pgrep -x telegraf || true)"
  [[ -n "${pid2}" && "${pid2}" != "${pid1}" ]] && break
  sleep 1
done
"${DOCKER[@]}" rm -f "${cid}" >/dev/null
check "s6 restart: SIGKILLed telegraf is restarted (pid ${pid1:-none} -> ${pid2:-none})" \
  test "${killed}" = yes -a -n "${pid2}" -a "${pid1}" != "${pid2}"

echo
if ((failures)); then
  echo "${failures} check(s) failed"
  exit 1
fi
echo "All checks passed"
