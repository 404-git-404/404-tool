package main

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestColorSelection(t *testing.T) {
	if !colorEnabled(os.ModeCharDevice, false) {
		t.Fatal("TTY output should enable color")
	}
	if colorEnabled(0, false) {
		t.Fatal("non-TTY output should disable color")
	}
	if colorEnabled(os.ModeCharDevice, true) {
		t.Fatal("NO_COLOR should disable color")
	}
}

func TestVersion(t *testing.T) {
	originalVersion, originalCommit, originalBuildDate := version, commit, buildDate
	version, commit, buildDate = "v0.3.0", "0123456789abcdef", "2026-08-14T00:00:00Z"
	t.Cleanup(func() {
		version, commit, buildDate = originalVersion, originalCommit, originalBuildDate
	})
	var stdout bytes.Buffer
	var stderr bytes.Buffer
	if status := run(context.Background(), []string{"--version"}, nil, &stdout, &stderr, false); status != 0 {
		t.Fatalf("--version status = %d", status)
	}
	want := "domain-check Go v0.3.0 (commit 0123456789abcdef, built 2026-08-14T00:00:00Z)\n"
	if stdout.String() != want {
		t.Fatalf("--version output = %q, want %q", stdout.String(), want)
	}
	if stderr.Len() != 0 {
		t.Fatalf("--version stderr = %q", stderr.String())
	}
}

func TestHelpFlags(t *testing.T) {
	for _, flag := range []string{"-h", "--help"} {
		t.Run(flag, func(t *testing.T) {
			var stdout bytes.Buffer
			var stderr bytes.Buffer
			if status := run(context.Background(), []string{flag}, nil, &stdout, &stderr, false); status != 0 {
				t.Fatalf("%s status = %d, want 0", flag, status)
			}
			if !strings.Contains(stdout.String(), "Usage:") || !strings.Contains(stdout.String(), "--file") {
				t.Fatalf("%s stdout missing usage: %q", flag, stdout.String())
			}
			if stderr.Len() != 0 {
				t.Fatalf("%s stderr = %q, want empty", flag, stderr.String())
			}
		})
	}
}

func TestInvalidArgumentsAndParseErrorsReportDetails(t *testing.T) {
	tests := []struct {
		name       string
		args       []string
		stdin      string
		wantStderr string
	}{
		{
			name:       "no args",
			args:       nil,
			wantStderr: "Usage:",
		},
		{
			name:       "invalid positional domain preserved",
			args:       []string{"example.com/bad_domain!"},
			wantStderr: "bad_domain!",
		},
		{
			name:       "unknown option",
			args:       []string{"--unknown"},
			wantStderr: "unknown option: --unknown",
		},
		{
			name:       "missing file path for -f",
			args:       []string{"-f"},
			wantStderr: "requires a file path",
		},
		{
			name:       "invalid domain in stdin preserved",
			args:       []string{"-f", "-"},
			stdin:      "# comment\nexample.com\nnot_a_valid_host\n",
			wantStderr: "not_a_valid_host",
		},
		{
			name:       "empty stdin rejected",
			args:       []string{"--file", "-"},
			stdin:      "\n# only comments\n   \n",
			wantStderr: "no domains found",
		},
		{
			name:       "missing file returns error",
			args:       []string{"--file", filepath.Join(t.TempDir(), "does-not-exist.txt")},
			wantStderr: "Usage:",
		},
	}

	for _, test := range tests {
		t.Run(test.name, func(t *testing.T) {
			var stdout bytes.Buffer
			var stderr bytes.Buffer
			status := run(context.Background(), test.args, strings.NewReader(test.stdin), &stdout, &stderr, false)
			if status != 2 {
				t.Fatalf("status = %d, want 2 (stderr=%q)", status, stderr.String())
			}
			if !strings.Contains(stderr.String(), test.wantStderr) {
				t.Fatalf("stderr = %q, want substring %q", stderr.String(), test.wantStderr)
			}
			if !strings.Contains(stderr.String(), "Usage:") {
				t.Fatalf("stderr missing Usage: %q", stderr.String())
			}
			if stdout.Len() != 0 {
				t.Fatalf("stdout = %q, want empty", stdout.String())
			}
		})
	}
}

func TestLoadDomainsFromFileAndStdin(t *testing.T) {
	dir := t.TempDir()
	listFile := filepath.Join(dir, "targets.txt")
	content := "# Header comment\n\nEXAMPLE.com  foo.example/bar.example # inline comment\nfoo.example\nbaz.example\n"
	if err := os.WriteFile(listFile, []byte(content), 0o600); err != nil {
		t.Fatal(err)
	}

	domains, reportInput, err := loadDomainsFromArgs([]string{"-f", listFile}, nil)
	if err != nil {
		t.Fatalf("loadDomainsFromArgs(-f) error: %v", err)
	}
	wantDomains := "example.com,foo.example,bar.example,baz.example"
	if strings.Join(domains, ",") != wantDomains {
		t.Fatalf("domains = %v, want %s", domains, wantDomains)
	}
	if reportInput != "file:targets.txt (4 domains)" {
		t.Fatalf("reportInput = %q, want %q", reportInput, "file:targets.txt (4 domains)")
	}

	domains2, reportInput2, err := loadDomainsFromArgs([]string{"--file=" + listFile}, nil)
	if err != nil || strings.Join(domains2, ",") != wantDomains || reportInput2 != "file:targets.txt (4 domains)" {
		t.Fatalf("--file= mismatch: domains=%v input=%q err=%v", domains2, reportInput2, err)
	}

	stdinDomains, stdinInput, err := loadDomainsFromArgs([]string{"--file", "-"}, strings.NewReader("alpha.example/beta.example\n"))
	if err != nil || strings.Join(stdinDomains, ",") != "alpha.example,beta.example" {
		t.Fatalf("stdin mismatch: domains=%v err=%v", stdinDomains, err)
	}
	if stdinInput != "file:stdin (2 domains)" {
		t.Fatalf("stdin reportInput = %q, want %q", stdinInput, "file:stdin (2 domains)")
	}
}

func TestCanceledContextExitsNonZero(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	var stdout bytes.Buffer
	var stderr bytes.Buffer
	status := run(ctx, []string{"example.invalid"}, nil, &stdout, &stderr, false)
	if status != 1 {
		t.Fatalf("canceled run status = %d, want 1 (stderr=%q)", status, stderr.String())
	}
}
