package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"time"

	"github.com/disintegration/imaging"
)

const (
	defaultDailyDir = "/home/root/.local/share/remarkable_news"
	defaultNYTURL   = "https://static01.nyt.com/images/%Y/%m/%d/nytfrontpage/scan.pdf"
	fallbackNYTURL  = "https://nyt-today.acrogenesis.com/nyt"
	defaultWPURL    = "https://dedq39jz5ilmb.cloudfront.net/%Y%m%d/A01_SU_EZ_DAILY_%Y%m%d.pdf"
)

type DailyState struct {
	SlotISTDate    string `json:"slot_ist_date"`
	EditionUSDate  string `json:"edition_us_date"`
	SyncedAtIST    string `json:"synced_at_ist"`
	NYTOk          bool   `json:"nyt_ok"`
	NYTEditionDate string `json:"nyt_edition_date,omitempty"`
	NYTError       string `json:"nyt_error,omitempty"`
	WPOk           bool   `json:"wp_ok"`
	WPEditionDate  string `json:"wp_edition_date,omitempty"`
	WPError        string `json:"wp_error,omitempty"`
}

func loadISTLocation(tzName string) *time.Location {
	if tzName != "" {
		if loc, err := time.LoadLocation(tzName); err == nil {
			return loc
		}
	}
	return time.FixedZone("IST", 5*3600+30*60)
}

// computeDailySlot determines the active IST sync slot date and target US print
// edition date (previous calendar day relative to the IST slot).
// Example: at 2026-12-05 08:00 IST -> slot "2026-12-05", US target 2026-12-04.
// Before syncHour (e.g. 06:30 IST on Dec 5), the active slot is still Dec 4
// (US target Dec 3) unless force is true.
func computeDailySlot(now time.Time, loc *time.Location, syncHour int) (slotISTDate string, targetUSDate time.Time, windowOpen bool) {
	nowLocal := now.In(loc)
	if nowLocal.Hour() >= syncHour {
		slotISTDate = nowLocal.Format("2006-01-02")
		targetUSDate = nowLocal.AddDate(0, 0, -1)
		return slotISTDate, targetUSDate, true
	}
	prevSlot := nowLocal.AddDate(0, 0, -1)
	slotISTDate = prevSlot.Format("2006-01-02")
	targetUSDate = prevSlot.AddDate(0, 0, -1)
	return slotISTDate, targetUSDate, false
}

func readDailyState(dailyDir string) DailyState {
	var st DailyState
	data, err := os.ReadFile(filepath.Join(dailyDir, "state.json"))
	if err != nil {
		return st
	}
	_ = json.Unmarshal(data, &st)
	return st
}

func writeAtomic(path string, data []byte) error {
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, data, 0644); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func writeDailyState(dailyDir string, st DailyState) error {
	if err := os.MkdirAll(dailyDir, 0755); err != nil {
		return err
	}
	data, err := json.MarshalIndent(st, "", "  ")
	if err != nil {
		return err
	}
	data = append(data, '\n')
	return writeAtomic(filepath.Join(dailyDir, "state.json"), data)
}

func fileExistsNonEmpty(path string) bool {
	fi, err := os.Stat(path)
	return err == nil && fi.Size() > 0
}

func needsDailySync(dailyDir string, syncHour int, loc *time.Location) bool {
	slotIST, _, _ := computeDailySlot(time.Now(), loc, syncHour)
	st := readDailyState(dailyDir)
	if st.SlotISTDate != slotIST {
		return true
	}
	if !st.NYTOk || !fileExistsNonEmpty(filepath.Join(dailyDir, "nyt.png")) {
		return true
	}
	if !st.WPOk || !fileExistsNonEmpty(filepath.Join(dailyDir, "wp.png")) {
		return true
	}
	return false
}

func isWiFiUp() bool {
	data, err := os.ReadFile("/sys/class/net/wlan0/operstate")
	if err != nil {
		// On non-tablet hosts without wlan0, allow sync.
		return true
	}
	return strings.TrimSpace(string(data)) == "up"
}

