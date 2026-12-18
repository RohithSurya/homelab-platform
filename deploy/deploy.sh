#!/usr/bin/env bash
# deploy.sh <stack> [--dry-run] [--if-changed] [--src DIR] [--sha SHA] [--no-backup]
#
# Copies stacks/<stack> to $DEPLOY_BASE/<stack> (runtime state listed in the stack's .gitignore
# is never touched), renders .env from Bitwarden, backs up, builds and starts the stack, then
# runs smoke.sh. Exit != 0 means the caller should run rollback.sh.
# --dry-run: everything up to and including image builds, into $DEPLOY_BASE/.dryrun/<stack>,
#            nothing is started or stopped (works for stacks not enabled yet).
# --if-changed: do nothing when stacks/<stack> is unchanged since the last good deploy (.deployed).
set -euo pipefail
. "$(dirname "$0")/lib.sh"

stack=${1:?usage: deploy.sh <stack> [--dry-run] [--src DIR] [--sha SHA] [--no-backup]}; shift
dry=0; backup=1; if_changed=0; src="$REPO/stacks/$stack"; sha=$(git -C "$REPO" rev-parse HEAD)
while [ $# -gt 0 ]; do
  case $1 in
    --dry-run) dry=1 ;;
    --no-backup) backup=0 ;;
    --if-changed) if_changed=1 ;;
    --src) src=$2; shift ;;
    --sha) sha=$2; shift ;;
    *) die "unknown option $1" ;;
  esac
  shift
done

target "$stack"
[ "$T_HOST" = "$HOMELAB_HOST" ] || die "$stack deploys on $T_HOST, this is $HOMELAB_HOST"
[ "$T_ENABLED" = yes ] || [ "$dry" = 1 ] || die "$stack is not enabled in deploy/targets (cutover not done yet)"
[ -d "$src" ] || die "no source folder $src"

dir="$DEPLOY_BASE/$stack"
[ "$dry" = 1 ] && dir="$DEPLOY_BASE/.dryrun/$stack"
if [ "$if_changed" = 1 ] && [ "$dry" = 0 ] && [ -f "$dir/.deployed" ]; then
  last=$(cat "$dir/.deployed")
  if git -C "$REPO" cat-file -e "$last^{commit}" 2>/dev/null \
     && git -C "$REPO" diff --quiet "$last" "$sha" -- "stacks/$stack"; then
    log "$stack unchanged since ${last:0:7} -- nothing to deploy"
    exit 0
  fi
fi
mkdir -p "$dir"
log "$stack @ ${sha:0:7} -> $dir ($T_ENV$([ "$dry" = 1 ] && echo ', DRY RUN'))"

# 1. files. The stack's .gitignore lists its runtime state; rsync neither copies nor deletes it.
# --inplace: a changed file keeps its inode. Without it rsync writes a temp file and renames it
# over the old one, and a container that bind-mounts that single FILE (exposer's Caddyfile,
# CrowdSec's parser/AppSec files) keeps seeing the old inode forever -- a reload in post-deploy.sh
# then re-reads stale config. Found when CrowdSec
# kept running an old whitelist after a deploy that had added a rule to it.
#
# Runtime state must survive the delete step in BOTH directions. rsync judges deletions by the
# receiver's own .gitignore, so after a rollback had written back an older .gitignore, the next deploy
# tried to delete a newer service's state dir (only root ownership saved its database); a rollback
# itself would delete it the same way. So: protect ('P') every path the deployed copy's
# current .gitignore lists, and --delete-after makes the incoming .gitignore count too -- the union is kept.
protect=$(mktemp)
if [ -f "$dir/.gitignore" ]; then
  sed -n 's/^[[:space:]]*\([^#[:space:]][^[:space:]]*\)[[:space:]]*$/P \1/p' "$dir/.gitignore" > "$protect"
fi
rsync -a --inplace --delete --delete-after --filter="merge $protect" --filter=':- .gitignore' \
  --exclude=/.env --exclude=/.deployed --exclude=/.previous "$src/" "$dir/"
rm -f "$protect"

# 2. secrets
python3 "$DEPLOY_DIR_SELF/envvault.py" render "$dir/env.tpl" "$dir/.env.new"
mv "$dir/.env.new" "$dir/.env"; chmod 600 "$dir/.env"

read -r -a args <<<"$(compose_args "$dir" "$T_ENV")"
dc() { docker compose "${args[@]}" "$@"; }
dc config -q
log "compose config valid"

# 3. images (local builds are tagged with the commit as well, so a rollback can find them)
if dc config --format json | python3 -c 'import json,sys; sys.exit(0 if any("build" in s for s in json.load(sys.stdin)["services"].values()) else 1)'; then
  dc build --pull
fi
if [ "$dry" = 1 ]; then
  dc pull --quiet --ignore-buildable 2>/dev/null || dc pull --quiet --ignore-pull-failures || true
  log "dry run OK: config valid, images built/pulled, nothing started"
  exit 0
fi

# 4a. stack hook: what compose can't do itself, before the backup (which tars these dirs).
# Example: create new bind-mount dirs owned by the service user -- Docker would make them root's.
if [ -x "$dir/pre-up.sh" ]; then
  log "running $stack/pre-up.sh"
  "$dir/pre-up.sh"
fi

# 4. backup what is running now
if [ "$backup" = 1 ] && [ -n "$(dc ps -q 2>/dev/null)" ]; then
  "$DEPLOY_DIR_SELF/backup.sh" "$stack" "$dir" "$sha"
fi

# 5. start
dc up -d --remove-orphans --wait --wait-timeout 600

# 6. stack hook: services that only re-read bind-mounted config on reload (exposer: Caddy, fail2ban)
if [ -x "$dir/post-deploy.sh" ]; then
  log "running $stack/post-deploy.sh"
  "$dir/post-deploy.sh"
fi

# 7. checks
# A rollback passes the rolled-back version's smoke.sh: the current one checks services that
# version doesn't have (that once failed the rollback of a healthy stack).
"${SMOKE_SH:-$DEPLOY_DIR_SELF/smoke.sh}" "$stack"

[ -f "$dir/.deployed" ] && cp "$dir/.deployed" "$dir/.previous"
echo "$sha" > "$dir/.deployed"
log "$stack deployed @ ${sha:0:7}"
