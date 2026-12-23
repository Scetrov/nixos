# Scheduled ClamAV scanning

The scheduled scan runs against `/home/scetrov` at 03:15 with up to 45 minutes
of randomized delay. It uses clamd's configured exclusions and the package's
default scan limits. Limit alerts remain enabled: a limit finding indicates
incomplete coverage, not a malware signature. No limits or exclusions were
changed in response to issue #52; raising limits requires a separate review of
the host's workload, scan duration and resource budget.

Inspect `journalctl -u clamdscan.service` for the original scanner output and
its actionable summary. Signature and limit counts are **finding lines**, not
unique files; warning/error counts are output lines, not necessarily distinct
paths. A signature finding requires investigation; a limit finding or warning
requires coverage investigation. The service preserves nonzero scanner exits
and also fails if the scanner reports a finding or warning with a zero exit.
An unexplained nonzero exit must not be treated as a clean scan. A successful
scan does not prove that every possible file or content type was covered.

The reported `cli_realpath: Invalid arguments` warnings have not yet been
reproduced or attributed. A harmless local test confirmed the configured
scanner reports a signature, a size-limit finding and a missing input path;
a dangling symlink within the scanned directory was silently skipped. This
fixture does not establish the cause of the production warnings or prove full
coverage of the production tree. After deployment, inspect the next scheduled
scan and investigate remaining warnings with non-sensitive fixtures before
changing the scope or limits.
