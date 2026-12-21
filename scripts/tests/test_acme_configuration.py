"""Check the rendered ACME template across supported NixOS versions."""

import json
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = ROOT / "src/roles/nixos/files/etc/nixos/modules/acme.nix.j2"


@unittest.skipUnless(shutil.which("nix-instantiate"), "Nix evaluation requires nix-instantiate")
class AcmeConfigurationTests(unittest.TestCase):
    def test_dns_flags_and_certificate_key_type(self):
        with tempfile.TemporaryDirectory() as directory:
            module = Path(directory) / "acme.nix"
            template = TEMPLATE.read_text()
            self.assertEqual(template.count("{{ lets_encrypt_email }}"), 1)
            module.write_text(template.replace("{{ lets_encrypt_email }}", "fixture@example.invalid"))
            result = subprocess.run(
                ["nix-instantiate", "--eval", "--strict", "--json", "tests/acme-eval.nix", "--argstr", "modulePath", str(module)],
                cwd=ROOT, capture_output=True, text=True, timeout=120, check=True,
            )
        config = json.loads(result.stdout)
        self.assertEqual(set(config["certs"]), {"scetrov.live", "s3.tailnet.net.scetrov.live"})
        for cert in config["certs"].values():
            self.assertEqual(cert["keyType"], "ec256")
            if config["legacy"]:
                self.assertTrue(cert["dnsPropagationCheck"])
                self.assertEqual(cert["extraLegoFlags"], ["--dns.propagation-wait=5m", "--dns.resolvers=1.1.1.1:53", "--dns-timeout=120"])
            else:
                self.assertTrue(cert["dnsAuthoritativePropagationCheck"])
                self.assertFalse(cert["dnsRecursivePropagationCheck"])
                self.assertEqual(cert["extraLegoFlags"], ["--dns.propagation.wait=5m", "--dns.resolvers=1.1.1.1:53", "--dns.timeout=120"])


if __name__ == "__main__":
    unittest.main()
