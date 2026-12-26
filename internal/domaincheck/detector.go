package domaincheck

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"fmt"
	"math"
	"net"
	"net/http"
	"net/url"
	"sort"
	"strings"
	"sync"
	"time"
)

type Detector struct {
	cfg        Config
	dnsSlots   chan struct{}
	readySlots chan struct{}
}

const bashCompatibleUserAgent = "Mozilla/5.0 (X11; Linux x86_64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/127.0 Safari/537.36"

func New(cfg Config) (*Detector, error) {
	if cfg.Concurrency < 1 || cfg.DNSConcurrency < 1 || cfg.ReadyConcurrency < 1 || cfg.Port == "" || cfg.Resolver == nil ||
		cfg.DialContext == nil || cfg.Now == nil {
		return nil, errors.New("invalid detector configuration")
	}
	return &Detector{
		cfg:        cfg,
		dnsSlots:   make(chan struct{}, cfg.DNSConcurrency),
		readySlots: make(chan struct{}, cfg.ReadyConcurrency),
	}, nil
}

func (d *Detector) Run(ctx context.Context, domains []string, progress func(int, int, string)) []Result {
	return runPool(ctx, domains, d.cfg.Concurrency, func(ctx context.Context, domain string) Result {
		return d.checkWithBudget(ctx, domain, d.cfg.DomainTimeout)
	}, progress)
}

func runPool(ctx context.Context, domains []string, workers int, check func(context.Context, string) Result, progress func(int, int, string)) []Result {
	type job struct {
		index  int
		domain string
	}
	type completed struct {
		index  int
		result Result
	}
	jobs := make(chan job)
	done := make(chan completed)
	var wg sync.WaitGroup
	if workers > len(domains) {
		workers = len(domains)
	}
	if workers < 1 {
		workers = 1
	}
	for range workers {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for item := range jobs {
				if ctx.Err() != nil {
					return
				}
				result := check(ctx, item.domain)
				if ctx.Err() != nil {
					return
				}
				done <- completed{item.index, result}
			}
		}()
	}
	go func() {
		defer func() {
			close(jobs)
			wg.Wait()
			close(done)
		}()
		for index, domain := range domains {
			if ctx.Err() != nil {
				return
			}
			select {
			case <-ctx.Done():
				return
			case jobs <- job{index, domain}:
			}
		}
	}()
	results := make([]Result, len(domains))
	count := 0
	for item := range done {
		results[item.index] = item.result
		count++
		if progress != nil && ctx.Err() == nil {
			progress(count, len(domains), item.result.Domain)
		}
	}
	return results
}

func (d *Detector) Check(ctx context.Context, domain string) Result {
	return d.checkWithBudget(ctx, domain, 0)
}

func withBudget(parent context.Context, hasBudget bool, budget time.Duration) (context.Context, context.CancelFunc) {
	if !hasBudget {
		return parent, func() {}
	}
	if budget < 0 {
		budget = 0
	}
	return context.WithTimeout(parent, budget)
}

