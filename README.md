# docker-radvd

[![Image Size](https://img.shields.io/endpoint?url=https://raw.githubusercontent.com/cplieger/docker-radvd/badges/size.json)](https://github.com/cplieger/docker-radvd/pkgs/container/docker-radvd) [![Platforms](https://img.shields.io/badge/platforms-amd64%20%7C%20arm64-blue)](https://github.com/cplieger/docker-radvd/pkgs/container/docker-radvd) [![base: Alpine](https://img.shields.io/badge/base-Alpine-0D597F?logo=alpinelinux)](https://github.com/cplieger/docker-radvd/blob/main/Dockerfile) [![SBOM](https://img.shields.io/badge/SBOM-SPDX-1D4ED8)](https://github.com/cplieger/docker-radvd/releases)

This README may describe changes that are not released yet. For the newest stable release, follow the [README on the `main` branch](https://github.com/cplieger/docker-radvd/blob/main/README.md).

<!-- hub-overview BEGIN -->
docker-radvd runs [radvd](https://radvd.litech.org/), the Linux IPv6 router advertisement daemon, in a container, so the hosts on your LAN configure their IPv6 addresses with SLAAC. You write the `radvd.conf`. The image does not generate one from settings.

## What it does

docker-radvd gives the IPv6 hosts on your network their prefix, default route and DNS servers from a `radvd.conf` you control.

- Sends router advertisements with radvd built from a pinned release.
- Takes a changed `radvd.conf` without a stop, so your devices keep their default route, and refuses a broken one.
- Runs radvd as an unprivileged user once its socket is open.
- Reports config errors in `docker logs`, with two Loki alert rules ready to load.
- With keepalived on two nodes, the backup stays silent until failover.

## Who it is for

docker-radvd is built for admins who already write radvd configurations and want radvd in a container, on one node or on two nodes with keepalived for failover.

You need a Linux host with Docker on the LAN segment, on `amd64` or `arm64`. The container uses host networking and the `NET_RAW` capability.

Three other options suit other setups:

- Consider your distribution's radvd package to run radvd on the host itself.
- Consider [dnsmasq](https://thekelleys.org.uk/dnsmasq/doc.html) if it already serves DNS or DHCP on your LAN. Its router advertisement subsystem gives IPv6 hosts basic autoconfiguration.
- Consider [CoreRAD](https://github.com/mdlayher/corerad) if you want an advertisement daemon with Prometheus metrics and a sample Grafana dashboard.

docker-radvd is free software under the Apache-2.0 license. radvd is under a BSD-style license.
<!-- hub-overview END -->

## Quick start

The image is on GitHub Container Registry and on Docker Hub as `cplieger/docker-radvd`, for `amd64` and `arm64`. This is the [`compose.yaml`](compose.yaml) in this repository. Each release is tagged with its full, minor and major version, such as `v4.0.0`, `v4.0` and `v4`, and the newest one is `latest` too. These are the image's own version numbers, separate from the radvd version inside it. Each image's [software bill of materials](https://github.com/cplieger/docs/blob/main/docs/images.md#reading-the-software-bill-of-materials) names the radvd version it contains.

```yaml
services:
  radvd:
    image: ghcr.io/cplieger/docker-radvd:v4
    container_name: radvd
    restart: unless-stopped

    # Advertisements go out on a real LAN interface, so radvd needs host networking.
    # If this host is the default router, set net.ipv6.conf.all.forwarding=1 on the host first.
    network_mode: host
    cap_add:
      - NET_RAW  # required for the raw ICMPv6 socket radvd sends advertisements on

    # Put your radvd.conf in ./radvd before the first start, or radvd exits.
    volumes:
      - "./radvd:/etc/radvd:ro"
```

1. In the folder that holds `compose.yaml`, create a `radvd` folder.
2. Save this as `radvd/radvd.conf`.

   ```conf
   interface eth0 {
       AdvSendAdvert on;
       MinRtrAdvInterval 30;
       MaxRtrAdvInterval 100;

       prefix 2001:db8:1::/64 {
           AdvOnLink on;
           AdvAutonomous on;
       };

       RDNSS 2001:db8:1::1 {};
       DNSSL example.lan {};
   };
   ```

3. In `radvd.conf`, replace `eth0` with the host's LAN interface, `2001:db8:1::/64` with your prefix and `2001:db8:1::1` with your DNS server.
4. If another device is the default router, add `AdvDefaultLifetime 0;` inside the `interface` block.
5. If this host is the default router, turn on IPv6 forwarding on the host with `sudo sysctl -w net.ipv6.conf.all.forwarding=1`.
6. Run `docker compose up -d`.

Run `docker logs radvd`. You should see radvd's `version ... started` line, and the container stays up. If you see `exiting, failed to read config file`, radvd rejected `radvd.conf`, and its line before that names the problem. Then, on another IPv6 host on the LAN, run `sudo rdisc6 eth0` with that host's interface name. `rdisc6` comes in the `ndisc6` package. An advertisement from this host within a few seconds means it works.

## High availability with keepalived

On two nodes, both radvd instances advertise by default, and hosts pick whichever router they heard last. To have only one node advertise, let keepalived move a floating link-local address to the MASTER node, and point `AdvRASrcAddress` in `radvd.conf` at it. [docker-keepalived](https://github.com/cplieger/docker-keepalived) runs keepalived in a container. The address must be link-local, because hosts silently discard an advertisement sent from a global address. Keep `IgnoreIfMissing` on, its default, so radvd stays running and silent on the BACKUP node. On failover, the new MASTER starts advertising within seconds. [High availability](docs/high-availability.md) has the full example and how to check it.

## Reloading configuration

After you edit `radvd.conf`, reload it:

```bash
docker exec radvd radvd-reload
```

The command checks the file first. When radvd cannot read it, the command says why, and radvd goes on with its last good config. Otherwise radvd reads the new file without stopping. Then look at `docker logs radvd`, because a few faults show only when radvd uses the file.

`docker restart radvd` starts again without the check, so a broken file stops radvd and the container restarts in a loop until you fix it. [How it works](docs/how-it-works.md#reloading) says what the check misses and when a restart is the right choice.

## Configuration reference

radvd reads every setting from `radvd.conf`. Options for the radvd program go into `command:`, such as `command: ["--debug=1"]` for a more detailed log. The variable `RADVD_DEBUG_LEVEL` sets that level too. [Configuration](docs/configuration.md) has the detail of each table.

| Mount | Description |
| --- | --- |
| `/etc/radvd` | Folder holding your `radvd.conf`. Mount it read-only |

| Capability | Why it is needed |
| --- | --- |
| `NET_RAW` | Required. Opens the raw ICMPv6 socket radvd sends advertisements on. Without it radvd exits at startup |
| `NET_ADMIN` | Not needed. Docker keeps `/proc/sys` read-only, so radvd's writes of interface settings there fail with or without it |

### Networking

| Setting | Value | Reason |
| --- | --- | --- |
| `network_mode` | `host`, or a `macvlan` network on the LAN interface | Advertisements go out on a real LAN interface, which a container network would isolate |
| `net.ipv6.conf.all.forwarding` | `1` (or `2`) on the host, when this node advertises a default route | Compose cannot set it under host networking. A config with `AdvDefaultLifetime 0` advertises no default route and needs no forwarding |

## Security

radvd opens its raw ICMPv6 socket as root, then runs as the unprivileged `radvd` user. A small helper of radvd's own stays root. The config mount is read-only. The container needs host networking, so it reaches every interface on the host. It listens on no port. [Security](docs/hardening.md) covers a read-only hardened profile, how to verify the image signature, what the image contains and how it is kept up to date.

## Troubleshooting

The healthcheck runs `pidof radvd` every 30 seconds, so the container is healthy while radvd runs. When radvd exits, the container stops with it, so your `restart` policy handles a crash. The probe does not see a radvd that runs but sends nothing, such as a BACKUP node by design, so check the wire with `rdisc6`. Docker notifies nobody when the container stops or turns unhealthy. [Monitoring and alerts](docs/monitoring.md#knowing-the-app-is-alive) says what tells you instead.

- `open_icmpv6_socket: Operation not permitted`. The container lacks `NET_RAW`. Add it to `cap_add`.
- `exiting, permissions on conf_file invalid`. `radvd.conf` is writable by others or by the `radvd` user. Run `sudo chown root:root radvd/radvd.conf` and `sudo chmod 644 radvd/radvd.conf`.
- `IPv6 forwarding seems to be disabled, but continuing anyway`. radvd logs this whenever IPv6 forwarding is off on the host. If this node advertises a default route, set the sysctl from step 5. With `AdvDefaultLifetime 0` the line is expected and needs no fix, but the `RadvdForwardingDisabled` alert rule still fires on it.

[Monitoring](docs/monitoring.md#checking-what-reaches-the-lan) shows how to read what radvd sends.

## Monitoring

radvd logs to `docker logs` and has no metrics endpoint. Two Loki alert rules ship in [`alerts/logql.yaml`](alerts/logql.yaml). They fire on a config radvd cannot use and on IPv6 forwarding turned off. [Monitoring and alerts](docs/monitoring.md) lists them, shows how to load them, and says what tells you that advertisements stopped. The image has a Docker healthcheck. [Knowing the app is alive](docs/monitoring.md#knowing-the-app-is-alive) says what it proves and who is told.

## Documentation

- [Configuration](docs/configuration.md) covers radvd's options, capabilities, networking and file permissions.
- [High availability](docs/high-availability.md) covers the keepalived pairing and how to check it.
- [How docker-radvd works](docs/how-it-works.md) covers the design, reloads and the healthcheck.
- [Monitoring and alerts](docs/monitoring.md) lists the alert rules, how to check the wire, and how to watch advertisements continuously.
- [Security](docs/hardening.md) covers the privilege model, the hardened profile, signatures and what the image contains.

## Credits

This project packages [radvd](https://radvd.litech.org/) into a container image, built from its [source on GitHub](https://github.com/radvd-project/radvd). All credit for the daemon goes to its maintainers. The high-availability pattern follows [Firstyear's post on HA radvd on Linux](https://fy.blackhats.net.au/blog/2018-11-01-high-available-radvd-on-linux/).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md).

## Disclaimer

This project is built with care and follows security best practices, but it is intended for personal / self-hosted use. No guarantees of fitness for production environments. Use at your own risk.

This project was built with AI assistance. The human maintainer defines architecture, supervises implementation, and makes all final decisions.

## License

Apache-2.0. See [LICENSE](LICENSE).

The image carries the license text of every bundled component under `/usr/share/licenses/`. The image packages [radvd](https://github.com/radvd-project/radvd), which carries a BSD-style permissive license.

radvd is Copyright 1996-2000 and 2008 by Pedro Roque, Lars Fenneberg, Reuben Hawkins, Marko Myllynen and Jim Paris. This product includes software developed by the authors which are mentioned at the start of the source files and other contributors.
