// fleetcheck streams from an agent for a while, then checks that the agent
// went idle. The token comes from FLEET_TOKEN so it stays out of process lists.
//
//	FLEET_TOKEN=$(cat tokenfile) go run ./cmd/fleetcheck -host 100.x.y.z -detail -for 10s
package main

import (
	"context"
	"encoding/json"
	"flag"
	"fmt"
	"io"
	"log"
	"net/http"
	"os"
	"time"

	"github.com/coder/websocket"
)

func main() {
	log.SetFlags(0)
	host := flag.String("host", "", "agent address")
	port := flag.Int("port", 9977, "agent port")
	detail := flag.Bool("detail", false, "subscribe as the detail screen does")
	interval := flag.Int("interval", 2000, "milliseconds between samples")
	dur := flag.Duration("for", 10*time.Second, "how long to stream")
	abrupt := flag.Bool("abrupt", false, "drop the connection without a closing handshake")
	dump := flag.Bool("dump", false, "print the last sample as JSON")
	flag.Parse()

	base := fmt.Sprintf("http://%s:%d/v1/", *host, *port)
	auth := http.Header{"Authorization": {"Bearer " + os.Getenv("FLEET_TOKEN")}}
	status := func() string {
		req, err := http.NewRequest("GET", base+"status", nil)
		if err != nil {
			log.Fatal(err)
		}
		req.Header = auth
		res, err := http.DefaultClient.Do(req)
		if err != nil {
			log.Fatal(err)
		}
		defer res.Body.Close()
		b, _ := io.ReadAll(res.Body)
		return fmt.Sprintf("%d %s", res.StatusCode, b)
	}

	fmt.Print("before:    ", status())
	d := 0
	if *detail {
		d = 1
	}
	ctx, cancel := context.WithTimeout(context.Background(), *dur+10*time.Second)
	defer cancel()
	c, _, err := websocket.Dial(ctx, fmt.Sprintf("%sstream?detail=%d&interval=%d", base, d, *interval),
		&websocket.DialOptions{HTTPHeader: auth})
	if err != nil {
		log.Fatal(err)
	}
	c.SetReadLimit(1 << 20)
	began, n, size := time.Now(), 0, 0
	var last []byte
	for time.Since(began) < *dur {
		_, b, err := c.Read(ctx)
		if err != nil {
			log.Fatal(err)
		}
		if n == 0 {
			fmt.Printf("first sample after %v\n", time.Since(began).Round(time.Millisecond))
		}
		n, size, last = n+1, size+len(b), b
	}
	fmt.Printf("received:  %d samples, %d bytes on average\n", n, size/n)
	fmt.Print("streaming: ", status())
	if *abrupt {
		c.CloseNow()
	} else {
		c.Close(websocket.StatusNormalClosure, "")
	}
	time.Sleep(2 * time.Second)
	fmt.Print("2 s after: ", status())
	if *dump {
		var v any
		json.Unmarshal(last, &v)
		enc := json.NewEncoder(os.Stdout)
		enc.SetIndent("", " ")
		enc.Encode(v)
	}
}
