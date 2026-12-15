import json, os, pathlib, subprocess, tempfile, unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "device-check.sh"

class ReportTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.bin = pathlib.Path(self.tmp.name)
        self.env = dict(os.environ, PATH=f"{self.bin}:{os.environ['PATH']}",
                        TERMUX_VERSION="fixture", TERM="xterm", NO_COLOR="1")
        self.fake("getprop", '''case "$1" in
          ro.product.manufacturer) printf 'Example\\n';;
          ro.product.model) printf 'Model "Q" \\\\ Demo\\033[31m\\n';;
          ro.build.version.release) echo 15;;
          ro.soc.model) echo 'Demo chip';;
          ro.build.version.security_patch) echo 2026-01-05;;
          ro.serialno|ro.boot.serialno) echo DO-NOT-LEAK;;
          *) :;;
        esac''')
        self.fake("wm", '''case "$1" in
 size) printf 'Physical size: 1080x2400\\nOverride size: 900x2000\\n';;
 density) printf 'Physical density: 420\\nOverride density: 380\\n';;
 esac''')
        self.fake("settings", '''case "$3" in screen_brightness) echo 0;; peak_refresh_rate) echo 120.0;; esac''')
        self.fake("termux-battery-status", '''printf '%s\\n' '{"percentage":61,"status":"DISCHARGING","temperature":28.4,"serial":"DO-NOT-LEAK"}' ''')
        self.fake("tput", 'echo "${TEST_COLUMNS:-80}"')

    def fake(self, name, body):
        p = self.bin / name
        p.write_text("#!/bin/sh\n" + body + "\n")
        p.chmod(0o700)

    def run_report(self, *args):
        return subprocess.run(["bash", str(SCRIPT), *args], env=self.env,
                              text=True, capture_output=True, timeout=15)

    def data(self, *args):
        r = self.run_report("--json", *args)
        self.assertEqual(r.returncode, 0, r.stderr)
        return json.loads(r.stdout)

    def test_help(self):
        self.assertIn("Usage:", self.run_report("--help").stdout)

    def test_invalid_flag(self):
        self.assertEqual(self.run_report("--bad").returncode, 2)

    def test_manufacturer(self):
        self.assertEqual(self.data()["manufacturer"], "Example")

    def test_android(self):
        self.assertEqual(self.data()["android"], "15")

    def test_quotes_backslash_and_terminal_escape(self):
        self.assertEqual(self.data()["model"], 'Model "Q" \\ Demo[31m')

    def test_patch(self):
        self.assertEqual(self.data()["security_patch"], "2026-01-05")

    def test_chipset(self):
        self.assertEqual(self.data()["soc"], "Demo chip")

    def test_online_cpu_count(self):
        self.assertGreater(int(self.data()["online_cpus"]), 0)

    def test_ram(self):
        self.assertRegex(self.data()["ram_total"], r"\d+\.\d\d GiB")

    def test_kernel(self):
        self.assertTrue(self.data()["kernel"].startswith("Linux "))

    def test_storage(self):
        self.assertRegex(self.data()["storage_total"], r"\d+\.\d\d GiB")

    def test_storage_does_not_expose_mount_path(self):
        self.assertNotIn(os.path.expanduser("~") + "/", self.run_report("--json").stdout)

    def test_resolution_override(self):
        self.assertEqual(self.data()["display_size"], "900x2000")

    def test_density_override(self):
        self.assertEqual(self.data()["display_density"], "380 dpi")

    def test_zero_brightness(self):
        self.assertEqual(self.data()["brightness_setting"], "0")

    def test_refresh_is_labeled_cap(self):
        self.assertEqual(self.data()["refresh_rate_limit"], "120.0 Hz")
        self.assertNotIn("refresh_rate", self.data())

    def test_restricted_fields_are_omitted(self):
        self.fake("wm", "echo Permission denied >&2; exit 1")
        self.assertNotIn("display_size", self.data())

    def test_missing_property_is_omitted(self):
        self.assertNotIn("sdk", self.data())

    def test_wide_layout(self):
        rows = self.run_report("--no-color").stdout.splitlines()
        self.assertTrue(any("Manufacturer:" in row and row.startswith("    ") for row in rows))

    def test_narrow_layout(self):
        self.env["TEST_COLUMNS"] = "38"
        rows = self.run_report().stdout.splitlines()
        self.assertTrue(any("ANDROID" in row for row in rows))
        self.assertTrue(any(row.startswith("Manufacturer:") for row in rows))
        self.assertFalse(any("ANDROID" in row and ":" in row for row in rows))

    def test_sprite_rows_keep_a_fixed_width(self):
        r = subprocess.run(["bash", "-c", 'source "$1"; android_art 0', "sprite", str(SCRIPT)],
                           env=self.env, text=True, capture_output=True, check=True)
        rows = r.stdout.splitlines()
        self.assertEqual(len(rows), 14)
        self.assertTrue(all(len(row) == 16 for row in rows))
        self.assertEqual(rows[-1].strip(), "ANDROID")
        self.assertIn("███  ██  ███", rows[4])

    @unittest.skipUnless(__import__("shutil").which("script"), "script not installed")
    def test_sprite_ansi_does_not_change_text_alignment(self):
        import re, shlex
        self.env.pop("NO_COLOR", None)
        command = shlex.quote(str(SCRIPT))
        def run(flag):
            return subprocess.run(["script", "-qe", "-c",
                                   f"stty rows 36 cols 49; bash {command} --no-api {flag}",
                                   "/dev/null"], env=self.env, capture_output=True,
                                  text=True, check=True, timeout=15).stdout
        colored = run("")
        plain = run("--no-color")
        self.assertIn("\x1b[38;5;78", colored)
        self.assertNotIn("\x1b", plain)
        ansi = re.compile(r"\x1b\[[\d;]*m")
        solid = re.sub(r"\x1b\[48;5;\d+m \x1b\[0m", "█", colored)
        self.assertNotEqual(colored, solid)
        visible = ansi.sub("", solid)
        color_rows, plain_rows = visible.splitlines(), plain.splitlines()
        self.assertEqual(color_rows[:2], plain_rows[:2])
        for c, p in zip(color_rows[2:16], plain_rows[2:16]):
            self.assertEqual(c[18:], p[18:])
            self.assertEqual([ch == " " for ch in c[:18]], [ch == " " for ch in p[:18]])
        self.assertTrue(all(len(line) < 49 for line in visible.splitlines()))

    def test_sprite_preview_has_no_external_assets(self):
        import xml.etree.ElementTree as ET
        preview = ET.parse(ROOT / "docs" / "preview.svg")
        ns = {"svg": "http://www.w3.org/2000/svg"}
        pixels = preview.find(".//svg:g[@shape-rendering='crispEdges']", ns)
        self.assertIsNotNone(pixels)
        self.assertTrue(all(item.attrib["width"] == "9" for item in pixels))
        self.assertEqual(len({item.attrib["fill"] for item in pixels}), 4)
        self.assertIsNone(preview.find(".//svg:image", ns))

    def test_redirect_has_no_ansi(self):
        self.assertNotIn("\x1b", self.run_report().stdout)

    @unittest.skipUnless(__import__("shutil").which("jq"), "jq not installed")
    def test_battery(self):
        data = self.data()
        self.assertEqual(data["battery"], "61%")
        self.assertEqual(data["battery_temperature"], "28.4 °C")

    def test_opt_out_does_not_call_battery_api(self):
        marker = self.bin / "called"
        self.fake("termux-battery-status", f"touch '{marker}'")
        self.data("--no-api")
        self.assertFalse(marker.exists())

    def test_whitelist_does_not_read_or_print_identifiers(self):
        r = self.run_report("--json")
        self.assertNotIn("DO-NOT-LEAK", r.stdout)
        self.assertTrue({"serial", "imei", "ip", "mac", "android_id"}.isdisjoint(json.loads(r.stdout)))

    def props(self, rows):
        import shlex
        self.fake("getprop", 'case "$1" in\n' + ''.join(
            f'{k}) printf "%s\\n" {shlex.quote(v)};;\n' for k, v in rows.items()
        ) + 'esac')

    def test_honor_magic_os(self):
        self.props({"ro.product.brand":"HONOR", "ro.build.version.magic":"MagicOS_10.0.0"})
        self.assertEqual(self.data()["vendor_os"], "MagicOS")
        self.assertEqual(self.data()["vendor_os_version"], "MagicOS_10.0.0")

    def test_honor_legacy_magic_ui(self):
        self.props({"ro.product.brand":"HONOR", "ro.build.version.magic":"MagicUI_6.0"})
        self.assertEqual(self.data()["vendor_os"], "Magic UI")

    def test_honor_unreadable_skin_does_not_guess(self):
        self.props({"ro.product.brand":"HONOR"})
        self.assertNotIn("vendor_os", self.data())

    def test_xiaomi_hyperos_family_priority(self):
        for brand in ("Redmi", "POCO", "Xiaomi"):
            with self.subTest(brand=brand):
                self.props({"ro.product.brand":brand, "ro.mi.os.version.name":"OS2.0",
                            "ro.miui.ui.version.name":"V816"})
                self.assertEqual(self.data()["vendor_os"], "HyperOS")

    def test_poco_miui(self):
        self.props({"ro.product.brand":"POCO", "ro.miui.ui.version.name":"V14"})
        self.assertEqual(self.data()["vendor_os"], "MIUI")

    def test_v816_alone_is_not_reported_as_miui(self):
        self.props({"ro.product.brand":"Xiaomi", "ro.miui.ui.version.name":"V816"})
        self.assertNotIn("vendor_os", self.data())

    def test_samsung_one_ui(self):
        self.props({"ro.product.brand":"Samsung", "ro.build.version.oneui":"70100"})
        self.assertEqual(self.data()["vendor_os"], "One UI")
        self.assertEqual(self.data()["vendor_os_version"], "70100")

    def test_terminal_group_order_and_widths(self):
        self.props({"ro.product.model":"Android example " * 4 + " Bogotá 手机 " + "Q" * 60})
        for cols in (32, 38, 43, 48, 58, 72, 100):
            with self.subTest(cols=cols):
                self.env["TEST_COLUMNS"] = str(cols)
                terminal = self.run_report("--no-api").stdout
                self.assertLess(terminal.index("[ BATTERY ]"), terminal.index("[ DISPLAY ]"))
                self.assertLess(terminal.index("[ CAMERA ]"), terminal.index("[ AUDIO ]"))
                self.assertTrue(all(len(line) < cols for line in terminal.splitlines()))
                self.assertEqual(terminal.count("ANDROID"), 1)

    @unittest.skipUnless(__import__("shutil").which("script"), "script not installed")
    def test_tty_prefers_measured_width_to_tput(self):
        import shlex
        self.env["TEST_COLUMNS"] = "100"
        self.props({"ro.product.model":"Narrow terminal test " * 9})
        r = subprocess.run(["script", "-qe", "-c", "stty cols 49; bash " +
                            shlex.quote(str(SCRIPT)) + " --no-api", "/dev/null"],
                           env=self.env, capture_output=True, text=True, timeout=15)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertTrue(all(len(line) < 49 for line in r.stdout.splitlines()))
        self.assertEqual(r.stdout.count("ANDROID"), 1)

    @unittest.skipUnless(__import__("shutil").which("jq"), "jq not installed")
    def test_camera_counts_jpeg_max_and_no_camera_ids(self):
        self.fake("termux-camera-info", """echo '[{"id":"DO-NOT-LEAK","facing":"back","jpeg_output_sizes":[{"width":4000,"height":3000},{"width":5000,"height":1000}]},{"id":"2","facing":"back","jpeg_output_sizes":[]},{"facing":"front","jpeg_output_sizes":[{"width":2560,"height":1920}]},{"facing":2},{"facing":3}]'""")
        data = self.data()
        self.assertEqual(data["camera_rear"], "2 exposed / JPEG 4000x3000")
        self.assertEqual(data["camera_front"], "1 exposed / JPEG 2560x1920")
        self.assertEqual(data["camera_external"], "1 exposed")
        self.assertNotIn("DO-NOT-LEAK", json.dumps(data))

    @unittest.skipUnless(__import__("shutil").which("jq"), "jq not installed")
    def test_audio_whitelisted_and_volume_queried_without_changes(self):
        self.fake("termux-audio-info", """echo '{"PROPERTY_OUTPUT_SAMPLE_RATE":"48000","BLUETOOTH_A2DP_IS_ON":false,"WIREDHEADSET_IS_CONNECTED":true,"device_name":"DO-NOT-LEAK"}'""")
        self.fake("termux-volume", """[ "$#" -eq 0 ] || exit 5
echo '[{"stream":"ring","volume":7,"max_volume":7},{"stream":"music","volume":0,"max_volume":15}]'""")
        data = self.data()
        self.assertEqual(data["audio_sample_rate"], "48000 Hz")
        self.assertEqual(data["audio_bluetooth"], "Off")
        self.assertEqual(data["audio_wired"], "Connected")
        self.assertEqual(data["audio_media_volume"], "0/15")
        self.assertNotIn("speaker_count", data)
        self.assertNotIn("DO-NOT-LEAK", json.dumps(data))

    def test_unavailable_or_malformed_media(self):
        self.fake("termux-camera-info", "echo Permission denied")
        self.fake("termux-audio-info", """echo '{"PROPERTY_OUTPUT_SAMPLE_RATE":"invalid","BLUETOOTH_A2DP_IS_ON":"true"}'""")
        data = self.data()
        self.assertNotIn("camera_rear", data)
        self.assertNotIn("audio_sample_rate", data)
        self.assertNotIn("audio_bluetooth", data)

    def test_no_api_skips_all_media_probes(self):
        marker = self.bin / "api-called"
        for probe in ("termux-camera-info", "termux-audio-info", "termux-volume"):
            self.fake(probe, f"touch '{marker}'")
        self.data("--no-api")
        self.assertFalse(marker.exists())

if __name__ == "__main__":
    unittest.main()
