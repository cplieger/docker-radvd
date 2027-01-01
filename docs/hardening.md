# Security

This page covers the privilege model, a read-only hardened profile, how to check the image signature and what the image contains. It is for operators who harden their deployment.

## Privilege model

radvd opens its raw ICMPv6 socket as root, then runs as the unprivileged `radvd` user. A small helper of radvd's own stays root. The config mount is read-only. The container needs host networking and `NET_RAW`, both in [Configuration](configuration.md#capabilities).

## Hardened profile

Under `read_only: true`, `/run` must be a writable `tmpfs`, because radvd writes its PID file to the compiled-in `/run/radvd.pid`. Without a writable `/run`, radvd starts and then exits with `unable to open pid file, /run/radvd.pid: Read-only file system`. The `RadvdConfigError` rule in [Monitoring](monitoring.md#alerting) reports it. Add this to the service in the README's quick start example:

```yaml
    read_only: true
    tmpfs:
      - /run:size=1m
    cap_drop:
      - ALL
    cap_add:
      - NET_RAW
      - SETUID
      - SETGID
    security_opt:
      - no-new-privileges:true
```

[Hardening a compose file](https://github.com/cplieger/docs/blob/main/docs/hardening.md) explains each setting. All three capabilities are already in Docker's default set, so this profile grants nothing the quick start example lacks. `cap_drop: ALL` is what makes listing them necessary. None of the three can be dropped further.

- `NET_RAW` opens the raw ICMPv6 socket radvd sends advertisements on. Without it radvd exits at startup with `open_icmpv6_socket: Operation not permitted`.
- `SETUID` and `SETGID` let radvd drop to the non-root `radvd` user. Without them radvd logs `unable to drop root privileges` and exits 1, which the quick start's `restart: unless-stopped` turns into a restart loop.

## Verifying the image

GitHub keeps a signed proof of where the image was built, and the image carries a software bill of materials, a list of every package in it. [Apps that have moved](https://github.com/cplieger/docs/blob/main/docs/images.md#apps-that-have-moved) has the commands that check the one and print the other.

CI lints the reload command with [shellcheck](https://www.shellcheck.net/) and the Dockerfile with [hadolint](https://github.com/hadolint/hadolint), scans for leaked secrets with [gitleaks](https://github.com/gitleaks/gitleaks), and scans the image with [trivy](https://trivy.dev/). Current scan results are in the repository's Security tab.

## What the image contains

| Component | Source |
| --- | --- |
| alpine | [Docker Hub](https://hub.docker.com/_/alpine) |
| radvd | [GitHub](https://github.com/radvd-project/radvd) (pinned source build) |

- radvd is compiled from the pinned upstream release tarball, the `RADVD_VERSION` build argument, and checked against a pinned SHA256 before extraction. The build applies no patches. The shipped daemon version is explicit and changes by pull request rather than floating with the Alpine package index.
- The Alpine base image is pinned by digest. The base userland around the radvd binary, musl and BusyBox among it, is upgraded at each image build. The image `dev` is built again when that closes a serious hole, and once a week when one of its packages has changed.
- `radvdump`, radvd's advertisement decoder, ships beside the daemon.
- radvd's own `COPYRIGHT` file is at `/usr/share/licenses/radvd/COPYRIGHT`. The build collects the Alpine packages' license texts into `/usr/share/licenses/`. Each package gets the license files from its source archives on Alpine's distfiles mirror and the SPDX text of each license it declares. [`licenses/APK-MANIFEST`](../licenses/APK-MANIFEST) names every Alpine package in the image. The checks fail when a package is installed but not listed, or listed but not installed, and the build fails when one has no license text.

[Renovate](https://github.com/renovatebot/renovate) updates the pinned radvd release and the Alpine base image. Before upgrading, read the [radvd changelog](https://github.com/radvd-project/radvd/blob/master/CHANGES) for `radvd.conf` syntax changes, because the mounted config is the only part that can break.