func savePNGAtomic(img image.Image, path string) error {
	var buf bytes.Buffer
	if err := imaging.Encode(&buf, img, imaging.PNG); err != nil {
		return fmt.Errorf("encode png: %w", err)
	}
	return writeAtomic(path, buf.Bytes())
}

func fetchDatedFrontPage(urlPattern string, startDate time.Time, fallbackDays int, pdfDPI int) (image.Image, string, error) {
	if fallbackDays < 0 {
		fallbackDays = 0
	}
	var lastErr error
	for daysBack := 0; daysBack <= fallbackDays; daysBack++ {
		d := startDate.AddDate(0, 0, -daysBack)
		u := format_url_at(urlPattern, d)
		debug("Daily sync fetching:", u)
		resp, err := get_url(u)
		if err != nil {
			lastErr = err
			if errors.Is(err, Err404) && daysBack < fallbackDays {
				debug("Unavailable for date, trying previous day:", u)
				continue
			}
			return nil, "", err
		}
		img, decErr := decodeImage(resp.Body, pdfDPI)
		resp.Body.Close()
		if decErr != nil {
			return nil, "", decErr
		}
		return img, d.Format("2006-01-02"), nil
	}
	return nil, "", lastErr
}

func fetchNYTFrontPage(targetUSDate time.Time, fallbackDays int, pdfDPI int) (image.Image, string, error) {
	img, edDate, err := fetchDatedFrontPage(defaultNYTURL, targetUSDate, fallbackDays, pdfDPI)
	if err == nil {
		return img, edDate, nil
	}
	debug("Primary NYT PDF failed, falling back to nyt-today:", err.Error())
	resp, fbErr := get_url(fallbackNYTURL)
	if fbErr != nil {
		return nil, "", fmt.Errorf("nyt primary (%v) and fallback (%v) failed", err, fbErr)
	}
	defer resp.Body.Close()
	img, decErr := decodeImage(resp.Body, pdfDPI)
	if decErr != nil {
		return nil, "", decErr
	}
	return img, targetUSDate.Format("2006-01-02"), nil
}

