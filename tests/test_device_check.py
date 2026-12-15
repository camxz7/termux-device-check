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
        self.assertTrue(any("ANDROID" in row and ":" in row for row in rows))

    def test_narrow_layout(self):
        self.env["TEST_COLUMNS"] = "48"
        rows = self.run_report().stdout.splitlines()
        self.assertTrue(any("ANDROID" in row for row in rows))
        self.assertTrue(any(row.startswith("Manufacturer:") for row in rows))
        self.assertFalse(any("ANDROID" in row and ":" in row for row in rows))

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

if __name__ == "__main__":
    unittest.main()
