// Package linkcard makes the preview of a link: what a page says of itself and
// one small picture. The person who sends the link has it made, once. The site
// sees their address, as it does when a browser opens the page, and nothing else.
package linkcard

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"html"
	"io"
	"mime"
	"net"
	"net/http"
	"net/netip"
	"net/url"
	"path"
	"regexp"
	"strconv"
	"strings"
	"syscall"
	"time"
	"unicode/utf8"

	"golang.org/x/text/encoding/htmlindex"

	"github.com/marcus/hilltop/internal/meet/picture"
)

// Card is what a page says of itself. It is the page's word, so whoever shows it
// cleans it first.
type Card struct {
	Title, Text string
	Picture     []byte // a JPEG of our own making
	Width       int
	Height      int
	Video       string // the address of a file that a video player can play
}

const (
	pageBytes    = 2 << 20 // some pages say what they are only after a megabyte of script
	pictureBytes = 12 << 20
	hops         = 5
	// Many sites describe a page only to programs that say they make previews.
	// It is the same for everyone, so it tells a site nothing about who asks.
	agent = "Mozilla/5.0 (compatible; LinkPreview/1.0; like Twitterbot/1.0)"
)

var (
	errRefused = errors.New("not an address to look at")
	errNothing = errors.New("nothing to show")
)

// None is true when Make found out that a link has no preview, and false when it
// didn't get that far.
func None(err error) bool { return errors.Is(err, errNothing) || errors.Is(err, errRefused) }

// reachable says which addresses a connection may go to. Tests have a site on
// this computer.
var reachable = public

// Each lookup has connections of its own, so nothing ties two of them together.
func client() *http.Client {
	dial := net.Dialer{Timeout: 5 * time.Second, Control: func(_, address string, _ syscall.RawConn) error {
		// Checked here, on the address that is really called, so neither a
		// redirect nor a name that changes its mind gets around it.
		to, err := netip.ParseAddrPort(address)
		if err != nil || !reachable(to.Addr()) {
			return errRefused
		}
		return nil
	}}
	return &http.Client{
		// No proxy: it would be the one to connect, out of sight of the check.
		Transport: &http.Transport{DialContext: dial.DialContext, ForceAttemptHTTP2: true, DisableKeepAlives: true,
			TLSHandshakeTimeout: 5 * time.Second, MaxResponseHeaderBytes: 256 << 10},
		CheckRedirect: func(r *http.Request, via []*http.Request) error {
			if len(via) > hops || !Allowed(r.URL) {
				return errRefused
			}
			r.Header.Del("Referer")
			return nil
		},
	}
}

var beyond = func() (out []netip.Prefix) {
	for _, s := range strings.Fields(`0.0.0.0/8 100.64.0.0/10 192.0.0.0/24 192.0.2.0/24 192.88.99.0/24 198.18.0.0/15 198.51.100.0/24 203.0.113.0/24 240.0.0.0/4
		2001::/23 2001:db8::/32 2002::/16 3fff::/20`) {
		out = append(out, netip.MustParsePrefix(s))
	}
	return
}()

var (
	inUse = netip.MustParsePrefix("2000::/3")     // all of IPv6 that the internet uses
	nat64 = netip.MustParsePrefix("64:ff9b::/96") // how a phone on an IPv6 network reaches an IPv4 address
)

// public is true for an address on the internet: not this computer, a home
// network, Tailscale or anything else that is only reachable from here.
func public(a netip.Addr) bool {
	a = a.Unmap()
	if nat64.Contains(a) {
		b := a.As16()
		a = netip.AddrFrom4([4]byte(b[12:]))
	}
	if !a.IsGlobalUnicast() || a.IsPrivate() || a.Is6() && !inUse.Contains(a) {
		return false
	}
	for _, p := range beyond {
		if p.Contains(a) {
			return false
		}
	}
	return true
}

var placeholder = regexp.MustCompile(`(^|\.)example\.(com|net|org)$`)