// runDailySync performs a single battery-efficient once-daily sync for NYT and
// Washington Post (1-day retention: overwrites nyt.png and wp.png in dailyDir)
// and returns immediately so the process exits and frees all WASM/image RAM.
func runDailySync(dailyDir string, syncHour int, tzName string, pdfDPI int, fallbackDays int, force bool) error {
	defer closePDFPool()
	loc := loadISTLocation(tzName)
	now := time.Now()
	slotIST, targetUSDate, _ := computeDailySlot(now, loc, syncHour)

	if err := os.MkdirAll(dailyDir, 0755); err != nil {
		return fmt.Errorf("create daily dir: %w", err)
	}

	nytPath := filepath.Join(dailyDir, "nyt.png")
	wpPath := filepath.Join(dailyDir, "wp.png")
	st := readDailyState(dailyDir)

	if !force && st.SlotISTDate == slotIST && st.NYTOk && st.WPOk &&
		fileExistsNonEmpty(nytPath) && fileExistsNonEmpty(wpPath) {
		debug("Daily sync already complete for slot", slotIST)
		return nil
	}

	// Start a fresh slot state when the IST day advances or when forced.
	if force || st.SlotISTDate != slotIST {
		st = DailyState{
			SlotISTDate:   slotIST,
			EditionUSDate: targetUSDate.Format("2006-01-02"),
		}
	}

	if fallbackDays <= 0 {
		fallbackDays = 3
	}

	var errs []string

	// 1. Fetch NYT if not already done for this slot
	if force || !st.NYTOk || !fileExistsNonEmpty(nytPath) {
		img, edDate, err := fetchNYTFrontPage(targetUSDate, fallbackDays, pdfDPI)
		if err != nil {
			st.NYTOk = false
			st.NYTError = err.Error()
			errs = append(errs, "NYT: "+err.Error())
		} else {
			if err := savePNGAtomic(img, nytPath); err != nil {
				st.NYTOk = false
				st.NYTError = err.Error()
				errs = append(errs, "NYT save: "+err.Error())
			} else {
				st.NYTOk = true
				st.NYTEditionDate = edDate
				st.NYTError = ""
				fmt.Printf("[renews] Saved NYT (%s) -> %s\n", edDate, nytPath)
			}
		}
	}

	// 2. Fetch Washington Post if not already done for this slot
	if force || !st.WPOk || !fileExistsNonEmpty(wpPath) {
		img, edDate, err := fetchDatedFrontPage(defaultWPURL, targetUSDate, fallbackDays, pdfDPI)
		if err != nil {
			st.WPOk = false
			st.WPError = err.Error()
			errs = append(errs, "WaPo: "+err.Error())
		} else {
			if err := savePNGAtomic(img, wpPath); err != nil {
				st.WPOk = false
				st.WPError = err.Error()
				errs = append(errs, "WaPo save: "+err.Error())
			} else {
				st.WPOk = true
				st.WPEditionDate = edDate
				st.WPError = ""
				fmt.Printf("[renews] Saved Washington Post (%s) -> %s\n", edDate, wpPath)
			}
		}
	}

	if st.NYTOk || st.WPOk {
		st.SyncedAtIST = now.In(loc).Format("2006-01-02 15:04 IST")
	}

	if err := writeDailyState(dailyDir, st); err != nil {
		errs = append(errs, "state.json: "+err.Error())
	}

	if len(errs) > 0 {
		return fmt.Errorf("daily sync incomplete: %s", strings.Join(errs, "; "))
	}
	return nil
}

// runDailyWatch blocks silently in kernel epoll waiting for systemd-networkd
// D-Bus online signals. When Wi-Fi comes online, it checks state.json in <1 ms
// and only spawns a short-lived `-daily-sync` child process if today's slot is
// still pending — keeping idle CPU at 0% and idle WASM RAM at 0 MB.
func runDailyWatch(dailyDir string, syncHour int, tzName string, pdfDPI int, fallbackDays int, verbose bool) {
	loc := loadISTLocation(tzName)
	online := make(chan int, 1)
	go wait_online(online)

	var lastAttempt time.Time

	for range online {
		// Fast-path (<1 ms, zero network, zero child process)
		if !needsDailySync(dailyDir, syncHour, loc) {
			debug("Daily slot already synced; skipping Wi-Fi event")
			continue
		}
		if !isWiFiUp() {
			debug("wlan0 is down (likely USB-only link); deferring until Wi-Fi is up")
			continue
		}
		if !lastAttempt.IsZero() && time.Since(lastAttempt) < 60*time.Second {
			debug("Recent sync attempt within 60s; skipping duplicate trigger")
			continue
		}

		// Let Wi-Fi DHCP / DNS settle
		time.Sleep(5 * time.Second)
		if !needsDailySync(dailyDir, syncHour, loc) || !isWiFiUp() {
			continue
		}

		lastAttempt = time.Now()
		args := []string{
			"-daily-sync",
			"-daily-dir", dailyDir,
			"-sync-hour", fmt.Sprintf("%d", syncHour),
			"-tz", tzName,
			"-pdf-dpi", fmt.Sprintf("%d", pdfDPI),
			"-fallback-days", fmt.Sprintf("%d", fallbackDays),
		}
		if verbose {
			args = append(args, "-verbose")
		}
		exe, err := os.Executable()
		if err != nil {
			exe = os.Args[0]
		}
		cmd := exec.Command(exe, args...)
		cmd.Stdout = os.Stdout
		cmd.Stderr = os.Stderr
		if err := cmd.Run(); err != nil {
			fmt.Fprintln(os.Stderr, "[renews-watch] daily sync attempt failed:", err)
		}
	}
}
