package domaincheck

import (
	"bufio"
	"context"
	"crypto/rand"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"sync/atomic"
	"time"
)

const (
	dnsTypeA     uint16 = 1
	dnsTypeCNAME uint16 = 5
	dnsTypeAAAA  uint16 = 28
	dnsTypeOPT   uint16 = 41
	dnsClassIN   uint16 = 1

	dnsFlagRD     uint16 = 0x0100
	dnsFlagQR     uint16 = 0x8000
	dnsFlagTC     uint16 = 0x0200
	dnsRcodeMask  uint16 = 0x000F
	dnsRcodeOK    uint16 = 0
	dnsRcodeForm  uint16 = 1
	dnsRcodeNXDom uint16 = 3

	dnsEDNSPayloadSize uint16 = 1232
	dnsMaxNameHops            = 64
	dnsMaxCNAMEHops           = 32
)

var dnsTXIDSeed atomic.Uint32

func nextDNSTXID() uint16 {
	var b [2]byte
	if _, err := rand.Read(b[:]); err == nil {
		return binary.BigEndian.Uint16(b[:])
	}
	return uint16(dnsTXIDSeed.Add(1) ^ uint32(time.Now().UnixNano()))
}

type wireResolver struct {
	resolvConf string
	servers    []string
	fallback   Resolver
	dialer     func(ctx context.Context, network, address string) (net.Conn, error)
}

func defaultResolver() Resolver {
	dialer := &net.Dialer{}
	return &wireResolver{
		resolvConf: "/etc/resolv.conf",
		fallback:   net.DefaultResolver,
		dialer:     dialer.DialContext,
	}
}

func (r *wireResolver) nameservers() []string {
	if len(r.servers) > 0 {
		return r.servers
	}
	if r.resolvConf == "" {
		return nil
	}
	return parseResolvConfNameservers(r.resolvConf)
}

func parseResolvConfNameservers(path string) []string {
	file, err := os.Open(path)
	if err != nil {
		return nil
	}
	defer file.Close()
	return parseResolvConfReader(file)
}

func parseResolvConfReader(reader io.Reader) []string {
	var servers []string
	seen := make(map[string]bool)
	scanner := bufio.NewScanner(reader)
	for scanner.Scan() {
		line := scanner.Text()
		if idx := strings.IndexAny(line, "#;"); idx >= 0 {
			line = line[:idx]
		}
		fields := strings.Fields(line)
		if len(fields) < 2 || fields[0] != "nameserver" {
			continue
		}
		raw := fields[1]
		if zone := strings.IndexByte(raw, '%'); zone >= 0 {
			// Skip link-local scoped addresses that net.ParseIP rejects.
			ip := net.ParseIP(raw[:zone])
			if ip == nil {
				continue
			}
			addr := net.JoinHostPort(raw, "53")
			if !seen[addr] {
				seen[addr] = true
				servers = append(servers, addr)
			}
			continue
		}
		ip := net.ParseIP(raw)
		if ip == nil {
			continue
		}
		addr := net.JoinHostPort(ip.String(), "53")
		if !seen[addr] {
			seen[addr] = true
			servers = append(servers, addr)
		}
	}
	return servers
}

func (r *wireResolver) LookupIP(ctx context.Context, network, domain string) ([]net.IP, error) {
	ips, _, err := r.LookupIPWithCNAMEs(ctx, network, domain)
	return ips, err
}

func (r *wireResolver) LookupCNAME(ctx context.Context, domain string) (string, error) {
	_, cnames, err := r.LookupIPWithCNAMEs(ctx, "ip4", domain)
	if err == nil && len(cnames) > 0 {
		return cnames[len(cnames)-1], nil
	}
	if r.fallback != nil {
		return r.fallback.LookupCNAME(ctx, domain)
	}
	return "", err
}

