package main

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"os/signal"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"

	"github.com/404-git-404/404-tool/internal/domaincheck"
)

var version = "dev"
var commit = "unknown"
var buildDate = "unknown"

var configFromEnv = domaincheck.ConfigFromEnv

func main() {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	code := run(ctx, os.Args[1:], os.Stdin, os.Stdout, os.Stderr, outputColorEnabled(os.Stdout))
	stop()
	os.Exit(code)
}

func run(ctx context.Context, args []string, stdin io.Reader, stdout, stderr io.Writer, color bool) int {
	if len(args) == 1 && args[0] == "--version" {
		fmt.Fprintf(stdout, "domain-check Go %s (commit %s, built %s)\n", version, commit, buildDate)
		return 0
	}
	if len(args) == 1 && (args[0] == "-h" || args[0] == "--help") {
		fmt.Fprintln(stdout, domaincheck.Usage)
		return 0
	}

	domains, reportInput, err := loadDomainsFromArgs(ctx, args, stdin)
	if err != nil {
		if ctx.Err() != nil && (errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded)) {
			fmt.Fprintf(stderr, "domain-check: interrupted: %v\n", err)
			return 1
		}
		fmt.Fprintf(stderr, "domain-check: %v\n%s\n", err, domaincheck.Usage)
		return 2
	}

	cfg, err := configFromEnv(os.Getenv)
	if err != nil {
		fmt.Fprintf(stderr, "domain-check: %v\n", err)
		return 2
	}
	detector, err := domaincheck.New(cfg)
	if err != nil {
		fmt.Fprintf(stderr, "domain-check: %v\n", err)
		return 2
	}
	results := detector.Run(ctx, domains, func(done, total int, domain string) {
		fmt.Fprintf(stderr, "[%d/%d] %s\n", done, total, domain)
	})
	if ctx.Err() != nil {
		fmt.Fprintf(stderr, "domain-check: interrupted: %v\n", ctx.Err())
		return 1
	}
	if err := domaincheck.PrintTable(stdout, results, color); err != nil {
		fmt.Fprintf(stderr, "domain-check: unable to write output: %v\n", err)
		return 1
	}
	if path, err := domaincheck.WriteHTMLLog(os.Getenv("HOME"), reportInput, results, cfg.Now()); err != nil {
		fmt.Fprintf(stderr, "domain-check: WARN: unable to write HTML log: %v\n", err)
	} else {
		fmt.Fprintf(stderr, "HTML log: %s\n", path)
	}
	for _, result := range results {
		if result.Result == domaincheck.Fail {
			return 1
		}
	}
	return 0
}

func loadDomainsFromArgs(ctx context.Context, args []string, stdin io.Reader) ([]string, string, error) {
	if len(args) == 0 {
		return nil, "", errors.New("missing domain list")
	}

	var filePath string
	useFile := false
	switch {
	case args[0] == "-f" || args[0] == "--file":
		if len(args) != 2 {
			return nil, "", fmt.Errorf("option %s requires a file path", args[0])
		}
		filePath = args[1]
		useFile = true
	case strings.HasPrefix(args[0], "--file="):
		if len(args) != 1 {
			return nil, "", errors.New("unexpected extra arguments")
		}
		filePath = strings.TrimPrefix(args[0], "--file=")
		useFile = true
	case strings.HasPrefix(args[0], "-f="):
		if len(args) != 1 {
			return nil, "", errors.New("unexpected extra arguments")
		}
		filePath = strings.TrimPrefix(args[0], "-f=")
		useFile = true
	}

	if useFile {
		if filePath == "" {
			return nil, "", errors.New("file path must not be empty")
		}
		if ctx.Err() != nil {
			return nil, "", ctx.Err()
		}
		domains, err := readDomainsCancelable(ctx, filePath, stdin)
		if err != nil {
			return nil, "", err
		}
		return domains, domaincheck.SummarizeReportInput(filePath, "", domains), nil
	}

	if len(args) != 1 {
		return nil, "", errors.New("expected a single domain list argument or -f/--file")
	}
	if strings.HasPrefix(args[0], "-") {
		return nil, "", fmt.Errorf("unknown option: %s", args[0])
	}
	domains, err := domaincheck.ParseDomains(args[0])
	if err != nil {
		return nil, "", err
	}
	return domains, domaincheck.SummarizeReportInput("", args[0], domains), nil
}

func readDomainsCancelable(ctx context.Context, filePath string, stdin io.Reader) ([]string, error) {
	type readResult struct {
		domains []string
		err     error
	}
	resultCh := make(chan readResult, 1)
	var openedFileMu sync.Mutex
	var openedFile *os.File
	var canceled atomic.Bool

	go func() {
		var reader io.Reader
		if filePath == "-" {
			if stdin == nil {
				resultCh <- readResult{err: errors.New("stdin is unavailable")}
				return
			}
			reader = stdin
		} else {
			file, err := os.Open(filePath)
			if err != nil {
				resultCh <- readResult{err: err}
				return
			}
			openedFileMu.Lock()
			if canceled.Load() {
				openedFileMu.Unlock()
				_ = file.Close()
				resultCh <- readResult{err: ctx.Err()}
				return
			}
			openedFile = file
			openedFileMu.Unlock()
			defer file.Close()
			reader = file
		}
		domains, err := domaincheck.ParseDomainsFromReader(reader)
		resultCh <- readResult{domains: domains, err: err}
	}()

	select {
	case res := <-resultCh:
		return res.domains, res.err
	case <-ctx.Done():
		canceled.Store(true)
		openedFileMu.Lock()
		if openedFile != nil {
			_ = openedFile.Close()
		}
		openedFileMu.Unlock()
		if filePath == "-" {
			if closer, ok := stdin.(io.Closer); ok && stdin != os.Stdin {
				_ = closer.Close()
			}
		}
		return nil, ctx.Err()
	}
}

func outputColorEnabled(file *os.File) bool {
	_, noColor := os.LookupEnv("NO_COLOR")
	info, err := file.Stat()
	return err == nil && colorEnabled(info.Mode(), noColor)
}

func colorEnabled(mode os.FileMode, noColor bool) bool {
	return mode&os.ModeCharDevice != 0 && !noColor
}
