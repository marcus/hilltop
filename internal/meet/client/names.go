package client

import (
	"fmt"
	"math"
	"path/filepath"
	"regexp"
	"runtime"
	"strings"
	"unicode"
)

// FileName turns a name someone else chose into one that is safe to show and
// to write. It names a file and never a place: no separators, nothing hidden,
// nothing that hides its ending. The app and the command both use it, so what
// a file is called on screen is what it is called on the disk.
func FileName(name, kind string) string {
	name = strings.Map(func(r rune) rune {
		switch {
		case unicode.IsSpace(r):
			return ' ' // before unsafe, since a tab or a new line is both
		case unsafe(r) || r == unicode.ReplacementChar || r == '/' || r == '\\' || r == ':' || unicode.Is(unicode.Cf, r) || runtime.GOOS == "windows" && strings.ContainsRune(`<>"|?*`, r):
			return '_'
		}
		return r
	}, strings.ToValidUTF8(name, "_"))
	// Runs of spaces push an ending out of sight.
	name = strings.Join(strings.Fields(name), " ")
	name = strings.Trim(strings.TrimLeft(name, ". "), " ")
	name = strings.TrimRight(name, ". ")
	if strings.Trim(name, "_. ") == "" {
		name = "File"
	}
	// Windows keeps these for devices, whatever their ending is.
	if first, _, _ := strings.Cut(name, "."); runtime.GOOS == "windows" && device.MatchString(strings.TrimSpace(first)) {
		name = "_" + name
	}
	// A picture ends like one, or opening it later would be a surprise.
	if ends := pictureTypes[kind]; ends != nil {
		ok := false
		for _, e := range ends {
			ok = ok || strings.EqualFold(filepath.Ext(name), e)
		}
		if !ok {
			name += ends[0]
		}
	}
	ext := filepath.Ext(name)
	if len(ext) > 20 {
		ext = ""
	}
	stem := strings.TrimSuffix(name, ext)
	for len(stem)+len(ext) > 180 || len([]rune(stem)) > 120 {
		r := []rune(stem)
		stem = strings.TrimRight(string(r[:len(r)-1]), " ")
	}
	return stem + ext
}

var device = regexp.MustCompile(`(?i)^(con|prn|aux|nul|conin\$|conout\$|(com|lpt)[0-9¹²³])$`)

// pictureTypes are the formats shown as pictures, with the endings each may
// have. They are the ones package picture reads.
var pictureTypes = map[string][]string{
	"image/png":  {".png"},
	"image/jpeg": {".jpeg", ".jpg", ".jpe"},
	"image/gif":  {".gif"},
	"image/webp": {".webp"},
}

var kindOfFile = regexp.MustCompile(`^[a-z]+/[a-z0-9][a-z0-9.+-]{0,80}$`)

// SizeText writes a size the way the Finder does.
func SizeText(n int64) string {
	switch f := float64(n); {
	case n == 1:
		return "1 byte"
	case n < 1000:
		return fmt.Sprintf("%d bytes", n)
	case f < 999.5e3:
		return fmt.Sprintf("%.0f KB", f/1e3)
	case f < 999.95e6:
		return strings.Replace(fmt.Sprintf("%.1f MB", math.Round(f/1e5)/10), ".0 ", " ", 1)
	default:
		return fmt.Sprintf("%.2f GB", f/1e9)
	}
}
