package main

import (
	"net/netip"
	"net/url"
	"testing"
)

func TestPairLink(t *testing.T) {
	link := pairLink("Sid's Mac & co", netip.MustParseAddr("100.64.0.1"), 9977, testToken)
	u, err := url.Parse(link)
	if err != nil || u.Scheme != "fleetmonitor" || u.Host != "add" {
		t.Fatal(link, err)
	}
	q := u.Query()
	if q.Get("name") != "Sid's Mac & co" || q.Get("host") != "100.64.0.1" || q.Get("port") != "9977" || q.Get("token") != testToken {
		t.Fatal(link)
	}
}
