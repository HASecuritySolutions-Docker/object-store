// Command healthcheck is a container health probe for the object-store image.
//
// The final image has no shell or curl, so this small static binary does the
// equivalent of `curl -f http://127.0.0.1:9000/minio/health/live`: it exits 0 on
// HTTP 200 and 1 otherwise.
//
// The URL is, in order of precedence: the only command-line argument, the
// HEALTHCHECK_URL environment variable, or the default above. Set HEALTHCHECK_URL
// when the server uses TLS or listens on another port. HTTPS certificates are
// always verified against the system roots (SSL_CERT_FILE and SSL_CERT_DIR are
// honoured by Go's crypto/x509); there is no option to skip verification.
//
// Written for this repository; licensed under the MIT licence in LICENSE-BUILD-FILES.
package main

import (
	"fmt"
	"net/http"
	"net/url"
	"os"
	"time"
)

const defaultURL = "http://127.0.0.1:9000/minio/health/live"

// probeURL returns the URL to probe and checks that it is an absolute http(s) URL.
func probeURL() (string, error) {
	target := defaultURL
	if env := os.Getenv("HEALTHCHECK_URL"); env != "" {
		target = env
	}
	if len(os.Args) > 1 {
		target = os.Args[1]
	}

	u, err := url.Parse(target)
	if err != nil {
		return "", fmt.Errorf("invalid URL %q: %w", target, err)
	}
	if (u.Scheme != "http" && u.Scheme != "https") || u.Host == "" {
		return "", fmt.Errorf("invalid URL %q: want http:// or https:// with a host", target)
	}
	return target, nil
}

func main() {
	target, err := probeURL()
	if err != nil {
		fmt.Fprintf(os.Stderr, "healthcheck: %v\n", err)
		os.Exit(1)
	}

	client := &http.Client{Timeout: 5 * time.Second}
	resp, err := client.Get(target)
	if err != nil {
		fmt.Fprintf(os.Stderr, "healthcheck: %v\n", err)
		os.Exit(1)
	}
	defer resp.Body.Close()

	if resp.StatusCode != http.StatusOK {
		fmt.Fprintf(os.Stderr, "healthcheck: %s returned %s\n", target, resp.Status)
		os.Exit(1)
	}
}
