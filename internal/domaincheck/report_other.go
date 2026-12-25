//go:build !unix && !windows

package domaincheck

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

func ensureSafeLogDirOther(directory string) error {
	info, err := os.Lstat(directory)
	if err == nil {
		if info.Mode()&os.ModeSymlink != 0 {
			return errors.New("log directory must not be a symlink")
		}
		if !info.IsDir() {
			return errors.New("log directory path exists and is not a directory")
		}
		return nil
	}
	if !errors.Is(err, os.ErrNotExist) {
		return err
	}
	if err := os.MkdirAll(directory, 0o700); err != nil {
		return err
	}
	info, err = os.Lstat(directory)
	if err != nil {
		return err
	}
	if info.Mode()&os.ModeSymlink != 0 || !info.IsDir() {
		return errors.New("log directory must be a real directory")
	}
	return nil
}

func writeHTMLLogFile(directory, stamp string, rendered []byte) (string, error) {
	if err := ensureSafeLogDirOther(directory); err != nil {
		return "", err
	}
	root, err := os.OpenRoot(directory)
	if err != nil {
		return "", err
	}
	defer root.Close()

	for suffix := 0; suffix < 1000; suffix++ {
		name := fmt.Sprintf("domain-check-%s.html", stamp)
		if suffix > 0 {
			name = fmt.Sprintf("domain-check-%s-%d.html", stamp, suffix)
		}
		file, err := root.OpenFile(name, os.O_WRONLY|os.O_CREATE|os.O_EXCL, 0o600)
		if errors.Is(err, os.ErrExist) {
			continue
		}
		if err != nil {
			return "", err
		}
		_, writeErr := file.Write(rendered)
		closeErr := file.Close()
		if writeErr != nil || closeErr != nil {
			_ = root.Remove(name)
			if writeErr != nil {
				return "", writeErr
			}
			return "", closeErr
		}
		return filepath.Abs(filepath.Join(directory, name))
	}
	return "", errors.New("unable to reserve a unique HTML log")
}
