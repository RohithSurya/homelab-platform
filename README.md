# homelab-platform

The GitOps pipeline and public edge behind my self-hosted services. Every change is a pull request, every deploy is tested, and a failed deploy rolls itself back.

## Why this is a public copy

This is a public copy of a private repository. The private one runs my home, so it holds my real domain, network addresses, firewall exceptions and personal services, and it stays private for security. I made this copy so the engineering can be read and reused without exposing any of that.

Domains, addresses and host names here are placeholders, some personal services are left out, and the history starts fresh.

## How a change ships

```mermaid
flowchart LR
  PR[Pull request] --> CI[CI checks]
  CI --> M[Merge to main]
  M --> P[Plan: which stacks changed]
  P --> V[Render .env from the vault]
  V --> I[Build images]
  I --> B[Back up the running stack]
  B --> U[Start, wait for healthy]
  U --> S{Smoke tests}
  S -- pass --> D[Record commit as last good]
  S -- fail --> R[Roll back to last good, send alert]
```

| Step | File | What it does |
|---|---|---|
| CI | `deploy/ci-checks.sh` | Runs shellcheck and actionlint, then validates every compose file, the Caddy config and the log agent configs. Needs no secrets. |
| Plan | `deploy/plan.sh` | Picks the enabled stacks and the machine each one runs on. |
| Deploy | `deploy/deploy.sh` | Copies files, renders secrets, builds, backs up, starts and tests one stack. |
| Secrets | `deploy/envvault.py` | Fills `env.tpl` placeholders from Bitwarden Secrets Manager. The repository holds only names. |
| Backup | `deploy/backup.sh`, `deploy/mirror.sh` | Takes a snapshot before each deploy and every night, then copies it to a second machine. |
| Test | `deploy/smoke.sh` | Sends real requests to the running stack, including checks that locked doors are locked. |
| Roll back | `deploy/rollback.sh` | Redeploys the last commit that passed. Databases are never restored automatically, because that would drop newer writes. |

## The public edge

Only port 443 is forwarded from the internet, to one machine.

```mermaid
flowchart LR
  I((Internet)) -->|443 only| C[Caddy: TLS]
  C --> G[Country filter]
  G --> W[WAF: CrowdSec AppSec]
  W --> A[Immich, Nextcloud]
  C -. access logs .-> F[fail2ban and CrowdSec]
  F -. bans .-> FW[Host firewall]
  L((LAN or VPN)) --> C
  C --> T[Grafana, Langfuse]
```

- CI fails if a public site doesn't import both the country filter and the WAF.
- Before the WAF went live, I replayed 23,167 real requests through it. It would have blocked 659, every one a scanner probe.
- If the WAF engine is down, requests pass instead of every site failing. A smoke test sends a probe on each deploy and fails if it isn't blocked, so a broken WAF doesn't go unnoticed.
- Admin tools answer only LAN and VPN clients.

## Stacks

| Stack | What it is |
|---|---|
| `exposer` | Caddy, CrowdSec and fail2ban |
| `logging`, `log-agent` | Loki, Grafana and Alloy: 90 days of logs from every machine, with alerts for silent hosts and failed logins |
| `langfuse` | Traces for every LLM call my agents make, with a relay that fixes token counts and strips account details, and a 90-day retention job |
| `immich`, `nextcloud` | Example applications: photos and files |

## First month in production

| | Runs | Outcome |
|---|---:|---|
| CI | 146 | 134 passed |
| Deploy | 85 | 52 succeeded, 10 failed, 23 superseded by a newer deploy |
| Automatic rollbacks | 8 | 7 were the same database upgrade |

What went wrong, and what changed afterwards: [docs/incidents.md](docs/incidents.md).

## Run the checks

You need Docker with Compose, Python 3 and Bash.

```bash
deploy/ci-checks.sh
```

The deploy and nightly workflows are in `reference/`, outside `.github/workflows`, so they never run here. They need self-hosted runners, and those belong with a private repository: in a public one, a fork's pull request could run its own code on the machine.

## Limits

- Three machines and one operator. There are no uptime figures, because I haven't defined SLOs.
- The CrowdSec firewall bouncer image is arm64 only.
- This copy is for reading and reuse. It passes CI, but it hasn't been deployed as it stands.

## License

[MIT](LICENSE). One file is adapted from Langfuse; see [NOTICE.md](NOTICE.md).
