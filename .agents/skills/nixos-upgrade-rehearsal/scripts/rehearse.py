#!/usr/bin/env python3
"""Build the two NixOS guests and run individual, offline Ansible phases."""
import argparse
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from capture import inputs, output

HERE = Path(__file__).resolve().parent
PHASES = ('baseline', 'upgrade', 'target', 'rollback', 'restored', 'repeat', 'final')
VERSIONS = {'nixos': '26.05', 'target': '26.11'}


def prepare(work):
    files = inputs()
    for name, data in files.items():
        if (work / 'source' / name).read_bytes() != data:
            raise SystemExit('Captured inputs changed; recapture')
    # Keep the device module, excluding only the physical Pi hardware import.
    device = files['device-configuration.nix'].decode()
    start = device.index('    "${\n      builtins.fetchTarball')
    end = device.index('    ./modules/blocky.nix', start)
    if not device[start:end].endswith('}/raspberry-pi/4"\n'):
        raise SystemExit('Review the changed Pi hardware import')
    files['device-configuration.nix'] = (device[:start] + device[end:]).encode()
    for name, data in files.items():
        # These references are evaluated even when their options are overridden.
        for key in ('user_password_hashed', 'syncthing_gui_password'):
            data = data.replace(f'config.age.secrets.{key}.path'.encode(), b'null')
        path = work / 'guest' / name
        path.parent.mkdir(exist_ok=True, parents=True)
        path.write_bytes(data)


def nix(work, name, attr, peer=None):
    channels = json.loads((work / 'channels.json').read_text())
    args = ['--option', 'eval-system', 'aarch64-linux', '--argstr', 'hostSystem',
            output('nix-instantiate', '--eval', '-E', 'builtins.currentSystem').strip('"'),
            '--argstr', 'guestDir', str(work / 'guest'),
            '-I', 'nixpkgs=' + channels[name]]
    for dep in ['target', 'agenix', 'nixos-unstable']:
        args.extend(['-I', dep + '=' + channels[dep]])
    if peer:
        args.extend(['--argstr', 'peer', str(peer)])
    args.extend([HERE / 'vm.nix', '-A', attr])
    if attr == 'inspect':
        return json.loads(output('nix-instantiate', '--eval', '--read-write-mode', '--strict', '--json', *args))
    return Path(output('nix-build', '--out-link', work / f'{name}-{attr}', *args))


def verify(report, version):
    if not (report['version'].startswith(version + '.') and report['stateVersion'] == '25.05'
            and report['arch'] == 'aarch64-linux' and not report['secrets']
            and not report['certificates'] and not report['authorizedKeys']
            and not report['sharedDirectories'] and not report['mountHostNixStore']
            and report['useNixStoreImage'] and report['networkingOptions'] == [
                '-netdev hubport,id=isolated,hubid=0', '-device virtio-net-pci,netdev=isolated']):
        raise SystemExit('VM version, platform or isolation check failed')


def build(work, evaluate_only):
    prepare(work)
    for name, version in VERSIONS.items():
        report = nix(work, name, 'inspect')
        verify(report, version)
        closure = output('nix-store', '-qR', report['runner']).splitlines()
        if any(path.endswith(('-https-key.pem', '.age')) for path in closure):
            raise SystemExit('Unexpected credential input in VM derivation')
        print(json.dumps(report, indent=2), flush=True)
    if evaluate_only:
        return
    settings = json.loads(output('nix', '--extra-experimental-features', 'nix-command',
                                 'config', 'show', '--json'))
    if ('aarch64-linux' not in [settings['system']['value'], *settings['extra-platforms']['value']]
            and not settings['builders']['value']):
        raise SystemExit('No aarch64-linux Nix builder. QEMU system emulation alone cannot build guests.')
    systems = {name: nix(work, name, 'system') for name in VERSIONS}
    for name, peer in [('nixos', 'target'), ('target', 'nixos')]:
        runner = nix(work, name, 'vm', systems[peer])
        if (runner / 'system').resolve() != systems[name]:
            raise SystemExit('Runner and guest differ')


def run(work, phase):
    step = PHASES.index(phase)
    state = work / 'passed'
    done = state.read_text().splitlines() if state.exists() else []
    if done != list(PHASES[:step]):
        raise SystemExit('Unexpected phase order; never skip a failed check')
    name, peer = ('target', 'nixos') if phase in ('target', 'rollback', 'final') else ('nixos', 'target')
    runner, = (work / f'{name}-vm/bin').glob('run-*-vm')
    disk = work / 'guest.qcow2'
    if disk.exists() != bool(step):
        raise SystemExit('Unexpected disk state; use a fresh rehearsal workspace')
    boot = (work / f'{name}-system').resolve(strict=True)
    other = (work / f'{peer}-system').resolve(strict=True)
    if (runner.parent.parent / 'system').resolve() != boot:
        raise SystemExit('Guest profile mismatch')
    # Never inherit QEMU_OPTS, QEMU_NET_OPTS, shared-directory or kernel overrides.
    with tempfile.TemporaryDirectory(dir=work) as tmp, (work / f'{phase}.log').open('xb') as log:
        env = {'HOME': tmp, 'TMPDIR': tmp, 'PATH': '/run/current-system/sw/bin',
               'NIX_DISK_IMAGE': str(disk), 'QEMU_KERNEL_PARAMS': f'rehearsal={phase} peer={other}'}
        subprocess.run(['timeout', '--kill-after=30s', '90m', runner], env=env, cwd=work,
                       stdin=subprocess.DEVNULL, stdout=log, stderr=subprocess.STDOUT, check=True)
    trace = (work / f'{phase}.log').read_bytes()
    if f'REHEARSAL_PASS:{phase}'.encode() not in trace or b'REHEARSAL_FAILED' in trace:
        raise SystemExit(f'Guest did not pass; inspect {phase}.log')
    if not step:
        shutil.copyfile(disk, work / 'baseline.qcow2')
    with state.open('a') as result:
        print(phase, file=result)


if __name__ == '__main__':
    os.umask(0o077)
    parser = argparse.ArgumentParser()
    parser.add_argument('work', type=Path)
    parser.add_argument('action', choices=['eval', 'build', *PHASES])
    args = parser.parse_args()
    workspace = args.work.resolve(strict=True)
    if args.action in ('eval', 'build'):
        build(workspace, args.action == 'eval')
    else:
        run(workspace, args.action)
