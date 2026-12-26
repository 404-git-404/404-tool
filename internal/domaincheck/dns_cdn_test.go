package domaincheck

import (
	"bytes"
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/binary"
	"encoding/pem"
	"errors"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func encodeRawDNSName(name string) []byte {
	var out []byte
	trimmed := strings.TrimSuffix(strings.ToLower(name), ".")
	if trimmed == "" {
		return []byte{0}
	}
	for _, label := range strings.Split(trimmed, ".") {
		out = append(out, byte(len(label)))
		out = append(out, label...)
	}
	return append(out, 0)
}

func buildMockDNSResponse(query []byte, rcode uint16, tc bool, answers [][]byte) []byte {
	txid := binary.BigEndian.Uint16(query[0:2])
	// Find end of first question (offset 12 + QNAME + QTYPE + QCLASS).
	qEnd := 12
	for qEnd < len(query) && query[qEnd] != 0 {
		qEnd += int(query[qEnd]) + 1
	}
	qEnd += 1 + 4 // null terminator + QTYPE + QCLASS

	flags := dnsFlagQR | dnsFlagRD | (rcode & dnsRcodeMask)
	if tc {
		flags |= dnsFlagTC
	}
	resp := make([]byte, 12, 256)
	binary.BigEndian.PutUint16(resp[0:2], txid)
	binary.BigEndian.PutUint16(resp[2:4], flags)
	binary.BigEndian.PutUint16(resp[4:6], 1)
	if !tc {
		binary.BigEndian.PutUint16(resp[6:8], uint16(len(answers)))
	}
	resp = append(resp, query[12:qEnd]...)
	if !tc {
		for _, rr := range answers {
			resp = append(resp, rr...)
		}
	}
	return resp
}

func buildCNAMERR(owner, target string) []byte {
	rdata := encodeRawDNSName(target)
	rr := encodeRawDNSName(owner)
	rr = binary.BigEndian.AppendUint16(rr, dnsTypeCNAME)
	rr = binary.BigEndian.AppendUint16(rr, dnsClassIN)
	rr = binary.BigEndian.AppendUint32(rr, 60)
	rr = binary.BigEndian.AppendUint16(rr, uint16(len(rdata)))
	return append(rr, rdata...)
}

func buildARR(owner string, ip net.IP) []byte {
	v4 := ip.To4()
	rr := encodeRawDNSName(owner)
	rr = binary.BigEndian.AppendUint16(rr, dnsTypeA)
	rr = binary.BigEndian.AppendUint16(rr, dnsClassIN)
	rr = binary.BigEndian.AppendUint32(rr, 60)
	rr = binary.BigEndian.AppendUint16(rr, 4)
	return append(rr, v4...)
}

func TestWireResolverMultiHopCNAMEAndSmartDNSSynthetic(t *testing.T) {
	t.Run("native multi-hop CNAME chain with compression", func(t *testing.T) {
		pc, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer pc.Close()

		go func() {
			buf := make([]byte, 2048)
			for {
				n, addr, err := pc.ReadFrom(buf)
				if err != nil {
					return
				}
				query := append([]byte(nil), buf[:n]...)
				// First CNAME uses a compression pointer (0xC00C) back to question owner.
				target1 := encodeRawDNSName("hop1.aaplimg.com")
				rr1 := []byte{0xC0, 0x0C}
				rr1 = binary.BigEndian.AppendUint16(rr1, dnsTypeCNAME)
				rr1 = binary.BigEndian.AppendUint16(rr1, dnsClassIN)
				rr1 = binary.BigEndian.AppendUint32(rr1, 60)
				rr1 = binary.BigEndian.AppendUint16(rr1, uint16(len(target1)))
				rr1 = append(rr1, target1...)

				rr2 := buildCNAMERR("hop1.aaplimg.com", "hop2.edgekey.net")
				rr3 := buildCNAMERR("hop2.edgekey.net", "final.akamaiedge.net")
				rr4 := buildARR("final.akamaiedge.net", net.ParseIP("192.0.2.10"))

				resp := buildMockDNSResponse(query, dnsRcodeOK, false, [][]byte{rr1, rr2, rr3, rr4})
				_, _ = pc.WriteTo(resp, addr)
			}
		}()

		resolver := &wireResolver{servers: []string{pc.LocalAddr().String()}}
		ips, cnames, err := resolver.LookupIPWithCNAMEs(context.Background(), "ip4", "app.example")
		if err != nil {
			t.Fatalf("LookupIPWithCNAMEs failed: %v", err)
		}
		if len(ips) != 1 || ips[0].String() != "192.0.2.10" {
			t.Fatalf("unexpected IPs: %v", ips)
		}
		want := "hop1.aaplimg.com,hop2.edgekey.net,final.akamaiedge.net"
		if strings.Join(cnames, ",") != want {
			t.Fatalf("cnames = %v, want %s", cnames, want)
		}
		cdn, detail := detectCDN(cnames, nil, ips[0], true)
		if cdn != "HIGH" || !strings.Contains(detail, "Akamai") || !strings.Contains(detail, "final.akamaiedge.net") {
			t.Fatalf("expected terminal Akamai attribution, got cdn=%s detail=%q", cdn, detail)
		}
	})

	t.Run("SmartDNS folded terminal CNAME", func(t *testing.T) {
		pc, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer pc.Close()

		go func() {
			buf := make([]byte, 2048)
			for {
				n, addr, err := pc.ReadFrom(buf)
				if err != nil {
					return
				}
				query := append([]byte(nil), buf[:n]...)
				rr1 := buildCNAMERR("edge.example", "s-part-0001.p-msedge.net")
				rr2 := buildARR("s-part-0001.p-msedge.net", net.ParseIP("198.51.100.7"))
				resp := buildMockDNSResponse(query, dnsRcodeOK, false, [][]byte{rr1, rr2})
				_, _ = pc.WriteTo(resp, addr)
			}
		}()

		resolver := &wireResolver{servers: []string{pc.LocalAddr().String()}}
		ips, cnames, err := resolver.LookupIPWithCNAMEs(context.Background(), "ip4", "edge.example")
		if err != nil {
			t.Fatalf("LookupIPWithCNAMEs failed: %v", err)
		}
		if len(ips) != 1 || ips[0].String() != "198.51.100.7" {
			t.Fatalf("unexpected IPs: %v", ips)
		}
		cdn, detail := detectCDN(cnames, nil, ips[0], true)
		if cdn != "HIGH" || !strings.Contains(detail, "Azure Front Door") {
			t.Fatalf("expected Azure Front Door from terminal msedge CNAME, got cdn=%s detail=%q", cdn, detail)
		}
	})

	t.Run("UDP TC truncation falls back to TCP", func(t *testing.T) {
		ln, err := net.Listen("tcp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer ln.Close()

		udpAddr := ln.Addr().String()
		pc, err := net.ListenPacket("udp", udpAddr)
		if err != nil {
			t.Skipf("could not bind same UDP port as TCP %s: %v", udpAddr, err)
		}
		defer pc.Close()

		go func() {
			buf := make([]byte, 2048)
			n, addr, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			resp := buildMockDNSResponse(buf[:n], dnsRcodeOK, true, nil)
			_, _ = pc.WriteTo(resp, addr)
		}()

		go func() {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			defer conn.Close()
			var lenBuf [2]byte
			if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
				return
			}
			q := make([]byte, binary.BigEndian.Uint16(lenBuf[:]))
			if _, err := io.ReadFull(conn, q); err != nil {
				return
			}
			rr1 := buildCNAMERR("tcp.example", "cdn.fastlydns.net")
			rr2 := buildARR("cdn.fastlydns.net", net.ParseIP("203.0.113.9"))
			resp := buildMockDNSResponse(q, dnsRcodeOK, false, [][]byte{rr1, rr2})
			out := make([]byte, 2+len(resp))
			binary.BigEndian.PutUint16(out[:2], uint16(len(resp)))
			copy(out[2:], resp)
			_, _ = conn.Write(out)
		}()

		resolver := &wireResolver{servers: []string{udpAddr}}
		ips, cnames, err := resolver.LookupIPWithCNAMEs(context.Background(), "ip4", "tcp.example")
		if err != nil {
			t.Fatalf("TCP fallback failed: %v", err)
		}
		if len(ips) != 1 || ips[0].String() != "203.0.113.9" || len(cnames) != 1 || cnames[0] != "cdn.fastlydns.net" {
			t.Fatalf("unexpected TCP fallback result: ips=%v cnames=%v", ips, cnames)
		}
	})

	t.Run("FORMERR retries without EDNS0", func(t *testing.T) {
		pc, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		defer pc.Close()

		var queries atomic.Int32
		go func() {
			buf := make([]byte, 2048)
			for {
				n, addr, err := pc.ReadFrom(buf)
				if err != nil {
					return
				}
				query := append([]byte(nil), buf[:n]...)
				queries.Add(1)
				arCount := binary.BigEndian.Uint16(query[10:12])
				if arCount > 0 {
					resp := buildMockDNSResponse(query, dnsRcodeForm, false, nil)
					_, _ = pc.WriteTo(resp, addr)
					continue
				}
				rr := buildARR("noedns.example", net.ParseIP("192.0.2.55"))
				resp := buildMockDNSResponse(query, dnsRcodeOK, false, [][]byte{rr})
				_, _ = pc.WriteTo(resp, addr)
			}
		}()

		resolver := &wireResolver{servers: []string{pc.LocalAddr().String()}}
		ips, _, err := resolver.LookupIPWithCNAMEs(context.Background(), "ip4", "noedns.example")
		if err != nil || len(ips) != 1 || ips[0].String() != "192.0.2.55" || queries.Load() != 2 {
			t.Fatalf("EDNS fallback failed: ips=%v err=%v queries=%d", ips, err, queries.Load())
		}
	})
}

func TestDecodeDNSNameRejectsPointerLoop(t *testing.T) {
	// Self-referencing pointer at offset 0 -> 0xC000.
	msg := []byte{0xC0, 0x00}
	if _, _, err := decodeDNSName(msg, 0); err == nil {
		t.Fatal("decodeDNSName accepted compression pointer loop")
	}
}

func TestParseResolvConfReader(t *testing.T) {
	raw := `
# comment
nameserver 127.0.0.1
nameserver 192.0.2.1 ; inline comment
nameserver 127.0.0.1
nameserver 2001:db8::53
nameserver not-an-ip
options timeout:2
`
	servers := parseResolvConfReader(strings.NewReader(raw))
	want := "127.0.0.1:53,192.0.2.1:53,[2001:db8::53]:53"
	if strings.Join(servers, ",") != want {
		t.Fatalf("parseResolvConfReader = %v, want %s", servers, want)
	}
}

func TestDetectCDNExpandedAndFallbackC1(t *testing.T) {
	tests := []struct {
		name     string
		cnames   []string
		headers  map[string]string
		ip       string
		httpOK   bool
		wantCDN  string
		wantPart string
	}{
		{
			name:     "Akamai akadns CNAME",
			cnames:   []string{"shop.example.akadns.net"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Akamai",
		},
		{
			name:     "Apple aaplimg fallback when no Akamai hop",
			cnames:   []string{"edge.example.aaplimg.com"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Apple CDN",
		},
		{
			name:     "Fastly fastlydns CNAME",
			cnames:   []string{"edge.example.fastlydns.net"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Fastly",
		},
		{
			name:     "Alibaba ESA CNAME",
			cnames:   []string{"site.example.a1.initaq.com"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Alibaba Cloud ESA",
		},
		{
			name:     "Tencent EdgeOne CNAME",
			cnames:   []string{"site.example.eo.dnse5.com"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Tencent EdgeOne",
		},
		{
			name:     "Imperva CNAME",
			cnames:   []string{"edge.example.incapdns.net"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Imperva",
		},
		{
			name:     "Server AkamaiGHost header",
			headers:  map[string]string{"Server": "AkamaiGHost"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Akamai",
		},
		{
			name:     "Server BunnyCDN header",
			headers:  map[string]string{"Server": "BunnyCDN-MI1-100"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Bunny CDN",
		},
		{
			name:     "Gcore X-Id-Fe + X-Id-Shield",
			headers:  map[string]string{"X-Id-Fe": "mi1-hw-edge-gc61", "X-Id-Shield": "fr5-hw-edge-gc40"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Gcore",
		},
		{
			name:     "Vercel header",
			headers:  map[string]string{"Server": "Vercel", "X-Vercel-Id": "iad1::abc"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Vercel",
		},
		{
			name:     "Netlify header",
			headers:  map[string]string{"Server": "Netlify", "X-Nf-Request-Id": "req-1"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Netlify",
		},
		{
			name:     "Alibaba ESA Server header",
			headers:  map[string]string{"Server": "ESA"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Alibaba Cloud ESA",
		},
		{
			name:     "Tencent EdgeOne header",
			headers:  map[string]string{"Eo-Log-Uuid": "12345"},
			httpOK:   true,
			wantCDN:  "HIGH",
			wantPart: "Tencent EdgeOne",
		},
		{
			name:     "Generic X-Served-By without cache- prefix is not Fastly",
			headers:  map[string]string{"X-Served-By": "marketing-site"},
			httpOK:   true,
			wantCDN:  "-",
			wantPart: "",
		},
		{
			name:     "Non-CDN origin with RFC 5737 IP stays -",
			headers:  map[string]string{"Server": "nginx"},
			ip:       "192.0.2.44",
			httpOK:   false,
			wantCDN:  "-",
			wantPart: "",
		},
		{
			name:     "Scheme C1 fallback triggers for Cloudflare IP when HTTP failed and no CNAME",
			ip:       "104.16.0.1",
			httpOK:   false,
			wantCDN:  "HIGH",
			wantPart: "Cloudflare（IP 段）",
		},
		{
			name:     "Scheme C1 fallback triggers for Fastly IPv6 when HTTP failed and no CNAME",
			ip:       "2a04:4e40::1",
			httpOK:   false,
			wantCDN:  "HIGH",
			wantPart: "Fastly（IP 段）",
		},
		{
			name:     "Scheme C1 fallback does NOT trigger when HTTP succeeded without CDN headers",
			headers:  map[string]string{"Server": "custom-origin"},
			ip:       "104.16.0.1",
			httpOK:   true,
			wantCDN:  "-",
			wantPart: "",
		},
	}

	for _, tc := range tests {
		t.Run(tc.name, func(t *testing.T) {
			hdr := make(http.Header)
			for k, v := range tc.headers {
				hdr.Set(k, v)
			}
			var ip net.IP
			if tc.ip != "" {
				ip = net.ParseIP(tc.ip)
			}
			gotCDN, gotDetail := detectCDN(tc.cnames, hdr, ip, tc.httpOK)
			if gotCDN != tc.wantCDN || (tc.wantPart != "" && !strings.Contains(gotDetail, tc.wantPart)) {
				t.Fatalf("detectCDN = (%q, %q), want (%q, contains %q)", gotCDN, gotDetail, tc.wantCDN, tc.wantPart)
			}
		})
	}
}

func TestCertDaysUsesShortestVerifiedChain(t *testing.T) {
	now := time.Now().UTC().Truncate(time.Second)

	// Root CA valid 365 days.
	rootKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	rootTmpl := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "Test Root CA"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(365 * 24 * time.Hour),
		KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageCRLSign, BasicConstraintsValid: true, IsCA: true,
	}
	rootDER, err := x509.CreateCertificate(rand.Reader, rootTmpl, rootTmpl, &rootKey.PublicKey, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	rootCert, err := x509.ParseCertificate(rootDER)
	if err != nil {
		t.Fatal(err)
	}

	// Intermediate CA valid ONLY 5 days + 6 hours (so 5 full days).
	interKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	interTmpl := &x509.Certificate{
		SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: "Test Intermediate CA"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(5*24*time.Hour + 6*time.Hour),
		KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageCRLSign, BasicConstraintsValid: true, IsCA: true,
	}
	interDER, err := x509.CreateCertificate(rand.Reader, interTmpl, rootCert, &interKey.PublicKey, rootKey)
	if err != nil {
		t.Fatal(err)
	}
	interCert, err := x509.ParseCertificate(interDER)
	if err != nil {
		t.Fatal(err)
	}

	// Leaf valid 90 days (much longer than intermediate!).
	const domain = "short-intermediate.example"
	leafKey, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	leafTmpl := &x509.Certificate{
		SerialNumber: big.NewInt(3), Subject: pkix.Name{CommonName: domain},
		DNSNames:  []string{domain},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(90 * 24 * time.Hour),
		KeyUsage:    x509.KeyUsageDigitalSignature,
		ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth},
	}
	leafDER, err := x509.CreateCertificate(rand.Reader, leafTmpl, interCert, &leafKey.PublicKey, interKey)
	if err != nil {
		t.Fatal(err)
	}
	leafKeyDER, err := x509.MarshalECPrivateKey(leafKey)
	if err != nil {
		t.Fatal(err)
	}
	chainPEM := append(
		pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: leafDER}),
		pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: interDER})...,
	)
	tlsCert, err := tls.X509KeyPair(chainPEM, pem.EncodeToMemory(&pem.Block{Type: "EC PRIVATE KEY", Bytes: leafKeyDER}))
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(rootCert)

	server := httptest.NewUnstartedServer(http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))
	server.EnableHTTP2 = true
	server.TLS = &tls.Config{
		Certificates:     []tls.Certificate{tlsCert},
		MinVersion:       tls.VersionTLS13,
		MaxVersion:       tls.VersionTLS13,
		CurvePreferences: []tls.CurveID{tls.X25519},
		NextProtos:       []string{"h2", "http/1.1"},
	}
	server.StartTLS()
	defer server.Close()

	_, port, _ := net.SplitHostPort(server.Listener.Addr().String())
	cfg := DefaultConfig()
	cfg.Port = port
	cfg.RootCAs = roots
	cfg.Resolver = &fakeResolver{ipv4: []net.IP{net.ParseIP("127.0.0.1")}}
	cfg.Now = func() time.Time { return now }
	detector, _ := New(cfg)
	result := detector.Check(context.Background(), domain)
	if result.Result != Warn || result.CertDays != "5" {
		t.Fatalf("expected CertDays=5 and Result=WARN from short intermediate CA, got %+v", result)
	}
	if !containsReason(result, "证书仅剩 5 个完整日") {
		t.Fatalf("expected short chain warning reason, got %+v", result.Reasons)
	}
}

func TestTCPFallbackToSecondaryIP(t *testing.T) {
	const domain = "fallback-ip.example"
	server := startTLSServer(t, domain, []tls.CurveID{tls.X25519}, http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusOK)
	}))

	realDial := (&net.Dialer{}).DialContext
	t.Run("falls back from unreachable first IPv4 to second IPv4", func(t *testing.T) {
		cfg := configForServer(server, &fakeResolver{
			ipv4: []net.IP{net.ParseIP("192.0.2.1"), net.ParseIP("192.0.2.2")},
		})
		cfg.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
			if strings.HasPrefix(address, "192.0.2.1:") {
				return nil, errors.New("primary ipv4 unreachable")
			}
			return realDial(ctx, network, net.JoinHostPort("127.0.0.1", server.port))
		}
		detector, _ := New(cfg)
		result := detector.Check(context.Background(), domain)
		if result.Result != Pass || result.IP != "192.0.2.2" {
			t.Fatalf("expected fallback to 192.0.2.2 PASS, got %+v", result)
		}
	})

	t.Run("falls back from unreachable IPv4 to IPv6", func(t *testing.T) {
		cfg := configForServer(server, &fakeResolver{
			ipv4: []net.IP{net.ParseIP("192.0.2.1")},
			ipv6: []net.IP{net.ParseIP("2001:db8::1")},
		})
		cfg.DialContext = func(ctx context.Context, network, address string) (net.Conn, error) {
			if strings.HasPrefix(address, "192.0.2.1:") {
				return nil, errors.New("ipv4 unreachable")
			}
			return realDial(ctx, network, net.JoinHostPort("127.0.0.1", server.port))
		}
		detector, _ := New(cfg)
		result := detector.Check(context.Background(), domain)
		if result.Result != Pass || result.IP != "2001:db8::1" {
			t.Fatalf("expected fallback to 2001:db8::1 PASS, got %+v", result)
		}
	})
}

func TestHTMLRendersMEDAndRedirectWarnClasses(t *testing.T) {
	results := []Result{{
		Domain: "style.example", IP: "192.0.2.9", TLS13: Pass, X25519: Pass, H2: Pass,
		ReadyMS: "12", CertDays: "60", CDN: "MED", HTTP: "301", Redirect: "WWW", Result: Warn,
	}}
	var buf bytes.Buffer
	if err := RenderHTML(&buf, "style.example", results, time.Unix(0, 0)); err != nil {
		t.Fatal(err)
	}
	html := buf.String()
	if !strings.Contains(html, `<td class="warn">MED</td>`) {
		t.Fatalf("HTML did not apply warn class to MED CDN cell: %s", html)
	}
	if !strings.Contains(html, `<td class="warn">WWW</td>`) {
		t.Fatalf("HTML did not apply warn class to WWW redirect cell: %s", html)
	}
}
