# Rationale: modernizing the Telegraf add-on (2.0.0)

## Summary

The add-on now renders a fresh, TOML-escaped `telegraf.conf` on every start
and checks it with Telegraf before running it. It runs Telegraf 1.41.0
(signature-verified) under s6-overlay v3 services with correct failure
handling, uses the current add-on layout, and builds all five architectures
with the home-assistant/builder 2026.09.0 actions. Existing users upgrade in
place with no changes: same slug, option keys and shapes, port 9273, and
image name `sabuto/{arch}-hassio-telegraf`.

**Support floor achieved: Supervisor 2023.01.1.** I checked this by running
Supervisor 2023.01.1's own validation code over `config.yaml`, the
translations, the shipped defaults and every test fixture. I ran the same
check against Supervisor 2026.12.0. CI repeats both on every change.

## What changed and why

### Configuration generation (`telegraf/rootfs/usr/local/bin/render-telegraf-config`)

- It is one script, plain bash plus jq, and has no Supervisor dependency, so
  it can be tested in isolation. It writes the whole config to a temp file
  (mode 600, since it holds secrets), runs `telegraf config check`, then
  renames the file into place. It never appends, which fixes the old problem
  of the config growing on every restart and duplicating tables.
- Every user value goes through jq `tojson`. JSON string escapes are a strict
  subset of TOML basic-string escapes, and jq also escapes U+007F. After
  that, `$` becomes `$$`. I confirmed against the 1.41 binary that Telegraf
  substitutes `$VAR` and `${VAR}` before parsing TOML and turns `$$` into
  `$`, so a password like `pa$HOME` would otherwise be silently changed.
- No `sed` substitution is left, which removes the `IP`, `PASSWORD` and `,`
  corruption bugs.
- The default inputs match what 1.x actually enabled through its stock
  6k-line config: cpu, disk, diskio, mem, processes, system, internal,
  interrupts, linux_sysctl_fs, net, netstat, nstat and sensors, with the same
  options. The rest follow their toggles.
- Three deliberate fixes, all listed in the CHANGELOG:
  - The stray `[global_tags] flush_interval = "10s"` is dropped. It was a bug
    that tagged every metric.
  - `swap.enabled` is now honoured.
  - `disk` now reports `/data`. In 1.x its mount points were `/` (the overlay
    root, which `ignore_fs` drops; I verified this gives 0 metrics) and the
    author's `/home/robd/storage`.
- `custom_conf` reads the user's file into the rendered location without
  touching the original. The file must exist and pass `telegraf config
  check`. Turning `custom_conf` off really returns to the generated config.
- When no output is enabled, the add-on fails fast with a clear message
  instead of Telegraf's "no outputs found".

### s6-overlay v3

- The services are `init-telegraf` (a oneshot that runs the renderer, so a
  config error stops the container before Telegraf starts) and `telegraf`
  (a longrun that depends on it).
- `finish` follows the official v3 pattern:
  - A non-zero exit writes the exit code and halts the container, so the
    Supervisor sees a failure and its watchdog can act.
  - A signal death lets s6 restart Telegraf.
  - The dead v2 path `/var/run/s6/services` is gone.
- I removed `rootfs/bin/s6-nuke`. It was a v2-era guard against killing the
  host's processes from a shared PID namespace. This add-on does not use
  `host_pid`, and v3 never calls `/bin/s6-nuke`.
- I removed `run.sh`, a stale duplicate of the cont-init script and the only
  file CI shellchecked.
- The user bundle is declared in `/etc/s6-overlay/s6-rc.d/user/contents.d`.
  s6-overlay 3.2.3 (debian-base 9.6.0) prefers `user-bundles.d` and logs a
  deprecation warning for the old location. s6-overlay 3.2.1 (debian-base
  8.1.4, used for 32-bit) only reads `s6-rc.d/user`. The old location is the
  only one both read; I checked this in 3.2.3's `rc.init`.
- `protection mode off` is only required when `docker` or `smart_monitor` is
  enabled. 1.x required it unconditionally, which was broader than needed.

### Image (`telegraf/Dockerfile`)

- There are five named `FROM` stages, one per architecture, and
  `FROM base-${BUILD_ARCH}` picks one. BuildKit only pulls the selected
  stage. This means the Dockerfile owns its bases, so it no longer depends on
  BUILD_FROM, which Supervisor ≥2026.04 no longer passes.
  - 64-bit: debian-base 9.6.0.
  - 32-bit: 8.1.4, the last base release with 32-bit images.
