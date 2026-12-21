# Changelog

## 2.1.1

Upgrades in place from 2.1.0 with no action needed. The generated
configuration is byte-for-byte the same as in 2.1.0.

### Added

- The add-on store shows an icon and logo. Fixes #30.
- The log says which configuration was loaded: generated from the options,
  with an `extra_conf` file appended, or a `custom_conf` file. It also says
  when `extra_conf` is ignored because `custom_conf` is enabled.
- DOCS.md explains when to use `extra_conf` or `custom_conf`, and which
  path to write for a file in the `share` folder.

## 2.1.0

Upgrades in place from 2.0.0 with no action needed. Nothing changes unless
you set the new options: without them the generated configuration is
byte-for-byte the same as in 2.0.0.

### Added

- `interval` sets how often Telegraf collects its inputs (Telegraf's
  `[agent] interval`, default `10s`). A value without a unit, zero or
  negative stops the add-on with a clear message instead of letting
  Telegraf exit at start-up. Requested in #50; based on #51 by @CajuCLC.
- `docker.label_include` and `docker.label_exclude` (optional) choose which
  container labels the Docker input adds as tags (Telegraf's
  `docker_label_include`/`docker_label_exclude`, wildcards allowed). Use
  `label_exclude: ["*"]` to drop every label tag; `container_name`,
  `container_image` and the other built-in tags stay. Based on #46 by
  @jmqcmf.
- `influxDB.skip_database_creation` (optional) stops Telegraf from trying
  to create the InfluxDB 1.x database, so a user without admin rights no
  longer logs `creation failed: 403 Forbidden` on every start. Fixes #52.
- `extra_conf` (optional) appends a file of your own Telegraf sections to
  the generated configuration, so you can add one plugin without
  maintaining a complete `custom_conf`. Fixes #43.
- The SNMP input finds MIB files placed in `/share/snmp/mibs`, so tables
  such as `IF-MIB::ifTable` can be used once their MIBs are copied there.
  Fixes #27.

## 2.0.0

Upgrades in place from 1.x: same slug, options, port and image names.
**Action needed only if** a `custom_conf` writes files under `/addons`,
`/config`, `/ssl` or `/backup`: those are now read-only, so write to
`/share` instead. The behaviour changes below are what you may notice
afterwards.

### Fixed

- The configuration is generated fresh on every start. 1.x appended to the
  stock config each time, so it grew on every restart and ended up with
  duplicate sections (for example two `swap` inputs when `swap` was enabled).
