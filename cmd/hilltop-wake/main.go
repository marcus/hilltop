// hilltop-wake is an optional finite local notification adapter, not a service.
package main

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"flag"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"time"

	"github.com/marcus/hilltop/internal/app"
	"github.com/marcus/hilltop/internal/storage"
)

type config struct {
	URL         string `json:"url"`
	BearerToken string `json:"bearerToken,omitempty"`
}

func loadConfig(path string) (config, error) {
	b, err := storage.ReadPrivate(path)
	var cfg config
	if err != nil || len(b) > 4096 || json.Unmarshal(b, &cfg) != nil {
		return cfg, errors.New("use a private notification config file")
	}
	u, err := url.Parse(cfg.URL)
	if err != nil || u.Host == "" || u.User != nil || u.Fragment != "" {
		return config{}, errors.New("invalid notification URL in local config")
	}
	if u.Scheme != "https" && !(u.Scheme == "http" && net.ParseIP(u.Hostname()).IsLoopback()) {
		return config{}, errors.New("notification URL requires HTTPS or literal loopback HTTP")
	}
	return cfg, nil
}

// deliver does not sync, fetch content, mark reads, reply, or execute commands.
// An ambiguous delivery retries the same event; the receiver must deduplicate it.
func deliver(ctx context.Context, s *app.Service, id string, cfg config) (app.WakeSignal, error) {
	signal, err := s.Wake(id, "check", "")
	if err != nil || !signal.Wake {
		return signal, err
	}
	b, _ := json.Marshal(signal)
	ctx, cancel := context.WithTimeout(ctx, 10*time.Second)
	defer cancel()
	req, err := http.NewRequestWithContext(ctx, "POST", cfg.URL, bytes.NewReader(b))
	if err != nil {
		return app.WakeSignal{}, errors.New("cannot prepare notification")
	}
	req.Header.Set("Content-Type", "application/json")
	if cfg.BearerToken != "" {
		req.Header.Set("Authorization", "Bearer "+cfg.BearerToken)
	}
	// Neither redirects nor ambient proxy settings may choose a different route.
	transport := &http.Transport{Proxy: nil, ForceAttemptHTTP2: true}
	defer transport.CloseIdleConnections()
	client := &http.Client{Transport: transport, Timeout: 10 * time.Second, CheckRedirect: func(*http.Request, []*http.Request) error {
		return errors.New("redirect refused")
	}}
	res, err := client.Do(req)
	if err != nil {
		return app.WakeSignal{}, errors.New("notification unavailable; retry retains the event")
	}
	res.Body.Close()
	if res.StatusCode < 200 || res.StatusCode >= 300 {
		return app.WakeSignal{}, errors.New("notification refused; retry retains the event")
	}
	if _, err = s.Wake(id, "ack", signal.Event); err != nil {
		return app.WakeSignal{}, errors.New("notification delivered but acknowledgment failed; receiver must deduplicate retry")
	}
	return signal, nil
}

func run(ctx context.Context, args []string, out, errOut io.Writer) int {
	fs := flag.NewFlagSet("hilltop-wake", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	state := fs.String("state", "", "")
	chat := fs.String("chat", "", "")
	path := fs.String("config", "", "")
	fail := func(err error) int {
		json.NewEncoder(errOut).Encode(map[string]string{"error": err.Error()})
		return 1
	}
	if fs.Parse(args) != nil || fs.NArg() != 0 || *state == "" || *chat == "" || *path == "" {
		return fail(errors.New("usage: hilltop-wake --state DIR --chat ID --config PRIVATE_FILE"))
	}
	cfg, err := loadConfig(*path)
	if err != nil {
		return fail(err)
	}
	signal, err := deliver(ctx, &app.Service{Store: storage.File{Dir: *state}}, *chat, cfg)
	if err != nil {
		return fail(err)
	}
	if json.NewEncoder(out).Encode(signal) != nil {
		return fail(errors.New("cannot write notification result"))
	}
	return 0
}

func main() { os.Exit(run(context.Background(), os.Args[1:], os.Stdout, os.Stderr)) }
