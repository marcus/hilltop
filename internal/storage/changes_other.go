//go:build !linux && !darwin

package storage

import (
	"context"
	"errors"
)

func observeDirectory(context.Context, string, func(), func()) error {
	return errors.New("profile events require macOS or Linux")
}
