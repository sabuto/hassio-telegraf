# Telegraf add-on for Home Assistant

[![GitHub Release][releases-shield]][releases]
[![License][license-shield]](LICENSE.md)

![Supports aarch64 Architecture][aarch64-shield]
![Supports amd64 Architecture][amd64-shield]
![Supports armhf Architecture (deprecated)][armhf-shield]
![Supports armv7 Architecture (deprecated)][armv7-shield]
![Supports i386 Architecture (deprecated)][i386-shield]

[![Builder][builder-shield]][builder]
[![Github Activity][commits-shield]][commits]

# About

This repository holds the source of the Telegraf add-on for Home Assistant.
The add-on itself is installed from [sabuto/hassio-repo][addon-repo]
(**Settings → Add-ons → Add-on store → ⋮ → Repositories**, add
`https://github.com/sabuto/hassio-repo`).

- User documentation: [telegraf/DOCS.md](telegraf/DOCS.md)
- Changes: [telegraf/CHANGELOG.md](telegraf/CHANGELOG.md)

Note: the IPMI option is `ipmi_sensor`. Older versions of this README wrongly
said `impi_sensor`.

# Repository layout

| Path | What it is |
| --- | --- |
| `telegraf/config.yaml` | Add-on manifest (slug `hassio_telegraf`, options, schema) |
| `telegraf/Dockerfile` | Image build: per-arch hassio-addons Debian base and the Telegraf `.deb` (signature-checked with `influxdata-archive.key`) |
| `telegraf/rootfs/usr/local/bin/render-telegraf-config` | Renders `telegraf.conf` from `/data/options.json` on every start |
| `telegraf/rootfs/etc/s6-overlay/s6-rc.d/` | s6-overlay v3 services: `init-telegraf` (oneshot) runs the renderer, `telegraf` (longrun) runs Telegraf |
| `telegraf/translations/en.yaml` | Option labels and descriptions shown in the UI |
| `tests/` | Option fixtures and the image test harness |

# Development

Build an image for the machine you are on and run the tests (Docker and
Python 3.11+ required):

```sh
docker buildx build --load --build-arg BUILD_ARCH=amd64 -t local/telegraf:test telegraf
tests/run-tests.sh local/telegraf:test     # DOCKER="sudo docker" if needed
```

`run-tests.sh` renders every fixture in `tests/fixtures`, checks that each
option comes back unchanged and that `telegraf config check` accepts the
result, runs one collection cycle, and boots the real s6 init (next to a mock
Supervisor API) to check restarts and failure handling.

To validate `config.yaml` against a specific Supervisor release, use
`tests/check_supervisor_schema.py`; CI runs it against 2023.01.1 and a
current release.

# Releasing

1. Bump `version` in `telegraf/config.yaml` and add a CHANGELOG entry.
2. Publish a GitHub release whose tag equals that version.
3. The **Builder** workflow builds all architectures, pushes
   `sabuto/{arch}-hassio-telegraf:<version>` (and `latest`) to Docker Hub,
   publishes the multi-arch manifest `sabuto/hassio-telegraf`, and then
   copies `config.yaml`, `DOCS.md`, `CHANGELOG.md`, `README.md` and
   `translations/` to `sabuto/hassio-repo`, removing the old `config.json`.

Renovate opens PRs for Telegraf, the base images and GitHub Actions. A
Telegraf bump still needs a version bump and release to reach users.

# Notable mentions

I wanted to mention people/repos that i have borrowed code from to make this work and also who have helped me make this work.

First I wanted to say thanks to [@pvizeli](https://github.com/pvizeli). He helped me with regard to building the image. and just the general work he does on a daily basis

Second I want to say thanks to [@Frenck](https://github.com/frenck). He has helped me a lot on Discord getting this addon working when i was running into errors. His addon for influx db helped me migrate this from Alpine to ubuntu also.

Third I want to say thanks to [@Daniel Welch](https://github.com/danielwelch). I looked at his script for travis builds, he did a write up [here](https://danielwelch.github.io/hassio-dev-env.html) that helped me form a basis of my script.

All of these people are amazing!

## License

MIT License

Copyright (c) 2019 Robert Dunne

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.

[aarch64-shield]: https://img.shields.io/badge/aarch64-yes-green.svg
[amd64-shield]: https://img.shields.io/badge/amd64-yes-green.svg
[armhf-shield]: https://img.shields.io/badge/armhf-deprecated-yellow.svg
[armv7-shield]: https://img.shields.io/badge/armv7-deprecated-yellow.svg
[i386-shield]: https://img.shields.io/badge/i386-deprecated-yellow.svg
[commits-shield]: https://img.shields.io/github/commit-activity/y/sabuto/hassio-telegraf?style=plastic
[commits]: https://github.com/sabuto/hassio-telegraf/commits/master
[builder-shield]: https://github.com/sabuto/hassio-telegraf/actions/workflows/builder.yaml/badge.svg
[builder]: https://github.com/sabuto/hassio-telegraf/actions/workflows/builder.yaml
[addon-repo]: https://github.com/sabuto/hassio-repo
[releases-shield]: https://img.shields.io/github/v/release/sabuto/hassio-telegraf
[releases]: https://github.com/sabuto/hassio-telegraf/releases
[license-shield]: https://img.shields.io/github/license/sabuto/hassio-telegraf
