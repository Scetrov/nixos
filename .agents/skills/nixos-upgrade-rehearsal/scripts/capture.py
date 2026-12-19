#!/usr/bin/env python3
"""Materialise only repository-matched Fyne inputs. Never export /etc or secrets."""
import hashlib
import json
import os
from pathlib import Path
import re
import subprocess
import sys

FILES = Path(__file__).resolve().parents[4] / 'src/roles/nixos/files'
SSH = ['ssh', '-oBatchMode=yes', '-oStrictHostKeyChecking=yes', '-oConnectTimeout=10', 'scetrov@fyne']
MODULES = ('alloy audio clamav locale maintenance pkgs podman programs security user-scetrov zsh '
           'blocky bootstrap-dns grafana-edge-monitor local-networking user-scetrov-syncthing').split()


def output(*args):
    return subprocess.check_output(args, text=True).strip()


def inputs():
    root = FILES / 'etc/nixos'
    paths = [f'modules/{name}.nix' for name in MODULES] + ['pkgs/rust-1_99.nix']
    return {
        'configuration.nix': (root / 'aarch64-configuration.nix.j2').read_bytes().replace(
            b'{{ nixos_install_version }}', b'25.05'),
        'device-configuration.nix': (FILES / 'device-configuration/fyne.nix').read_bytes(),
        'hardware-configuration.nix': (FILES / 'hardware-configuration/raspberry-pi-4.nix').read_bytes(),
        **{name: (root / name).read_bytes() for name in paths},
    }


def checked_sources(files, remote):
    expected = '\n'.join(f'{hashlib.sha256(data).hexdigest()}  {name}' for name, data in files.items())
    if expected != remote:
        raise SystemExit('Fyne differs from the reviewed repository inputs; inspect drift before continuing')
    return expected


def channel(work, name):
    # Only transfer the public Nix channel, never an arbitrary remote store path.
    path = Path(output(*SSH, f'readlink -f /nix/var/nix/profiles/per-user/root/channels/{name}'))
    suffix = 'nixos-26.05' if name == 'nixos' else name
    if not re.fullmatch(r'/nix/store/[a-z0-9]{32}-' + suffix + '/' + name, str(path)):
        raise SystemExit(f'Unexpected channel path: {path}')
    if not path.is_dir():
        dest = work / suffix
        expected = output(*SSH, f'nix-store -q --hash {path.parent}')
        with subprocess.Popen([*SSH, f'nix-store --dump {path.parent}'], stdout=subprocess.PIPE) as proc:
            subprocess.run(['nix-store', '--restore', dest], stdin=proc.stdout, check=True)
            if proc.wait() != 0:
                raise SystemExit('Channel transfer failed')
        if 'sha256:' + output('nix-hash', '--type', 'sha256', '--base32', dest) != expected:
            raise SystemExit('Channel hash mismatch')
        # A content-addressed import has a different store basename than the
        # channel derivation, but must have the identical NAR hash.
        path = Path(output('nix-store', '--add', dest)) / name
        if output('nix-store', '-q', '--hash', path.parent) != expected:
            raise SystemExit('Channel store hash mismatch')
    return path


def main(work):
    os.umask(0o077)
    work.mkdir(mode=0o700)
    files = inputs()
    version = output(*SSH, 'hostname; uname -m; nixos-version').splitlines()
    if version[:2] != ['fyne', 'aarch64'] or not version[2].startswith('26.05.'):
        raise SystemExit('Expected Fyne on aarch64 NixOS 26.05')
    hashes = checked_sources(files, output(*SSH, 'cd /etc/nixos && sha256sum ' + ' '.join(files)))
    (work / 'sources.sha256').write_text(hashes + '\n')
    for name, data in files.items():
        dest = work / 'source' / name
        dest.parent.mkdir(parents=True, exist_ok=True)
        dest.write_bytes(data)
    target = Path(output('nix-instantiate', '--find-file', 'nixpkgs')).resolve()
    if (target / '.version').read_text().strip() != '26.11':
        raise SystemExit('Select a reviewed NixOS 26.11 channel as local <nixpkgs>')
    channels = {name: channel(work, name) for name in ['nixos', 'nixos-unstable', 'agenix']}
    if (channels['nixos'] / '.git-revision').read_text().strip()[:12] not in version[2]:
        raise SystemExit('Fyne channel and running generation differ; reconcile before rehearsal')
    channels['target'] = target
    for name, path in channels.items():
        # Keep the exact store inputs alive across weekly collection.
        subprocess.run(['nix-store', '--realise', path.parent, '--add-root', work / (name + '-root')], check=True)
    (work / 'channels.json').write_text(json.dumps(channels, default=str, indent=2) + '\n')
    print(version[2], 'verified; workspace:', work)


if __name__ == '__main__':
    main(Path(sys.argv[1]).resolve())
