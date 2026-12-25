//go:build !linux && !darwin && !windows

package storage

import (
	"context"
	"errors"
)

func observeDirectory(context.Context, string, func(), func()) error {
	return errors.New("profile events require macOS, Linux or Windows")
}