- Option values are written as properly escaped strings. In 1.x, values
  containing `,` `&` `\` or quotes broke the config, and the IPMI
  substitution of `IP`/`PASSWORD` corrupted unrelated text.
- `custom_conf` no longer overwrites the shipped configuration. Turning it
  off now really returns to the generated configuration.
- A `custom_conf.location` that starts with `-` works. A NUL byte in the
  path stops startup so the add-on cannot load a different file.
- Prometheus still serves `metrics_path: metrics` or an empty path at
  `/metrics`, as in 1.x, and paths with spaces, braces or `%` are still
  served literally. Telegraf reserves `/` for its index page.
- Disk I/O names now resolve through udev, so `diskio` no longer warns about
  each disk at start.
- The `sensors` input is only enabled when the machine has hardware sensors.
  VMs no longer log an error every interval.
- `armhf` images are published again (1.0.0 had none, so installs on armhf
  failed).
- When Telegraf exits with an error, the add-on now stops (s6-overlay v3).
  The 1.x finish script used an s6 v2 path that no longer existed.
- The README documented the IPMI option as `impi_sensor`; it is
  `ipmi_sensor`.

### Changed

- Telegraf 1.26.0 → **1.41.0**. The `.deb` is now verified against
  InfluxData's signing key at build time.
- Base image: hassio-addons debian-base 6.0.0 → **9.6.0** (Debian 13) for
  aarch64/amd64, and **8.1.4** (Debian 13, the last 32-bit release) for
  armhf/armv7/i386. The 32-bit architectures are deprecated by Home
  Assistant; see DOCS.md, "Compatibility".
- The configuration is checked with `telegraf config check` before Telegraf
  starts. An invalid configuration, a missing `custom_conf` file or having no
  output enabled stops the add-on with a clear log message. The check uses
  the same strict environment-variable handling as Telegraf itself.
- For enabled InfluxDB outputs, the add-on rejects a username, password or
  token containing a Telegraf secret reference like `@{store:key}`. Both
  names must be nonempty and contain only ASCII letters, digits or
  underscores. Telegraf accepts `@{café:key}` literally.
- With IPMI enabled, the add-on reports which option Telegraf cannot pass
  to `ipmitool`. A colon ends the username early, and a leading
  `(` drops the host. The protocol cannot contain `@`, `(` or `)`
  (empty still means `lan`). The host cannot contain `@` or `)`. None of the four
  server fields can contain a NUL byte.
- Protection mode only has to be off when `docker` or `smart_monitor` is
  enabled (1.x always required it).
- `swap.enabled: false` now really disables the swap input (1.x always
  collected it).
- The `disk` input reports the `/data` mount (the Home Assistant data
  partition). In 1.x it was limited to `/` (the container overlay, which it
  ignores) and a path from the author's machine, so it reported nothing.
- `influxDB.password` and `influxDBv2.token` are masked in the UI. The
  Supervisor's leaked-password check may now warn about a weak InfluxDB
  password. `ipmi_sensor.server_password` is unchanged because its default is
  literally `password`.
- Security: the add-on now runs under Docker's default AppArmor profile
  instead of unconfined. The unused `auth_api` permission is removed.
  `/addons`, `/config`, `/ssl` and `/backup` are now read-only;
  `/share` stays read-write. `SYS_RAWIO` is added so `smart_monitor` can read
  SATA disks.
- Config files moved to the current layout: `config.yaml`,
  `translations/en.yaml`, `DOCS.md`. `build.json` is gone, and the
  Dockerfile now sets its own base images.

### Notes for `custom_conf` users

Your file now runs on Telegraf 1.41 instead of 1.26:

- Telegraf 1.38 made strict environment-variable handling the default:
  environment variables only work inside quoted string values. Write `$$`
  for a literal `$`.
- Plugins and options deprecated since 1.26 log warnings at start-up. To
  rewrite them, run `telegraf config migrate --config telegraf.conf` with
  any recent Telegraf; it writes the result to `telegraf.conf.migrated`.
- The add-on now checks the file before every start. If Telegraf rejects
  it, the add-on stops and the log shows Telegraf's error.

## 1.0.0 - 22/03/2023
- Rewrote things to be better
- Fixed a lot of issues
- updated telegraf to 1.26.0

## 0.6.0 - 17/06/2021
* Update and fix that happened in 0.5.7
* Changed to a s6 container - specifically homeassistant community addons base

## 0.5.6 - 18/01/2021
* Enable prometheus exporter output for telegraf (#32) @fliphess
* Update telegraf to 1.17.0 (#31) @fliphess
* Version skipped because of ocnfig mess up

## 0.5.4 - 23/02/2020
- forgot to update ver in config

## 0.5.3 - 23/02/2020
- chore: update custom config to copy instead of moving
-[See full Changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.5.3)

## 0.5.2 - 20/02/2020
- feature: added thhe ability to use a custom config.
-[See full Changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.5.2)

## 0.5.1 - 11/02/2020
- feature: add support for scrapping thermal subsystem
- enhancement: install smartmontools from backports repository
-[See full Changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.5.1)

## 0.5.0 - 05/02/2020
- chore: Updated the config
- chore: move to GitHub workflow (#19) @Sabuto
- feature: added support for influxDBv2 (#18) @Sabuto
- [See full Changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.5.0)

## 0.4.3 - 20/11/2019
- Updated bug with ipmi sensors
- made username, password and retention_policy optional as requested
- [See full changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.4.3)

## 0.4.2 - 13/11/2019
- Added ipmi to the config as requested in the forums
- [See full changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.4.2)

## 0.4.1 - 08/11/2019
- Added more config variables
- [See full changelog](https://github.com/Sabuto/hassio-telegraf/releases/tag/0.4.1)

## 0.4.0 - 06/11/2019
-Changed Dockerfile to ubuntu to fix not installing on different Arch's

## 0.3.1 - 04/11/2019
- Replaces hdd_temp for smart monitoring

## 0.3.0 - 03/11/2019
- Bumped telegraf Version to 1.12.4 (why it is 0.3.0 release)
- added support for hdd_temp
- changed formatting of config.json (also why 0.3.0)

## 0.2.20 - 02/11/2019
- Updated base images
- Fixed breaks

## 0.2.18 - 29/10/2019
- Added defualt sensors measurements (temperatures)

## 0.2.17 - 29/10/2019
- Added todo
- Added changelog
- Added request template
- Fixed type (#1)

## 0.2.16 - 28/10/2019
- Initial release after local dev
