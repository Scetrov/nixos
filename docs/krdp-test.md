# Bullit KRdp test

This temporary test replaces Bullit's XRDP listener with KRdp on TCP 3389.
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
key is readable by the `krdp-tls` group, which includes `scetrov`; the XRDP key
is not shared. The `krdp-tls-renew` service uses the same locked issuer ledger
and publishes the CRL and recovery backup before activating a new certificate.
Its daily timer renews the pair; restart the KRdp user service after a renewal
so it picks up the new certificate. Failures leave the preceding pair in place.

Connect to `bullit`, `bullit.net.scetrov.live`, or `10.229.10.10` with the CA
trusted and hostname validation enabled. FreeRDP has reported an untrusted
issuer even after the individual certificate was accepted; configure the CA in
the client trust store rather than bypassing verification. The Plasma capture
backend (`--plasma`) works in the initial test; the portal backend produced a
black window. Exclusive mode disables host displays and creates virtual
displays. The client confirmed that resizing changes the remote resolution.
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

To revert declaratively, remove the `krdp.nix` import from Bullit's device
configuration and deploy the targeted NixOS configuration. A reboot or a new
SDDM session is needed to end the auto-logged-in desktop. Existing XRDP
configuration remains in place. Coordinate any certificate revocation through
the issuer workflow in [xrdp.md](xrdp.md); disabling the test does not revoke
its certificate automatically.
