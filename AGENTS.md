# AGENTS.md — deploying umtx2-self-hosted

Runbook for an AI agent that sets this stack up for a user. `README.md` is the
human guide; this file adds the decisions, the checks that prove each step,
and the console behaviour that no config file shows. Configuration knobs live
in `.env.example` and `docker-compose.yml`; read them there.

The stack is one container: nginx serves `document/en/ps5` of the upstream
`kemalsanli/umtx2` repo (cloned at start, pulled at 06:00/18:00 by cron) on
container port 80, published on `HOST_PORT` (default 8080).

## Working rules

- Keep every change **reversible**: before editing a DNS server, reverse
  proxy or firewall the user already runs, copy its config aside and write
  down the exact command that restores it. Prefer adding a new entry over
  changing an existing one.
- Ask before anything that reaches beyond this container: DNS rewrites,
  binding ports 53/80/443, firewall rules, a secondary IP.
- Touch only the one hostname the console needs (`manuals.playstation.net`);
  leave the user's other DNS blocks and rewrites as they are.
- **Verify** each step with the check listed under it before moving on.

## 1. Pick the access mode

Ask the user how the PS5 will open the page:

- **URL mode** — the user types an address in a PS5 browser view. Plain HTTP,
  no DNS work. Do step 2 (and step 4 for a home screen tile).
- **User's Guide mode** — the user opens *Settings → User's Guide* and the
  guide is redirected to this host. Needs a DNS rewrite and an HTTPS front end.
  Do steps 2 and 3 (and step 4 for a home screen tile).

Most PS5 users have no direct way to open an arbitrary URL, so User's Guide
mode is the common case.

## 2. Run the container

Docker Compose v2, or podman with `podman-compose` (the base image is fully
qualified, so podman needs no registry config).

```sh
git clone https://github.com/kemalsanli/umtx2-self-hosted.git
cd umtx2-self-hosted
cp .env.example .env          # set HOST_PORT if 8080 is taken
docker compose up -d --build
```

Note the host's LAN IP (`ip -4 addr` on Linux, `ipconfig getifaddr en0` on
macOS); it is the `<ip>` used below unless the front end gets its own address.

Done when all of these hold (replace `PORT` with `HOST_PORT`):

- `curl -s http://localhost:PORT/healthz` prints `ok`, and the container is `healthy`.
- `curl -sI http://localhost:PORT/cache.appcache` shows `Content-Type: text/cache-manifest`
  and `Cache-Control: no-cache, no-store, must-revalidate`.
- Every `path #sha256` line of the manifest downloads and matches its hash:
  ```sh
  curl -s http://localhost:PORT/cache.appcache | grep ' #' | while read -r p h; do
    f=$p; [ "$f" = / ] && f=index.html
    [ "$(curl -s "http://localhost:PORT/$f" | sha256sum | cut -d' ' -f1)" = "${h#\#}" ] || echo "MISMATCH $p"
  done
  ```
  No output means the manifest is consistent with the files. On macOS use
  `shasum -a 256` in place of `sha256sum`.

## 3. User's Guide mode

The guide loads `https://manuals.playstation.net/document/<language>/ps5/`
(for example `/document/tr/ps5/` on a Turkish console). nginx serves the site
under every language path, so nothing is language specific.

1. **HTTPS front end on port 443.** The guide uses HTTPS only. Any reverse
   proxy with a self-signed certificate for `manuals.playstation.net` works;
   a PS5 accepted one in testing. Caddy:
   ```caddy
   https://manuals.playstation.net {
       tls internal
       reverse_proxy localhost:8080
   }
   ```
   A front end running in a container on Docker Desktop (Windows/macOS)
   reaches the stack at `host.docker.internal:8080` instead of `localhost`.
   Binding 443 needs root or `CAP_NET_BIND_SERVICE`: rootless Docker/podman
   allow only ports from 1024 up unless `net.ipv4.ip_unprivileged_port_start`
   is lowered.
   Port 443 must be free on the IP the DNS answer points to. If another
   service owns 443 on the host, bind the front end to a different IP of the
   host (Caddy: `bind <ip>`; a `/32` secondary address avoids adding a second
   route) and point the DNS answer at that IP.
   Done when `curl -sk --resolve manuals.playstation.net:443:<ip> https://manuals.playstation.net/document/tr/ps5/`
   returns the page and the same check on `.../cache.appcache` returns
   `text/cache-manifest`.

