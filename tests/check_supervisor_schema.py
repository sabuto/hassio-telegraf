"""Validate the add-on with a real Supervisor release's own schemas.

    PYTHONPATH=<supervisor checkout> python check_supervisor_schema.py <repo> [config.yaml]

Checks config.yaml with the Supervisor's add-on config schema, the
translations with its translation schema, and the shipped defaults plus every
test fixture with the add-on's option schema. Run it against the oldest
Supervisor we support (2023.01.1) and the newest to guard the support floor.
"""
import glob
import json
import logging
import sys

import yaml

logging.basicConfig(level=logging.WARNING, format="supervisor log: %(message)s")
try:
    from supervisor.addons import options as opts_mod
    from supervisor.addons.validate import SCHEMA_ADDON_CONFIG, SCHEMA_ADDON_TRANSLATIONS
except ImportError:  # Supervisor >= 2026 renamed add-ons to apps
    from supervisor.apps import options as opts_mod
    from supervisor.apps.validate import SCHEMA_APP_CONFIG as SCHEMA_ADDON_CONFIG
    from supervisor.apps.validate import SCHEMA_APP_TRANSLATIONS as SCHEMA_ADDON_TRANSLATIONS

base = sys.argv[1]
raw = yaml.safe_load(open(sys.argv[2] if len(sys.argv) > 2 else f"{base}/telegraf/config.yaml"))
cfg = SCHEMA_ADDON_CONFIG(raw)
print("config.yaml: valid; privileged =", [str(c) for c in cfg.get("privileged", [])],
      "map =", cfg.get("map"))
SCHEMA_ADDON_TRANSLATIONS(yaml.safe_load(open(f"{base}/telegraf/translations/en.yaml")))
print("translations/en.yaml: valid")

Options = getattr(opts_mod, "AddonOptions", None) or getattr(opts_mod, "AppOptions")
for path in ["<defaults>"] + sorted(glob.glob(f"{base}/tests/fixtures/*.json")):
    data = cfg["options"] if path == "<defaults>" else json.load(open(path))
    validator = Options(None, cfg["schema"], "Telegraf", "hassio_telegraf")
    validator(data)
    print(f"options {path.rsplit('/', 1)[-1]}: valid, pwned-checked secrets = {len(validator.pwned)}")
