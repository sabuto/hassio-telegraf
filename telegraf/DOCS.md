# Home Assistant add-on: Telegraf

[Telegraf][telegraf] is InfluxData's plugin-driven metrics agent. This add-on
runs it on your Home Assistant host and collects host, Docker, S.M.A.R.T.,
IPMI and thermal metrics, which it sends to InfluxDB 1.x, InfluxDB 2.x and/or
a Prometheus endpoint.

## Installation

1. In Home Assistant go to **Settings → Add-ons → Add-on store**, open the
   **⋮** menu, choose **Repositories** and add
   `https://github.com/sabuto/hassio-repo`.
2. Install **Telegraf** from that repository.
3. Configure at least one output (see below) and start the add-on.

## How the configuration is built

On every start the add-on writes a fresh `/etc/telegraf/telegraf.conf` from
the options on the **Configuration** tab, then checks it with
`telegraf config check` before starting Telegraf. Restarting never appends
to or duplicates anything, and every value you enter is written as a quoted
TOML string, so characters such as `,` `&` `"` `\` and `$` are safe in
passwords, tokens and names.

If the configuration is invalid, or no output is enabled, the add-on stops
and the log says why. If Telegraf itself exits with an error after starting
(for example an output port that is already in use), the add-on stops too;
enable the **Watchdog** toggle if you want the Supervisor to restart it.

### Adding your own Telegraf configuration

The options cover common metrics. To use a plugin they do not cover, write
the Telegraf TOML in a file and point the add-on at it, in one of two ways:

| You want to | Use | Effect |
| --- | --- | --- |
| Keep the options and add a few plugins | [`extra_conf`](#extra_conf) | The file is appended to the configuration generated from the options. |
| Write the whole configuration yourself | [`custom_conf`](#custom_conf) | The file replaces the generated configuration. Every other option, `extra_conf` included, is ignored. |

Start with `extra_conf` unless you need to change `[agent]` or
`[global_tags]` settings the options do not expose, or drop the default
inputs.

Put the file in the `share` folder. The **Samba share** add-on shows it as
the `share` share, and the **Studio Code Server** add-on shows it as
`/share`.
In the option, write the path as the add-on sees it, for example
`/share/telegraf-extra.conf`, not `/config/share/...`. The add-on can also
read files in `/config`, `/ssl` and `/backup`.

Edits to the file take effect when you restart the add-on. The log shows
which configuration was loaded with lines such as:

- `Generated the configuration from the add-on options`, followed by
  `Appended /share/telegraf-extra.conf to the generated configuration` when
  `extra_conf` is set.
- `Using custom configuration /share/telegraf.conf; all other options are ignored`,
  followed by `extra_conf is ignored while custom_conf is enabled` when
  both are set.

## Options

```yaml
custom_conf:
  enabled: false
  location: /share/telegraf.conf
extra_conf: /share/telegraf-extra.conf   # optional
hostname: ""
interval: 10s
influxDB:
  enabled: true
  url: http://a0d7b954-influxdb:8086
  db: telegraf
  retention_policy: autogen   # optional
  username: telegraf          # optional
  password: secret            # optional
  skip_database_creation: false  # optional
kernel:
  enabled: true
swap:
  enabled: true
docker:
  enabled: false
  timeout: 5s
  label_include: []           # optional
  label_exclude: []           # optional
thermal:
  enabled: false
smart_monitor:
  enabled: false
  timeout: 30s
ipmi_sensor:
  enabled: false
  interval: 30s
  timeout: 20s
  server_user_id: user
  server_password: password
  server_protocol: lan
  server_ip: 192.168.1.2
influxDBv2:
  enabled: false
  url: http://127.0.0.1:9999
  organization: ""
  token: ""
  bucket: ""
prometheus:
  enabled: false
  metrics_path: /metrics
