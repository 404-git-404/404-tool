//go:build unix && !linux

package domaincheck

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
)

func writeHTMLLogFile(directory, stamp string, rendered []byte) (string, error) {
	const flags = syscall.O_RDONLY | syscall.O_DIRECTORY | syscall.O_NOFOLLOW | syscall.O_CLOEXEC
	dirFD, err := syscall.Open(directory, flags, 0)
	if errors.Is(err, syscall.ENOENT) {
		if mkErr := os.MkdirAll(directory, 0o700); mkErr != nil {
			return "", mkErr
		}
		dirFD, err = syscall.Open(directory, flags, 0)
	}
	if err != nil {
		if errors.Is(err, syscall.ELOOP) {
			return "", errors.New("log directory must not be a symlink")
		}
		if errors.Is(err, syscall.ENOTDIR) {
			return "", errors.New("log directory path exists and is not a directory")
		}
		return "", err
	}
	dirFile := os.NewFile(uintptr(dirFD), directory)
	defer dirFile.Close()

	dirInfo, err := dirFile.Stat()
	if err != nil {
		return "", err
	}
	if !dirInfo.IsDir() {
		return "", errors.New("log directory path exists and is not a directory")
	}
	st, ok := dirInfo.Sys().(*syscall.Stat_t)
	if !ok {
		return "", errors.New("unable to inspect log directory metadata")
	}
	if int(st.Uid) != os.Geteuid() {
		return "", errors.New("log directory must be owned by the current user")
	}
	if (st.Mode & 0o7777) != 0o700 {
		if err := syscall.Fchmod(dirFD, 0o700); err != nil {
			return "", fmt.Errorf("unable to tighten log directory permissions: %w", err)
		}
	}

	root, err := os.OpenRoot(directory)
	if err != nil {
		return "", err
	}
	defer root.Close()

	rootInfo, err := root.Stat(".")
	if err != nil {
		return "", err
	}
	if !os.SameFile(dirInfo, rootInfo) {
		return "", errors.New("log directory changed while opening")
	}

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