func (d *Detector) checkWithBudget(parentCtx context.Context, domain string, budget time.Duration) Result {
	result := Result{
		Domain: domain, IP: "-", TLS13: Fail, X25519: Fail, H2: Fail,
		ReadyMS: "-", CertDays: "-", CDN: "-", HTTP: "-", Redirect: "-", Result: Pass,
	}
	if parentCtx.Err() != nil {
		result.Result = Fail
		return result
	}

	hasBudget := budget > 0
	phase1Start := time.Now()
	phase1Ctx, cancelPhase1 := withBudget(parentCtx, hasBudget, budget)

	target, err := d.resolve(phase1Ctx, domain)
	if err != nil || target.IP == nil {
		cancelPhase1()
		result.Result = Fail
		result.Reasons = append(result.Reasons, Reason{Fail, "DNS 无法解析"})
		return result
	}
	chosenIP := target.IP
	tcpOK := false
	for _, candidate := range candidateIPs(target) {
		if err := d.probeTCP(phase1Ctx, candidate); err == nil {
			chosenIP = candidate
			tcpOK = true
			break
		}
	}
	result.IP = chosenIP.String()
	if !tcpOK {
		cancelPhase1()
		result.Result = Fail
		result.Reasons = append(result.Reasons, Reason{Fail, "TCP 443 不可达"})
		return result
	}

	tlsResult, tlsOK := d.probeTLSWithFallback(phase1Ctx, domain, chosenIP)
	cancelPhase1()
	elapsedBeforeQueue := time.Since(phase1Start)

	if tlsResult.TLS13 {
		result.TLS13 = Pass
		if tlsResult.X25519 {
			result.X25519 = Pass
		}
		if tlsResult.H2 {
			result.H2 = Pass
		}
		if tlsResult.Cert {
			result.CertDays = fmt.Sprintf("%d", tlsResult.CertDays)
		} else {
			result.CertDays = "FAIL"
		}
	} else {
		result.X25519 = "-"
		result.H2 = "-"
		result.CertDays = "-"
	}
	if !tlsOK {
		addCoreTLSReasons(&result, tlsResult)
		result.Result = Fail
		return result
	}

	remainingBudget := budget - elapsedBeforeQueue
	var postQueueCtx context.Context
	var cancelPost context.CancelFunc

	if tlsResult.X25519 && tlsResult.H2 && tlsResult.Cert {
		// Wait for a ready slot on parentCtx so queueing behind large batches
		// does not burn this domain's active DomainTimeout budget before READY/HTTP.
		if err := d.acquireReadySlot(parentCtx); err != nil {
			result.Reasons = append(result.Reasons, Reason{Warn, "连接就绪计时样本不足（0/3）"})
			postQueueCtx, cancelPost = parentCtx, func() {}
		} else {
			postQueueCtx, cancelPost = withBudget(parentCtx, hasBudget, remainingBudget)
			var ready []time.Duration
			func() {
				defer d.releaseReadySlot()
				ready = d.sampleReady(postQueueCtx, func(ctx context.Context) (time.Duration, error) {
					return d.probeReady(ctx, domain, chosenIP)
				})
			}()
			if milliseconds, ok := aggregateReady(ready); ok {
				result.ReadyMS = fmt.Sprintf("%d", milliseconds)
			}
			if len(ready) < 3 {
				result.Reasons = append(result.Reasons, Reason{Warn, fmt.Sprintf("连接就绪计时样本不足（%d/3）", len(ready))})
			}
		}
	} else {
		postQueueCtx, cancelPost = withBudget(parentCtx, hasBudget, remainingBudget)
	}
	defer cancelPost()

	httpResult := d.probeHTTP(postQueueCtx, domain, chosenIP)
	if httpResult.OK {
		result.HTTP = fmt.Sprintf("%d", httpResult.Code)
	}
	redirectStatus, redirectCode, redirectDetail := classifyRedirect(domain, d.cfg.Port, httpResult)
	result.Redirect = redirectCode
	if redirectStatus == Warn {
		result.Reasons = append(result.Reasons, Reason{Warn, "跳转：" + redirectDetail})
	}
	if reason := classifyHTTP(httpResult); reason != "" {
		result.Reasons = append(result.Reasons, Reason{Warn, reason})
	}
	var cdnReason string
	result.CDN, cdnReason = detectCDN(target.CNAMEs, httpResult.Header, chosenIP, httpResult.OK)
	if cdnReason != "" {
		result.Reasons = append(result.Reasons, Reason{Pass, "CDN " + result.CDN + ": " + cdnReason})
	}

	addCoreTLSReasons(&result, tlsResult)
	if tlsResult.Cert && tlsResult.CertWarn != "" {
		result.Reasons = append(result.Reasons, Reason{Warn, tlsResult.CertWarn})
	}
	result.Result = finalStatus(result)
	return result
}

func (d *Detector) auxDNSTimeout() time.Duration {
	timeout := d.cfg.AuxDNSTimeout
	if timeout <= 0 {
		timeout = 2 * time.Second
	}
	if d.cfg.DNSTimeout > 0 && timeout > d.cfg.DNSTimeout {
		timeout = d.cfg.DNSTimeout
	}
	return timeout
}

