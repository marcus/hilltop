//go:build !server

package main

import "testing"

func TestTheCommandOnPath(t *testing.T) {
	const bin = `C:\Users\sam\AppData\Local\Programs\Hilltop\bin`
	for _, c := range []struct{ before, after string }{
		{``, bin},
		{`%USERPROFILE%\go\bin`, `%USERPROFILE%\go\bin;` + bin},
		{`C:\a;C:\b;`, `C:\a;C:\b;` + bin},
	} {
		if got := onPath(c.before, bin, true); got != c.after || onPath(got, bin, true) != got {
			t.Errorf("%q became %q", c.before, got)
		}
	}
	if got := onPath(`C:\a;`+bin+`\;C:\b`, bin, false); got != `C:\a;C:\b` {
		t.Errorf("left %q", got)
	}
	if got := onPath(`C:\a`, bin, false); got != `C:\a` {
		t.Errorf("changed %q", got)
	}
}
