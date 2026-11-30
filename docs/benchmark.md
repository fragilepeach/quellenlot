# Quellenlot CPU benchmark: diagnosis, downloads, inference and recovery

The historical benchmark runs from 20–24 November 2026 failed before producing results. Two later jobs ended during their long Docker step with no completed artifact upload; their detailed GitHub job logs are no longer available. A previous job's preserved log shows a TCP timeout while pulling Docker image layers. The Fedora host's runner logs separately show intermittent DNS resolution failures, invalid registration during the outage, and later successful registration. These observations **do not prove** an out-of-memory kill, a specific Docker defect, or that Ollama inference was reached.

## Debugging ledger

| Field | Observation |
| --- | --- |
| Failing invariant | A benchmark must produce a usable request log and metrics artifact, or a terminal failure diagnosis without discarding model downloads |
| Authority | GitHub Actions run/job metadata; the runner's local `_diag/Worker_*` records; Docker daemon/container logs |
| Mechanism being tested | A multi-hour single step loses its artifact upload when the runner process disconnects; network instability also interrupts image and model downloads |
| Strongest alternative | Host sleep/restart, Docker/containerd crash, disk exhaustion, or CPU-model OOM |
| Falsifier | A run stays connected but exits with a reproducible Ollama/model error and fully uploaded diagnostics |
| Expected measurable change | A short preflight run returns diagnostics; a successful model download survives runner restarts; a failed inference leaves per-request files recoverable |
| Change class | Test harness / workflow orchestration, not model-selection or timeout tuning |

## Run the stages in order

Open [Actions → Quellenlot Ollama CPU benchmark](../.github/workflows/ollama-benchmark.yml), choose **Run workflow**, and select:

1. **`diagnose`**: A short check for DNS resolution, HTTPS reachability, disk capacity, container state, and Docker daemon access. It does *not* download models or start inference. Read the resulting `diagnostics.txt` artifact. A failed preflight means repair the host/network before continuing.
2. **`download`**: Select **one** model. The step downloads only that weight and verifies `ollama show`. Re-run as necessary for each of the five models listed in [`config.example.toml`](../config.example.toml). No full benchmark is started, and a four-hour pull timebox (270-minute job budget) accommodates slower connections while preventing indefinite waits. Partial weights are retained in Docker volume `quellenlot-ollama-models`.
3. **`benchmark`**: Select `pool=single` to test the model chosen in `model`, `pool=pair` (default) for Gemma and Ministral, or `pool=full` for all five. Run a single iteration (`repetitions=1`). Only selected models must be cached; missing selected models fail before inference, and the benchmark never pulls weights. Single-model reports are intentionally partial because peer review is unavailable. Two successful models review each other. A complete report applies only to the selected pool, not to the full five-model system. The build reuses the stable `quellenlot-benchmark:local` image. Inspect `requests.json`, `workflow.json`, `review-1.json`, and the SVG/PNG/PDF plots.
4. **`recover`**: If the runner disconnected during a prior execution of this revised workflow, pass its GitHub `RUN_ID-RUN_ATTEMPT` as `archive` (for example `12345678-1`). This copies preserved intermediate results from the `quellenlot-benchmark-results` Docker volume into a new GitHub artifact, without rerunning inference. Older historical jobs from the previous workflow **cannot** be recovered this way.

The runner labels remain `self-hosted`, `linux`, `docker` and `x64`. The workflow runs only when manually dispatched and uses one concurrency group. A benchmark run still may take hours on CPU; **short preflight and model-by-model caching come first**. The Ollama model and results volumes persist independently of benchmark containers. Do not remove these volumes with `docker volume rm` or `docker volume prune`.

The `requests.json` checkpoint is written after every completed HTTP request. A row marked `unvalidated` means Ollama returned HTTP success but Quellenlot had not completed its Pydantic/peer-review validation when the last checkpoint was written. It is not a verified successful assessment.

## When the runner disappears again

Inspect the host **around the actual job end time**, not only the workflow queue timestamp. This matters because the November 24 run was queued for several hours before a runner accepted it.