// Allowed is false for an address nobody may look at for a preview: one with a
// password or a Hilltop secret in it, and one that names something on a network
// of one's own. Where a name leads is checked again on connecting.
func Allowed(u *url.URL) bool {
	host := strings.ToLower(strings.TrimSuffix(u.Hostname(), "."))
	if u.Scheme != "https" && u.Scheme != "http" || u.User != nil || host == "" {
		return false
	}
	// A name in other letters can look like another one. Copied from a browser it is plain.
	if strings.ContainsFunc(host, func(r rune) bool { return r <= ' ' || r >= 0x7f }) {
		return false
	}
	if at := strings.TrimSuffix(u.Path, "/"); u.Fragment != "" && (strings.HasSuffix(at, "/join") || strings.HasSuffix(at, "/pair")) {
		return false
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		return reachable(ip)
	}
	dot := strings.LastIndexByte(host, '.')
	if dot < 0 {
		return false
	}
	switch host[dot+1:] {
	case "local", "localhost", "internal", "lan", "home", "arpa", "onion", "test", "invalid", "example":
		return false
	}
	// Set aside for writing about addresses. There is nothing to see.
	return !placeholder.MatchString(host)
}

// Make looks at a page and describes it. The end of ctx makes it give up. If
// only the picture is late or bad, the words come without it.
func Make(ctx context.Context, address string) (*Card, error) {
	u, err := url.Parse(address)
	if err != nil || !Allowed(u) {
		return nil, errRefused
	}
	u.Fragment, u.RawFragment = "", ""
	hc := client()
	c, pictures, err := known(ctx, hc, u)
	if c == nil {
		c, pictures, err = page(ctx, hc, u)
	}
	if err != nil {
		return nil, err
	}
	for _, p := range pictures {
		if c.Picture != nil {
			break
		}
		if b, _, _, err := get(ctx, hc, p, "image/*", pictureBytes); err == nil {
			c.draw(b)
		}
	}
	if c.Title == "" && c.Picture == nil && c.Video == "" {
		return nil, errNothing
	}
	return c, nil
}

func (c *Card) draw(b []byte) {
	if made, err := picture.Card(b); err == nil {
		c.Picture, c.Width, c.Height = made.Data, made.Width, made.Height
	}
}

// get fetches one thing whole, or as far as most lets it.
func get(ctx context.Context, hc *http.Client, address, accept string, most int64) (b []byte, kind string, at *url.URL, err error) {
	u, err := url.Parse(address)
	if err != nil || !Allowed(u) {
		return nil, "", nil, errRefused
	}
	u.Fragment, u.RawFragment = "", ""
	req, err := http.NewRequestWithContext(ctx, "GET", u.String(), nil)
	if err != nil {
		return nil, "", nil, errRefused
	}
	req.Header.Set("User-Agent", agent)
	req.Header.Set("Accept", accept)
	res, err := hc.Do(req)
	if err != nil {
		return nil, "", nil, err
	}
	defer res.Body.Close()
	if res.StatusCode != 200 {
		return nil, "", nil, errNothing
	}
	kind = res.Header.Get("Content-Type")
	if strings.HasPrefix(kind, "video/") {
		return nil, kind, res.Request.URL, nil // its name is all there is to show
	}
	if strings.Contains(kind, "html") { // what it says of itself is near the top
		b, err = io.ReadAll(io.LimitReader(res.Body, pageBytes))
	} else if b, err = io.ReadAll(io.LimitReader(res.Body, most+1)); int64(len(b)) > most {
		return nil, "", nil, errNothing
	}
	return b, kind, res.Request.URL, err
}

// page reads what an ordinary page says in its head, or takes a picture or a
// video that is there by itself.
func page(ctx context.Context, hc *http.Client, u *url.URL) (*Card, []string, error) {
	b, kind, at, err := get(ctx, hc, u.String(), "text/html,application/xhtml+xml,image/*;q=0.8,*/*;q=0.5", pictureBytes)
	if err != nil {
		return nil, nil, err
	}
	plain, params, _ := mime.ParseMediaType(kind)
	switch {
	case playable[plain] && u.Scheme == "https":
		return &Card{Title: fileName(u), Video: u.String()}, nil, nil
	case picture.Type(b) != "":
		c := &Card{Title: fileName(u)}
		if c.draw(b); c.Picture == nil {
			return nil, nil, errNothing
		}
		return c, nil, nil
	case plain != "text/html" && plain != "application/xhtml+xml":
		return nil, nil, errNothing
	}
	h := read(decoded(b, params["charset"]))
	c := &Card{Title: h.first("og:title", "twitter:title", "title"), Text: h.first("og:description", "twitter:description", "description")}
	var pictures []string
	for _, k := range []string{"og:image:secure_url", "og:image", "og:image:url", "twitter:image", "twitter:image:src"} {
		if p := join(at, h[k]); p != "" && (len(pictures) == 0 || pictures[0] != p) {
			pictures = append(pictures, p)
		}
	}
	for _, k := range []string{"og:video:secure_url", "og:video:url", "og:video"} {
		v := join(at, h[k])
		if to, err := url.Parse(v); c.Video == "" && err == nil && to.Scheme == "https" && Allowed(to) && playable[h["og:video:type"]] {
			c.Video = v
		}
	}
	return c, pictures[:min(len(pictures), 2)], nil
}