```

### `custom_conf`

When `enabled` is `true` the add-on ignores every other option and runs
Telegraf with the complete configuration file at `location` (anything under
`/share`, `/config`, `/ssl` or `/backup`). The file is read, never modified;
it is checked with `telegraf config check` on every start.

Telegraf replaces `${VAR}` and `$VAR` with environment variables before it
parses the file; write `$$` for a literal `$`. If your file was written for
Telegraf 1.26 (add-on 1.x), see the CHANGELOG for the upgrade notes.

### `extra_conf`

Optional. The path of a file of extra Telegraf sections (inputs, outputs,
processors) that is appended, unchanged, to the generated configuration.
Use it to add a plugin the options do not cover while keeping everything
else generated from the options. Put the file in `/share` (for example
`/share/telegraf-extra.conf`, reachable from the **Samba share** or
**Studio Code Server** add-ons) or any other folder `custom_conf` can read.

```toml
[[inputs.ping]]
  urls = ["192.168.1.1"]
  method = "native"
```

Do not repeat `[agent]` or `[global_tags]`: the generated configuration
already has them, and Telegraf rejects the duplicate. The combined file is
checked with `telegraf config check` on every start, and environment
variables are substituted as in `custom_conf`. If the file adds an output,
the built-in outputs may all be off. `extra_conf` is ignored while
`custom_conf` is enabled.

#### SNMP MIBs

The image ships net-snmp and its own MIBs but not the standard ones such as
`IF-MIB` (Debian cannot redistribute them). Copy the MIB files your devices
need, including the ones they import (`SNMPv2-SMI`, `SNMPv2-TC`, ...), into
`/share/snmp/mibs`. The SNMP input looks there in addition to the default
directories, so names such as `IF-MIB::ifTable` then work in an
`extra_conf` or `custom_conf`:

```toml
[[inputs.snmp]]
  agents = ["udp://192.168.1.1:161"]
  community = "public"

  [[inputs.snmp.table]]
    oid = "IF-MIB::ifTable"
```

This works with Telegraf's default `netsnmp` translator. A `custom_conf`
that sets `snmp_translator = "gosmi"` in `[agent]` must instead list the
folder in the input's `path` option (`path = ["/share/snmp/mibs"]`).

### `hostname`

Sets the `host` tag on every metric. Leave it empty to use the system
hostname.

### `interval`

How often Telegraf collects every input (its `[agent] interval`), as a
duration with a unit: `10s` (the default), `1m`, `1m30s`, `500ms`, `1d`.
Empty means `10s`.
Values without a unit (`30`) and zero are refused. Outputs still flush
every 10 seconds, and `ipmi_sensor` keeps its own `interval`.

### Inputs

Always collected (the same set as the 1.x add-on): `cpu`, `disk` (the
`/data` mount, which lives on the Home Assistant data partition), `diskio`,
`mem`, `processes`, `system`, `internal`, `interrupts`, `linux_sysctl_fs`,
`net`, `netstat` and `nstat`. `sensors` is added when the machine has
hardware sensors (`/sys/class/hwmon` is not empty).

| Option | Telegraf plugin | Notes |
| --- | --- | --- |
| `kernel` | `inputs.kernel` | |
| `swap` | `inputs.swap` | |
| `docker` | `inputs.docker` | Needs protection mode **off**. `timeout` is a duration such as `5s`. |
| `thermal` | `inputs.file` | One measurement per `/sys/class/thermal/thermal_zone*`, named `thermal_zoneN`, value in millidegrees Celsius. |
| `smart_monitor` | `inputs.smart` | Needs protection mode **off**. |
| `ipmi_sensor` | `inputs.ipmi_sensor` | Queries a BMC over the network: `ipmitool -I <server_protocol> -H <server_ip> -U <server_user_id> -P <server_password>`. `server_protocol` is usually `lan` or `lanplus`. |

Note the key is `ipmi_sensor` (older versions of this README wrongly said
`impi_sensor`).

#### Docker container labels

Telegraf adds each container's Docker labels as tags on its `docker_container_*`
metrics. Home Assistant's own containers carry many labels (`io.hass.*`,
`org.opencontainers.image.*`), and each one becomes a tag in your database.
Two optional lists, both empty by default (every label is added), narrow
this down. Both accept wildcards (`*`, `?`, `[abc]`, `{a,b}`):

- `label_include`: only labels matching one of these patterns are added.
- `label_exclude`: labels matching one of these patterns are never added.
  `["*"]` adds no labels at all.

```yaml
docker:
  enabled: true
  timeout: 5s
  label_exclude:
    - io.hass.*
    - org.opencontainers.*
