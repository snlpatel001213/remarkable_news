package main

import (
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"time"

	"github.com/antchfx/htmlquery"
	"github.com/antchfx/jsonquery"
	"github.com/lestrrat-go/strftime"
)

var Err404 = errors.New("Err404")
var Headers = make(map[string]string)

func to_absurl(base, rel string) (string, error) {
	base_url, err := url.Parse(base)
	if err != nil {
		debug("Error parsing URL:", base)
		return "", err
	}
	rel_url, err := url.Parse(rel)
	if err != nil {
		debug("Error parsing URL:", rel)
		return "", err
	}

	absurl := base_url.ResolveReference(rel_url)

	return absurl.String(), nil
}

func get_url(targetURL string) (*http.Response, error) {
	// if http failure, wait for next reconnect
	client := &http.Client{
		Timeout: 30 * time.Second,
	}
	req, err := http.NewRequest("GET", targetURL, nil)
	if err != nil {
		debug("Failed to create request")
		return nil, err
	}

	for key, value := range Headers {
		req.Header.Set(key, value)
	}

	response, err := client.Do(req)
	if err != nil {
		debug("Failed to fetch url")
		return nil, err
	}

	// if http error code, close body and wait for next reconnect
	if response.StatusCode != 200 {
		debug("Error.  Response code was:", strconv.Itoa(response.StatusCode))
		response.Body.Close()
		return nil, fmt.Errorf("%w: HTTP %d for %s", Err404, response.StatusCode, targetURL)
	}

	return response, nil
}

func xpath_html(targetURL, xpath string) (string, error) {
	resp, err := get_url(targetURL)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	doc, err := htmlquery.Parse(resp.Body)
	if err != nil {
		debug("Failed to parse HTML")
		return "", err
	}

	list, err := htmlquery.QueryAll(doc, xpath)
	if err != nil {
		return "", fmt.Errorf("invalid xpath %q: %w", xpath, err)
	}

	if len(list) == 0 {
		debug("No XPath matches found")
		return "", fmt.Errorf("no xpath matches found for %q", xpath)
	}

	return htmlquery.InnerText(list[0]), nil
}

func get_xpath(targetURL, xpath, data_format string) (string, error) {
	// load the given URL and query the document with the given XPath expression
	// returns string result

	resp, err := get_url(targetURL)
	if err != nil {
		return "", err
	}
	defer resp.Body.Close()

	if data_format == "json" {
		doc, err := jsonquery.Parse(resp.Body)
		if err != nil {
			debug("Failed to parse JSON")
			return "", err
		}

		list, err := jsonquery.QueryAll(doc, xpath)
		if err != nil {
			return "", fmt.Errorf("invalid xpath %q: %w", xpath, err)
		}

		if len(list) == 0 {
			debug("No XPath matches found")
			return "", fmt.Errorf("no xpath matches found for %q", xpath)
		}

		return list[0].InnerText(), nil
	} else if data_format == "html" {
		doc, err := htmlquery.Parse(resp.Body)
		if err != nil {
			debug("Failed to parse HTML")
			return "", err
		}

		list, err := htmlquery.QueryAll(doc, xpath)
		if err != nil {
			return "", fmt.Errorf("invalid xpath %q: %w", xpath, err)
		}

		if len(list) == 0 {
			debug("No XPath matches found")
			return "", fmt.Errorf("no xpath matches found for %q", xpath)
		}

		return htmlquery.InnerText(list[0]), nil
	}

	return "", fmt.Errorf("invalid data_format: %q", data_format)
}

func format_url(targetURL string) string {
	return format_url_at(targetURL, time.Now())
}

func format_url_at(targetURL string, t time.Time) string {
	// format url containing strftime-style datecodes

	// add custom format code %e for non-zero-padded day
	format_e := strftime.AppendFunc(func(b []byte, t time.Time) []byte {
		day := int(t.Day())
		return append(b, strconv.Itoa(day)...)
	})

	f, err := strftime.New(
		targetURL,
		strftime.WithSpecification('e', format_e),
	)
	check(err, "")
	formatted := f.FormatString(t)
	debug("strftime formatted URL:", formatted)

	return formatted
}
