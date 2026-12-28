# GitHub Repository Observability

This service exports repository-level maintenance and supply-chain signals for the `Scetrov`, `RichardSlater` and `frontier-reapers` GitHub owners into the existing Prometheus/Mimir/Grafana path.

## GitHub App prerequisites

Create one read-only GitHub App and install it for the repositories that should be monitored under all three owners.

Required repository permissions:

- **Metadata:** read-only. Required for repository inventory and installation repository discovery.
- **Pull requests:** read-only. Required for open pull request backlog and oldest open pull request age.
- **Issues:** read-only. Required to count open issues created in the last seven days in private repositories. After adding it to an existing App, approve the permission update for all owner installations; public-only success is not complete estate coverage.
- **Contents:** read-only. Required to resolve literal `main` to its current commit and distinguish an absent branch from unavailable access.
- **Checks:** read-only. Required for GitHub Actions and other App check-run results on that commit.
- **Commit statuses:** read-only. Required for external CI/status contexts on that commit.
- **Dependabot alerts:** read-only. Required for open Dependabot alert counts and oldest alert age by severity.
- **Code scanning alerts:** read-only. Required for open SARIF/code scanning alert counts and oldest alert age by severity/tool.

The App does not need write permissions, webhook delivery, user OAuth, or personal access tokens. Missing permissions or incomplete installation scope are reported as unavailable coverage metrics, not as healthy zero findings.

Installation requirements:

1. Install the App for the `Scetrov` account repositories to be monitored.
2. Install the App for the `RichardSlater` account repositories to be monitored.
3. Have a `frontier-reapers` organization owner install the **same observability App** for the repositories to be monitored and approve the read-only permissions above. Do not reuse the separate publishing App.
4. Record the numeric App ID in `github_repository_observability_app_id` in `src/secrets.yml`.
5. Generate a private key for the App and store the PEM content in `github_repository_observability_private_key` in `src/secrets.yml`.
6. Deploy secrets through the existing Ansible Vault to age workflow; do not commit generated plaintext, JWTs, installation tokens, or private key content.

## Deployment

The NixOS module is enabled on `habiki` through `scetrov.services.github-repository-observability`. Habiki is configured to collect non-archived, non-fork repositories for `Scetrov`, `RichardSlater` and `frontier-reapers`, with explicit `owner/repository` exclusions available for intentionally noisy repositories.

The exporter listens on `127.0.0.1:9177` and Prometheus scrapes it with job `github-repository-observability`. Collection runs in the background every 15 minutes by default; `/metrics` serves the last cached result and does not call GitHub during scrapes.

## Coverage and failure semantics

Installation visibility bounds discovery; pagination and declarative inclusion
policy decide the estate, not a hardcoded snapshot. Aggregate by bounded owner,
repository, severity and tool dimensions. Do not use alert titles, arbitrary
URLs, CVEs, package names, rule IDs or branches as unbounded metric labels.
Use repository links for detailed remediation instead.

The GitHub Repository Health dashboard and platform risk summary use retained
Mimir metrics. The Open PRs, Dependabot Alerts and Code Quality Alerts
by-repository charts show only repositories with a positive count for that
chart. Alert charts retain the severity breakdown for those repositories.
A missing permission, disabled scanner, exhausted rate limit or collection
failure is unknown coverage, not zero alerts. Review source
availability, last-success age and collection duration/rate-limit metrics along
with backlog/severity counts. Rollback disables the service/scrape and removes
its dashboard resources through automation; App revocation is a separate action
and retained observability history is not purged.

## GitHub Open Issues 7d

The platform overview's **GitHub Open Issues 7d** card sits immediately left of
**GitHub Open PRs**. Repository Health's **Issues and Main Failures by Repository**
table shows the same count per repository. It counts issues created in the last
seven days that are still open as of collection, by any author, in monitored
repositories owned by `RichardSlater`, `Scetrov` or `frontier-reapers`. It
excludes closed issues, older open issues and pull requests, and retains the
existing App visibility, fork/archive and repository-exclusion policy.

The collector requests `state=open` and uses one fixed seven-day anchor per
15-minute poll. The repository Issues API uses `since` for *updated* time, so
the collector pages the results, confirms each counted issue is open, and filters
`created_at` locally to the inclusive window, deduplicating issue numbers. No
issue titles, URLs, authors or issue numbers become metric labels. The
per-repository gauge is a rolling count, not a monotonically increasing
counter; do not apply Prometheus `increase()` to it. The open-only metric uses a
new name so retained samples that counted both open and closed issues cannot
appear in the new dashboards.

A successful empty response emits zero. Missing permissions, disabled issue
access, rate limits, malformed responses and transport failures emit unavailable
`signal="issues"` coverage rather than a synthetic zero. The card requires
inventory from all three owners, issue counts for every inventoried repository,
complete issue-signal coverage, collection success and a last-success age no
older than two configured collection intervals. Otherwise it displays **N/A**,
not a partial total. Counts reflect the last successful provider poll, not every
Grafana refresh.

Validate with:

```sh
python3 -m unittest discover -s src/roles/nixos/tests -p 'test_github_repository_observability.py'
```

For exporter-only deployment, copy the exporter through Ansible, review the
complete host's `nixos-rebuild dry-activate` plan, then switch without channel
updates or blanket container restarts. For this metric change or owner
onboarding, apply both dashboard resources listed below through `scripts/tofu.sh`.
Verify inventory and signal coverage for each owner, the Mimir totals and
snapshots of both dashboards. Until `frontier-reapers` has at least one eligible
App-visible repository, the whole-estate Open Issues 7d and Main Failures cards
show **N/A**. PR, Dependabot and code scanning panels show data from repositories
the collector can access. App
installation and permission changes require owner approval in GitHub; no write
permissions or PAT are needed.
After a collector restart, cards can be temporarily unavailable while the first
provider collection finishes and the next 60-second Prometheus scrape arrives.