```

These lists filter labels only. The tags Telegraf always sets
(`engine_host`, `server_version`, `container_name`, `container_image`,
`container_version`, `container_status`) are kept either way. Empty entries
are ignored, and the add-on refuses to start if a pattern is not a valid
wildcard (for example an unclosed `[` or `{`).

### Outputs

Enable at least one of the following, unless an `extra_conf` or
`custom_conf` file provides an output:

- `influxDB`: InfluxDB 1.x. `retention_policy`, `username` and `password`
  are optional and left out of the configuration when empty. Telegraf
  tries to create the database on start; if the user may write to it but
  not create it (the log shows `database "…" creation failed: 403
  Forbidden`), set `skip_database_creation: true`.
- `influxDBv2`: InfluxDB 2.x (or a v2-compatible API).
- `prometheus`: serves metrics on port `9273` at `metrics_path`. The add-on
  uses the host network, so scrape `http://<home-assistant-host>:9273/metrics`.

## Protection mode

Protection mode must be **off** only when `docker` or `smart_monitor` is
enabled (and `custom_conf` is not); the add-on refuses to start with a clear message otherwise. All
other features work with protection mode on.

## Security

- **AppArmor:** the add-on runs under Docker's default AppArmor profile
  (it used to be unconfined).
- **Capabilities:** `SYS_ADMIN` (NVMe S.M.A.R.T., as in 1.x) and
  `SYS_RAWIO` (new: SATA/SCSI S.M.A.R.T. uses ATA pass-through, which the
  kernel only allows with it). The Supervisor grants these whenever the
  add-on runs. Full hardware access and the Docker socket are granted only
  while protection mode is off.
- **Folders:** `/share` read-write (custom configuration, file outputs);
  `/addons`, `/config`, `/ssl` and `/backup` read-only (a `custom_conf` file
  can live in any of them).
- From Supervisor 2026.12 add-ons lose `NET_RAW` by default. No built-in
  option needs it, but `inputs.ping` in a custom configuration may. The
  capability is not requested because Supervisors older than 2023.06 reject
  it and refuse to load the add-on; if you need ping, use
  `method = "native"` and check that the host allows unprivileged ICMP.

## Compatibility

- **Supervisor:** validated against the configuration schemas of Supervisor
  **2023.01.1** and **2026.12.0** (CI repeats this on every change). The
  config deliberately keeps the older string forms (`config:ro` rather than
  `homeassistant_config`) that Supervisors before 2023.11 require.
  Images are built with zstd-compressed layers (forced by the
  home-assistant/builder actions), which need **Docker Engine 23 or newer**
  to pull. In practice the floor is therefore Home Assistant OS 10 /
  Supervisor 2023.04 (or a Supervised install with Docker 23+).
- **Upgrading from 1.x:** in place; no option changes are needed. One
  exception: `/addons`, `/config`, `/ssl` and `/backup` are now mounted
  read-only. If a `custom_conf` writes files there (for example
  `outputs.file` to `/config/metrics.log`), point it at `/share` instead.
  The slug
  (`hassio_telegraf`), every option and the Prometheus port (`9273`) are
  unchanged, and images are still published as
  `sabuto/{arch}-hassio-telegraf`.
- **Architectures:** `aarch64` and `amd64` use the current hassio-addons
  Debian base. `armhf`, `armv7` and `i386` are deprecated by Home Assistant
  but still built, on debian-base 8.1.4, the last release with 32-bit
  images. They get Telegraf updates but no further base image (OS package)
  updates, and they will be dropped when the Supervisor stops accepting
  them. `armhf` uses Telegraf's `armel` build, which runs on ARMv6
  (Raspberry Pi 1/Zero); `armv7` uses Telegraf's `armhf` build.

## Support

Open an issue at <https://github.com/sabuto/hassio-telegraf/issues>, and
include the add-on log.

[telegraf]: https://www.influxdata.com/time-series-platform/telegraf/
