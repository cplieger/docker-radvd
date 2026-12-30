# Contributing to docker-radvd

The [shared rules](https://github.com/cplieger/.github/blob/main/CONTRIBUTING.md) for commits, releases, synced files and checks apply here.

## Scope

radvd is the container's own process, and it checks its own configuration. A script that watches radvd is out of scope, and so is a copy of one of radvd's checks. The shell in the `ENTRYPOINT` only fills in `RADVD_DEBUG_LEVEL`, then radvd takes its place. radvd changes those checks between releases, so a copy goes stale silently.

`radvd-reload` is the one script. It exists because radvd ends when it reloads a file it cannot use.

## Rules

- The `radvd` user the `Dockerfile` creates, the `--username=radvd` in its `ENTRYPOINT` and the user in `radvd-reload.sh` change together. radvd exits at startup without that user, and it judges the file's permissions against it.
- Every pattern in `alerts/logql.yaml` is a string in the radvd program, but for the one line that `radvd-reload` writes itself. `tests/shell/alert_contract_test.sh` lists those strings and fails when a rule and the program disagree. Add the string there when you add a pattern.

## Checks

After you change the `Dockerfile`, `alerts/logql.yaml` or a test under `tests/shell/`, also run `docker build .`. It runs `tests/smoke.sh` and `tests/shell/run.sh` against the radvd it has built.

A test that reads another file of the repository needs that file copied into the `Dockerfile` `test` stage, or the suite fails inside the build.

The shared local checks leave out the test of the finished image, which the central `ci / validate` docker job runs. After you change the `Dockerfile` or `radvd-reload.sh`, run it yourself with Docker:

```sh
docker build -t docker-radvd:smoke .
tests/image-test.sh docker-radvd:smoke
```
