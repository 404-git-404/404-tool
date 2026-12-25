//go:build windows

package domaincheck

import (
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestWindowsWriteHTMLLogRejectsJunctionAndSymlink(t *testing.T) {
	results := []Result{{Domain: "win.example", Result: Pass}}
	now := time.Date(2026, 8, 14, 2, 30, 0, 0, time.UTC)

	t.Run("normal directory writes report", func(t *testing.T) {
		home := t.TempDir()
		path, err := WriteHTMLLog(home, "win.example", results, now)
		if err != nil {
			t.Fatalf("WriteHTMLLog failed: %v", err)
		}
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatalf("reading written report failed: %v", err)
		}
		if !strings.Contains(string(data), "win.example") {
			t.Fatalf("written report missing domain content")
		}
	})

	t.Run("directory junction is rejected", func(t *testing.T) {
		home := t.TempDir()
		targetDir := t.TempDir()
		junctionPath := filepath.Join(home, "domain-check-logs")

		cmd := exec.Command("cmd", "/c", "mklink", "/J", junctionPath, targetDir)
		if out, err := cmd.CombinedOutput(); err != nil {
			t.Skipf("unable to create directory junction in this environment: %v (%s)", err, string(out))
		}
		t.Cleanup(func() { _ = os.Remove(junctionPath) })

		if _, err := WriteHTMLLog(home, "win.example", results, now); err == nil {
			t.Fatal("WriteHTMLLog accepted Windows directory junction")
		}
		entries, err := os.ReadDir(targetDir)
		if err != nil {
			t.Fatal(err)
		}
		if len(entries) != 0 {
			t.Fatalf("WriteHTMLLog wrote files through junction: %v", entries)
		}
	})

	t.Run("directory symlink is rejected", func(t *testing.T) {
		home := t.TempDir()
		targetDir := t.TempDir()
		linkPath := filepath.Join(home, "domain-check-logs")

		if err := os.Symlink(targetDir, linkPath); err != nil {
			t.Skipf("unable to create symlink without elevated privileges: %v", err)
		}
		t.Cleanup(func() { _ = os.Remove(linkPath) })

		if _, err := WriteHTMLLog(home, "win.example", results, now); err == nil {
			t.Fatal("WriteHTMLLog accepted Windows directory symlink")
		}
		entries, err := os.ReadDir(targetDir)
		if err != nil {
			t.Fatal(err)
		}
		if len(entries) != 0 {
			t.Fatalf("WriteHTMLLog wrote files through symlink: %v", entries)
		}
	})
}
