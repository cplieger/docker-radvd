# How docker-radvd works

This page explains what the image adds to radvd, how a reload works and what the healthcheck means. It is for operators who want to predict its behavior and for contributors.

## The design

- radvd is the container's own process. No script watches it, so every line in `docker logs` is radvd's own, but for what a refused `radvd-reload` says.
- You supply `radvd.conf` through one read-only mount of `/etc/radvd`. The image writes no configuration and brings no prefixes. Its one variable, `RADVD_DEBUG_LEVEL`, sets how much radvd logs.
- radvd is compiled from the pinned upstream release tarball, not taken from the Alpine package index, so the shipped version changes only through a pull request.
- The image adds one command, `radvd-reload`.

radvd starts with `--username=radvd`. It opens its raw socket as root, then goes on as the unprivileged `radvd` user. A small root helper of radvd's own stays beside it. `ps` inside the container shows both.

## Reloading

radvd reads its configuration again when it receives `SIGHUP`. It keeps running and sends no final advertisement, so your devices keep their default route and their addresses. But radvd ends when the new file is broken, or when the `radvd` user may not read it.

`docker exec radvd radvd-reload` therefore checks the file first, with radvd's own `--configtest` and as the `radvd` user, and only then sends the signal. [radvd's own systemd service](https://github.com/radvd-project/radvd/blob/master/radvd.service.in) does the same. The command prints what radvd says about the file. When it refuses, it exits with 1, and what it printed also goes into the container's log, when root runs it as here. It refuses:

- a file with an error in it
- a file that is missing, or that the `radvd` user may not read
- a file that others may write to, because the next start of radvd would refuse it

The check covers the file as it is at that moment, so do not change it again until the command has ended. Some faults show only when radvd uses it: an interface that is missing, down or without a link-local address, or a value out of bounds, such as a `MinRtrAdvInterval` of more than 3/4 of `MaxRtrAdvInterval`. What happens then depends on `IgnoreIfMissing`. With `off`, radvd ends and the restart policy starts it again. With `on`, radvd's default, radvd keeps running, and that interface sends nothing. Either way radvd logs the reason, such as `MinRtrAdvInterval for eth0 (200.00) must be at least 3.00 but no more than 3/4 of MaxRtrAdvInterval (180.00)`. So look at `docker logs radvd` after a reload. The `RadvdConfigError` rule in [Monitoring](monitoring.md#alerting) matches these lines.

### When to restart

`docker restart radvd` starts from the beginning and without the check, so a broken file puts the container into a restart loop. Use it in two cases:

- Only root may read your `radvd.conf`. radvd reads the file as root when it starts, and as the `radvd` user when it reloads.
- You want your devices to forget something you removed. After a reload they keep a removed route, DNS server, search domain or prefix until its lifetime ends. When radvd stops, it withdraws what it has advertised, a prefix only with `DeprecatePrefix on`. So remove the lines from the file and restart, without a reload in between. For a prefix, first reload with `DeprecatePrefix on` in it.

Do not reload with `docker kill -s HUP radvd`. It skips the check. In a container without a `stop_signal`, as in the example, Docker also stops applying the restart policy until the next `docker start` or `docker restart`.

## Stopping

`docker stop` lets radvd send a final advertisement on each interface it advertises on, with a router lifetime of 0, and radvd exits with 0. Your devices then drop their default route through this host at once. `RemoveAdvOnExit off` in `radvd.conf` turns that advertisement off. The line `Exiting, privsep_read_loop had readn return 0 bytes` comes from radvd's root helper at a stop and is normal.

## Healthcheck and exit

The healthcheck runs `pidof radvd` every 30 seconds, with a 5 second timeout, 3 retries and a 15 second start period. When radvd ends, the container stops with it, so your `restart` policy handles a crash. Docker's health status notifies nobody on its own.

Neither of the two sees a radvd that runs but sends nothing. On an HA BACKUP node that is intended. With IPv6 forwarding off on the host, radvd also runs and reports healthy, and an advertisement with a non-zero `AdvDefaultLifetime` still names this node as a default router while the kernel forwards nothing. `rdisc6` shows the advertisement, but only the host's sysctl shows whether the advertised route works. [Monitoring](monitoring.md#checking-advertisements-continuously) shows how to watch for a silent radvd continuously.
