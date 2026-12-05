package main

import (
	"bytes"
	"fmt"
	"image"
	"sync"
	"time"

	"github.com/disintegration/imaging"
	"github.com/klippa-app/go-pdfium"
	"github.com/klippa-app/go-pdfium/requests"
	"github.com/klippa-app/go-pdfium/webassembly"
)

var (
	pdfPoolMu sync.Mutex
	pdfPool   pdfium.Pool
)

func isPDF(data []byte) bool {
	return bytes.HasPrefix(data, []byte("%PDF-"))
}

func getPDFPool() (pdfium.Pool, error) {
	pdfPoolMu.Lock()
	defer pdfPoolMu.Unlock()
	if pdfPool != nil {
		return pdfPool, nil
	}
	p, err := webassembly.Init(webassembly.Config{
		MinIdle:  1,
		MaxIdle:  1,
		MaxTotal: 1,
	})
	if err != nil {
		return nil, fmt.Errorf("init pdfium wasm pool: %w", err)
	}
	pdfPool = p
	return pdfPool, nil
}

// closePDFPool tears down the shared PDFium WASM pool so all WASM linear memory
// is reclaimed immediately once a batch sync completes.
func closePDFPool() {
	pdfPoolMu.Lock()
	defer pdfPoolMu.Unlock()
	if pdfPool != nil {
		_ = pdfPool.Close()
		pdfPool = nil
	}
}

// decodePDF renders page 1 (index 0) of a PDF into an independent Go image
// using PDFium compiled to WebAssembly via wazero (pure Go, CGO_ENABLED=0).
func decodePDF(pdfBytes []byte, dpi int) (image.Image, error) {
	if dpi <= 0 {
		dpi = 150
	}

	pool, err := getPDFPool()
	if err != nil {
		return nil, err
	}

	instance, err := pool.GetInstance(30 * time.Second)
	if err != nil {
		return nil, fmt.Errorf("get pdfium instance: %w", err)
	}
	defer instance.Close()

	doc, err := instance.OpenDocument(&requests.OpenDocument{
		File: &pdfBytes,
	})
	if err != nil {
		return nil, fmt.Errorf("open pdf document: %w", err)
	}
	defer instance.FPDF_CloseDocument(&requests.FPDF_CloseDocument{
		Document: doc.Document,
	})

	rendered, err := instance.RenderPageInDPI(&requests.RenderPageInDPI{
		DPI: dpi,
		Page: requests.Page{
			ByIndex: &requests.PageByIndex{
				Document: doc.Document,
				Index:    0,
			},
		},
	})
	if err != nil {
		return nil, fmt.Errorf("render pdf page 1: %w", err)
	}
	defer rendered.Cleanup()

	if rendered.Result.Image == nil {
		return nil, fmt.Errorf("pdfium returned nil image")
	}

	// Copy pixels out of WASM linear memory before Cleanup()/closePDFPool().
	return imaging.Clone(rendered.Result.Image), nil
}
