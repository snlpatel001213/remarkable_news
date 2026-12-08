package main

import (
	"bytes"
	_ "embed"
	"flag"
	"fmt"
	"image"
	"image/draw"
	"os"
	"os/exec"
	"strings"
	"time"

	"github.com/disintegration/imaging"
	"golang.org/x/image/font"
)

type headerFlags []string

func (i *headerFlags) String() string {
	return ""
}

func (i *headerFlags) Set(value string) error {
	*i = append(*i, value)
	return nil
}

//go:embed fonts/noto/NotoSans-Bold.ttf
var notosans_bold_ttf []byte

//go:embed fonts/noto/NotoSans-Regular.ttf
var notosans_regular_ttf []byte

//go:embed fonts/xkcd/xkcd.ttf
var xkcd_ttf []byte

// saveImageInPlace encodes the image into memory first and writes it in-place
// (O_WRONLY|O_CREATE|O_TRUNC) so single-file bind mounts (used on reMarkable
// Paper Pro's read-only rootfs) preserve their inode and never see a partial
// write if encoding fails.
func saveImageInPlace(img image.Image, outputPath string) error {
	if outputPath == "" {
		return fmt.Errorf("output path is empty")
	}
	imgFormat, err := imaging.FormatFromFilename(outputPath)
	if err != nil {
		return fmt.Errorf("determine output format for %q: %w", outputPath, err)
	}
	var buf bytes.Buffer
	if err := imaging.Encode(&buf, img, imgFormat, imaging.JPEGQuality(100)); err != nil {
		return fmt.Errorf("encode image: %w", err)
	}
	if err := os.WriteFile(outputPath, buf.Bytes(), 0644); err != nil {
		return fmt.Errorf("write image to %q: %w", outputPath, err)
	}
	return nil
}

