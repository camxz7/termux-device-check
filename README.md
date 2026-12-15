# Termux Device Check

A read-only Android dashboard for Termux: one retro pixel-art Android robot, with a dark visor and mint-green lights, on the left, with device details grouped on the right.

![Sample terminal dashboard with a green Android robot and grouped device details](docs/preview.svg)

*Illustration with example values, not a device measurement.*

## Run it

```sh
pkg install git jq
git clone https://github.com/camxz7/termux-device-check.git
cd termux-device-check
bash device-check.sh
```

Already cloned? Run `git pull --ff-only` from the repository. Very narrow terminals put the robot above the report. Long values wrap instead of getting cut off. Use `--no-color` for plain text, `--no-api` to skip optional Termux commands, or `--json` to export just the fields that were read.

## What it reads

| Section | Data, when Android exposes it |
| --- | --- |
| Device & system | Brand, model, Android, API level, patch, kernel, uptime, Termux version, shell privilege and OEM OS build label. Detects compatible OEM properties such as MagicOS/Magic UI on HONOR and HyperOS/MIUI on Xiaomi, Redmi and POCO. Other OEM properties are best effort. |
| Processor | SoC and its vendor, board platform, online CPUs, architecture, CPU ABI and graphics driver. A chipset code is left as a code if that's all Android reports. |
| Battery | Charge, status, temperature, power source and health. Falls back to readable system files for basic values when possible. |
| Display | Android-reported size, density, raw brightness and configured refresh cap. A cap is not a live refresh-rate reading. Some brands block these queries from apps. |
| Memory & storage | Total and available RAM plus free and total space on the filesystem containing Termux home; this isn't the advertised storage capacity. |
| Camera | Front, rear and external cameras exposed to the API, plus their largest reported JPEG output sizes, not total physical lenses or sensor megapixels. Does not take photos. |
| Audio | Media volume (read-only), output sample rate, Bluetooth A2DP state and wired-headset state. It does not play audio or count physical speakers. |

Unavailable fields are not guessed. No root or network access is required to run the report. The report doesn't read IMEI, serial number, Android ID, IP address or MAC address. Review hardware/OS details before sharing the report.

### Battery, camera and audio support

- **Google Play:** Recent [Play Store releases](https://github.com/termux-play-store/termux-apps/releases) include the commands used here. Install `jq` from Termux; don't install a differently signed add-on.
- **F-Droid or GitHub:** Follow the [Termux:API setup guide](https://github.com/termux/termux-api#readme), keeping Termux and the add-on from the same source. In Termux install the command package with `pkg install termux-api jq`.
- **OEM properties:** [HONOR developer docs](https://developer.honor.com/cn/docs/20030/guides/integration-faq) and [Xiaomi developer docs](https://dev.mi.com/xiaomihyperos/documentation/detail?pId=2161) document the relevant system properties. Vendor and Android access restrictions can still hide them.

## Tests

```sh
bash -n device-check.sh
python3 -m unittest discover -s tests -v
```

The tests use Linux and simulated Android commands; install `jq` to exercise the API parsing tests. The original version was run on an HONOR phone. The grouped layout, MagicOS detection and the original sprite were seen on an HONOR phone. The refined sprite was checked in a pseudo-terminal.
