//go:build linux

package domaincheck

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"syscall"
)

func openSafeLogDirFD(directory string) (int, error) {
	const flags = syscall.O_RDONLY | syscall.O_DIRECTORY | syscall.O_NOFOLLOW | syscall.O_CLOEXEC
	dirFD, err := syscall.Open(directory, flags, 0)
	if errors.Is(err, syscall.ENOENT) {
		if mkErr := os.MkdirAll(directory, 0o700); mkErr != nil {
			return -1, mkErr
		}
		dirFD, err = syscall.Open(directory, flags, 0)
	}
	if err != nil {
		if errors.Is(err, syscall.ELOOP) {
			return -1, errors.New("log directory must not be a symlink")
		}
		if errors.Is(err, syscall.ENOTDIR) {
			return -1, errors.New("log directory path exists and is not a directory")
		}
		return -1, err
	}

	var st syscall.Stat_t
	if err := syscall.Fstat(dirFD, &st); err != nil {
		_ = syscall.Close(dirFD)
		return -1, err
	}
	if (st.Mode & syscall.S_IFMT) != syscall.S_IFDIR {
		_ = syscall.Close(dirFD)
		return -1, errors.New("log directory path exists and is not a directory")
	}
	if int(st.Uid) != os.Geteuid() {
		_ = syscall.Close(dirFD)
		return -1, errors.New("log directory must be owned by the current user")
	}
	if (st.Mode & 0o7777) != 0o700 {
		if err := syscall.Fchmod(dirFD, 0o700); err != nil {
			_ = syscall.Close(dirFD)
			return -1, fmt.Errorf("unable to tighten log directory permissions: %w", err)
		}
	}
	return dirFD, nil
}

func writeHTMLLogFile(directory, stamp string, rendered []byte) (string, error) {
	dirFD, err := openSafeLogDirFD(directory)
	if err != nil {
		return "", err
	}
	defer func() { _ = syscall.Close(dirFD) }()

	const fileFlags = syscall.O_WRONLY | syscall.O_CREAT | syscall.O_EXCL | syscall.O_NOFOLLOW | syscall.O_CLOEXEC
	for suffix := 0; suffix < 1000; suffix++ {
		name := fmt.Sprintf("domain-check-%s.html", stamp)
		if suffix > 0 {
			name = fmt.Sprintf("domain-check-%s-%d.html", stamp, suffix)
		}
		fd, err := syscall.Openat(dirFD, name, fileFlags, 0o600)
		if errors.Is(err, syscall.EEXIST) {
			continue
		}
		if err != nil {
			return "", err
		}
		fullPath := filepath.Join(directory, name)
		file := os.NewFile(uintptr(fd), fullPath)
		_, writeErr := file.Write(rendered)
		closeErr := file.Close()
		if writeErr != nil || closeErr != nil {
			_ = syscall.Unlinkat(dirFD, name)
			if writeErr != nil {
				return "", writeErr
			}
			return "", closeErr
		}
		return filepath.Abs(fullPath)
	}
	return "", errors.New("unable to reserve a unique HTML log")
}
