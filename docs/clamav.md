# Scheduled ClamAV scanning

The scheduled scan runs against `/home/scetrov` at 03:15 with up to 45 minutes
of randomized delay. It uses clamd's configured exclusions and the package's
default scan limits. Limit alerts remain enabled: a limit finding indicates
incomplete coverage, not a malware signature. No limits or exclusions were
changed in response to issue #52; raising limits requires a separate review of
the host's workload, scan duration and resource budget. The operator accepted
the residual coverage risk and chose to retain this scope; closure of #52 does
not mean the production warnings were explained or every file was scanned.

Inspect `journalctl -u clamdscan.service` for the original scanner output and
its actionable summary. Signature and limit counts are **finding lines**, not
unique files; warning/error counts are output lines, not necessarily distinct
paths. A signature finding requires investigation; a limit finding or warning
requires coverage investigation. The service preserves nonzero scanner exits
and also fails if the scanner reports a finding or warning with a zero exit.
An unexplained nonzero exit must not be treated as a clean scan. A successful
scan does not prove that every possible file or content type was covered.

A read-only, sanitized review of bullit's journal over 30 days found three
scan summaries, approximately 240,000 `cli_realpath: Invalid arguments`
warnings, unsupported-file-type warnings and limit findings. Their volume does
not establish the number of affected files or the cause of the production
warnings. Do not suppress these warnings or exclude paths merely to quiet the
scan.

In ClamAV 1.5.5, an isolated reproduction showed one possible cause: when the
`--multiscan --fdpass` client walk reaches `MaxDirectoryRecursion`, it skips
the directory and its callback calls `cli_realpath` with a null filename before
handling the skip, emitting this warning. See the 1.5.5 source for the
[walk's recursion callback](https://github.com/Cisco-Talos/clamav/blob/clamav-1.5.5/libclamav/others_common.c)
and the [parallel callback](https://github.com/Cisco-Talos/clamav/blob/clamav-1.5.5/clamdscan/proto.c).
The client can still exit zero, even though the skipped subtree was not scanned.
Other callback errors can also
provide a null filename, so the warning alone does not establish that recursion
caused the historical production occurrences. The effective production
recursion setting and callback reasons were not verified. Attribution requires
a separate authorized, sanitized investigation; raising the limit requires
workload and resource review rather than an assumed fix.

The local real-daemon regression fixture runs the scheduled client flags with
an isolated, unofficial harmless signature database and a deliberately low
size limit. It verifies that a signature, an exceeded size limit and a FIFO's
unsupported-file-type warning remain visible in a nonzero scan. A separate
FIFO-only scan verifies the warning produces a nonzero result without signature
or limit findings. A low directory recursion limit reproduces the realpath
warning and skips a nested test signature despite a zero client exit; the
wrapper returns nonzero. It requires `clamd` and `clamdscan` on PATH; otherwise
the test is skipped. The fixture does not prove coverage of the production
tree or attribute its warnings. An earlier local test also found that a dangling
symlink inside an input directory was silently skipped. Investigate remaining
warnings with non-sensitive fixtures before changing the scope or limits.