func candidateIPs(target resolvedTarget) []net.IP {
	candidates := make([]net.IP, 0, 2)
	add := func(ip net.IP) {
		if ip == nil || len(candidates) >= 2 {
			return
		}
		for _, existing := range candidates {
			if existing.Equal(ip) {
				return
			}
		}
		candidates = append(candidates, ip)
	}
	add(target.IP)
	for _, ip := range target.IPv4 {
		if v4 := ip.To4(); v4 != nil {
			add(v4)
		}
	}
	for _, ip := range target.IPv6 {
		if ip.To4() == nil && ip.To16() != nil {
			add(ip)
		}
	}
	return candidates
}

func (d *Detector) resolve(ctx context.Context, domain string) (resolvedTarget, error) {
	if cr, ok := d.cfg.Resolver.(ChainResolver); ok {
		return d.resolveWithChain(ctx, cr, domain)
	}
	type answer struct {
		kind string
		ips  []net.IP
		name string
	}
	auxTimeout := d.auxDNSTimeout()
	aaaaCtx, cancelAAAA := context.WithCancel(ctx)
	defer cancelAAAA()
	cnameCtx, cancelCNAME := context.WithCancel(ctx)
	defer cancelCNAME()

	answers := make(chan answer, 3)
	go func() {
		ips, _ := d.lookupIP(ctx, "ip4", domain, d.cfg.DNSTimeout)
		answers <- answer{kind: "a", ips: ips}
	}()
	go func() {
		ips, _ := d.lookupIP(aaaaCtx, "ip6", domain, d.cfg.DNSTimeout)
		answers <- answer{kind: "aaaa", ips: ips}
	}()
	go func() {
		name, _ := d.lookupCNAME(cnameCtx, domain, auxTimeout)
		answers <- answer{kind: "cname", name: strings.TrimSuffix(strings.ToLower(name), ".")}
	}()

	var target resolvedTarget
	var auxTimer *time.Timer
	var auxC <-chan time.Time
	stopAuxTimer := func() {
		if auxTimer != nil {
			if !auxTimer.Stop() {
				select {
				case <-auxTimer.C:
				default:
				}
			}
			auxTimer = nil
			auxC = nil
		}
	}
	defer stopAuxTimer()

	aDone, aaaaDone, cnameDone := false, false, false
	hasIPv4 := false
	remaining := 3
	for remaining > 0 {
		select {
		case <-ctx.Done():
			return target, ctx.Err()
		case <-auxC:
			cancelAAAA()
			cancelCNAME()
			remaining = 0
		case response := <-answers:
			remaining--
			switch response.kind {
			case "a":
				aDone = true
				target.IPv4 = response.ips
				for _, ip := range target.IPv4 {
					if ip.To4() != nil {
						hasIPv4 = true
						break
					}
				}
				if hasIPv4 && remaining > 0 && auxTimer == nil {
					auxTimer = time.NewTimer(auxTimeout)
					auxC = auxTimer.C
				}
			case "aaaa":
				aaaaDone = true
				target.IPv6 = response.ips
			case "cname":
				cnameDone = true
				if response.name != "" && response.name != domain {
					target.CNAMEs = append(target.CNAMEs, response.name)
				}
			}
			if aDone && aaaaDone && !hasIPv4 {
				hasIPv6 := false
				for _, ip := range target.IPv6 {
					if ip.To4() == nil && ip.To16() != nil {
						hasIPv6 = true
						break
					}
				}
				if hasIPv6 && !cnameDone && auxTimer == nil {
					auxTimer = time.NewTimer(auxTimeout)
					auxC = auxTimer.C
				}
			}
		}
	}
	return finalizeResolvedTarget(target)
}