// The kinds of file that a system's own player plays.
var playable = map[string]bool{"video/mp4": true, "video/quicktime": true, "video/x-m4v": true, "video/webm": true}

func fileName(u *url.URL) string {
	if name := path.Base(u.Path); name != "/" && name != "." {
		return name
	}
	return u.Hostname()
}

func join(at *url.URL, address string) string {
	u, err := url.Parse(strings.TrimSpace(address))
	if err != nil || address == "" {
		return ""
	}
	return at.ResolveReference(u).String()
}

// head is what a page says of itself, by the name it says it under.
type head map[string]string

func (h head) first(names ...string) string {
	for _, n := range names {
		if s := strings.TrimSpace(h[n]); s != "" {
			return s
		}
	}
	return ""
}

var (
	hiddenParts = regexp.MustCompile(`(?is)<!--.*?-->|<(script|style|noscript|svg|template)\b.*?</(script|style|noscript|svg|template)\s*>`)
	metaTag     = regexp.MustCompile(`(?is)<meta\s((?:"[^"]*"|'[^']*'|[^>"'])*)>`)
	titleTag    = regexp.MustCompile(`(?is)<title\b[^>]*>(.*?)</title`)
	attribute   = regexp.MustCompile(`(?s)([a-zA-Z:-]+)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'>]+))`)
	anyTag      = regexp.MustCompile(`(?s)<[^>]*>`)
	charsetIn   = regexp.MustCompile(`(?i)<meta\s[^>]*charset\s*=\s*["']?([\w-]+)`)
)

// read finds the few tags that matter. The first of a name counts.
func read(page string) head {
	page = hiddenParts.ReplaceAllString(page, "")
	h := head{}
	for _, tag := range metaTag.FindAllStringSubmatch(page, 400) {
		var name, content string
		for _, a := range attribute.FindAllStringSubmatch(tag[1], 20) {
			switch value := html.UnescapeString(a[2] + a[3] + a[4]); strings.ToLower(a[1]) {
			case "property", "name":
				if name == "" || strings.HasPrefix(value, "og:") {
					name = strings.ToLower(strings.TrimSpace(value))
				}
			case "content":
				content = value
			}
		}
		if h[name] == "" {
			h[name] = content
		}
	}
	if t := titleTag.FindStringSubmatch(page); t != nil {
		h["title"] = html.UnescapeString(t[1])
	}
	return h
}

func decoded(b []byte, charset string) string {
	if utf8.Valid(b) {
		return string(b)
	}
	if m := charsetIn.FindSubmatch(b); charset == "" && m != nil {
		charset = string(m[1])
	}
	if enc, err := htmlindex.Get(charset); err == nil {
		if out, err := enc.NewDecoder().Bytes(b); err == nil {
			b = out
		}
	}
	return string(bytes.ToValidUTF8(b, []byte("\ufffd")))
}

