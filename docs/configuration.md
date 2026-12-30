# Configuration

This page covers what the image takes beyond the compose example, and the host settings radvd depends on. It is for operators who need more than the README's tables.

## Options for radvd

Everything about the advertisements comes from `radvd.conf`. `command:` adds options to the radvd program, for example a more detailed log:

```yaml
    command: ["--debug=1"]
```

- Without the option, radvd logs its startup line and every warning and error.
- `--debug=1` adds a config `syntax ok` confirmation, plus a `polling for ...` line on every wakeup that is noisy under `docker logs`.
- `--debug=2` adds radvd's own `AdvSendAdvert is off for <iface>` line. radvd prints it only for an interface it has brought up, so an HA BACKUP node never logs it at any level.
- Higher levels, up to `--debug=5`, log progressively more.

The environment variable `RADVD_DEBUG_LEVEL` sets the same level, such as `RADVD_DEBUG_LEVEL: "1"`. When both are set, `--debug` in `command:` wins.

Do not set `--config`, `--pidfile` or `--username` there. `radvd-reload` expects the image's own values.

## The config file

| Mount | Description |
| --- | --- |
| `/etc/radvd` | Folder holding your `radvd.conf`. Mount it read-only |

radvd reads `/etc/radvd/radvd.conf` and checks everything inside it.

radvd refuses to start when `radvd.conf` is writable by others, or writable by the `radvd` user or its group, and logs `exiting, permissions on conf_file invalid`. With `--debug=1` or higher it logs `Insecure file permissions, but continuing anyway` and starts. `radvd-reload` refuses such a file either way. It also needs a file that the `radvd` user may read, which radvd does not need for its start. A root-owned file with mode `644` in a folder with mode `755` passes everywhere.

## Capabilities

| Capability | Why it is needed |
| --- | --- |
| `NET_RAW` | Required. Opens the raw ICMPv6 socket radvd sends advertisements on. Without it radvd exits at startup |
| `NET_ADMIN` | Not needed. Docker keeps `/proc/sys` read-only, so radvd's writes of interface settings there fail with or without it |

Without `NET_RAW`, radvd exits at startup with `open_icmpv6_socket: Operation not permitted`.

`NET_ADMIN` is not needed for sending advertisements, and it does nothing in a default container. Docker mounts `/proc/sys` read-only in every unprivileged container. So the writes radvd makes to `/proc/sys/net/ipv6/{conf,neigh}/*` for the kernel-applied directives `AdvLinkMTU`, `AdvCurHopLimit`, `AdvReachableTime` and `AdvRetransTimer` fail whether the capability is granted or not. It matters only if you make `/proc/sys` writable yourself. `read_only: true` is a different setting, which governs the container's own root filesystem.

Under `cap_drop: ALL`, two more capabilities are required. [Security](hardening.md#hardened-profile) lists them.

## Networking

| Setting | Value | Reason |
| --- | --- | --- |
| `network_mode` | `host`, or a `macvlan` network on the LAN interface | Advertisements go out on a real LAN interface, which a container network would isolate |
| `net.ipv6.conf.all.forwarding` | `1` (or `2`) on the host, when this node advertises a default route | Compose cannot set it under host networking. A config with `AdvDefaultLifetime 0` advertises no default route and needs no forwarding |

With a non-zero `AdvDefaultLifetime`, radvd advertises this node as a default router whatever the sysctl says. With forwarding off, hosts then install a default route through a node that drops their off-segment traffic. radvd logs `IPv6 forwarding seems to be disabled, but continuing anyway` once at startup either way, with a per-interface variant beside it.

radvd counts both `1` and `2` as forwarding on. `2` is the value some routers use to keep sending router solicitations on their WAN link.