func (d *Detector) resolveWithChain(ctx context.Context, resolver ChainResolver, domain string) (resolvedTarget, error) {
	type answer struct {
		kind   string
		ips    []net.IP
		cnames []string
	}
	auxTimeout := d.auxDNSTimeout()
	aaaaCtx, cancelAAAA := context.WithCancel(ctx)
	defer cancelAAAA()

	answers := make(chan answer, 2)
	go func() {
		ips, cnames, _ := d.lookupIPWithCNAMEs(ctx, resolver, "ip4", domain, d.cfg.DNSTimeout)
		answers <- answer{kind: "a", ips: ips, cnames: cnames}
	}()
	go func() {
		ips, cnames, _ := d.lookupIPWithCNAMEs(aaaaCtx, resolver, "ip6", domain, d.cfg.DNSTimeout)
		answers <- answer{kind: "aaaa", ips: ips, cnames: cnames}
	}()

	var target resolvedTarget
	var cnamesV4, cnamesV6 []string
	var auxTimer *time.Timer
	var auxC <-chan time.Time
	stopAuxTimer := func() {
		if auxTimer != nil {
			if !auxTimer.Stop() {
				select {
				case <-auxTimer.C:
				default:
				}
			}
			auxTimer = nil
			auxC = nil
		}
	}
	defer stopAuxTimer()

	hasIPv4 := false
	remaining := 2
	for remaining > 0 {
		select {
		case <-ctx.Done():
			return target, ctx.Err()
		case <-auxC:
			cancelAAAA()
			remaining = 0
		case response := <-answers:
			remaining--
			switch response.kind {
			case "a":
				target.IPv4 = response.ips
				cnamesV4 = response.cnames
				for _, ip := range target.IPv4 {
					if ip.To4() != nil {
						hasIPv4 = true
						break
					}
				}
				if hasIPv4 && remaining > 0 && auxTimer == nil {
					auxTimer = time.NewTimer(auxTimeout)
					auxC = auxTimer.C
				}
			case "aaaa":
				target.IPv6 = response.ips
				cnamesV6 = response.cnames
			}
		}
	}
	target.CNAMEs = mergeCNAMEs(domain, cnamesV4, cnamesV6)
	return finalizeResolvedTarget(target)
}

func mergeCNAMEs(domain string, primary, secondary []string) []string {
	normalizedDomain := strings.TrimSuffix(strings.ToLower(domain), ".")
	seen := map[string]bool{normalizedDomain: true}
	var merged []string
	for _, list := range [][]string{primary, secondary} {
		for _, item := range list {
			n := strings.TrimSuffix(strings.ToLower(item), ".")
			if n == "" || seen[n] {
				continue
			}
			seen[n] = true
			merged = append(merged, n)
		}
	}
	return merged
}

func finalizeResolvedTarget(target resolvedTarget) (resolvedTarget, error) {
	for _, ip := range target.IPv4 {
		if v4 := ip.To4(); v4 != nil {
			target.IP = v4
			return target, nil
		}
	}
	for _, ip := range target.IPv6 {
		if ip.To4() == nil && ip.To16() != nil {
			target.IP = ip
			return target, nil
		}
	}
	return target, errors.New("no usable address")
}

func (d *Detector) lookupIPWithCNAMEs(ctx context.Context, resolver ChainResolver, network, domain string, timeout time.Duration) ([]net.IP, []string, error) {
	select {
	case d.dnsSlots <- struct{}{}:
	case <-ctx.Done():
		return nil, nil, ctx.Err()
	}
	defer func() { <-d.dnsSlots }()
	lookupCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	return resolver.LookupIPWithCNAMEs(lookupCtx, network, domain)
}

func (d *Detector) lookupIP(ctx context.Context, network, domain string, timeout time.Duration) ([]net.IP, error) {
	select {
	case d.dnsSlots <- struct{}{}:
	case <-ctx.Done():
		return nil, ctx.Err()
	}
	defer func() { <-d.dnsSlots }()
	lookupCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	return d.cfg.Resolver.LookupIP(lookupCtx, network, domain)
}

func (d *Detector) lookupCNAME(ctx context.Context, domain string, timeout time.Duration) (string, error) {
	select {
	case d.dnsSlots <- struct{}{}:
	case <-ctx.Done():
		return "", ctx.Err()
	}
	defer func() { <-d.dnsSlots }()
	lookupCtx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	return d.cfg.Resolver.LookupCNAME(lookupCtx, domain)
}

func (d *Detector) endpoint(ip net.IP) string {
	return net.JoinHostPort(ip.String(), d.cfg.Port)
}

