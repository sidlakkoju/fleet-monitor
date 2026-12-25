package main

import (
	"fmt"
	"io"
	"net/netip"
	"net/url"
	"strconv"
	"strings"

	"rsc.io/qr"
)

func pairLink(name string, ip netip.Addr, port int, token string) string {
	q := url.Values{"name": {name}, "host": {ip.String()}, "port": {strconv.Itoa(port)}, "token": {token}}
	return "fleetmonitor://add?" + strings.ReplaceAll(q.Encode(), "+", "%20")
}

// printQR draws two modules per character cell, in fixed black and white so it
// scans on any terminal theme.
func printQR(w io.Writer, text string) error {
	code, err := qr.Encode(text, qr.L)
	if err != nil {
		return err
	}
	const quiet = 3
	color := func(x, y, base int) int {
		if code.Black(x, y) { // false outside the code
			return base // black
		}
		return base + 67 // bright white
	}
	for y := -quiet; y < code.Size+quiet; y += 2 {
		for x := -quiet; x < code.Size+quiet; x++ {
			fmt.Fprintf(w, "\x1b[%d;%dm▀", color(x, y, 30), color(x, y+1, 40))
		}
		fmt.Fprintln(w, "\x1b[0m")
	}
	return nil
}
