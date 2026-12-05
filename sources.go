package main

import (
	"bytes"
	"errors"
	"fmt"
	"image"
	"image/color"
	"image/draw"
	"io"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/disintegration/imaging"
	"github.com/golang/freetype/truetype"
	"golang.org/x/image/font"
	"golang.org/x/image/math/fixed"

	// FIXME - resizing already built into imaging, but this is much faster
	"github.com/nfnt/resize"
)

func decodeImage(r io.Reader, pdfDPI int) (image.Image, error) {
	data, err := io.ReadAll(r)
	if err != nil {
		return nil, err
	}
	if isPDF(data) {
		debug("Detected PDF response, rendering page 1 via PDFium")
		return decodePDF(data, pdfDPI)
	}
	return imaging.Decode(bytes.NewReader(data))
}

var sources = map[string] func() (image.Image, error) {
	"natgeo": natgeo,
}

func natgeo() (image.Image, error) {
	url := "https://www.nationalgeographic.com/photography/photo-of-the-day/_jcr_content/.gallery.json"

	imgurl, err := get_xpath(url, "/items/*[1]/image/uri", "json")
	if err != nil {
		return nil, err
	}

	caption, err := get_xpath(url, "/items/*[1]/image/caption", "json")
	if err != nil {
		return nil, err
	}
	caption = strings.TrimSuffix(strings.TrimPrefix(caption, "<p>"), "</p>\n")
	fmt.Println(caption)

	// if http failure, wait for next reconnect
	response, err := get_url(imgurl)
	if err != nil {
		debug("Failed to fetch image")
		return nil, err
	}
	defer response.Body.Close()

	img, err := imaging.Decode(response.Body)
	if err != nil {
		debug("Failed to decode image")
		return nil, err
	}

	return img, nil
}

// function for grabbing custom sources
func custom(rawURL string, format bool, fallbackDays int, xpath, xpath_title, xpath_subtitle string, pdfDPI int) (image.Image, string, string, error) {

	debug("Beginning download")

	// ----- URL strftime formatting (with optional previous-day fallback) -----

	if format {
		if fallbackDays < 0 {
			fallbackDays = 0
		}
		now := time.Now()
		var lastErr error
		for daysBack := 0; daysBack <= fallbackDays; daysBack++ {
			candidateURL := format_url_at(rawURL, now.AddDate(0, 0, -daysBack))
			img, title, subtitle, err := fetchCustomOnce(candidateURL, xpath, xpath_title, xpath_subtitle, pdfDPI)
			if err == nil {
				return img, title, subtitle, nil
			}
			lastErr = err
			if errors.Is(err, Err404) && daysBack < fallbackDays {
				debug("Source unavailable for date, trying previous day:", candidateURL)
				continue
			}
			return nil, "", "", err
		}
		return nil, "", "", lastErr
	}

	return fetchCustomOnce(rawURL, xpath, xpath_title, xpath_subtitle, pdfDPI)
}

func fetchCustomOnce(targetURL, xpath, xpath_title, xpath_subtitle string, pdfDPI int) (image.Image, string, string, error) {
	// ----- image XPath handling -----

	var title string
	var subtitle string
	var response *http.Response
	var err error

	// if xpath is provided, assume url is HTML
	if xpath != "" {
		if xpath_title != "" {
			debug("Got -xpath-title. Trying to extract title from provided url")
			title, err = get_xpath(targetURL, xpath_title, "html")
			if err != nil {
				return nil, "", "", err
			}
		}
		if xpath_subtitle != "" {
			debug("Got -xpath-subtitle. Trying to extract subtitle from provided url")
			subtitle, err = get_xpath(targetURL, xpath_subtitle, "html")
			if err != nil {
				return nil, "", "", err
			}
		}

		debug("Got -xpath. Trying to extract img url from provided url")

		result, err := get_xpath(targetURL, xpath, "html")
		if err != nil {
			return nil, "", "", err
		}

		imgurl, err := to_absurl(targetURL, result)
		if err != nil {
			return nil, "", "", err
		}

		debug("Image url", imgurl)

		// if http failure, wait for next reconnect
		response, err = get_url(imgurl)
		if err != nil {
			debug("Failed to fetch image")
			return nil, "", "", err
		}

	} else {
		response, err = get_url(targetURL)
		if err != nil {
			debug("Failed to fetch image")
			return nil, "", "", err
		}
	}
	defer response.Body.Close()

	// ----- image / PDF loading -----

	img, err := decodeImage(response.Body, pdfDPI)
	if err != nil {
		debug("Failed to decode image")
		return nil, "", "", err
	}

	return img, title, subtitle, nil
}