func (d *Detector) probeTCP(ctx context.Context, ip net.IP) error {
	ctx, cancel := context.WithTimeout(ctx, d.cfg.TCPTimeout)
	defer cancel()
	conn, err := d.cfg.DialContext(ctx, "tcp", d.endpoint(ip))
	if err != nil {
		return err
	}
	return conn.Close()
}

func (d *Detector) tlsHandshake(ctx context.Context, domain string, ip net.IP, strict, x25519Only bool, timeout time.Duration) (tls.ConnectionState, time.Duration, error) {
	ctx, cancel := context.WithTimeout(ctx, timeout)
	defer cancel()
	started := time.Now()
	raw, err := d.cfg.DialContext(ctx, "tcp", d.endpoint(ip))
	if err != nil {
		return tls.ConnectionState{}, 0, err
	}
	defer raw.Close()
	config := &tls.Config{
		ServerName: domain, MinVersion: tls.VersionTLS13, MaxVersion: tls.VersionTLS13,
		NextProtos: []string{"h2", "http/1.1"}, RootCAs: d.cfg.RootCAs,
		Time:               d.cfg.Now,
		InsecureSkipVerify: !strict, // READY/diagnostic only; strict PRIMARY validates separately.
	}
	if x25519Only {
		config.CurvePreferences = []tls.CurveID{tls.X25519}
	}
	conn := tls.Client(raw, config)
	if err := conn.HandshakeContext(ctx); err != nil {
		return tls.ConnectionState{}, 0, err
	}
	return conn.ConnectionState(), time.Since(started), nil
}

func (d *Detector) probeTLSWithFallback(ctx context.Context, domain string, ip net.IP) (tlsOutcome, bool) {
	state, _, err := d.tlsHandshake(ctx, domain, ip, true, true, d.cfg.TLSTimeout)
	if isCertificateVerificationError(err) {
		return d.probeCertificateFailureCapabilities(ctx, domain, ip), false
	}
	x25519 := err == nil && state.CurveID == tls.X25519
	if err != nil || !x25519 {
		state, _, err = d.tlsHandshake(ctx, domain, ip, true, false, d.cfg.TLSTimeout)
		if isCertificateVerificationError(err) {
			return d.probeCertificateFailureCapabilities(ctx, domain, ip), false
		}
	}
	if err != nil {
		return tlsOutcome{X25519: x25519}, false
	}
	out := tlsOutcome{
		TLS13:  state.Version == tls.VersionTLS13,
		X25519: x25519,
		H2:     state.NegotiatedProtocol == "h2",
		Cert:   len(state.VerifiedChains) > 0 && len(state.PeerCertificates) > 0,
	}
	if out.Cert {
		days, valid := minVerifiedChainDays(state.VerifiedChains, d.cfg.Now())
		if !valid {
			out.Cert = false
		} else {
			out.CertDays = days
			if out.CertDays <= 7 {
				out.CertWarn = fmt.Sprintf("证书仅剩 %d 个完整日", out.CertDays)
			}
		}
	}
	return out, out.TLS13
}

func minVerifiedChainDays(chains [][]*x509.Certificate, now time.Time) (int, bool) {
	bestDays := 0
	found := false
	for _, chain := range chains {
		if len(chain) == 0 {
			continue
		}
		chainMin := math.MaxInt
		valid := true
		for _, cert := range chain {
			if now.Before(cert.NotBefore) || !now.Before(cert.NotAfter) {
				valid = false
				break
			}
			days := int(cert.NotAfter.Sub(now).Hours() / 24)
			if days < chainMin {
				chainMin = days
			}
		}
		if !valid {
			continue
		}
		if !found || chainMin > bestDays {
			bestDays = chainMin
			found = true
		}
	}
	return bestDays, found
}

