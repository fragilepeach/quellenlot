#!/usr/bin/env bash
# Run on the Fedora Docker host, never from a job on the runner being migrated.
set -euo pipefail

slot=${1:-}
case "$slot" in
  1|2) ;;
  *) echo "Usage: sudo bash $0 {1|2}" >&2; exit 2 ;;
esac
name="github-runner-quellenlot-persistent-$slot"
runner="quellenlot-persistent-$slot"
volume="quellenlot-runner-state-$slot"
image="ghcr.io/actions/actions-runner:latest"
socket=/var/run/docker.sock

docker info >/dev/null
test -S "$socket"
if docker container inspect "$name" >/dev/null 2>&1; then
  echo "Existing container $name; leaving its registration untouched."
  docker start "$name" >/dev/null
else
  docker pull "$image"
  docker volume create "$volume" >/dev/null
  docker run -d --name "$name" --init --restart unless-stopped \
    --group-add "$(stat -c '%g' "$socket")" \
    --mount "type=bind,source=$socket,target=$socket" \
    --mount "type=volume,source=$volume,target=/home/runner" \
    --entrypoint /bin/bash "$image" \
    -c 'set -eu; cd /home/runner; until test -f .runner && test -f .credentials && test -f .credentials_rsaparams && test -f .provisioned; do sleep 2; done; exec ./run.sh'
fi

# Never print credentials or place a registration token in container environment.
if docker exec "$name" bash -c 'cd /home/runner; test -f .runner && test -f .credentials && test -f .credentials_rsaparams && test -f .provisioned'; then
  echo "Persistent registration exists; no registration requested."
elif docker exec "$name" bash -c 'cd /home/runner; test -e .runner || test -e .credentials || test -e .credentials_rsaparams || test -e .provisioned'; then
  echo "Incomplete registration in $volume; investigate manually; refusing to overwrite." >&2
  exit 1
else
  read -r -s -p "Fresh Quellenlot runner registration token: " token </dev/tty
  printf '\n' >&2
  test -n "$token"
  printf '%s\n' "$token" | docker exec -i "$name" bash -c '
    set -eu
    cd /home/runner
    IFS= read -r token
    ./config.sh --unattended --url https://github.com/fragilepeach/quellenlot --token "$token" --name "$1" --labels docker,quellenlot --work _work
    touch .provisioned
  ' bash "$runner"
  unset token
fi
echo "Check GitHub for $runner, then docker logs --tail 60 $name."
echo "Do not remove the previous runner until the replacement is verified."