2. **DNS rewrite.** In the DNS server the console uses, answer
   `manuals.playstation.net` with the front end's IP. One entry is enough:
   - AdGuard Home: *Filters → DNS rewrites*, or `filtering.rewrites` in
     `AdGuardHome.yaml`. Edit the YAML only with AdGuard stopped; it rewrites
     the file on shutdown. A rewrite takes precedence over blocklist rules
     such as `||playstation.net^`.
   - Pi-hole: *Local DNS → DNS Records*.
   - dnsmasq: `address=/manuals.playstation.net/<ip>`.

   If the network hands out an IPv6 resolver too, check it as well.
   Done when `dig +short @<dns-server> manuals.playstation.net` returns the
   front end's IP over every resolver the console can use, and other
   PlayStation names keep their previous answers.

3. **Console test.** Ask the user to restart the console, open the User's
   Guide, and wait for the toast *"Finished caching site."* (or *"The site was
   updated..."* when an older copy is replaced) before pressing *Jailbreak*.
   Done when the front end's access log shows `GET /document/<lang>/ps5/`
   followed by the manifest and every file it lists with status 200.

## 4. Media tile for this host (optional)

Offer it when the user wants to open this host from the home screen. The
**Add UMTX2 to Media** button in the page adds a tile for the public host
(`https://kemalsanli.github.io/umtx2/`), never for this server, so build one
with [ps5-shortcut-payload-creator](https://github.com/kemalsanli/ps5-shortcut-payload-creator)
and follow its `AGENTS.md`, with:

- `URL`: the address the user opens on the PS5: `http://<server-ip>:<HOST_PORT>/`
  in URL mode, `https://manuals.playstation.net/document/en/ps5/` in User's
  Guide mode.
- `TITLE_NAME="UMTX2 Local"` and `TITLE_ID=UMTL00001`, unless the user wants
  others. Never `UMTX00001`: that is the public button's tile.

It needs the PS5 Payload SDK on the user's PC and a jailbroken console to
send to. Done when the console shows *"UMTX2 Local was added to Media"* and
the tile opens this host.

## Console behaviour (reference)

- **Offline copy.** The page uses an HTML5 AppCache (~15.7 MB: site,
  Payload Manager, ShadowMountPlus, kstuff-ng, ftpsrv, etaHEN, nanoDNS). Once
  cached, the guide opens without the host. On a PS5, a 15.6 MB appcache
  installs and a 19.5 MB one fails; the upstream manifest generator refuses
  to publish more than 16 MB.
- **"Error while caching site." after a console restart** (User's Guide mode,
  self-signed certificate): the page opens from the cached copy and works, but
  the update check fails. The guide accepts the self-signed certificate only
  for a page it loads from the network; after a restart the page comes from
  the cache, so the first network request is the background manifest check,
  and the console ends that TLS handshake with a fatal *Unknown CA* alert (no
  HTTP request reaches the host). The cached copy therefore stays in use. To
  deliver a new version, clear the cached copy (next item) so the guide loads
  the page from the network again. Hosts with a certificate the console
  trusts, such as GitHub Pages, update normally.
- **Stale or broken cached copy** (an old version keeps loading, or caching
  fails every time): clear it with the *Browser appcache remover* payload
  (listed in the payload menu of any working umtx2 host), restart the
  console, and open the guide again; the next load caches the current
  version from the host.
- **Cache deletion is triggered by a missing manifest.** When
  `cache.appcache` answers 404 or 410, the console deletes its cached copy.
  Keep the manifest reachable whenever the host is up; to simulate "offline",
  make the host unreachable (stop the front end or remove its IP) rather than
  serving 404.
- **Memory.** Jailbreak attempts that crash and reload repeatedly end in the
  console's *"not enough free system memory"* dialog. Restart the console
  before the next attempt, and start the jailbreak after caching has finished.

## Updates and removal

- Content updates arrive by the in-container cron; run one now with
  `docker compose exec umtx2 /usr/local/bin/update.sh`. Pin a version with
  `REPO_REF=<tag>` in `.env`.
- Remove the stack with `docker compose down -v`, then undo the DNS rewrite
  and the front-end site from the backups taken under *Working rules*.