func (r *wireResolver) LookupIPWithCNAMEs(ctx context.Context, network, domain string) ([]net.IP, []string, error) {
	qtype := dnsTypeA
	switch network {
	case "ip4":
		qtype = dnsTypeA
	case "ip6":
		qtype = dnsTypeAAAA
	default:
		return nil, nil, fmt.Errorf("unsupported network %q", network)
	}

	servers := r.nameservers()
	if len(servers) == 0 {
		return r.lookupFallback(ctx, network, domain)
	}

	normalized := strings.TrimSuffix(strings.ToLower(domain), ".")
	var lastErr error
	for index, server := range servers {
		if ctx.Err() != nil {
			return nil, nil, ctx.Err()
		}
		attemptCtx := ctx
		var cancel context.CancelFunc
		remainingServers := len(servers) - index
		if deadline, ok := ctx.Deadline(); ok && remainingServers > 1 {
			budget := time.Until(deadline)
			perServer := budget / time.Duration(remainingServers)
			if perServer < 500*time.Millisecond {
				perServer = min(budget, 500*time.Millisecond)
			}
			attemptCtx, cancel = context.WithTimeout(ctx, perServer)
		}
		ips, cnames, rcode, err := r.queryServer(attemptCtx, server, normalized, qtype)
		if cancel != nil {
			cancel()
		}
		if err != nil {
			lastErr = err
			continue
		}
		switch rcode {
		case dnsRcodeOK:
			return ips, cnames, nil
		case dnsRcodeNXDom:
			return nil, cnames, nil
		default:
			lastErr = fmt.Errorf("dns server %s returned rcode %d", server, rcode)
		}
	}

	if r.fallback != nil && ctx.Err() == nil {
		return r.lookupFallback(ctx, network, domain)
	}
	return nil, nil, lastErr
}

func (r *wireResolver) lookupFallback(ctx context.Context, network, domain string) ([]net.IP, []string, error) {
	if r.fallback == nil {
		return nil, nil, errors.New("no DNS resolver available")
	}
	ips, err := r.fallback.LookupIP(ctx, network, domain)
	if err != nil {
		return nil, nil, err
	}
	var cnames []string
	if cname, cnameErr := r.fallback.LookupCNAME(ctx, domain); cnameErr == nil {
		normalized := strings.TrimSuffix(strings.ToLower(cname), ".")
		target := strings.TrimSuffix(strings.ToLower(domain), ".")
		if normalized != "" && normalized != target {
			cnames = append(cnames, normalized)
		}
	}
	return ips, cnames, nil
}

func (r *wireResolver) queryServer(ctx context.Context, server, domain string, qtype uint16) ([]net.IP, []string, uint16, error) {
	txid := nextDNSTXID()
	query, err := buildDNSQuery(txid, domain, qtype, true)
	if err != nil {
		return nil, nil, 0, err
	}

	resp, err := r.exchangeUDP(ctx, server, query)
	if err != nil {
		return nil, nil, 0, err
	}
	ips, cnames, rcode, truncated, err := parseDNSResponse(resp, txid, domain, qtype)
	if err != nil {
		return nil, nil, 0, err
	}
	if rcode == dnsRcodeForm {
		// Retry once without EDNS0 OPT for minimal/legacy forwarders.
		txid = nextDNSTXID()
		query, err = buildDNSQuery(txid, domain, qtype, false)
		if err != nil {
			return nil, nil, 0, err
		}
		resp, err = r.exchangeUDP(ctx, server, query)
		if err != nil {
			return nil, nil, 0, err
		}
		ips, cnames, rcode, truncated, err = parseDNSResponse(resp, txid, domain, qtype)
		if err != nil {
			return nil, nil, 0, err
		}
	}
	if truncated {
		txid = nextDNSTXID()
		query, err = buildDNSQuery(txid, domain, qtype, false)
		if err != nil {
			return nil, nil, 0, err
		}
		resp, err = r.exchangeTCP(ctx, server, query)
		if err != nil {
			return nil, nil, 0, err
		}
		ips, cnames, rcode, _, err = parseDNSResponse(resp, txid, domain, qtype)
		if err != nil {
			return nil, nil, 0, err
		}
	}
	return ips, cnames, rcode, nil
}

func (r *wireResolver) dial(ctx context.Context, network, address string) (net.Conn, error) {
	if r.dialer != nil {
		return r.dialer(ctx, network, address)
	}
	return (&net.Dialer{}).DialContext(ctx, network, address)
}