func main() {
	// ----- flag parsing -----

	defaultWidth, defaultHeight := GetScreenSize()

	url := flag.String("url", "", "input URL")
	output := flag.String("output", "", "output image path")
	source := flag.String("source", "", "use builtin source and scaling options")
	format := flag.Bool("strftime", false, "enable strftime formatting in URL")
	verbose := flag.Bool("verbose", false, "enable debug output")
	xpath := flag.String("xpath", "", "xpath to <img> tag in url")
	xpath_title := flag.String("xpath-title", "", "xpath to title in url")
	title_str := flag.String("title", "", "title to use instead of xpath-title")
	title_font := flag.String("title-font", "", "path to TTF title font or built-in name 'NotoSans-Bold' (default), 'NotoSans-Regular' or 'xkcd'")
	title_font_size := flag.Float64("title-font-size", 50, "title font size")
	xpath_subtitle := flag.String("xpath-subtitle", "", "xpath to subtitle in url")
	subtitle_str := flag.String("subtitle", "", "subtitle to use instead of xpath-subtitle")
	subtitle_font := flag.String("subtitle-font", "", "path to TTF subtitle font or built-in name 'NotoSans-Bold', 'NotoSans-Regular' (default) or 'xkcd'")
	subtitle_font_size := flag.Float64("subtitle-font-size", 30, "subtitle font size")
	test := flag.Bool("test", false, "disable wait-online and cooldown")
	mode := flag.String("mode", "fill", "image scaling mode (fill, fit, center)")
	scale := flag.Float64("scale", 1, "scale image prior to centering")
	width := flag.Int("width", defaultWidth, "output image width in pixels")
	height := flag.Int("height", defaultHeight, "output image height in pixels")
	pdf_dpi := flag.Int("pdf-dpi", 150, "DPI used when rendering PDF sources")
	fallback_days := flag.Int("fallback-days", 0, "when -strftime is enabled, retry up to N previous days if URL returns an HTTP error")
	daily_sync := flag.Bool("daily-sync", false, "run once-daily NYT + Washington Post sync to -daily-dir and exit")
	daily_watch := flag.Bool("daily-watch", false, "passively watch D-Bus for Wi-Fi online and trigger -daily-sync once per day")
	daily_dir := flag.String("daily-dir", defaultDailyDir, "directory for 1-day cached nyt.png, wp.png, and state.json")
	sync_hour := flag.Int("sync-hour", 8, "local hour (0-23) in -tz when daily sync window opens")
	tz_name := flag.String("tz", defaultSyncTZ, "IANA timezone for daily sync schedule")
	api_addr := flag.String("api-addr", defaultAPIAddr, "loopback HTTP address for manual refresh API in -daily-watch mode")
	force := flag.Bool("force", false, "force -daily-sync even if today's slot is already complete")
	post_cmd := flag.String("post-cmd", "", "optional shell command to execute after saving the image")
	// top := flag.Int("top", 0, "crop from top")
	// left := flag.Int("left", 0, "crop from left")
	// right := flag.Int("right", 0, "crop from right")
	// bottom := flag.Int("bottom", 0, "crop from bottom")
	cooldown := flag.Int("cooldown", 3600, "minimum seconds to wait before attempting download again")
	var hf headerFlags
	flag.Var(&hf, "header", "custom headers in 'Key: Value' format (can be used multiple times)")
	flag.Parse()

	if *verbose {
		LOG_LEVEL = "debug"
	}

	if *daily_sync {
		if err := runDailySync(*daily_dir, *sync_hour, *tz_name, *pdf_dpi, *fallback_days, *force); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		return
	}

	if *daily_watch {
		runDailyWatch(*daily_dir, *sync_hour, *tz_name, *pdf_dpi, *fallback_days, *api_addr, *verbose)
		return
	}

	for _, h := range hf {
		parts := strings.SplitN(h, ":", 2)
		if len(parts) == 2 {
			Headers[strings.TrimSpace(parts[0])] = strings.TrimSpace(parts[1])
		}
	}

	var title_face font.Face
	if *xpath_title != "" || *title_str != "" {
		switch *title_font {
		case "NotoSans-Bold", "":
			title_face = loadFont(notosans_bold_ttf, *title_font_size)
		case "NotoSans-Regular":
			title_face = loadFont(notosans_regular_ttf, *title_font_size)
		case "xkcd":
			title_face = loadFont(xkcd_ttf, *title_font_size)
		default:
			title_face = loadFontByPath(*title_font, *title_font_size)
		}
	}
	var subtitle_face font.Face
	if *xpath_subtitle != "" || *subtitle_str != "" {
		switch *subtitle_font {
		case "NotoSans-Bold":
			subtitle_face = loadFont(notosans_bold_ttf, *subtitle_font_size)
		case "NotoSans-Regular", "":
			subtitle_face = loadFont(notosans_regular_ttf, *subtitle_font_size)
		case "xkcd":
			subtitle_face = loadFont(xkcd_ttf, *subtitle_font_size)
		default:
			subtitle_face = loadFontByPath(*subtitle_font, *subtitle_font_size)
		}
	}

	handle_image := func(img image.Image, title, subtitle string) error {
		img = adjust(img, *mode, *scale, *width, *height)
		if title == "" {
			title = *title_str
		}
		if title != "" {
			addCenteredLabel(img.(draw.Image), 100, title_face, title)
		}
		if subtitle == "" {
			subtitle = *subtitle_str
		}
		if subtitle != "" {
			addCenteredLabel(img.(draw.Image), 150, subtitle_face, subtitle)
		}
		if err := saveImageInPlace(img, *output); err != nil {
			return err
		}
		debug("Image saved to ", *output)
		if *post_cmd != "" {
			out, err := exec.Command("/bin/sh", "-c", *post_cmd).CombinedOutput()
			if err != nil {
				return fmt.Errorf("post-cmd failed: %w (%s)", err, strings.TrimSpace(string(out)))
			}
		}
		return nil
	}

	fetch_image := func() (image.Image, string, string, error) {
		if *source != "" {
			srcFn, ok := sources[*source]
			if !ok {
				return nil, "", "", fmt.Errorf("unknown source: %q", *source)
			}
			img, err := srcFn()
			return img, "", "", err
		}
		return custom(*url, *format, *fallback_days, *xpath, *xpath_title, *xpath_subtitle, *pdf_dpi)
	}

	var img image.Image
	var title string
	var subtitle string
	var err error

	// download/rescale image, then quit
	if *test {
		img, title, subtitle, err = fetch_image()
		if err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
		if err := handle_image(img, title, subtitle); err != nil {
			fmt.Fprintln(os.Stderr, err)
			os.Exit(1)
		}
	} else {
		// initialize with zero date
		time_last_success := time.Time{}

		online := make(chan int, 1)
		go wait_online(online)

		// loop forever and wait for network online events
		for {
			// wait for network online message from systemd-networkd
			debug("Waiting for network online...")
			<-online
			debug("Network online")

			// wait a few seconds for DNS / routing to settle
			time.Sleep(5 * time.Second)

			// make sure we don't hammer server every time wifi is turned on
			if time_last_success.IsZero() || time.Since(time_last_success).Seconds() > float64(*cooldown) {
				img, title, subtitle, err = fetch_image()
				if err != nil {
					fmt.Fprintln(os.Stderr, err)
					continue
				}
				if err := handle_image(img, title, subtitle); err != nil {
					fmt.Fprintln(os.Stderr, err)
					continue
				}
				time_last_success = time.Now()
			} else {
				debug("Hit cooldown limit")
				continue
			}
		}
	}
}