- The Telegraf `.deb` is chosen with `dpkg --print-architecture`, not a
  BUILD_ARCH map. The hassio-addons "armhf" base is Debian armel; I checked
  the dpkg package in the pulled image. So armhf gets
  `telegraf_*_armel.deb` (ARMv6-safe), armv7 gets `armhf`, and i386 gets
  `i386`. The old Dockerfile's map would have put the ARMv7 `armhf` build on
  that armel userland. That never happened only because `build.json` had no
  armhf entry, so 1.0.0 shipped no armhf image at all.
- The `.deb` is verified with `sqv` against InfluxData's vendored key
  (`influxdata-archive.key`, primary fingerprint `24C975CB…9FC2F927`).
  InfluxData publishes no `.sha256` files (HTTP 404), but does publish
  `.asc` signatures. `sqv` already ships in both trixie bases. A tampered
  `.deb` is rejected ("Message has been manipulated").
- I removed `build.json` and the 1.26 stock `telegraf.conf`.

### Add-on manifest (`config.yaml`) and security

- `config.json` became `config.yaml` with the same slug, options, defaults
  and schema shape.
- `influxDB.password` and `influxDBv2.token` use the `password` type, which
  masks them in the UI. Existing values still validate.
- `ipmi_sensor.server_password` stays `str`. Its shipped default is the
  literal `password`, so the Supervisor's leaked-password check (I read its
  code) would raise a repair issue with a "stop add-on" suggestion on nearly
  every install, even with IPMI disabled.