// scale, inset image to reMarkable display size
func adjust(img image.Image, mode string, scale float64, re_width, re_height int) image.Image {

	debug("Adjusting image")

	if re_width <= 0 || re_height <= 0 {
		re_width, re_height = GetScreenSize()
	}

	if mode == "fill" {
		// scale image to remarkable width
		// imaging resize is slow for some reason, use other library
		// img = imaging.Resize(img, re_width, 0, imaging.Linear)
		img = resize.Resize(uint(re_width), 0, img, resize.Bicubic)
		// cut off parts of image that overflow
		img = imaging.Crop(img, image.Rect(0, 0, re_width, re_height))

	} else if mode == "fit" {
		// scale image to fit entirely within the screen without cropping
		bounds := img.Bounds()
		if bounds.Dx() > 0 && bounds.Dy() > 0 {
			if float64(bounds.Dx())/float64(bounds.Dy()) > float64(re_width)/float64(re_height) {
				img = resize.Resize(uint(re_width), 0, img, resize.Bicubic)
			} else {
				img = resize.Resize(0, uint(re_height), img, resize.Bicubic)
			}
		}

	} else if mode == "center" {
	} else {
		debug("Invalid mode")
	}
	if scale != 1 {
		img_width := float64(img.Bounds().Dx())
		img = resize.Resize(uint(scale*img_width), 0, img, resize.Bicubic)
	}

	// put image in center of screen
	background := imaging.New(
		re_width,
		re_height,
		color.RGBA{255, 255, 255, 255},
	)
	img = imaging.PasteCenter(background, img)

	return img
}

func loadFontByPath(path string, size float64) font.Face {
	fontdata, err := os.ReadFile(path)
	check(err, "Failed to open font file")
	return loadFont(fontdata, size)
}

func loadFont(fontdata []byte, size float64) font.Face {
	font, err := truetype.Parse(fontdata)
	check(err, "Failed to parse font")

	return truetype.NewFace(font, &truetype.Options{
		Size: size,
	})
}

func addCenteredLabel(img draw.Image, y int, face font.Face, label string) {
	maxWidth := img.Bounds().Max.X
	x := maxWidth / 2

	words := strings.Fields(label)
	if len(words) == 0 {
		return
	}

	var lines []string
	currentLine := words[0]

	for i := 1; i < len(words); i++ {
		testLine := currentLine + " " + words[i]
		b, _ := font.BoundString(face, testLine)
		testWidth := (b.Max.X - b.Min.X).Ceil()

		if testWidth > maxWidth {
			lines = append(lines, currentLine)
			currentLine = words[i]
		} else {
			currentLine = testLine
		}
	}
	lines = append(lines, currentLine)

	b, _ := font.BoundString(face, "Ay")
	lineHeight := (b.Max.Y - b.Min.Y).Ceil() + 10

	for i, line := range lines {
		b, _ := font.BoundString(face, line)
		lineWidth := (b.Max.X - b.Min.X).Ceil()
		addLabel(img, x-lineWidth/2, y+i*lineHeight, face, line)
	}
}

func addLabel(img draw.Image, x, y int, face font.Face, label string) {
	debug("Adding label", label)

	d := &font.Drawer{
		Dst:  img,
		Src:  image.NewUniform(color.RGBA{0, 0, 0, 255}),
		Face: face,
		Dot:  fixed.Point26_6{X: fixed.I(x), Y: fixed.I(y)},
	}
	d.DrawString(label)
}