func (d *Detector) probeCertificateFailureCapabilities(ctx context.Context, domain string, ip net.IP) tlsOutcome {
	// A strict handshake discards ConnectionState when certificate
	// verification fails. Repeat only as a diagnostic probe so a bad chain
	// or hostname does not also masquerade as TLS 1.3, X25519, and ALPN
	// failures. Certificate status remains a hard failure.
	state, _, err := d.tlsHandshake(ctx, domain, ip, false, true, d.cfg.TLSTimeout)
	x25519 := err == nil && state.CurveID == tls.X25519
	if err != nil {
		state, _, err = d.tlsHandshake(ctx, domain, ip, false, false, d.cfg.TLSTimeout)
	}
	if err != nil {
		return tlsOutcome{X25519: x25519}
	}
	return tlsOutcome{
		TLS13:  state.Version == tls.VersionTLS13,
		X25519: x25519,
		H2:     state.NegotiatedProtocol == "h2",
	}
}

func isCertificateVerificationError(err error) bool {
	var verificationError *tls.CertificateVerificationError
	return errors.As(err, &verificationError)
}

func (d *Detector) probeReady(ctx context.Context, domain string, ip net.IP) (time.Duration, error) {
	_, elapsed, err := d.tlsHandshake(ctx, domain, ip, false, true, d.cfg.ReadyTimeout)
	return elapsed, err
}

func (d *Detector) acquireReadySlot(ctx context.Context) error {
	select {
	case d.readySlots <- struct{}{}:
		return nil
	case <-ctx.Done():
		return ctx.Err()
	}
}

func (d *Detector) releaseReadySlot() {
	<-d.readySlots
}

func (d *Detector) sampleReady(ctx context.Context, probe func(context.Context) (time.Duration, error)) []time.Duration {
	samples := make([]time.Duration, 0, 3)
	for range 3 {
		if ctx.Err() != nil {
			break
		}
		if elapsed, err := probe(ctx); err == nil {
			samples = append(samples, elapsed)
		}
	}
	return samples
}

func (d *Detector) collectReady(ctx context.Context, probe func(context.Context) (time.Duration, error)) []time.Duration {
	// Limit only timing probes. Waiting happens before probeReady starts its
	// timer, and one domain keeps its slot across all three samples so a busy
	// batch neither inflates READY nor interleaves a domain's sample group.
	if err := d.acquireReadySlot(ctx); err != nil {
		return nil
	}
	defer d.releaseReadySlot()
	return d.sampleReady(ctx, probe)
}

func aggregateReady(samples []time.Duration) (int64, bool) {
	if len(samples) == 0 {
		return 0, false
	}
	values := make([]int64, len(samples))
	for index, sample := range samples {
		values[index] = sample.Milliseconds()
	}
	sort.Slice(values, func(i, j int) bool { return values[i] < values[j] })
	switch len(values) {
	case 1:
		return values[0], true
	case 2:
		return (values[0] + values[1] + 1) / 2, true
	default:
		return values[len(values)/2], true
	}
}

func (d *Detector) probeHTTP(ctx context.Context, domain string, ip net.IP) httpOutcome {
	var outcome httpOutcome
	for attempt := 1; attempt <= 2; attempt++ {
		attemptCtx, cancel := context.WithTimeout(ctx, d.cfg.HTTPTimeout)
		transport := &http.Transport{
			Proxy: nil, DisableKeepAlives: true, DisableCompression: true, ForceAttemptHTTP2: true,
			ResponseHeaderTimeout: d.cfg.ResponseHeaderTimeout,
			TLSHandshakeTimeout:   d.cfg.TLSTimeout,
			TLSClientConfig: &tls.Config{
				ServerName: domain, MinVersion: tls.VersionTLS13, MaxVersion: tls.VersionTLS13,
				RootCAs: d.cfg.RootCAs, NextProtos: []string{"h2", "http/1.1"},
				Time: d.cfg.Now,
			},
			DialContext: func(ctx context.Context, network, _ string) (net.Conn, error) {
				return d.cfg.DialContext(ctx, network, d.endpoint(ip))
			},
		}
		request, reqErr := http.NewRequestWithContext(attemptCtx, http.MethodGet, "https://"+domain+"/", nil)
		if reqErr != nil {
			transport.CloseIdleConnections()
			cancel()
			break
		}
		request.Host = domain
		request.Header.Set("User-Agent", bashCompatibleUserAgent)
		request.Header.Set("Accept", "*/*")
		response, err := transport.RoundTrip(request)
		outcome.Attempts = attempt
		if err == nil {
			outcome.OK = true
			outcome.Code = response.StatusCode
			outcome.Location = response.Header.Get("Location")
			outcome.Header = response.Header.Clone()
			_ = response.Body.Close() // Headers are sufficient; never download the body.
		}
		transport.CloseIdleConnections()
		cancel()
		// Transport failures have no HTTP response to classify and are not
		// retried. HTTP is an auxiliary signal, so repeating the same connect or
		// response-header timeout would only extend the batch tail. A received
		// 5xx response may be transient and gets the one permitted retry.
		if err != nil || response.StatusCode < 500 {
			break
		}
	}
	return outcome
}

