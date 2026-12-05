# remarkable_news

reMarkable service to automatically download daily newspaper/comic as your suspend screen.  No cloud needed.

![demo](pic.png)


## Install (Linux/OSX)

Connect the reMarkable via USB and make sure it has internet access.
Login to the reMarkable with [SSH](https://remarkable.guide/guide/access/ssh.html) and execute

    wget -O - http://evidlo.github.io/remarkable_news/install.sh | sh /dev/stdin nyt

This will install and start the update service on the reMarkable.  Every time you connect to WiFi, it will try to grab the latest front page from The New York Times.  See below for more image sources.

By default, downloads are rate limited to once per hour (3600 s).  This can be overridden via `COOLDOWN=<seconds>` during install, or by modifying `/home/root/.config/remarkable_news/renews.service` (and running `/home/root/.config/remarkable_news/start.sh`).

## reMarkable Paper Pro (aarch64 / Read-Only Root)

This repository supports the **reMarkable Paper Pro** (`aarch64`, `1620×2160` display, read-only `/`, volatile `/etc` overlay):

- **Build & deploy directly from your Mac/Linux host** (requires Go 1.22+ and SSH access to `root@10.11.99.1` or `root@remarkable.local`):

      ./deploy.sh nyt
      # or over Wi-Fi / custom host and cooldown:
      COOLDOWN=3600 ./deploy.sh xkcd remarkable.local
      # or via Make:
      make deploy SOURCE=nyt host=10.11.99.1

- **Read-only `/` safe**: `/` (`/dev/root`) is never remounted read-write or modified. On read-only root filesystems, the installer copies the stock `suspended.png` to `/home/root/.local/share/remarkable_news/suspended.png` and bind-mounts it over `/usr/share/remarkable/suspended.png`.
- **Reboot persistence (`tmpfs /etc` & `xovi`)**: All persistent files live under `/home/root/.config/remarkable_news/` and `/home/root/bin/renews`.
  - If `xovi` is installed (`/home/root/xovi/scripts/pre-start/`), the installer automatically adds `50-remarkable-news.sh`, so running `ssh root@10.11.99.1 /home/root/xovi/start` after a reboot automatically restores the bind mount and restarts `renews.service`.
  - Without `xovi`, run `/home/root/.config/remarkable_news/start.sh` after a reboot.
- **Stop / restore stock screen / uninstall**:
  - Temporarily stop and restore stock `suspended.png`: `/home/root/.config/remarkable_news/stop.sh`
  - Uninstall completely: `/home/root/.config/remarkable_news/uninstall.sh`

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
