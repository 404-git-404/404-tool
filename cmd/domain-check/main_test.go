package main

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/pem"
	"errors"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/404-git-404/404-tool/internal/domaincheck"
)

type failingWriter struct {
	err error
}

func (w failingWriter) Write([]byte) (int, error) {
	return 0, w.err
}

type staticResolver struct {
	ipv4 []net.IP
}

func (r staticResolver) LookupIP(_ context.Context, network, _ string) ([]net.IP, error) {
	if network == "ip4" {
		return r.ipv4, nil
	}
	return nil, nil
}

func (r staticResolver) LookupCNAME(_ context.Context, _ string) (string, error) {
	return "", nil
}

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

	domains, reportInput, err := loadDomainsFromArgs(context.Background(), []string{"-f", listFile}, nil)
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

	domains2, reportInput2, err := loadDomainsFromArgs(context.Background(), []string{"--file=" + listFile}, nil)
	if err != nil || strings.Join(domains2, ",") != wantDomains || reportInput2 != "file:targets.txt (4 domains)" {
		t.Fatalf("--file= mismatch: domains=%v input=%q err=%v", domains2, reportInput2, err)
	}

	stdinDomains, stdinInput, err := loadDomainsFromArgs(context.Background(), []string{"--file", "-"}, strings.NewReader("alpha.example/beta.example\n"))
	if err != nil || strings.Join(stdinDomains, ",") != "alpha.example,beta.example" {
		t.Fatalf("stdin mismatch: domains=%v err=%v", stdinDomains, err)
	}
	if stdinInput != "file:stdin (2 domains)" {
		t.Fatalf("stdin reportInput = %q, want %q", stdinInput, "file:stdin (2 domains)")
	}
}

func TestBlockingStdinRespondsToContextCancel(t *testing.T) {
	t.Run("timeout while blocked on stdin returns exit 1", func(t *testing.T) {
		pr, pw := io.Pipe()
		defer pw.Close()
		defer pr.Close()

		ctx, cancel := context.WithTimeout(context.Background(), 40*time.Millisecond)
		defer cancel()

		var stdout bytes.Buffer
		var stderr bytes.Buffer
		started := time.Now()
		status := run(ctx, []string{"-f", "-"}, pr, &stdout, &stderr, false)
		elapsed := time.Since(started)

		if status != 1 {
			t.Fatalf("canceled stdin status = %d, want 1 (stderr=%q)", status, stderr.String())
		}
		if elapsed > 500*time.Millisecond {
			t.Fatalf("canceled stdin took too long: %v", elapsed)
		}
		if !strings.Contains(stderr.String(), "interrupted") {
			t.Fatalf("expected interrupted message on stderr, got %q", stderr.String())
		}
	})

	t.Run("already canceled context on stdin returns exit 1 immediately", func(t *testing.T) {
		pr, pw := io.Pipe()
		defer pw.Close()
		defer pr.Close()

		ctx, cancel := context.WithCancel(context.Background())
		cancel()

		var stdout bytes.Buffer
		var stderr bytes.Buffer
		status := run(ctx, []string{"--file", "-"}, pr, &stdout, &stderr, false)
		if status != 1 {
			t.Fatalf("already-canceled stdin status = %d, want 1 (stderr=%q)", status, stderr.String())
		}
		if !strings.Contains(stderr.String(), "interrupted") {
			t.Fatalf("expected interrupted message on stderr, got %q", stderr.String())
		}
	})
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

func TestRunExitsOneOnStdoutWriteError(t *testing.T) {
	const domain = "write-err.test"
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().UTC().Truncate(time.Second)
	tmpl := &x509.Certificate{
		SerialNumber:          big.NewInt(1),
		Subject:               pkix.Name{CommonName: domain},
		DNSNames:              []string{domain},
		NotBefore:             now.Add(-time.Hour),
		NotAfter:              now.Add(45 * 24 * time.Hour),
		KeyUsage:              x509.KeyUsageDigitalSignature | x509.KeyUsageCertSign,
		ExtKeyUsage:           []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
		IsCA:                  true,
		BasicConstraintsValid: true,
	}
	der, err := x509.CreateCertificate(rand.Reader, tmpl, tmpl, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	keyDER, err := x509.MarshalECPrivateKey(key)
	if err != nil {
		t.Fatal(err)
	}
	cert, err := tls.X509KeyPair(
		pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: der}),
		pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: keyDER}),
	)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	parsed, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	roots.AddCert(parsed)

	srv := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	srv.EnableHTTP2 = true
	srv.TLS = &tls.Config{
		Certificates:     []tls.Certificate{cert},
		MinVersion:       tls.VersionTLS13,
		MaxVersion:       tls.VersionTLS13,
		CurvePreferences: []tls.CurveID{tls.X25519},
		NextProtos:       []string{"h2", "http/1.1"},
	}
	srv.StartTLS()
	defer srv.Close()
	_, port, err := net.SplitHostPort(srv.Listener.Addr().String())
	if err != nil {
		t.Fatal(err)
	}

	origConfigFromEnv := configFromEnv
	configFromEnv = func(func(string) string) (domaincheck.Config, error) {
		cfg := domaincheck.DefaultConfig()
		cfg.Port = port
		cfg.RootCAs = roots
		cfg.Resolver = staticResolver{ipv4: []net.IP{net.ParseIP("127.0.0.1")}}
		cfg.DomainTimeout = 5 * time.Second
		return cfg, nil
	}
	t.Cleanup(func() { configFromEnv = origConfigFromEnv })

	t.Setenv("HOME", t.TempDir())
	var stderr bytes.Buffer
	status := run(context.Background(), []string{domain}, nil, failingWriter{err: errors.New("broken pipe")}, &stderr, false)
	if status != 1 {
		t.Fatalf("stdout write error status = %d, want 1 (stderr=%q)", status, stderr.String())
	}
	if !strings.Contains(stderr.String(), "broken pipe") {
		t.Fatalf("stderr did not report write error: %q", stderr.String())
	}
}
