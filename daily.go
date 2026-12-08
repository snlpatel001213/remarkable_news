package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"image"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/disintegration/imaging"
)

const (
	defaultDailyDir = "/home/root/.local/share/remarkable_news"
	defaultSyncTZ   = "America/Los_Angeles"
	defaultAPIAddr  = "127.0.0.1:17891"
	defaultNYTURL   = "https://static01.nyt.com/images/%Y/%m/%d/nytfrontpage/scan.pdf"
	fallbackNYTURL  = "https://nyt-today.acrogenesis.com/nyt"
	defaultWPURL    = "https://dedq39jz5ilmb.cloudfront.net/%Y%m%d/A01_SU_EZ_DAILY_%Y%m%d.pdf"
)

type DailyState struct {
	SlotDate       string `json:"slot_date"`
	EditionUSDate  string `json:"edition_us_date"`
	SyncedAt       string `json:"synced_at"`
	NYTOk          bool   `json:"nyt_ok"`
	NYTEditionDate string `json:"nyt_edition_date,omitempty"`
	NYTError       string `json:"nyt_error,omitempty"`
	WPOk           bool   `json:"wp_ok"`
	WPEditionDate  string `json:"wp_edition_date,omitempty"`
	WPError        string `json:"wp_error,omitempty"`
	LastError      string `json:"last_error,omitempty"`
}

type RefreshResponse struct {
	Ok      bool       `json:"ok"`
	Error   string     `json:"error,omitempty"`
	State   DailyState `json:"state"`
	Syncing bool       `json:"syncing,omitempty"`
}

func loadSyncLocation(tzName string) *time.Location {
	if tzName != "" {
		if loc, err := time.LoadLocation(tzName); err == nil {
			return loc
		}
	}
	if loc, err := time.LoadLocation(defaultSyncTZ); err == nil {
		return loc
	}
	// Fallback to PST (UTC-8) if zoneinfo is unavailable.
	return time.FixedZone("PST", -8*3600)
}

