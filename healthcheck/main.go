// Command healthcheck is a container health probe for the object-store image.
//
// The final image has no shell or curl, so this small static binary does the
// equivalent of `curl -f http://127.0.0.1:9000/minio/health/live`: it exits 0 on
// HTTP 200 and 1 otherwise. Pass a different URL as the only argument if the
// server listens elsewhere.
//
// Written for this repository; licensed under the MIT licence in LICENSE-BUILD-FILES.
package main

import (
	"fmt"
	"net/http"
	"os"
	"time"
)

const defaultURL = "http://127.0.0.1:9000/minio/health/live"

func main() {
	url := defaultURL
	if len(os.Args) > 1 {
		url = os.Args[1]
	}

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Get(url)
	if err != nil {
		fmt.Fprintf(os.Stderr, "healthcheck: %v\n", err)
		os.Exit(1)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		fmt.Fprintf(os.Stderr, "healthcheck: %s returned %s\n", url, resp.Status)
		os.Exit(1)
	}
}
