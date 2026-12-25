//go:build windows

package domaincheck

import (
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"unsafe"
)

const (
	fileReadAttributes       = 0x00000080
	fileFlagOpenReparsePoint = 0x00200000
	fileIDInfoClass          = 18 // FileIdInfo
)

type fileIDInfo struct {
	VolumeSerialNumber uint64
	FileID             [16]byte
}

var procGetFileInformationByHandleEx = syscall.NewLazyDLL("kernel32.dll").NewProc("GetFileInformationByHandleEx")

func getFileIDInfo(handle syscall.Handle) (fileIDInfo, error) {
	var info fileIDInfo
	r1, _, callErr := procGetFileInformationByHandleEx.Call(
		uintptr(handle),
		uintptr(fileIDInfoClass),
		uintptr(unsafe.Pointer(&info)),
		unsafe.Sizeof(info),
	)
	if r1 == 0 {
		if callErr != nil && callErr != syscall.Errno(0) {
			return fileIDInfo{}, callErr
		}
		return fileIDInfo{}, errors.New("GetFileInformationByHandleEx failed")
	}
	return info, nil
}

func toExtendedWindowsPath(path string) (string, error) {
	if strings.HasPrefix(path, `\\?\`) || strings.HasPrefix(path, `\\.\`) {
		return path, nil
	}
	abs, err := filepath.Abs(path)
	if err != nil {
		return "", err
	}
	cleaned := filepath.Clean(abs)
	if strings.HasPrefix(cleaned, `\\`) {
		return `\\?\UNC\` + strings.TrimPrefix(cleaned, `\\`), nil
	}
	return `\\?\` + cleaned, nil
}

func openSafeLogDirHandle(directory string) (syscall.Handle, error) {
	extPath, err := toExtendedWindowsPath(directory)
	if err != nil {
		return syscall.InvalidHandle, err
	}
	ptr, err := syscall.UTF16PtrFromString(extPath)
	if err != nil {
		return syscall.InvalidHandle, err
	}
	const share = syscall.FILE_SHARE_READ | syscall.FILE_SHARE_WRITE | syscall.FILE_SHARE_DELETE
	const flags = syscall.FILE_FLAG_BACKUP_SEMANTICS | fileFlagOpenReparsePoint

	handle, err := syscall.CreateFile(ptr, fileReadAttributes, share, nil, syscall.OPEN_EXISTING, flags, 0)
	if errors.Is(err, syscall.ERROR_FILE_NOT_FOUND) || errors.Is(err, syscall.ERROR_PATH_NOT_FOUND) {
		if mkErr := os.MkdirAll(directory, 0o700); mkErr != nil {
			return syscall.InvalidHandle, mkErr
		}
		handle, err = syscall.CreateFile(ptr, fileReadAttributes, share, nil, syscall.OPEN_EXISTING, flags, 0)
	}
	if err != nil {
		return syscall.InvalidHandle, err
	}
	return handle, nil
}

func writeHTMLLogFile(directory, stamp string, rendered []byte) (string, error) {
	hDir, err := openSafeLogDirHandle(directory)
	if err != nil {
		return "", err
	}
	defer func() { _ = syscall.CloseHandle(hDir) }()

	var dirInfo syscall.ByHandleFileInformation
	if err := syscall.GetFileInformationByHandle(hDir, &dirInfo); err != nil {
		return "", err
	}
	if dirInfo.FileAttributes&syscall.FILE_ATTRIBUTE_REPARSE_POINT != 0 {
		return "", errors.New("log directory must not be a symlink or junction")
	}
	if dirInfo.FileAttributes&syscall.FILE_ATTRIBUTE_DIRECTORY == 0 {
		return "", errors.New("log directory path exists and is not a directory")
	}
	dirID, err := getFileIDInfo(hDir)
	if err != nil {
		return "", fmt.Errorf("unable to query log directory file ID: %w", err)
	}

	root, err := os.OpenRoot(directory)
	if err != nil {
		return "", err
	}
	defer root.Close()

	rootDir, err := root.Open(".")
	if err != nil {
		return "", err
	}
	var rootInfo syscall.ByHandleFileInformation
	infoErr := syscall.GetFileInformationByHandle(syscall.Handle(rootDir.Fd()), &rootInfo)
	var rootID fileIDInfo
	var idErr error
	if infoErr == nil {
		rootID, idErr = getFileIDInfo(syscall.Handle(rootDir.Fd()))
	}
	_ = rootDir.Close()
	if infoErr != nil {
		return "", infoErr
	}
	if idErr != nil {
		return "", fmt.Errorf("unable to query root directory file ID: %w", idErr)
	}
	if rootInfo.FileAttributes&syscall.FILE_ATTRIBUTE_REPARSE_POINT != 0 ||
		rootInfo.FileAttributes&syscall.FILE_ATTRIBUTE_DIRECTORY == 0 ||
		rootID.VolumeSerialNumber != dirID.VolumeSerialNumber ||
		rootID.FileID != dirID.FileID {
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
