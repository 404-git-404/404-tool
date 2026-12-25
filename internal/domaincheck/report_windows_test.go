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

func TestToExtendedWindowsPath(t *testing.T) {
	tests := []struct {
		name  string
		input string
		want  string
	}{
		{
			name:  "local drive path",
			input: `C:\Users\alice\logs\..\domain-check-logs`,
			want:  `\\?\C:\Users\alice\domain-check-logs`,
		},
		{
			name:  "UNC path",
			input: `\\fileserver\share\dir\..\domain-check-logs`,
			want:  `\\?\UNC\fileserver\share\domain-check-logs`,
		},
		{
			name:  "already extended path preserved",
			input: `\\?\C:\Users\alice\domain-check-logs`,
			want:  `\\?\C:\Users\alice\domain-check-logs`,
		},
		{
			name:  "device namespace path preserved",
			input: `\\.\C:\Users\alice\domain-check-logs`,
			want:  `\\.\C:\Users\alice\domain-check-logs`,
		},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			got, err := toExtendedWindowsPath(test.input)
			if err != nil {
				t.Fatalf("toExtendedWindowsPath(%q) error: %v", test.input, err)
			}
			if got != test.want {
				t.Fatalf("toExtendedWindowsPath(%q) = %q, want %q", test.input, got, test.want)
			}
		})
	}
}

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

	t.Run("long path exceeding MAX_PATH writes report", func(t *testing.T) {
		base := t.TempDir()
		segment := strings.Repeat("a", 50)
		longHome := filepath.Join(base, segment, segment, segment, segment, segment)
		if len(filepath.Join(longHome, "domain-check-logs")) <= 260 {
			t.Fatalf("expected test log directory path > 260 chars, got %d", len(filepath.Join(longHome, "domain-check-logs")))
		}
		path, err := WriteHTMLLog(longHome, "win.example", results, now)
		if err != nil {
			t.Fatalf("WriteHTMLLog on long path (>MAX_PATH) failed: %v", err)
		}
		if len(path) <= 260 {
			t.Fatalf("expected written report path > 260 chars, got %d", len(path))
		}
		data, err := os.ReadFile(path)
		if err != nil {
			t.Fatalf("reading long-path report failed: %v", err)
		}
		if !strings.Contains(string(data), "win.example") {
			t.Fatalf("long-path report missing domain content")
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