// known asks the few sites that tell a preview nothing on the page itself, or
// that have something better. A nil card means that this isn't one of them.
func known(ctx context.Context, hc *http.Client, u *url.URL) (*Card, []string, error) {
	ask := func(endpoint string) (o struct {
		Title   string `json:"title"`
		Author  string `json:"author_name"`
		Text    string `json:"description"`
		HTML    string `json:"html"`
		Picture string `json:"thumbnail_url"`
	}, err error) {
		b, _, _, err := get(ctx, hc, endpoint+url.QueryEscape(u.String()), "application/json", pageBytes)
		if err == nil {
			err = json.Unmarshal(b, &o)
		}
		return
	}
	host := site(u)
	if id := youTube(u); id != "" {
		o, err := ask("https://www.youtube.com/oembed?format=json&url=")
		if err != nil || o.Title == "" {
			return nil, nil, err
		}
		// The large one is there for most, and has no black bars.
		return &Card{Title: o.Title, Text: o.Author}, []string{"https://i.ytimg.com/vi/" + id + "/maxresdefault.jpg", "https://i.ytimg.com/vi/" + id + "/hqdefault.jpg"}, nil
	}
	if id, _ := vimeo(u); id != "" {
		if o, err := ask("https://vimeo.com/api/oembed.json?width=1280&url="); err == nil && o.Title != "" {
			return &Card{Title: o.Title, Text: o.Text}, []string{o.Picture}, nil
		}
	}
	if (host == "x.com" || host == "twitter.com") && strings.Contains(u.Path, "/status/") {
		o, err := ask("https://publish.x.com/oembed?omit_script=1&dnt=true&url=")
		if err != nil || o.Author == "" {
			return nil, nil, err
		}
		said, _, _ := strings.Cut(o.HTML, "</p>")
		said = strings.ReplaceAll(said, "<br>", " ")
		return &Card{Title: o.Author, Text: html.UnescapeString(anyTag.ReplaceAllString(said, ""))}, nil, nil
	}
	return nil, nil, nil
}

// Site is what people call the place a link goes to.
func Site(u *url.URL) string { return site(u) }

func site(u *url.URL) string {
	host := strings.ToLower(u.Hostname())
	for _, sub := range []string{"www.", "m.", "mobile.", "music."} {
		host = strings.TrimPrefix(host, sub)
	}
	return host
}

var (
	youTubeID = regexp.MustCompile(`^[\w-]{11}$`)
	vimeoID   = regexp.MustCompile(`^/(?:channels/[\w-]+/|groups/[\w-]+/videos/|video/)?(\d{4,12})(?:/([0-9a-f]{6,20}))?/?$`)
	moment    = regexp.MustCompile(`^(?:(\d+)h)?(?:(\d+)m)?(?:(\d+)s?)?$`)
)

func youTube(u *url.URL) string {
	id := ""
	switch parts := strings.Split(strings.Trim(u.Path, "/"), "/"); site(u) {
	case "youtu.be":
		id = parts[0]
	case "youtube.com", "youtube-nocookie.com":
		if parts[0] == "watch" {
			id = u.Query().Get("v")
		} else if len(parts) == 2 && (parts[0] == "shorts" || parts[0] == "live" || parts[0] == "embed") {
			id = parts[1]
		}
	}
	if !youTubeID.MatchString(id) {
		return ""
	}
	return id
}

func vimeo(u *url.URL) (id, hash string) {
	if host := site(u); host == "vimeo.com" || host == "player.vimeo.com" {
		if m := vimeoID.FindStringSubmatch(u.Path); m != nil {
			return m[1], m[2]
		}
	}
	return "", ""
}

// Player is the page that plays a link's video, for the two sites whose videos
// play only in a player of their own, in the form that sets no cookies. It is
// worked out from the link alone. Nobody's word is taken for it.
func Player(address string) string {
	u, err := url.Parse(address)
	if err != nil || !Allowed(u) {
		return ""
	}
	if id := youTube(u); id != "" {
		q := url.Values{"autoplay": {"1"}, "playsinline": {"1"}, "rel": {"0"}}
		at := u.Query().Get("t")
		if at == "" {
			at = u.Query().Get("start")
		}
		if m := moment.FindStringSubmatch(at); at != "" && m != nil {
			if from, err := time.ParseDuration(zero(m[1]) + "h" + zero(m[2]) + "m" + zero(m[3]) + "s"); err == nil {
				q.Set("start", whole(from))
			}
		}
		return "https://www.youtube-nocookie.com/embed/" + id + "?" + q.Encode()
	}
	if id, hash := vimeo(u); id != "" {
		q := url.Values{"autoplay": {"1"}, "playsinline": {"1"}, "dnt": {"1"}}
		if hash != "" {
			q.Set("h", hash)
		}
		return "https://player.vimeo.com/video/" + id + "?" + q.Encode()
	}
	return ""
}

func zero(s string) string {
	if s == "" {
		return "0"
	}
	return s
}

func whole(d time.Duration) string { return strconv.Itoa(int(d.Seconds())) }
