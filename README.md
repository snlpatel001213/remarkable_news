# remarkable_news

reMarkable service to automatically download daily newspaper/comic as your suspend screen.  No cloud needed.

![demo](pic.png)


## Install (Linux/OSX)

Connect the reMarkable via USB and make sure it has internet access.
Login to the reMarkable with [SSH](https://remarkable.guide/guide/access/ssh.html) and execute

    wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin nyt

This will install and start the update service on the reMarkable.  Every time you connect to WiFi, it will try to grab the latest front page from The New York Times.  See below for more image sources.

By default, downloads are rate limited to once per hour (3600 s).  This can be overridden via `COOLDOWN=<seconds>` during install, or by modifying `/home/root/.config/remarkable_news/renews.service` (and running `/home/root/.config/remarkable_news/start.sh`).

## reMarkable Paper Pro (`rmNews` Reader + Daily 8:00 AM PT Sync)

For the **reMarkable Paper Pro** (`aarch64`, `1620×2160` Gallery 3 display, read-only `/`, `xovi` sidebar):

- **Deploy the native Daily News sidebar reader (`NYT` + `Washington Post`)**:

      ./install_rmnews.sh 10.11.99.1
      # or over Wi-Fi / mDNS:
      ./install_rmnews.sh remarkable.local

- **Schedule & battery efficiency**:
  - Downloads both front pages once per day at **8:00 AM PT (`America/Los_Angeles`)** irrespective of local timezone (`WakeSystem=false` — never wakes a sleeping tablet).
  - If Wi-Fi is off at 8:00 AM PT, a passive `NetworkManager` D-Bus watcher (`0%` idle CPU) downloads once when Wi-Fi next connects and skips subsequent reconnects in `<10 ms`.
  - Tap **`↻ Refresh`** in the top bar anytime to download earlier or retry; unavailable editions and Wi-Fi/network errors are shown directly in the reader UI.
  - Native touch gestures: two-finger pinch-to-zoom (`100%–400%`), one-finger pan, double-tap to zoom/reset, and single-tap for full screen.
- **100% `/home`-only & reversible**: `/` (`/dev/root`) is never touched; uninstall cleanly anytime with `/home/root/.config/rmNews/uninstall.sh`.

### Legacy Suspend-Screen Mode (rM1 / rM2 / Optional RMPP)

- Build & deploy a single suspend-screen source from your Mac/Linux host:

      ./deploy.sh nyt
      # or over Wi-Fi / custom host and cooldown:
      COOLDOWN=3600 ./deploy.sh xkcd remarkable.local
      # or via Make:
      make deploy SOURCE=nyt host=10.11.99.1

- On read-only root filesystems, [install.sh](install.sh) bind-mounts `/home/root/.local/share/remarkable_news/suspended.png` over `/usr/share/remarkable/suspended.png` without modifying `/dev/root`.
- Stop / uninstall legacy mode: `/home/root/.config/remarkable_news/stop.sh` or `/home/root/.config/remarkable_news/uninstall.sh`.

## Install (Windows)

Install [WSL](https://docs.microsoft.com/en-us/learn/modules/get-started-with-windows-subsystem-for-linux/2-enable-and-install), then follow the Linux/OSX instructions.  This has not been tested.

## Supported News/Comics Sources

- XKCD 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin xkcd`
- Washington Post (daily front-page PDF rendered automatically via embedded PDFium WASM, with previous-day fallback)
    - `./deploy.sh wp` (Paper Pro / local repo) or `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin wp`
- New York Times (slightly low resolution) 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin nyt`
- New York Times (high quality provided by [acrogenesis/nyt-today](https://github.com/acrogenesis/nyt-today)) 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin nyt-hq`
- Picsum (random images) 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin picsum`
- LoremFlickr (random images) 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | KEYWORDS=nature,cats sh /dev/stdin loremflickr`
    - replace 'nature,cats' with your own keywords
- Unsplash (random images)
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | KEYWORDS=nature sh /dev/stdin unsplash`
    - replace 'nature' with your own keywords.  Only one keyword supported
- Calvin and Hobbes 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin cah`
- Garfield 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin garfield`
- The Guardian 
    - `wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin uk_tg`
<!-- - Wikipedia Picture of the Day - `make install_wikipotd` -->


## Debugging

On the reMarkable

    journalctl --unit renews -f

Then disconnect and reconnect WiFi to trigger a download.  `remarkable_news` will only download at a maximum of once per hour to avoid burdening the server.

## Contributing

See [contributing.md](contributing.md)