On the Fedora host:

```bash
sudo docker ps -a --format 'table {{.Names}}\t{{.Status}}'
sudo docker logs --tail 200 github-runner-runner-quellenlot-1
sudo docker logs --tail 200 github-runner-runner-quellenlot-2
sudo journalctl -u docker -u containerd --since '2026-11-24 20:30' --until '2026-11-25 01:00' --no-pager
sudo journalctl -k --since '2026-11-24 20:30' --until '2026-11-25 01:00' --no-pager | grep -Ei 'oom|killed process|out of memory|disk|nvme|error'
journalctl --since '2026-11-24 20:30' --until '2026-11-25 01:00' --no-pager | grep -Ei 'suspend|hibernat|sleep|reboot|shutdown'
```

For future incidents, change the timestamps to the failed job's local time window. Check whether Fedora suspended when the laptop lid was closed or the dock disconnected. If the runner containers are ephemeral, forward their `_diag/Runner_*` and `_diag/Worker_*` logs to persistent storage: GitHub's server-side logs can be missing if a runner disconnects before it uploads them. Do not publish registration tokens, credential files or host secrets.

Useful checks:

```bash
sudo docker volume inspect quellenlot-ollama-models quellenlot-benchmark-results
sudo docker system df
sudo systemctl status docker containerd
```

Avoid `sudo docker system prune --volumes` and do not restart Docker while a benchmark is actively executing.

See [GitHub's self-hosted runner troubleshooting](https://docs.github.com/en/actions/how-tos/manage-runners/self-hosted-runners/monitor-and-troubleshoot) and [Docker's volume documentation](https://docs.docker.com/engine/storage/volumes/).

## Permanent runner registration (Fedora host)

The legacy runner containers have been observed to register new randomly named runner identities after restart. The exact legacy entrypoint is not tracked here. Use the host-side [provisioning script](../tools/ci/provision-quellenlot-runner.sh) to replace them one at a time, outside any active benchmark or download. No workflow or registration secret is added to the repository.

1. Confirm that no benchmark/download is running. On the host, check the old containers and retain them for rollback. Clone or update the repository to the revision containing the script.
2. In repository Settings → Actions → Runners → New self-hosted runner, obtain a fresh Linux x64 registration token. Do not copy it into chat, Git, or shell history.
3. Run `sudo bash tools/ci/provision-quellenlot-runner.sh 1` and enter the token at the hidden prompt. Verify `quellenlot-persistent-1` is online with labels self-hosted, Linux, X64, docker, quellenlot. Verify Docker access with `sudo docker exec github-runner-quellenlot-persistent-1 docker info --format '{{.ServerVersion}}'`.
4. Restart the replacement while idle using `sudo docker restart github-runner-quellenlot-persistent-1`. Verify the same GitHub runner ID reconnects and no new registration appears. If successful, stop the corresponding legacy container with `sudo docker stop github-runner-runner-quellenlot-1` and remove its offline registration in GitHub settings. Keep the stopped container until validation is complete.
5. Repeat for slot 2 (fresh token if required). Run the diagnostic stage again and confirm success before proceeding.

Each runner has a fixed container/name and a separate named volume `quellenlot-runner-state-1` or `quellenlot-runner-state-2` containing runner binaries, work directory and registration credentials. Treat these volumes as secrets; never upload or prune them. The startup command never invokes registration. The host script registers only if no credential or provisioning marker exists; incomplete registration stops for manual investigation. If a valid-looking registration is revoked server-side, do not erase it automatically. Both containers use the same host Docker daemon, so benchmark model/results volumes remain separate and shared; do not delete them. The Docker socket grants host-equivalent privileges; use only a trusted dedicated runner host and never allow untrusted workflow code to run there. This is especially important because the repository is public.

The runner image uses the same official image family as the existing dedicated-runner provisioning. The tag is mutable; validate its compatibility before upgrading. Existing runner volumes retain their installed binaries. This migration requires host access and a fresh registration token; a source commit alone cannot change already-running containers.