func (r *wireResolver) exchangeUDP(ctx context.Context, server string, query []byte) ([]byte, error) {
	conn, err := r.dial(ctx, "udp", server)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	if deadline, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
	}
	if _, err := conn.Write(query); err != nil {
		return nil, err
	}
	buf := make([]byte, 4096)
	n, err := conn.Read(buf)
	if err != nil {
		return nil, err
	}
	return buf[:n], nil
}

func (r *wireResolver) exchangeTCP(ctx context.Context, server string, query []byte) ([]byte, error) {
	conn, err := r.dial(ctx, "tcp", server)
	if err != nil {
		return nil, err
	}
	defer conn.Close()
	if deadline, ok := ctx.Deadline(); ok {
		_ = conn.SetDeadline(deadline)
	}
	framed := make([]byte, 2+len(query))
	binary.BigEndian.PutUint16(framed[:2], uint16(len(query)))
	copy(framed[2:], query)
	if _, err := conn.Write(framed); err != nil {
		return nil, err
	}
	var lenBuf [2]byte
	if _, err := io.ReadFull(conn, lenBuf[:]); err != nil {
		return nil, err
	}
	respLen := int(binary.BigEndian.Uint16(lenBuf[:]))
	if respLen < 12 {
		return nil, errors.New("short DNS TCP response")
	}
	resp := make([]byte, respLen)
	if _, err := io.ReadFull(conn, resp); err != nil {
		return nil, err
	}
	return resp, nil
}

func buildDNSQuery(txid uint16, domain string, qtype uint16, edns bool) ([]byte, error) {
	trimmed := strings.TrimSuffix(strings.ToLower(domain), ".")
	if trimmed == "" || len(trimmed) > 253 {
		return nil, fmt.Errorf("invalid DNS query domain %q", domain)
	}
	labels := strings.Split(trimmed, ".")
	buf := make([]byte, 12, 64)
	binary.BigEndian.PutUint16(buf[0:2], txid)
	binary.BigEndian.PutUint16(buf[2:4], dnsFlagRD)
	binary.BigEndian.PutUint16(buf[4:6], 1) // QDCOUNT
	if edns {
		binary.BigEndian.PutUint16(buf[10:12], 1) // ARCOUNT = 1 (OPT)
	}
	for _, label := range labels {
		if len(label) == 0 || len(label) > 63 {
			return nil, fmt.Errorf("invalid DNS label %q", label)
		}
		buf = append(buf, byte(len(label)))
		buf = append(buf, label...)
	}
	buf = append(buf, 0)
	buf = binary.BigEndian.AppendUint16(buf, qtype)
	buf = binary.BigEndian.AppendUint16(buf, dnsClassIN)
	if edns {
		// RFC 6891 OPT pseudo-RR: root name (0), TYPE=41, CLASS=payload size, TTL=0, RDLENGTH=0.
		buf = append(buf, 0)
		buf = binary.BigEndian.AppendUint16(buf, dnsTypeOPT)
		buf = binary.BigEndian.AppendUint16(buf, dnsEDNSPayloadSize)
		buf = binary.BigEndian.AppendUint32(buf, 0)
		buf = binary.BigEndian.AppendUint16(buf, 0)
	}
	return buf, nil
}

