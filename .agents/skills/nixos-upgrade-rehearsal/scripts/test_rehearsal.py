import hashlib
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

import capture
import rehearse


class RehearsalTests(unittest.TestCase):
    def test_reject_drift(self):
        files = {'configuration.nix': b'reviewed'}
        expected = hashlib.sha256(b'reviewed').hexdigest() + '  configuration.nix'
        self.assertEqual(capture.checked_sources(files, expected), expected)
        with self.assertRaises(SystemExit):
            capture.checked_sources(files, expected + '\nextra')

    def test_isolation_gates(self):
        safe = dict(version='26.05.1', stateVersion='25.05', arch='aarch64-linux', secrets=[],
                    authorizedKeys=0, certificates=[], sharedDirectories={}, mountHostNixStore=False,
                    useNixStoreImage=True, networkingOptions=['-netdev hubport,id=isolated,hubid=0',
                                                             '-device virtio-net-pci,netdev=isolated'])
        rehearse.verify(safe, '26.05')
        for field, unsafe in dict(arch='x86_64-linux', stateVersion='26.11', secrets=['token'],
                                  certificates=['key.pem'], authorizedKeys=1, mountHostNixStore=True,
                                  sharedDirectories={'share': True}, networkingOptions=['-net user'],
                                  useNixStoreImage=False, version='26.11.1').items():
            with self.subTest(field=field), self.assertRaises(SystemExit):
                rehearse.verify({**safe, field: unsafe}, '26.05')

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.work = Path(tmp.name)
        for name in rehearse.VERSIONS:
            system = self.work / (name + '-system')
            system.mkdir()
            runner = self.work / (name + '-vm')
            (runner / 'bin').mkdir(parents=True)
            (runner / 'bin/run-fyne-vm').touch()
            (runner / 'system').symlink_to(system)

    def test_lifecycle(self):
        def fake_vm(cmd, *, env, stdout, **kwargs):
            self.assertNotIn('QEMU_OPTS', env)
            phase = env['QEMU_KERNEL_PARAMS'].split()[0].split('=')[1]
            guest = 'target' if phase in ('target', 'rollback', 'final') else 'nixos'
            self.assertEqual(cmd[-1].parent.parent.name, guest + '-vm')
            Path(env['NIX_DISK_IMAGE']).write_text(phase)
            stdout.write(f'REHEARSAL_PASS:{phase}\n'.encode())

        with patch.dict('os.environ', QEMU_OPTS='-net user'), patch('subprocess.run', fake_vm):
            with self.assertRaises(SystemExit):
                rehearse.run(self.work, 'target')
            for phase in rehearse.PHASES:
                rehearse.run(self.work, phase)
        self.assertEqual((self.work / 'baseline.qcow2').read_text(), 'baseline')
        self.assertEqual((self.work / 'guest.qcow2').read_text(), 'final')
        self.assertEqual((self.work / 'passed').read_text().splitlines(), list(rehearse.PHASES))

    def test_no_pass_on_clean_exit_without_marker(self):
        with patch('subprocess.run'), self.assertRaises(SystemExit):
            rehearse.run(self.work, 'baseline')
        self.assertFalse((self.work / 'passed').exists())


if __name__ == '__main__':
    unittest.main()
