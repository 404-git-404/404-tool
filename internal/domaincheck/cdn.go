package domaincheck

import (
	"fmt"
	"net"
	"net/http"
	"net/netip"
	"strings"
)

type cdnSuffixRule struct {
	suffix   string
	provider string
}

// Primary commercial CDN CNAME suffixes checked from terminal hop backward so
// multi-hop chains (e.g. .aaplimg.com -> .edgekey.net -> .akamaiedge.net)
// attribute to the edge CDN first.
var cdnCNAMEProviders = []cdnSuffixRule{
	{".cloudflare.net", "Cloudflare"},
	{".cloudfront.net", "CloudFront"},
	{".akamai.net", "Akamai"},
	{".akamaiedge.net", "Akamai"},
	{".akamaitechnologies.com", "Akamai"},
	{".edgekey.net", "Akamai"},
	{".edgesuite.net", "Akamai"},
	{".akadns.net", "Akamai"},
	{".akamaized.net", "Akamai"},
	{".azurefd.net", "Azure Front Door"},
	{".msedge.net", "Azure Front Door"},
	{"-msedge.net", "Azure Front Door"},
	{".fastly.net", "Fastly"},
	{".fastlylb.net", "Fastly"},
	{".fastlydns.net", "Fastly"},
	{".b-cdn.net", "Bunny CDN"},
	{".gcdn.co", "Gcore"},
	{".incapdns.net", "Imperva"},
	{".initaq.com", "Alibaba Cloud ESA"},
	{".alikunlun.com", "Alibaba Cloud CDN"},
	{".cdngslb.com", "Alibaba Cloud CDN"},
	{".kunluncan.com", "Alibaba Cloud CDN"},
	{".kunlunar.com", "Alibaba Cloud CDN"},
	{".eo.dnse5.com", "Tencent EdgeOne"},
	{".eo.dnse0.com", "Tencent EdgeOne"},
	{".cdn.dnsv1.com", "Tencent Cloud CDN"},
	{".tdnsv5.com", "Tencent Cloud CDN"},
	{".tdnsv6.com", "Tencent Cloud CDN"},
	{".vercel-dns.com", "Vercel"},
	{".netlify.app", "Netlify"},
	{".aaplimg.com", "Apple CDN"},
}

type cdnHeaderRule struct {
	key      string
	provider string
}

var cdnHeaderRules = []cdnHeaderRule{
	{"Cf-Ray", "Cloudflare（CF-Ray）"},
	{"Cf-Cache-Status", "Cloudflare（CF-Cache-Status）"},
	{"X-Amz-Cf-Id", "CloudFront（X-Amz-Cf-Id）"},
	{"X-Amz-Cf-Pop", "CloudFront（X-Amz-Cf-Pop）"},
	{"X-Akamai-Transformed", "Akamai（X-Akamai-Transformed）"},
	{"Akamai-Grn", "Akamai（Akamai-GRN）"},
	{"X-Azure-Ref", "Azure Front Door（X-Azure-Ref）"},
	{"X-Fastly-Request-Id", "Fastly（X-Fastly-Request-Id）"},
	{"Fastly-Restarts", "Fastly（Fastly-Restarts）"},
	{"X-Vercel-Id", "Vercel（X-Vercel-Id）"},
	{"X-Vercel-Cache", "Vercel（X-Vercel-Cache）"},
	{"X-Nf-Request-Id", "Netlify（X-Nf-Request-Id）"},
	{"Cdn-Pullzone", "Bunny CDN（CDN-PullZone）"},
	{"Cdn-Requestid", "Bunny CDN（CDN-RequestId）"},
	{"Eo-Log-Uuid", "Tencent EdgeOne（EO-Log-UUID）"},
	{"Eo-Cache-Status", "Tencent EdgeOne（EO-Cache-Status）"},
	{"Eagleid", "Alibaba Cloud CDN（EagleId）"},
	{"X-Iinfo", "Imperva（X-Iinfo）"},
}

type cdnPrefixRule struct {
	prefix   netip.Prefix
	provider string
}

// Scheme C1 minimal static CIDR fallback: only Cloudflare (22) + Fastly (24)
// dedicated Anycast prefixes, used strictly when both CNAME and HTTP failed.
var cdnFallbackPrefixes = mustParseCDNPrefixes()

