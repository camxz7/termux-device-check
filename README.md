# Termux Device Check

A read-only Android dashboard for Termux: the Android robot on the left, the specs your phone exposes on the right.

![Illustrated sample: Android ASCII art next to device details on a dark terminal](docs/preview.svg)

*Illustrative display with sample values, not actual hardware measurements.*

## Run it

```sh
pkg install git
git clone https://github.com/camxz7/termux-device-check.git
cd termux-device-check
bash device-check.sh
```

A narrow terminal puts the robot above the specs. Use `--no-color` for plain text or `--json` to export a report:

```sh
bash device-check.sh --json > device-report.json
```

## What it reads

| Category | Fields, when readable |
| --- | --- |
| Device | Manufacturer, brand, model, device codename, Android version, API level, security patch |
| Hardware | SoC, board platform, CPU ABI, online CPU count, architecture, graphics driver |
| System | Kernel, uptime, total and available RAM, free and total space on the filesystem containing Termux home, Termux version, current shell privilege |
| Display | Resolution, density, raw brightness setting, configured refresh-rate cap (not live refresh rate) |
| Battery | Charge, status and temperature with the optional battery API; charge only when the system battery file is readable |

Availability varies by device, Android version, and OEM. Restricted or unavailable fields are omitted, not guessed. No root, broad storage permission, or network access is required to run the report. It reads no IP addresses, MAC addresses, IMEIs, serial numbers, or Android IDs. Review a report before sharing it; model and OS information may still matter to you.

### Optional battery details

Follow the [Termux:API installation guide](https://github.com/termux/termux-api#readme) for your Termux distribution. If using the separate add-on, install it from the same source as Termux so the signatures match. In Termux run `pkg install termux-api jq`. Use `--no-api` to skip the add-on. The rest of the report works without it.

## Tests

```sh
bash -n device-check.sh
python3 -m unittest discover -s tests -v
```

The suite uses Linux plus simulated Android commands. The battery integration case needs `jq`. The first on-device Termux check is still pending.
