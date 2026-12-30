"""离线验证白名单生成和刷新，不调用 curl 或 nft。"""

import subprocess
import tempfile
import unittest
from contextlib import ExitStack
from pathlib import Path
from unittest.mock import call, patch

from lib import allowlist


CF = {"success": True, "result": {
    "ipv4_cidrs": ["104.16.0.0/30"], "ipv6_cidrs": ["2606:4700::/126"],
}}
GH = {
    "actions": ["3.218.4.48/32", "2603:1030::1/128"],
    "actions_macos": ["100.48.26.188/32"],
    "hooks": ["9.234.106.48/28"],
}


class RulesTest(unittest.TestCase):
    def test_provider_fields(self):
        rules = allowlist.render_rules(CF, GH)
        self.assertIn("3.218.4.48, 100.48.26.188, 104.16.0.0-104.16.0.3", rules)
        self.assertIn("2603:1030::1, 2606:4700::-2606:4700::3", rules)
        self.assertNotIn("9.234.106.", rules)

    def test_ranges_merge_overlap_and_adjacency_but_preserve_gaps(self):
        for base in ("104.16.0.", "2606:4700::"):
            with self.subTest(base=base):
                bits = 30 if "." in base else 126
                nets = allowlist.networks([base + "8", base + "5", base + "2", f"{base}4/{bits}"])
                self.assertEqual(allowlist.compact_ranges(nets), [base + "2", f"{base}4-{base}8"])

    def test_only_original_tcp_service_ports_on_host_and_dnat(self):
        rules = allowlist.render_rules(CF, GH)
        self.assertRegex(rules, r"set ports \{\s*type inet_service\s*elements = \{ 22, 80, 443 \}")
        for family, group in (("ip", "allowed4"), ("ip6", "allowed6")):
            self.assertIn(f"meta l4proto tcp ct original proto-dst @ports {family} saddr @{group} accept", rules)
        self.assertIn("counter drop", rules)
        self.assertRegex(rules, r'(?s)hook input .*?policy drop;.*?iifname "lo" accept.*?\n\s+jump check_source')
        self.assertIn("ct state established,related accept", rules)
        self.assertIn("ct status dnat jump check_source", rules)
        self.assertNotIn("flush ruleset", rules)


class RefreshTest(unittest.TestCase):
    def setUp(self):
        stack = ExitStack()
        self.addCleanup(stack.close)
        self.cache = Path(stack.enter_context(tempfile.TemporaryDirectory())) / "allowlist.nft"
        self.cache.write_text("previous")
        stack.enter_context(patch.object(allowlist, "CACHE", self.cache))
        self.fetch = stack.enter_context(patch.object(allowlist, "fetch", side_effect=[CF, GH]))
        self.run = stack.enter_context(patch.object(allowlist.subprocess, "run"))

    def test_failed_fetch_preserves_cache(self):
        self.fetch.side_effect = [CF, subprocess.CalledProcessError(28, "curl")]
        with self.assertRaises(subprocess.CalledProcessError):
            allowlist.refresh()
        self.run.assert_not_called()
        self.assertEqual(self.cache.read_text(), "previous")

    def test_invalid_data_never_reaches_nft(self):
        for cf, gh in [
            ({"success": False}, GH), ({"success": True, "result": {}}, GH),
            (CF, {"actions": GH["actions"]}), (CF, dict(GH, actions=[])),
            (CF, dict(GH, actions=["0.0.0.0/0"])), (CF, dict(GH, actions=["10.0.0.1"])),
            (CF, dict(GH, actions=["invalid"])), (CF, dict(GH, actions=["2603:1030::1%local"])),
        ]:
            with self.subTest(cf=cf, gh=gh):
                self.fetch.side_effect = [cf, gh]
                with self.assertRaises((KeyError, ValueError)):
                    allowlist.refresh()
                self.run.assert_not_called()
                self.assertEqual(self.cache.read_text(), "previous")

    def test_failed_check_or_apply_preserves_cache(self):
        for index in (0, 1):
            with self.subTest(failing_call=index):
                self.fetch.side_effect = [CF, GH]
                self.run.reset_mock()
                self.run.side_effect = [None] * index + [subprocess.CalledProcessError(1, "nft")]
                with self.assertRaises(subprocess.CalledProcessError):
                    allowlist.refresh()
                self.assertEqual(self.run.call_count, index + 1)
                self.assertEqual(self.cache.read_text(), "previous")

    def test_check_then_apply_then_publish(self):
        with patch("builtins.print"):
            allowlist.refresh()
        self.assertEqual(self.fetch.call_args_list, [
            call("https://api.cloudflare.com/client/v4/ips"), call("https://api.github.com/meta"),
        ])
        candidate = self.run.call_args_list[0].args[0][-1]
        self.assertNotEqual(candidate, self.cache)
        self.assertEqual(self.run.call_args_list, [
            call([allowlist.NFT, "-c", "-f", candidate], check=True),
            call([allowlist.NFT, "-f", candidate], check=True),
        ])
        self.assertEqual(self.cache.read_text(), allowlist.render_rules(CF, GH))
