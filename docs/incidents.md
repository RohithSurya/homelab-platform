# Incidents

Short, blameless notes on what broke and what changed.

## A database upgrade rolled back seven times

**What happened.** An update moved the LLM tracing stack to a new major version of Postgres, which refuses a data folder written by the old one. The deploy failed and rolled back 7 times over 12 days.

**Impact.** None for users. The old version kept running.

**Change.** The major version is pinned, and database majors now need a person (`reference/renovate.json`).

## The nightly backup failed silently for six days

**What happened.** The backup job and its failure alert both depended on the same checkout step. When checkout failed, so did the alert.

**Impact.** No data loss, but six days without a fresh backup.

**Change.** The alert fetches what it needs on its own if checkout is what failed (`reference/workflows/nightly.yml`).

## A vanishing file rolled back a healthy deploy

**What happened.** The pre-deploy backup read a SQLite `-shm` file just as the application deleted it, and `tar` failed.

**Impact.** One deploy rolled back for no good reason.

**Change.** Those files are rebuilt on open, so backups skip them, and reads retry (`deploy/backup.sh`).

## A config change that never arrived

**What happened.** `rsync` replaces a changed file by renaming a new one over it. A container that mounts that single file keeps the old one open, so CrowdSec went on using an old whitelist after a deploy had updated it.

**Impact.** The deploy was green, but one new rule wasn't active.

**Change.** Files are updated in place (`rsync --inplace`), and a post-deploy hook reloads the services that read them.

## A release with one image missing

**What happened.** A minor Immich release shipped its server image without the matching machine learning image. CI passed, the update merged itself, and every deploy failed and rolled back.

**Impact.** None for users. Deploys of that stack were blocked.

**Change.** CI checks that every `ghcr.io` image used in production exists. Only a definite "not found" fails the check, so a registry hiccup doesn't block a change.

## One log file grew by 300 MB in six days

**What happened.** Docker's default log driver has no size limit.

**Impact.** Disk pressure on a small machine.

**Change.** Every service has a log cap, and CI fails any service without one.