func mustParseCDNPrefixes() []cdnPrefixRule {
	entries := []struct {
		provider string
		cidrs    []string
	}{
		{
			provider: "Cloudflare",
			cidrs: []string{
				"173.245.48.0/20",
				"103.21.244.0/22",
				"103.22.200.0/22",
				"103.31.4.0/22",
				"141.101.64.0/18",
				"108.162.192.0/18",
				"190.93.240.0/20",
				"188.114.96.0/20",
				"197.234.240.0/22",
				"198.41.128.0/17",
				"162.158.0.0/15",
				"104.16.0.0/13",
				"104.24.0.0/14",
				"172.64.0.0/13",
				"131.0.72.0/22",
				"2400:cb00::/32",
				"2606:4700::/32",
				"2803:f800::/32",
				"2405:b500::/32",
				"2405:8100::/32",
				"2a06:98c0::/29",
				"2c0f:f248::/32",
			},
		},
		{
			provider: "Fastly",
			cidrs: []string{
				"23.235.32.0/20",
				"43.249.72.0/22",
				"90.98.0.0/17",
				"90.98.128.0/18",
				"103.244.50.0/24",
				"103.245.222.0/23",
				"103.245.224.0/24",
				"104.156.80.0/20",
				"140.248.64.0/18",
				"140.248.128.0/17",
				"146.75.0.0/17",
				"151.101.0.0/16",
				"157.52.64.0/18",
				"167.82.0.0/17",
				"167.82.128.0/20",
				"167.82.160.0/20",
				"167.82.224.0/20",
				"172.111.64.0/18",
				"185.31.16.0/22",
				"199.27.72.0/21",
				"199.232.0.0/16",
				"2a04:4e40::/32",
				"2a04:4e42::/31",
				"2a04:4e44::/32",
			},
		},
	}
	rules := make([]cdnPrefixRule, 0, 46)
	for _, entry := range entries {
		for _, raw := range entry.cidrs {
			rules = append(rules, cdnPrefixRule{
				prefix:   netip.MustParsePrefix(raw),
				provider: entry.provider,
			})
		}
	}
	return rules
}

func detectCDN(cnames []string, header http.Header, ip net.IP, httpOK bool) (string, string) {
	// 1. Walk CNAME chain from terminal hop backward.
	for i := len(cnames) - 1; i >= 0; i-- {
		lower := strings.ToLower(strings.TrimSuffix(cnames[i], "."))
		if lower == "" {
			continue
		}
		for _, rule := range cdnCNAMEProviders {
			if strings.HasSuffix(lower, rule.suffix) {
				return "HIGH", fmt.Sprintf("%s（CNAME: %s）", rule.provider, lower)
			}
		}
	}

	// 2. Strong HTTP response headers.
	if header != nil {
		for _, rule := range cdnHeaderRules {
			if header.Get(rule.key) != "" {
				return "HIGH", rule.provider
			}
		}
		if xcdn := strings.ToLower(header.Get("X-Cdn")); strings.Contains(xcdn, "imperva") || strings.Contains(xcdn, "incapsula") {
			return "HIGH", "Imperva（X-CDN）"
		}
		if idFE := strings.ToLower(header.Get("X-Id-Fe")); idFE != "" &&
			(header.Get("X-Id-Shield") != "" || strings.Contains(idFE, "-edge-gc")) {
			return "HIGH", "Gcore（X-Id-Fe）"
		}
		if server := strings.TrimSpace(header.Get("Server")); server != "" {
			lowerServer := strings.ToLower(server)
			switch {
			case lowerServer == "cloudflare":
				return "HIGH", "Cloudflare（Server: cloudflare）"
			case lowerServer == "cloudfront":
				return "HIGH", "CloudFront（Server: CloudFront）"
			case lowerServer == "akamaighost":
				return "HIGH", "Akamai（Server: AkamaiGHost）"
			case lowerServer == "akamainetstorage":
				return "HIGH", "Akamai（Server: AkamaiNetStorage）"
			case strings.HasPrefix(lowerServer, "bunnycdn"):
				return "HIGH", "Bunny CDN（Server: BunnyCDN）"
			case lowerServer == "vercel":
				return "HIGH", "Vercel（Server: Vercel）"
			case lowerServer == "netlify":
				return "HIGH", "Netlify（Server: Netlify）"
			case lowerServer == "esa":
				return "HIGH", "Alibaba Cloud ESA（Server: ESA）"
			case lowerServer == "tencentedgeone":
				return "HIGH", "Tencent EdgeOne（Server: TencentEdgeOne）"
			}
		}
		if via := strings.ToLower(header.Get("Via")); via != "" {
			switch {
			case strings.Contains(via, "cloudfront"):
				return "HIGH", "CloudFront（Via）"
			case strings.Contains(via, "akamai"):
				return "HIGH", "Akamai（Via）"
			case strings.Contains(via, "ens-cache"):
				return "HIGH", "Alibaba Cloud CDN（Via）"
			case strings.Contains(via, "acdn/"):
				return "HIGH", "Apple CDN（Via）"
			}
		}

		servedVal := strings.ToLower(header.Get("X-Served-By"))
		served := servedVal != ""
		fastlyServed := strings.Contains(servedVal, "cache-")
		cache := header.Get("X-Cache") != ""
		viaPresent := header.Get("Via") != ""
		if fastlyServed && cache {
			return "HIGH", "Fastly（x-served-by + x-cache）"
		}
		if fastlyServed {
			return "MED", "Fastly（单一弱特征响应头）"
		}
		if (viaPresent || served) && cache {
			return "MED", "缓存代理（Via/X-Served-By + X-Cache）"
		}
	}

	// 3. Minimal static CIDR fallback (Cloudflare + Fastly) strictly when HTTP failed.
	if !httpOK && ip != nil {
		if provider := matchFallbackCDNIP(ip); provider != "" {
			return "HIGH", fmt.Sprintf("%s（IP 段）", provider)
		}
	}

	return "-", ""
}

func matchFallbackCDNIP(ip net.IP) string {
	addr, ok := netip.AddrFromSlice(ip)
	if !ok {
		return ""
	}
	addr = addr.Unmap()
	for _, rule := range cdnFallbackPrefixes {
		if rule.prefix.Contains(addr) {
			return rule.provider
		}
	}
	return ""
}
