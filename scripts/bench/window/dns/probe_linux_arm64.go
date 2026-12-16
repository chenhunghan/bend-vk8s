// Disposable loopback-only API and DNS probe for guest-dns.sh.
package main

import (
	"context"
	"crypto/rand"
	"crypto/rsa"
	"crypto/tls"
	"crypto/x509"
	"crypto/x509/pkix"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"os"
	"strings"
	"syscall"
	"time"
)

func must(err error) {
	if err != nil {
		panic(err)
	}
}

func save(name, kind string, data []byte) {
	must(os.WriteFile(name, pem.EncodeToMemory(&pem.Block{Type: kind, Bytes: data}), 0600))
}

// Both clients and the server disappear on poweroff. No host credentials
// or network interfaces are passed into the probe.
func credentials() {
	now := time.Now()
	root, err := rsa.GenerateKey(rand.Reader, 2048)
	must(err)
	ca := &x509.Certificate{
		SerialNumber: big.NewInt(1), Subject: pkix.Name{CommonName: "probe"},
		NotBefore: now.Add(-time.Hour), NotAfter: now.Add(time.Hour),
		KeyUsage: x509.KeyUsageCertSign, IsCA: true, BasicConstraintsValid: true,
	}
	b, err := x509.CreateCertificate(rand.Reader, ca, ca, &root.PublicKey, root)
	must(err)
	save("ca.crt", "CERTIFICATE", b)
	leaf := &x509.Certificate{
		SerialNumber: big.NewInt(2), Subject: pkix.Name{CommonName: "client", Organization: []string{"system:masters"}},
		IPAddresses: []net.IP{net.ParseIP("127.0.0.1")}, NotBefore: ca.NotBefore, NotAfter: ca.NotAfter,
		KeyUsage: x509.KeyUsageDigitalSignature, ExtKeyUsage: []x509.ExtKeyUsage{x509.ExtKeyUsageServerAuth, x509.ExtKeyUsageClientAuth},
	}
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	must(err)
	b, err = x509.CreateCertificate(rand.Reader, leaf, ca, &key.PublicKey, root)
	must(err)
	save("cert", "CERTIFICATE", b)
	save("key", "RSA PRIVATE KEY", x509.MarshalPKCS1PrivateKey(key))
	b, err = x509.MarshalPKIXPublicKey(&key.PublicKey)
	must(err)
	save("pub", "PUBLIC KEY", b)
}

func read(path string) string {
	b, err := os.ReadFile(path)
	must(err)
	return string(b)
}

func request(c *http.Client, method, path, body string) string {
	req, err := http.NewRequest(method, "https://127.0.0.1:6443"+path, strings.NewReader(body))
	must(err)
	req.Header.Set("Content-Type", "application/json")
	r, err := c.Do(req)
	must(err)
	defer r.Body.Close()
	data, err := io.ReadAll(r.Body)
	must(err)
	if r.StatusCode/100 != 2 {
		panic(fmt.Sprintf("%s %s: %s", method, path, data))
	}
	return string(data)
}

func lookup(service, want string) {
	resolver := net.Resolver{PreferGo: true, Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, network, "127.0.0.1:1053")
	}}
	deadline := time.Now().Add(12 * time.Second)
	name := service + ".default.svc.cluster.local."
	for {
		ctx, cancel := context.WithTimeout(context.Background(), time.Second)
		ips, err := resolver.LookupIP(ctx, "ip4", name)
		cancel()
		var dns *net.DNSError
		if want == "" && errors.As(err, &dns) && dns.IsNotFound || want != "" && err == nil && len(ips) == 1 && ips[0].String() == want {
			fmt.Println("DNS", name, ips)
			return
		}
		if time.Now().After(deadline) {
			panic(fmt.Sprintf("lookup %s expected %q, got %v %v", name, want, ips, err))
		}
		time.Sleep(100 * time.Millisecond)
	}
}

func main() {
	if os.Getppid() != 1 || !strings.Contains(" "+read("/proc/cmdline")+" ", " rdinit=/measure ") {
		panic("guest only")
	}
	if len(os.Args) == 1 {
		credentials()
		return
	}
	ca := x509.NewCertPool()
	if !ca.AppendCertsFromPEM([]byte(read("ca.crt"))) {
		panic("invalid CA")
	}
	cert, err := tls.LoadX509KeyPair("cert", "key")
	must(err)
	c := &http.Client{Timeout: 4 * time.Second, Transport: &http.Transport{TLSClientConfig: &tls.Config{RootCAs: ca, Certificates: []tls.Certificate{cert}}}}
	deadline := time.Now().Add(15 * time.Second)
	for {
		r, err := c.Get("https://127.0.0.1:6443/readyz")
		if err == nil {
			r.Body.Close()
			if r.StatusCode == 200 {
				break
			}
		}
		if time.Now().After(deadline) {
			panic("API not ready")
		}
		time.Sleep(200 * time.Millisecond)
	}
	lookup("kubernetes", "10.96.0.1")
	const services = "/api/v1/namespaces/default/services"
	body := request(c, "POST", services, `{"apiVersion":"v1","kind":"Service","metadata":{"name":"fresh"},"spec":{"ports":[{"port":80}]}}`)
	var svc struct{ Spec struct{ ClusterIP string } }
	must(json.Unmarshal([]byte(body), &svc))
	if net.ParseIP(svc.Spec.ClusterIP) == nil {
		panic("missing service address")
	}
	lookup("fresh", svc.Spec.ClusterIP)
	request(c, "DELETE", services+"/fresh", "")
	lookup("fresh", "")
	for _, path := range []string{"/openapi/v2", "/openapi/v3/api/v1"} {
		if !strings.Contains(request(c, "GET", path, ""), "io.k8s.api.core.v1.PodSpec") {
			panic(path)
		}
	}
	// Advise once per file. A shared DNS binary is the node executable.
	for _, path := range os.Args[1:] {
		f, err := os.Open(path)
		must(err)
		const dontNeed = 4
		_, _, errno := syscall.Syscall6(syscall.SYS_FADVISE64, f.Fd(), 0, 0, dontNeed, 0, 0)
		if errno != 0 {
			panic(errno)
		}
		must(f.Close())
	}
	fmt.Println("window DNS")
	time.Sleep(11 * time.Second)
	for _, line := range strings.Split(read("/proc/meminfo"), "\n") {
		if strings.HasPrefix(line, "AnonPages:") || strings.HasPrefix(line, "Cached:") {
			fmt.Println(line)
		}
	}
	lookup("kubernetes", "10.96.0.1")
	if request(c, "GET", "/readyz", "") != "ok" {
		panic("API unavailable")
	}
	fmt.Println("DNS-WINDOW-OK")
}
