---
name: nixos-upgrade-rehearsal
description: Rehearse Fyne’s NixOS 26.05 to 26.11 upgrade and rollback in an isolated ARM64 QEMU VM, or verify its materialised inputs and VM derivations without deploying.
---

Run from the repository root as an unprivileged user on Bullit or a dedicated Linux lab controller, **not Fyne or Habiki**. This is a Fyne-specific profile. Do not substitute another host, use the production inventory, run `play.sh`, access Vault, or enable a network backend. A rehearsal is not permission to deploy.

## 1. Capture and evaluate

Use Nix with local `<nixpkgs>` pointing to the reviewed 26.11 channel, Python 3 and an already trusted SSH host key for `scetrov@fyne`. Use a private local filesystem outside Git with room for two closures, an uncompressed store image, QCOW2 disk and snapshot. Do not use a small tmpfs.

```bash
s="$PWD/.agents/skills/nixos-upgrade-rehearsal/scripts"
w="$(mktemp -d "$HOME/fyne-lab.XXXXXXXX")/run"
python3 -B "$s/capture.py" "$w" && python3 -B "$s/rehearse.py" "$w" eval
```

Stop on any error. Capture compares the deployed files to the reviewed device, hardware, rendered ARM template and imported module/package bytes. It materialises matching local bytes, not arbitrary remote Nix expressions. Only version, hashes, channel paths and missing public channel archives cross SSH. Check `sources.sha256`, `channels.json` and both evaluation reports. Reject drift, unreviewed imports, changed architecture/state version, credentials, shared mounts or network backends. Never work around a mismatch by copying `/etc`, home directories or production data.

## 2. Build and run

Require an approved `aarch64-linux` Nix builder (native, remote, or configured binfmt), Ansible, 4 GiB guest RAM plus host overhead, and adequate disk. Do not configure builders, elevate privileges or use production compute without approval. QEMU TCG on x86 emulates the **running VM**, not the Nix builder. The NixOS QEMU module supplies the runner and QEMU; compatible ARM64 hosts can use KVM.

```bash
ansible-playbook -i localhost, -c local "$s/rehearse.yml" -e "workspace=$w"
```

This localhost-only play substitutes prebuilt profile activation for production channel updates, secret generation and `nixos-rebuild`. Each runner packs both closures into a guest-only store image. A private NIC with no uplink retains `eth0` and both Fyne addresses. No host directory, port forwarding, real credentials or external probes are required. Treat the disk and serial logs as sensitive: the guest generates fresh identities.

## 3. Decide and report

Require play success and exactly `baseline → upgrade → target → rollback → restored → repeat → final` in `$w/passed`. Each phase must power off successfully with its own `REHEARSAL_PASS` in `$w/<phase>.log`. The powered-off baseline is copied to `baseline.qcow2` before mutation. Upgrade and rollback switch the system profile live; subsequent cold boots use the selected kernel/initrd and verify the persisted profile on the same disk. A failure stops progression. Inspect the first failing log, keep the snapshot for diagnosis and start a fresh workspace after corrections. Never edit the ledger to skip steps.

Report both versions, last passing phase, first failure and untested risks. **Evaluation alone is not a passed rehearsal.** Checks cover service state, both addresses, SSH host-key exchange, local and denied DNS answers, Syncthing health and monitoring endpoints. The lab disables production keys/Agenix, automatic upgrades, signature downloads and remote blocklists. It does not prove authenticated SSH, external DNS, live sync, notification delivery, production data migration, channel refresh, Pi firmware, extlinux selection, SD storage or physical Ethernet. Require separate physical recovery and DNS failover checks before any live change.

After evidence review, ask before removing the private workspace, including its Nix GC roots. Do not run system-wide garbage collection.