func classifyHTTP(outcome httpOutcome) string {
	if !outcome.OK {
		return "HTTP 请求失败"
	}
	switch outcome.Code {
	case 200, 204, 301, 302, 303, 307, 308, 404:
		return ""
	default:
		return fmt.Sprintf("HTTP %d", outcome.Code)
	}
}

func classifyRedirect(domain, port string, outcome httpOutcome) (Status, string, string) {
	if !outcome.OK {
		return Pass, "-", "-"
	}
	switch outcome.Code {
	case http.StatusMovedPermanently, http.StatusFound, http.StatusSeeOther, http.StatusTemporaryRedirect, http.StatusPermanentRedirect:
	default:
		return Pass, "-", "-"
	}
	location := strings.TrimSpace(outcome.Location)
	if location == "" {
		return Warn, "NO-LOC", "缺少 Location"
	}
	if strings.ContainsAny(location, "\r\n\t") {
		return Warn, "INVALID", "无法解析"
	}
	if strings.HasPrefix(location, "//") {
		location = "https:" + location
	}
	parsed, err := url.Parse(location)
	if err != nil {
		return Warn, "INVALID", "无法解析"
	}
	if parsed.Scheme == "" {
		return Pass, "RELATIVE", "相对路径"
	}
	switch strings.ToLower(parsed.Scheme) {
	case "http":
		if parsed.Hostname() == "" {
			return Warn, "INVALID", "无法解析"
		}
		return Warn, "HTTP", "降级 HTTP"
	case "https":
		host := strings.TrimSuffix(strings.ToLower(parsed.Hostname()), ".")
		if host == "" {
			return Warn, "INVALID", "无法解析"
		}
		expectedPort := port
		if expectedPort == "" {
			expectedPort = "443"
		}
		if parsedPort := parsed.Port(); parsedPort != "" && parsedPort != expectedPort {
			return Warn, "CROSS", fmt.Sprintf("跨目标/非标准端口（:%s）", parsedPort)
		}
		targetDomain := strings.TrimSuffix(strings.ToLower(domain), ".")
		if host == targetDomain {
			return Pass, "SAME", "同主机"
		}
		if (strings.HasPrefix(targetDomain, "www.") && host == strings.TrimPrefix(targetDomain, "www.")) ||
			(!strings.HasPrefix(targetDomain, "www.") && host == "www."+targetDomain) {
			return Warn, "WWW", "www 切换"
		}
		return Warn, "CROSS", "跨主机"
	default:
		return Warn, "INVALID", "无法解析"
	}
}

func addCoreTLSReasons(result *Result, outcome tlsOutcome) {
	if !outcome.TLS13 {
		result.Reasons = append(result.Reasons, Reason{Fail, "TLS 1.3 握手失败"})
		return
	}
	if !outcome.X25519 {
		result.Reasons = append(result.Reasons, Reason{Fail, "强制 X25519 握手失败"})
	}
	if !outcome.H2 {
		result.Reasons = append(result.Reasons, Reason{Fail, "ALPN 未协商 h2"})
	}
	if !outcome.Cert {
		result.Reasons = append(result.Reasons, Reason{Fail, "证书链、有效期或主机名验证失败"})
	}
}

func finalStatus(result Result) Status {
	if result.TLS13 != Pass || result.X25519 != Pass || result.H2 != Pass || result.CertDays == "FAIL" {
		return Fail
	}
	for _, reason := range result.Reasons {
		if reason.Status == Fail {
			return Fail
		}
		if reason.Status == Warn {
			return Warn
		}
	}
	return Pass
}
