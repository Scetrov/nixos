# Bullit KRdp remote desktop

Bullit's remote desktop uses KRdp on TCP 3389; Xfce and XRDP are no longer configured. SSH is the recovery path.
SDDM automatically logs `scetrov` into Plasma Wayland. A user service requests
and checks the screen lock before starting KRdp in exclusive remote-access
mode. Auto-login creates a brief potentially unlocked startup window; it is not
a substitute for physical security. If locking fails, the KRdp service does not
start. Keep SSH available for recovery. Restarting KRdp during a session can
leave the desktop unlocked; explicitly lock it and verify the lock after a
restart. In the direct Plasma backend test, the session also remained unlocked
after the client disconnected; lock it manually with
`busctl --user call org.freedesktop.ScreenSaver /ScreenSaver org.freedesktop.ScreenSaver Lock`
and verify using the same interface's `GetActive` method. The startup lock check
is not a continuous lock guarantee.

KRdp uses the system user's password and a separate server certificate issued
by Bullit's existing XRDP private CA. The existing CA certificate, names and
CRL publication endpoint documented in [xrdp.md](xrdp.md) apply. The separate
key is readable by the `krdp-tls` group, which includes `scetrov`; the former XRDP key
is not shared. The `krdp-tls-renew` service uses the same locked issuer ledger
and publishes the CRL and recovery backup before activating a new certificate.
Its daily timer renews the pair; restart the KRdp user service after a renewal
so it picks up the new certificate. Failures leave the preceding pair in place.

Connect to `bullit`, `bullit.net.scetrov.live`, or `10.229.10.10` with the CA
trusted and hostname validation enabled. FreeRDP has reported an untrusted
issuer even after the individual certificate was accepted; configure the CA in
the client trust store rather than bypassing verification. KRdp uses the XDG
Desktop Portal backend without `--plasma`. After the per-user permission grant
below, MSTSC displayed the Plasma lock screen and the operator logged in successfully. Exclusive mode
disables host displays and creates virtual displays. The client confirmed that resizing changes the remote resolution.
The custom service skips the [KDE settings module's portal permission grant](https://github.com/KDE/krdp/blob/v6.8.4/src/kcm/kcmkrdpserver.cpp#L190-L195).
On a fresh Bullit user profile, explicitly authorize unattended capture and input
for KRdp only, as `scetrov` on Bullit with the user bus available:

```sh
ansible localhost -i localhost, -c local -m ansible.builtin.command -a 'busctl --user call org.freedesktop.impl.portal.PermissionStore /org/freedesktop/impl/portal/PermissionStore org.freedesktop.impl.portal.PermissionStore SetPermission sbssas kde-authorized true remote-desktop org.kde.krdpserver 1 yes'
busctl --user call org.freedesktop.impl.portal.PermissionStore /org/freedesktop/impl/portal/PermissionStore org.freedesktop.impl.portal.PermissionStore Lookup ss kde-authorized remote-desktop
```

This is persistent per-user state, not a grant reapplied on every startup.
Reconnect to start a new portal request. A missing entry coincided with a black
screen and `Tried to make uncreated stream active`; verify capture from MSTSC.

Bullit is a Hyper-V VM using
`hyperv_drm` with no render node; KRdp reports that hardware encoding is not
automatically selected.

Bullit's `krdp-test-server` sets `KRDP_DISABLE_H264=1` to negotiate RDP
Progressive graphics instead of AVC420. With KRdp 6.8.4, MSTSC disconnected
at 5120×2160 and 5120×1600 with H.264, while 3840×1620 worked. Verify both
native fullscreen and reconnect after the change. A client that does not
advertise Progressive may fail negotiation. To restore automatic codec selection,
remove only that environment setting and its test assertion, redeploy Bullit,
then restart the user service with the lock precautions above.

Keep the KRdp virtual display at 100% Plasma scaling: at 150%, scaling persisted
across reconnect but pointer clicks were offset; returning to 100% restored
alignment. KWin saves the output setting in the user's
`~/.config/kwinoutputconfig.json`; this user-managed state is not provisioned by
NixOS automation. Persistence after reboot has not been verified.

Upstream [KRdp bug 528161](https://bugs.kde.org/show_bug.cgi?id=528161)
reports similar pointer drift with scaling and the `--plasma` backend, but on
a mirrored physical display rather than this virtual display. It is marked
RESOLVED INTENTIONAL: a maintainer said the `--plasma` path is being retired and
should not be used even in 6.8. The reporter found the issue disappeared using
the stock service, but did not isolate the responsible override. This is not a
confirmed root cause for Bullit. [Bug 526783](https://bugs.kde.org/show_bug.cgi?id=526783)
describes a different virtual-monitor pointer defect and is marked FIXED; do not
assume that fix addresses the observed fractional-scaling offset. The pointer offset was observed with `--plasma`. Pointer alignment at 150%
after reconnect has not been tested with the portal backend.

## Ghostty activation

If the launcher reports a remote peer failure, check `journalctl --user -u
app-com.mitchellh.ghostty.service` for `Gtk: Failed to open display`. On Bullit
the user manager lost `WAYLAND_DISPLAY` while Plasma remained active. The
`plasma6.nix` Ghostty drop-in refreshes `%t/ghostty-plasma.env` before each
service start using only the running Plasma shell's numbered, user-owned Wayland
socket. It does not change the shared session environment. The drop-in also
leaves PATH unset so Ghostty inherits the user manager's login PATH rather than
a restricted Nix store tool list. Check `systemctl --user cat
app-com.mitchellh.ghostty.service` for the drop-in and `systemctl --user
show-environment` for the manager's PATH. Test a fresh launch after logout or
reboot; opening a window in an existing instance does not exercise the startup
hook. In the new terminal, verify `command -v nvim sudo nixos-rebuild`.

## Rollback

Removing `krdp.nix` disables KRdp and its issuer secrets; it does not restore
XRDP. A reboot or a new SDDM session is needed to end the auto-logged-in desktop.
Coordinate certificate revocation through [xrdp.md](xrdp.md); disabling KRdp
does not revoke its certificate automatically. The old XRDP key and issuer
state are not automatically deleted; retain the reserved `xrdp` GID until the
old key is retired securely.
