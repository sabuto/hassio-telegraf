"""Assert that a rendered telegraf.conf decodes back to the add-on options.

Usage: check_toml.py <options.json> <telegraf.conf>
Telegraf substitutes environment variables before parsing TOML and turns "$$"
into "$", so the expected decoded value is the option with "$" doubled.
"""

import json
import sys
import tomllib
from pathlib import Path


def tele(value: str) -> str:
    return value.replace("$", "$$")


def main() -> int:
    opts = json.load(open(sys.argv[1]))
    with open(sys.argv[2], "rb") as fp:
        conf = tomllib.load(fp)

    errors = []

    def expect(label, got, want):
        if got != want:
            errors.append(f"{label}: got {got!r}, want {want!r}")

    if opts["custom_conf"]["enabled"]:
        # /share is also the working directory for relative paths.
        location = opts["custom_conf"]["location"]
        source = Path(__file__).parent / "share" / Path(location).name
        if Path(sys.argv[2]).read_bytes() != source.read_bytes():
            print(f"custom_conf: rendered file differs from {location}")
            return 1
        print(f"custom_conf: rendered file is {location} verbatim")
        return 0

    expect("agent.hostname", conf["agent"]["hostname"], tele(opts["hostname"]))
    expect("agent.interval", conf["agent"]["interval"], tele(opts.get("interval") or "10s"))
    inputs, outputs = conf.get("inputs", {}), conf.get("outputs", {})

    for name in inputs:
        if name != "file" and len(inputs[name]) != 1:
            errors.append(f"inputs.{name} rendered {len(inputs[name])} times")

    for key, plugin in (
        ("kernel", "kernel"),
        ("swap", "swap"),
        ("docker", "docker"),
        ("smart_monitor", "smart"),
        ("ipmi_sensor", "ipmi_sensor"),
    ):
        expect(f"inputs.{plugin} present", plugin in inputs, opts[key]["enabled"])

    if opts["docker"]["enabled"]:
        expect("docker.timeout", inputs["docker"][0]["timeout"], tele(opts["docker"]["timeout"]))
        for key in ("include", "exclude"):
            labels = [tele(v) for v in opts["docker"].get(f"label_{key}", []) if v]
            got = inputs["docker"][0].get(f"docker_label_{key}")
            if labels:
                expect(f"docker.docker_label_{key}", got, labels)
            else:
                expect(f"docker.docker_label_{key} absent", got, None)
    if opts["ipmi_sensor"]["enabled"]:
        i = opts["ipmi_sensor"]
        server = f"{i['server_user_id']}:{i['server_password']}@{i['server_protocol']}({i['server_ip']})"
        got = inputs["ipmi_sensor"][0]
        expect("ipmi.servers", got["servers"], [tele(server)])
        expect("ipmi.interval", got["interval"], tele(i["interval"]))
        expect("ipmi.timeout", got["timeout"], tele(i["timeout"]))

    v1 = opts["influxDB"]
    expect("outputs.influxdb present", "influxdb" in outputs, v1["enabled"])
    if v1["enabled"]:
        got = outputs["influxdb"][0]
        expect("influxdb.urls", got["urls"], [tele(v1["url"])])
        expect("influxdb.database", got["database"], tele(v1["db"]))
        for key in ("username", "password", "retention_policy"):
            if v1.get(key):
                expect(f"influxdb.{key}", got.get(key), tele(v1[key]))
            else:
                expect(f"influxdb.{key} absent", key in got, False)
        skip = got.get("skip_database_creation")
        expect("influxdb.skip_database_creation", skip, True if v1.get("skip_database_creation") else None)

    v2 = opts["influxDBv2"]
    expect("outputs.influxdb_v2 present", "influxdb_v2" in outputs, v2["enabled"])
    if v2["enabled"]:
        got = outputs["influxdb_v2"][0]
        expect("influxdb_v2.urls", got["urls"], [tele(v2["url"])])
        for key in ("token", "organization", "bucket"):
            expect(f"influxdb_v2.{key}", got[key], tele(v2[key]))

    prom = opts["prometheus"]
    expect("outputs.prometheus_client present", "prometheus_client" in outputs, prom["enabled"])
    if prom["enabled"]:
        got = outputs["prometheus_client"][0]
        expect("prometheus.listen", got["listen"], ":9273")
        path = prom["metrics_path"]
        if path and not path.startswith("/"):
            path = "/" + path
        for raw, esc in (("%", "%25"), (" ", "%20"), ("\t", "%09"), ("\n", "%0A"), ("{", "%7B"), ("}", "%7D")):
            path = path.replace(raw, esc)
        expect("prometheus.path", got["path"], tele(path))

    if opts.get("extra_conf"):
        source = Path(__file__).parent / "share" / Path(opts["extra_conf"]).name
        rendered = Path(sys.argv[2]).read_text()
        expect("extra_conf appended verbatim at the end", rendered.endswith(source.read_text()), True)

    for e in errors:
        print("FAIL", e)
    if not errors:
        print("round-trip OK")
    return 1 if errors else 0


sys.exit(main())