// computeDailySlot determines the active PT sync slot date and target US print
// edition date.
// At/after 08:00 PT (e.g. 2026-12-08 08:00 PT), today's US print edition
// (2026-12-08) is targeted. Before 08:00 PT:
//   - Scheduled/automatic runs target yesterday's 08:00 PT slot (2026-12-07).
//   - Manual refresh (force=true) targets today's PT calendar date (2026-12-08)
//     so the user can pull the edition earlier if already published.
func computeDailySlot(now time.Time, loc *time.Location, syncHour int, force bool) (slotDate string, targetDate time.Time) {
	nowPT := now.In(loc)
	if force || nowPT.Hour() >= syncHour {
		return nowPT.Format("2006-01-02"), nowPT
	}
	prev := nowPT.AddDate(0, 0, -1)
	return prev.Format("2006-01-02"), prev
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
	slotDate, _ := computeDailySlot(time.Now(), loc, syncHour, false)
	st := readDailyState(dailyDir)
	if st.SlotDate != slotDate {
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

func friendlyFetchError(paperName string, targetDate time.Time, err error) string {
	dateLabel := targetDate.Format("Jan 2, 2006")
	if err == nil {
		return ""
	}
	msg := err.Error()
	if errors.Is(err, Err404) {
		if strings.Contains(msg, "HTTP 403") {
			return fmt.Sprintf("%s front page for %s is not available (HTTP 403).", paperName, dateLabel)
		}
		if strings.Contains(msg, "HTTP 404") {
			return fmt.Sprintf("%s front page for %s is not available yet (HTTP 404).", paperName, dateLabel)
		}
		return fmt.Sprintf("%s front page for %s is not available (%s).", paperName, dateLabel, msg)
	}
	lower := strings.ToLower(msg)
	if strings.Contains(lower, "timeout") || strings.Contains(lower, "deadline exceeded") {
		return fmt.Sprintf("Timed out downloading %s (%s). Check Wi-Fi and retry.", paperName, dateLabel)
	}
	if strings.Contains(lower, "no such host") || strings.Contains(lower, "network is unreachable") || strings.Contains(lower, "temporary failure in name resolution") {
		return fmt.Sprintf("No internet connection while downloading %s. Check Wi-Fi and retry.", paperName)
	}
	return fmt.Sprintf("Failed to load %s (%s): %s", paperName, dateLabel, msg)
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

func fetchNYTFrontPage(targetDate time.Time, fallbackDays int, pdfDPI int) (image.Image, string, error) {
	img, edDate, err := fetchDatedFrontPage(defaultNYTURL, targetDate, fallbackDays, pdfDPI)
	if err == nil {
		return img, edDate, nil
	}
	// If static01.nyt.com returned a non-404/403 error or fallback is enabled, try nyt-today.
	if fallbackDays > 0 {
		debug("Primary NYT PDF failed, falling back to nyt-today:", err.Error())
		resp, fbErr := get_url(fallbackNYTURL)
		if fbErr == nil {
			defer resp.Body.Close()
			if fbImg, decErr := decodeImage(resp.Body, pdfDPI); decErr == nil {
				return fbImg, targetDate.Format("2006-01-02"), nil
			}
		}
	}
	return nil, "", err
}

// runDailySync performs a single battery-efficient once-daily sync for NYT and
// Washington Post (1-day retention: overwrites nyt.png and wp.png in dailyDir)
// and returns immediately so the process exits and frees all WASM/image RAM.
func runDailySync(dailyDir string, syncHour int, tzName string, pdfDPI int, fallbackDays int, force bool) error {
	defer closePDFPool()
	loc := loadSyncLocation(tzName)
	now := time.Now()
	slotDate, targetDate := computeDailySlot(now, loc, syncHour, force)

	if err := os.MkdirAll(dailyDir, 0755); err != nil {
		return fmt.Errorf("create daily dir: %w", err)
	}

	nytPath := filepath.Join(dailyDir, "nyt.png")
	wpPath := filepath.Join(dailyDir, "wp.png")
	prev := readDailyState(dailyDir)

	if !force && prev.SlotDate == slotDate && prev.NYTOk && prev.WPOk &&
		fileExistsNonEmpty(nytPath) && fileExistsNonEmpty(wpPath) {
		debug("Daily sync already complete for slot", slotDate)
		return nil
	}

	if !isWiFiUp() {
		errMsg := "Wi-Fi is off. Turn on Wi-Fi and tap Refresh."
		prev.LastError = errMsg
		_ = writeDailyState(dailyDir, prev)
		return errors.New(errMsg)
	}

	// Preserve last known edition dates if a paper fails so the UI can tell the
	// user both what failed and which cached edition is currently shown.
	st := DailyState{
		SlotDate:       slotDate,
		EditionUSDate:  targetDate.Format("2006-01-02"),
		SyncedAt:       prev.SyncedAt,
		NYTEditionDate: prev.NYTEditionDate,
		WPEditionDate:  prev.WPEditionDate,
	}
	if !force && prev.SlotDate == slotDate {
		st.NYTOk = prev.NYTOk
		st.WPOk = prev.WPOk
	}

	var errs []string

	// 1. Fetch NYT if not already done for this slot
	if force || !st.NYTOk || !fileExistsNonEmpty(nytPath) {
		img, edDate, err := fetchNYTFrontPage(targetDate, fallbackDays, pdfDPI)
		if err != nil {
			st.NYTOk = false
			st.NYTError = friendlyFetchError("New York Times", targetDate, err)
			errs = append(errs, st.NYTError)
		} else if err := savePNGAtomic(img, nytPath); err != nil {
			st.NYTOk = false
			st.NYTError = fmt.Sprintf("Failed to save New York Times image: %v", err)
			errs = append(errs, st.NYTError)
		} else {
			st.NYTOk = true
			st.NYTEditionDate = edDate
			st.NYTError = ""
			fmt.Printf("[renews] Saved NYT (%s) -> %s\n", edDate, nytPath)
		}
	}

	// 2. Fetch Washington Post if not already done for this slot
	if force || !st.WPOk || !fileExistsNonEmpty(wpPath) {
		img, edDate, err := fetchDatedFrontPage(defaultWPURL, targetDate, fallbackDays, pdfDPI)
		if err != nil {
			st.WPOk = false
			st.WPError = friendlyFetchError("Washington Post", targetDate, err)
			errs = append(errs, st.WPError)
		} else if err := savePNGAtomic(img, wpPath); err != nil {
			st.WPOk = false
			st.WPError = fmt.Sprintf("Failed to save Washington Post image: %v", err)
			errs = append(errs, st.WPError)
		} else {
			st.WPOk = true
			st.WPEditionDate = edDate
			st.WPError = ""
			fmt.Printf("[renews] Saved Washington Post (%s) -> %s\n", edDate, wpPath)
		}
	}

	if st.NYTOk || st.WPOk {
		st.SyncedAt = now.In(loc).Format("2006-01-02 15:04 MST")
	}
	if len(errs) > 0 {
		st.LastError = strings.Join(errs, " ")
	} else {
		st.LastError = ""
	}

	if err := writeDailyState(dailyDir, st); err != nil {
		errs = append(errs, "state.json: "+err.Error())
	}

	if len(errs) > 0 {
		return errors.New(strings.Join(errs, " | "))
	}
	return nil
}

// runDailyWatch blocks silently in kernel epoll waiting for:
//  1. NetworkManager / systemd-networkd D-Bus online signals (Wi-Fi catch-up), and
//  2. Localhost-only HTTP requests from NewsApp.qml's manual Refresh button.
// Both sleep at 0% CPU when idle and spawn a short-lived `-daily-sync` child
// process only when a sync is actually needed, keeping idle WASM RAM at 0 MB.
func runDailyWatch(dailyDir string, syncHour int, tzName string, pdfDPI int, fallbackDays int, apiAddr string, verbose bool) {
	loc := loadSyncLocation(tzName)
	var syncMu sync.Mutex
	var syncing bool

	runChildSync := func(force bool) error {
		syncMu.Lock()
		syncing = true
		defer func() {
			syncing = false
			syncMu.Unlock()
		}()

		args := []string{
			"-daily-sync",
			"-daily-dir", dailyDir,
			"-sync-hour", fmt.Sprintf("%d", syncHour),
			"-tz", tzName,
			"-pdf-dpi", fmt.Sprintf("%d", pdfDPI),
			"-fallback-days", fmt.Sprintf("%d", fallbackDays),
		}
		if force {
			args = append(args, "-force")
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
		return cmd.Run()
	}

	// Start loopback-only HTTP trigger for NewsApp.qml manual Refresh button.
	if apiAddr != "" {
		mux := http.NewServeMux()
		mux.HandleFunc("/status", func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "application/json")
			st := readDailyState(dailyDir)
			_ = json.NewEncoder(w).Encode(RefreshResponse{
				Ok:      st.NYTOk && st.WPOk && st.LastError == "",
				Error:   st.LastError,
				State:   st,
				Syncing: syncing,
			})
		})
		mux.HandleFunc("/refresh", func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "application/json")
			if !isWiFiUp() {
				st := readDailyState(dailyDir)
				errMsg := "Wi-Fi is off. Turn on Wi-Fi and tap Refresh."
				st.LastError = errMsg
				_ = writeDailyState(dailyDir, st)
				_ = json.NewEncoder(w).Encode(RefreshResponse{
					Ok:    false,
					Error: errMsg,
					State: st,
				})
				return
			}
			err := runChildSync(true)
			st := readDailyState(dailyDir)
			resp := RefreshResponse{
				Ok:    err == nil && st.NYTOk && st.WPOk,
				State: st,
			}
			if err != nil {
				if st.LastError != "" {
					resp.Error = st.LastError
				} else {
					resp.Error = err.Error()
				}
			}
			_ = json.NewEncoder(w).Encode(resp)
		})

		go func() {
			srv := &http.Server{
				Addr:              apiAddr,
				Handler:           mux,
				ReadHeaderTimeout: 5 * time.Second,
			}
			debug("Starting manual-refresh API on", apiAddr)
			if err := srv.ListenAndServe(); err != nil && !errors.Is(err, http.ErrServerClosed) {
				fmt.Fprintln(os.Stderr, "[renews-watch] refresh API error:", err)
			}
		}()
	}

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
		if err := runChildSync(false); err != nil {
			fmt.Fprintln(os.Stderr, "[renews-watch] daily sync attempt failed:", err)
		}
	}
}
