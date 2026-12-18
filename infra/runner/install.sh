#!/usr/bin/env bash
# install.sh <server|edge> <registration token>
# Builds the runner image on this machine and starts it as a container (restart: unless-stopped).
# Get a token (valid 1 h) with:
#   gh api -X POST repos/$GITHUB_REPO/actions/runners/registration-token --jq .token
# Re-running replaces the container; the registration in the gh-runner-state volume is kept.
# Use self-hosted runners with PRIVATE repositories only: in a public one, a fork's pull request
# could run its own code on this machine.
set -euo pipefail
: "${GITHUB_REPO:?set GITHUB_REPO=<owner>/<private repo>}"
host=${1:?usage: install.sh <server|edge> <token>}; token=${2:-}
cd "$(dirname "$0")"
case $host in
  server) labels=server,prod; mounts=(-v /srv/homelab:/srv/homelab -v /mnt:/mnt) ;;
  edge)   labels=edge,prod;   mounts=(-v /srv/homelab:/srv/homelab -v "$HOME/backups/homelab:$HOME/backups/homelab") ;;
  *) echo "host must be server or edge"; exit 1 ;;
esac
work=$HOME/.homelab-runner/work                 # same path inside the container (see entrypoint)
mkdir -p "$work"; [ "$host" = edge ] && mkdir -p "$HOME/backups/homelab"
mounts+=(-v "$work:$work")
tok_file=$HOME/.config/homelab/bws_token        # this machine's Bitwarden machine-account token
[ -f "$tok_file" ] && mounts+=(-v "$tok_file:/run/secrets/bws_token:ro")

docker build -q -t homelab-runner:latest . >/dev/null
# stop gracefully: a killed runner leaves its session on GitHub for minutes, and jobs queued
# meanwhile get stuck on it
docker stop -t 60 gh-runner >/dev/null 2>&1 || true
docker rm gh-runner >/dev/null 2>&1 || true
docker run -d --name gh-runner --restart unless-stopped --network host \
  -e RUNNER_URL="https://github.com/$GITHUB_REPO" -e RUNNER_NAME="$host" -e RUNNER_LABELS="$labels" \
  -e RUNNER_TOKEN="$token" -e RUN_AS_UID="$(id -u)" -e DOCKER_GID="$(getent group docker | cut -d: -f3)" \
  -e HOMELAB_HOST="$host" -e RUNNER_WORK="$work" -e BWS_TOKEN_FILE=/run/secrets/bws_token \
  -v /var/run/docker.sock:/var/run/docker.sock -v gh-runner-state:/state "${mounts[@]}" \
  --log-opt max-size=10m --log-opt max-file=3 \
  --label autoheal=false homelab-runner:latest >/dev/null
sleep 15; docker logs --tail 5 gh-runner