func parseDNSResponse(msg []byte, expectedTXID uint16, queryDomain string, expectedType uint16) ([]net.IP, []string, uint16, bool, error) {
	if len(msg) < 12 {
		return nil, nil, 0, false, errors.New("short DNS response")
	}
	txid := binary.BigEndian.Uint16(msg[0:2])
	if txid != expectedTXID {
		return nil, nil, 0, false, errors.New("mismatched DNS transaction ID")
	}
	flags := binary.BigEndian.Uint16(msg[2:4])
	if flags&dnsFlagQR == 0 {
		return nil, nil, 0, false, errors.New("DNS packet is not a response")
	}
	rcode := flags & dnsRcodeMask
	truncated := flags&dnsFlagTC != 0
	qdCount := int(binary.BigEndian.Uint16(msg[4:6]))
	anCount := int(binary.BigEndian.Uint16(msg[6:8]))

	offset := 12
	for range qdCount {
		_, next, err := decodeDNSName(msg, offset)
		if err != nil {
			return nil, nil, rcode, truncated, err
		}
		if next+4 > len(msg) {
			return nil, nil, rcode, truncated, errors.New("truncated DNS question")
		}
		offset = next + 4
	}

	if truncated || rcode != dnsRcodeOK {
		return nil, nil, rcode, truncated, nil
	}

	normalizedQuery := strings.TrimSuffix(strings.ToLower(queryDomain), ".")
	var ips []net.IP
	var cnames []string
	seenCNAME := map[string]bool{normalizedQuery: true}

	addCNAME := func(name string) {
		n := strings.TrimSuffix(strings.ToLower(name), ".")
		if n == "" || seenCNAME[n] || len(cnames) >= dnsMaxCNAMEHops {
			return
		}
		seenCNAME[n] = true
		cnames = append(cnames, n)
	}

	for range anCount {
		owner, next, err := decodeDNSName(msg, offset)
		if err != nil {
			return nil, nil, rcode, truncated, err
		}
		if next+10 > len(msg) {
			return nil, nil, rcode, truncated, errors.New("truncated DNS answer header")
		}
		rrType := binary.BigEndian.Uint16(msg[next : next+2])
		rrClass := binary.BigEndian.Uint16(msg[next+2 : next+4])
		rdLength := int(binary.BigEndian.Uint16(msg[next+8 : next+10]))
		rdataStart := next + 10
		rdataEnd := rdataStart + rdLength
		if rdataEnd > len(msg) {
			return nil, nil, rcode, truncated, errors.New("truncated DNS answer rdata")
		}
		offset = rdataEnd

		if rrClass != dnsClassIN {
			continue
		}
		switch rrType {
		case dnsTypeCNAME:
			target, _, err := decodeDNSName(msg, rdataStart)
			if err != nil {
				return nil, nil, rcode, truncated, err
			}
			addCNAME(target)
		case dnsTypeA:
			if expectedType == dnsTypeA && rdLength == net.IPv4len {
				ip := make(net.IP, net.IPv4len)
				copy(ip, msg[rdataStart:rdataEnd])
				ips = append(ips, ip)
				addCNAME(owner)
			}
		case dnsTypeAAAA:
			if expectedType == dnsTypeAAAA && rdLength == net.IPv6len {
				ip := make(net.IP, net.IPv6len)
				copy(ip, msg[rdataStart:rdataEnd])
				ips = append(ips, ip)
				addCNAME(owner)
			}
		}
	}
	return ips, cnames, rcode, false, nil
}

func decodeDNSName(msg []byte, offset int) (string, int, error) {
	if offset < 0 || offset >= len(msg) {
		return "", 0, errors.New("DNS name offset out of range")
	}
	var labels []string
	totalLen := 0
	jumped := false
	endOffset := 0
	hops := 0

	for {
		if offset >= len(msg) {
			return "", 0, errors.New("truncated DNS name")
		}
		length := int(msg[offset])
		if length == 0 {
			if !jumped {
				endOffset = offset + 1
			}
			break
		}
		if length&0xC0 == 0xC0 {
			if offset+1 >= len(msg) {
				return "", 0, errors.New("truncated DNS compression pointer")
			}
			ptr := int(length&0x3F)<<8 | int(msg[offset+1])
			if ptr >= len(msg) {
				return "", 0, errors.New("DNS compression pointer out of bounds")
			}
			if !jumped {
				endOffset = offset + 2
				jumped = true
			}
			offset = ptr
			hops++
			if hops > dnsMaxNameHops {
				return "", 0, errors.New("DNS compression pointer loop")
			}
			continue
		}
		if length&0xC0 != 0 {
			return "", 0, errors.New("unsupported DNS label type")
		}
		offset++
		if offset+length > len(msg) {
			return "", 0, errors.New("truncated DNS label")
		}
		totalLen += length + 1
		if totalLen > 255 {
			return "", 0, errors.New("DNS name exceeds maximum length")
		}
		labels = append(labels, strings.ToLower(string(msg[offset:offset+length])))
		offset += length
	}
	return strings.Join(labels, "."), endOffset, nil
}