- `privileged: [SYS_ADMIN, SYS_RAWIO]`:
  - `SYS_RAWIO` is new. SATA S.M.A.R.T. uses ATA pass-through through SG_IO,
    which the kernel only permits with it. 1.x advertised smart_monitor but
    only had `SYS_ADMIN`, which covers NVMe.
  - `NET_RAW` is not requested. I validated this against 2023.01.1:
    Supervisors before 2023.06 reject the whole config ("expected
    Capabilities or one of …"), and no built-in option needs it. The impact
    of the 2026-11 capability drop is documented: only `inputs.ping` in a
    custom config is affected.
  - MKNOD, AUDIT_WRITE and SETFCAP are not needed.
- AppArmor uses the Docker default profile. I removed `apparmor: false`
  (the default is true), and there is no custom `apparmor.txt`. On this VM
  Docker applies docker-default to every container, so all local tests below
  ran under exactly that profile. That covers running ipmitool, smartctl and
  sensors, reading /sys, and s6 boot and shutdown.
- `full_access` stays, because smart_monitor and a local IPMI need the
  device nodes. `docker_api` and `host_network` stay. `hassio_api` stays,
  because bashio reads options through the API. I removed the unused
  `auth_api`.
- In `map`, I dropped `addons:rw` (no use); `config`, `ssl` and `backup` are
  now `:ro`, and `share:rw` stays because custom configs and file outputs
  live there. I kept the legacy string `config:ro` instead of
  `homeassistant_config`: Supervisor 2023.01.1's `RE_VOLUME` rejects the new
  name (validated), and the linter only warns.

### CI

- **`lint.yaml`:**
  - ShellCheck runs over every tracked file with a sh/bash/bashio shebang,
    found by content, so the extensionless s6 scripts are covered.
  - Hadolint and `frenck/action-addon-linter@v2.21`.
  - A Supervisor-schema job validates against 2023.01.1 (Python 3.10) and
    2026.12.0 (Python 3.14).
- **`builder.yaml`:**
  - `prepare` reads `config.yaml` and derives `registry_prefix=sabuto` and
    `image_name=hassio-telegraf` from `image`. It then calls
    `prepare-multi-arch-matrix@2026.09.0` for amd64/aarch64 and appends the
    32-bit entries, because that action hard-rejects them. On a release it
    refuses a tag that doesn't match `version`.
  - `test` builds with `build-image@2026.09.0` (`load: true`) and runs
    `tests/run-tests.sh` on amd64, aarch64 and i386. i386 runs natively on
    the x86 runner.
  - `build` uses `build-image@2026.09.0` for all five architectures. 32-bit
    builds use `docker/setup-qemu-action` plus `DOCKER_DEFAULT_PLATFORM`,
    because build-image has no platform input and buildx honours that
    variable. Images are pushed to `docker.io/sabuto/{arch}-hassio-telegraf`
    with tags `<version>` and `latest`, only on a published release, and
    are cosign-signed.
  - `manifest` runs `publish-multi-arch-manifest@2026.09.0` to create
    `sabuto/hassio-telegraf`. That Docker Hub repo already exists and is
    empty. This gives a future migration path to a generic `image:`.
  - `sync-hassio-repo` needs only `build`, not the manifest. It copies
    `config.yaml`, `DOCS.md`, `CHANGELOG.md`, `README.md` and
    `translations/en.yaml`, and `git rm`s `config.json`. The Supervisor reads
    whichever `config.*` it finds first, so leaving both would be ambiguous.
    It pushes with the same `GITHUB_PSA` secret. I did not run it.
- `actions/checkout@v1/v2` and `home-assistant/builder@master` are gone.

### Repository hygiene

- I removed `.idea/`, `README.md.save`, `run.sh` and `build.json`.
- **README:** fixed the `ipmi_sensor` key, removed the Travis badge, and
  added layout, development and release docs. The user docs moved to
  `telegraf/DOCS.md`.
- **CHANGELOG:** has a 2.0.0 entry and preserves the history from
  hassio-repo's CHANGELOG, so the sync doesn't wipe it.
- **Renovate** (`config:recommended`):
  - A regex manager reads `# renovate: datasource=github-releases
    depName=influxdata/telegraf` above `ARG TELEGRAF_VERSION`.
  - The 64-bit base images are grouped.
  - The 32-bit bases are disabled, because nothing newer exists.
  - A Renovate dry run (`--platform=local --dry-run=lookup`) extracted
    Telegraf 1.41.0 via the regex manager, all five base images (32-bit
    shown as `disabled`) and the actions.

## Alternatives considered and rejected

- **Keep `services.d`/`cont-init.d`, like the official example.** It works on
  v3, but s6-rc gives real ordering (the init must succeed before Telegraf
  starts). It is also the pattern of the base images' own services.
- **Use `user-bundles.d` and add a Dockerfile shim for 32-bit.** The shim
  would be untestable on i386, and the legacy path works on both s6
  versions.
- **Sync the ABI with a static BUILD_ARCH→debarch map.** That is what the
  old code did, and it was wrong for armhf. Asking dpkg is self-correcting.
- **Pin per-arch SHA-256 sums for the `.deb`.** InfluxData publishes none,
  and Renovate can't update them, so every bump would break. A signature
  check against a pinned key survives version bumps.
- **Use tempio/Go templates for the config.** They have no TOML-safe quoting.
  jq is already in the base.
- **Generic multi-arch `image:` now.** Old Supervisors and existing installs
  pull `sabuto/{arch}-hassio-telegraf`. I keep that name and also publish
  the generic manifest for later.
- **Write a custom `apparmor.txt`.** I can't test it on a real HA OS host.
  Docker's default profile is battle-tested and was exercised by every local
  test here.
- **Drop 32-bit.** Not needed: the 8.1.4 bases exist, Telegraf ships matching
  `.deb`s, and armv7/armhf built and passed the full suite here.
- **`homeassistant_config`, `NET_RAW`, object-form `map`.** Each would break
  the 2023 floor (the first two were validated as rejected by 2023.01.1).

## Verification run (local, aarch64 Neoverse-N1)

All runs used `DOCKER="sudo -n docker"`.

| Check | Command | Result |
| --- | --- | --- |
| ShellCheck | `shellcheck` on the 5 shebang-detected scripts (both s6 `run` scripts, `finish`, the renderer, `tests/run-tests.sh`) | clean |
| Hadolint | `sudo -n docker run --rm -i hadolint/hadolint < telegraf/Dockerfile` | clean |
| App linter | `frenck/action-addon-linter` v2.21, built locally from its source, `INPUT_PATH=telegraf` | rc 0; warnings only: deprecated 32-bit arches, `full_access`, `config` map |
| actionlint | `rhysd/actionlint` (includes shellcheck of `run:` steps) | clean |
| Supervisor 2023.01.1 schema | `tests/check_supervisor_schema.py` with that release's code and requirements (Python 3.10) | config, translations, defaults and all 9 fixtures valid |
| Supervisor 2026.12.0 schema | same, Python 3.14 | valid; warnings only for the `config` map and 32-bit arches |
| Floor negatives | same on 2023.01.1 with `NET_RAW` / `homeassistant_config:ro` | both **rejected**, which confirms why they were left out |
| Renovate | `renovate-config-validator --strict`; `renovate --platform=local --dry-run=lookup` | valid; deps extracted as described above |
| Build aarch64 | `docker buildx build --build-arg BUILD_ARCH=aarch64 telegraf` | OK; arm64 `.deb` signature verified, `Telegraf 1.41.0` |
| Build armv7 / armhf | same with `DOCKER_DEFAULT_PLATFORM=linux/arm/v7` / `linux/arm/v6` | OK: this CPU runs AArch32 natively. Image platforms are `linux/arm/v7` and `linux/arm/v6`; installed `telegraf 1.41.0-1 armhf` and `armel` respectively |
| Signature negative | `sqv` against a `.deb` with one appended byte | rejected |
| Test suite | `tests/run-tests.sh local/<arch>-hassio-telegraf:2.0.0` | **aarch64 54/54, armv7 54/54, armhf 54/54 PASS** |

What `tests/run-tests.sh` checks, for each fixture: defaults, influxdb_auth
(username, password and retention), influxdbv2, prometheus, ipmi_special,
custom_conf, custom_conf_crash, everything and no_output.

- **Rendering.** Renders inside the image, then:
  - `telegraf config check` passes;
  - a second render is byte-identical;
  - the file mode is 600;
  - every option decodes back unchanged through Python's `tomllib`
    (`tests/check_toml.py`), with only the expected `$`→`$$`;
  - no input table is duplicated.
- **The ipmi_special fixture.** Its password is
  `Pa,ss&w"o'rd\IP$x` and its user is `IPMI_USER`. It renders as
  `servers = ["IPMI_USER:Pa,ss&w\"o'rd\\IP$$x@lanplus(192.0.2.10)"]`, and
  Telegraf invoked `ipmitool -H 192.0.2.10 -U IPMI_USER -P REDACTED -I
  lanplus sdr`. The influxdb_auth fixture covers `,` `&` `"` `\` `$HOME`
  and a quoted hostname.
- **Config errors vs runtime errors.** `telegraf --test` runs once.
  Reaching "Starting Telegraf" means the config parsed. The plugin errors
  that follow are reported as runtime errors and are expected without
  hardware: `sensors` exits 1 (no hwmon in the VM), `docker` has no socket,
  and `ipmi_sensor` times out against TEST-NET-1. No fixture had a config
  parse failure.
- **Thermal and disk.** Fake `thermal_zone0`/`thermal_zone1` produce
  `thermal_zone0 value=42000i` and `thermal_zone1 value=51000i`. `disk`
  reports `path=/data`.
- **Full s6 boot.** The add-on boots next to a mock Supervisor API
  (`tests/mock_supervisor.py`; the base's own init services need the API):
  - the config is identical across `docker restart`, so no growth on the
    second start;
  - Telegraf runs and `:9273/metrics` serves `cpu_usage_idle`;
  - one start per boot, and a clean stop exits 0;
  - the no-output config halts the container with exit 1 and the reason in
    the log;
  - a valid config that fails at runtime (two outputs on :9273) halts the
    container with exit 1, with no restart loop;
  - a SIGKILLed Telegraf is restarted by s6 with a new PID.

## Not verified / risks

- **i386 and amd64 were not built or run locally**, because there is no
  binfmt/QEMU and I did not install one on the host. CI's `test` job runs
  the full suite on amd64, aarch64 and i386.
- **GitHub Actions were not executed.** The workflows passed actionlint, and
  the `prepare` yq/jq logic was replayed locally (it produced the expected
  5-entry matrix and image names). Two things rest on reading the action
  sources rather than on a run:
  - `DOCKER_DEFAULT_PLATFORM` driving `build-image` for 32-bit. Locally,
    buildx honoured it (it selected `base-armv7` etc.).
  - The Docker Hub login, push and cosign signing with the existing
    `DOCKER_PASSWORD`/`GITHUB_PSA` secrets.
- **No real Home Assistant host was used.**
  - The Supervisor schema checks use the Supervisor's own code, but install,
    upgrade, the watchdog and the HA OS AppArmor setup were not exercised.
  - S.M.A.R.T. (the `SYS_RAWIO` reasoning), local IPMI and the Docker input
    were not tested against real hardware or a socket. Their configs parse,
    and failures are runtime-only.
- **32-bit images are frozen on debian-base 8.1.4.** They get Telegraf
  updates but no Debian security updates from a newer base. The linter
  reports that HA no longer supports 32-bit hosts as of 2025.12, and those
  hosts are probably on older Supervisors, which the 2023 floor covers.
- **Behaviour changes** that users may notice are all in the CHANGELOG:
  - the `flush_interval` tag disappears, so the series key changes in
    InfluxDB 1.x;
  - swap honours its toggle;
  - disk now reports `/data`;
  - Docker's default AppArmor profile replaces unconfined;
  - the `/config`, `/ssl` and `/backup` maps are read-only and `addons` is
    removed;
  - Telegraf jumps from 1.26 to 1.41 for custom configs, with strict
    environment-variable handling.
- **The vendored InfluxData key.** Its signing subkey expires 2029-01-17.
  When InfluxData rotates keys, the build fails loudly, and
  `influxdata-archive.key` must be refreshed.
- **The s6-rc user-bundle location** logs a deprecation warning on the
  64-bit base. If a future s6-overlay removes that path, move the two empty
  files to `user-bundles.d/user/contents.d` once 32-bit is dropped.