On 2026-10-28, before `frontier-reapers` onboarding, both existing installations
were verified with Issues read-only permission.
The targeted NixOS activation restarted only this collector, and OpenTofu updated
only the platform overview. Under the old open-and-closed definition, live
collection and Mimir reported 11 recent issues (Scetrov 11, RichardSlater 0),
with successful issue coverage for all 27 monitored repositories. The rendered overview confirmed the new card immediately left of
Open PRs. Nine issue-collector/dashboard tests and 43 AI-usage regression tests
passed, along with changed-file pre-commit and Grafana schema validation. Counts
and repository scope are dated observations, not a fixed inventory.

## Failing statuses on main

The platform overview's **GitHub Main Failures** card sits immediately left of
**GitHub Open Issues 7d**. It sums failing check runs and commit-status contexts on the
latest commit of the literal `main` branch across the same monitored estate.
It does not count historical runs, failed repositories, or default branches with
a different name. Both status APIs are pinned to one resolved commit SHA per
repository so a branch advancing during collection cannot mix commits.

Commit statuses in `failure` or `error` count as failures. Completed check runs
with `failure`, `timed_out`, `action_required` or `startup_failure` count; success,
pending/in-progress, cancelled, skipped, neutral and stale results do not. The
latest result by ID wins per status context and per check `(App ID, name)`, so
superseded failed attempts are not counted after a successful or pending rerun.
Commit-status contexts and check runs remain distinct signals even if their
names match. Names, commit SHAs and run IDs are never metric labels.

The collector pages both APIs and checks reported totals against unique returned
IDs. Incomplete/changing pagination, malformed/unknown states, mismatched SHAs,
permission/rate-limit failures and transport errors produce unavailable
`signal="main_statuses"` coverage and no count. A branch lookup 404 is not proof
that `main` is absent: a successful branch listing must confirm absence. Confirmed
absence emits `github_repository_main_branch_present = 0`, a zero failure count,
and available `status="no_main"` coverage. It never silently checks `master` or
another default branch. A present branch with no checks/status contexts also has
zero failures; this is not proof that CI is configured.

The overview applies the same whole-estate coverage and two-interval freshness
gates as Open Issues 7d. It uses teal for zero and pink for one or more failures.
Repository Health's per-repository table includes **Open Issues 7d**, **Failing main**
and **Has main**, keeps inventory rows when a single signal is unavailable, and
shows missing values as N/A rather than zero. Each value is individually gated on
its repository's signal availability and collector freshness. Confirmed absent
`main` is explicitly shown as **No**, with zero applicable failures.

Validate both issue and main-status collection with:

```sh
python3 -m unittest discover -s src/roles/nixos/tests -p 'test_github_*.py'
```

Deploy the collector through the targeted Ansible/NixOS procedure above; apply
both `grafana_dashboard.platform_overview` and
`grafana_dashboard.github_repository_health` through `scripts/tofu.sh`. Verify
all repository coverage, per-repository values and the aggregate in Mimir, then
visually inspect snapshots of both dashboards. Adding Contents/Checks access
requires permission approval on all App installations, not new credentials.

On 2026-10-28, Contents, Checks and Commit statuses were verified read-only for
both installations. The collector-only activation restarted no unrelated service,
and OpenTofu updated only these two dashboards. All 27 repositories had complete
main-status coverage: 26 had `main`, one was confirmed absent, and the aggregate
was one failing result in `RichardSlater/dotfiles`. Mimir independently returned
27 per-repository rows with the old Issues 7d count totaling 11 and main failures
totaling one.
Both dashboards and the new table were visually inspected. Automatic-height
rendering of Repository Health initially returned 404; an explicit 1600px height
render succeeded. The 25 GitHub tests, 43 AI-usage regression tests, changed-file
pre-commit checks and both Grafana schema checks passed. These are dated results;
future runs and repository inclusion can change the counts.

## Troubleshoot dashboard HTTP 429s

If a panel reports Grafana status `500` with a downstream `429` and `too many
outstanding requests`, check `mimir.service` in Loki for scheduler warnings. This
is Mimir's shared query queue, not the GitHub App rate limit. Check
`cortex_query_scheduler_queue_length` and the increase in
`cortex_request_duration_seconds_count{route="prometheus_api_v1_query",status_code="429"}`
around the failed refresh.

On Habiki, Mimir defaults to four shards per shardable query instead of sixteen.
For the 20 Repository Health queries, this reduced the observed work per refresh
from 230 to 62 scheduler requests without changing the results or raising the
100-request limit. This setting also affects other dashboards: after activation,
refresh Repository Health and check for new 429s and regressions in query latency
on dashboards that scan more series.

## Key metrics

- `github_repository_info`
- `github_repository_open_pull_requests`
- `github_repository_open_issues_created_last_7_days`
- `github_repository_main_failing_statuses`
- `github_repository_main_branch_present`
- `github_repository_oldest_open_pull_request_age_seconds`
- `github_repository_dependabot_open_alerts`
- `github_repository_dependabot_oldest_open_alert_age_seconds`
- `github_repository_code_scanning_open_alerts`
- `github_repository_code_scanning_oldest_open_alert_age_seconds`
- `github_repository_signal_available`
- `github_repository_observability_collection_success`
- `github_repository_observability_last_success_timestamp_seconds`
- `github_repository_observability_repositories_seen`
- `github_repository_observability_collection_duration_seconds`
- `github_repository_observability_collection_interval_seconds`
- `github_repository_observability_rate_limit_remaining`
- `github_repository_observability_rate_limit_reset_timestamp_seconds`
