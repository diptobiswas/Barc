package main

// Each helper serves a single document. The default transport is confined
// to its own loopback sockets. Remote peers and mDNS require a separate,
// host-selected process mode. A document cannot change this via a message.

import (
	"errors"
	"github.com/pion/logging"
	"io"
	"net"
	"strconv"
	"strings"
	"sync"

	"github.com/google/uuid"
	"github.com/pion/ice/v4"
	"github.com/pion/transport/v5"
	"github.com/pion/transport/v5/stdnet"
	"github.com/pion/webrtc/v4"
)

var refused = errors.New("unsupported peer address")
var localIP = net.IPv4(127, 0, 0, 1)

type registry struct {
	mu    sync.RWMutex
	hosts map[int]string
}

func newRegistry() *registry { return &registry{hosts: make(map[int]string)} }
func (r *registry) allowed(addr net.Addr) bool {
	a, ok := addr.(*net.UDPAddr)
	if !ok || a == nil || !a.IP.Equal(localIP) {
		return false
	}
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.hosts[a.Port] != ""
}
func (r *registry) lookup(port int) string {
	r.mu.RLock()
	defer r.mu.RUnlock()
	return r.hosts[port]
}

type localNet struct {
	transport.Net
	names *registry
}

func (n *localNet) ListenUDP(network string, addr *net.UDPAddr) (transport.UDPConn, error) {
	if addr == nil || !addr.IP.Equal(localIP) || network != "udp4" && network != "udp" {
		return nil, refused
	}
	c, err := n.Net.ListenUDP("udp4", addr)
	if err != nil {
		return nil, err
	}
	port := c.LocalAddr().(*net.UDPAddr).Port
	label := uuid.NewString() + ".local"
	n.names.mu.Lock()
	n.names.hosts[port] = label
	n.names.mu.Unlock()
	return &localSocket{c, n.names, port, label}, nil
}

type localSocket struct {
	transport.UDPConn
	names *registry
	port  int
	label string
}

func (s *localSocket) Close() error {
	s.names.mu.Lock()
	if s.names.hosts[s.port] == s.label {
		delete(s.names.hosts, s.port)
	}
	s.names.mu.Unlock()
	return s.UDPConn.Close()
}
func (s *localSocket) Write([]byte) (int, error) { return 0, refused }
func (s *localSocket) WriteTo(data []byte, a net.Addr) (int, error) {
	if !s.names.allowed(a) {
		return 0, refused
	}
	return s.UDPConn.WriteTo(data, a)
}
func (s *localSocket) WriteToUDP(data []byte, a *net.UDPAddr) (int, error) { return s.WriteTo(data, a) }
func (s *localSocket) WriteMsgUDP(data, oob []byte, a *net.UDPAddr) (int, int, error) {
	if !s.names.allowed(a) {
		return 0, 0, refused
	}
	return s.UDPConn.WriteMsgUDP(data, oob, a)
}

// Only allow inbound packets from another socket in the same document.
func (s *localSocket) ReadFrom(b []byte) (int, net.Addr, error) {
	for {
		n, a, err := s.UDPConn.ReadFrom(b)
		if err != nil || s.names.allowed(a) {
			return n, a, err
		}
	}
}
func (s *localSocket) ReadFromUDP(b []byte) (int, *net.UDPAddr, error) {
	for {
		n, a, err := s.UDPConn.ReadFromUDP(b)
		if err != nil || s.names.allowed(a) {
			return n, a, err
		}
	}
}
func (s *localSocket) ReadMsgUDP(b, oob []byte) (int, int, int, *net.UDPAddr, error) {
	for {
		n, m, f, a, err := s.UDPConn.ReadMsgUDP(b, oob)
		if err != nil || s.names.allowed(a) {
			return n, m, f, a, err
		}
	}
}

func apiForDocument(names *registry, network bool) (*webrtc.API, error) {
	var options webrtc.SettingEngine
	options.LoggerFactory = &logging.DefaultLoggerFactory{Writer: io.Discard}
	options.SetNetworkTypes([]webrtc.NetworkType{webrtc.NetworkTypeUDP4})
	if network {
		options.SetICEMulticastDNSMode(ice.MulticastDNSModeQueryAndGather)
		options.SetRemoteIPFilter(func(ip net.IP) bool { return ip.IsGlobalUnicast() && !ip.IsLoopback() })
	} else {
		std, err := stdnet.NewNet()
		if err != nil {
			return nil, err
		}
		options.SetNet(&localNet{std, names})
		options.SetICEMulticastDNSMode(ice.MulticastDNSModeDisabled)
		options.SetIncludeLoopbackCandidate(true)
		options.SetIPFilter(func(ip net.IP) bool { return ip.Equal(localIP) })
		options.SetRemoteIPFilter(func(ip net.IP) bool { return ip.Equal(localIP) })
	}
	return webrtc.NewAPI(webrtc.WithSettingEngine(options)), nil
}

func (s *server) candidate(value string, out bool) (string, error) {
	if value == "" {
		return "", nil
	}
	if len(value) > 2048 || strings.ContainsAny(value, "\r\n\x00") {
		return "", refused
	}
	fields := strings.Fields(value)
	if len(fields) < 8 || fields[6] != "typ" || !strings.EqualFold(fields[2], "udp") {
		return "", refused
	}
	port, err := strconv.Atoi(fields[5])
	if err != nil || port < 1 || port > 65535 {
		return "", refused
	}
	if !s.network {
		label := s.names.lookup(port)
		if label == "" || fields[7] != "host" {
			return "", refused
		}
		if out {
			if !net.ParseIP(fields[4]).Equal(localIP) {
				return "", refused
			}
			fields[4] = label
		} else {
			if fields[4] != label {
				return "", refused
			}
			fields[4] = localIP.String()
		}
	} else if out {
		// If the system mDNS service fails, Pion can fall back to unmasked
		// hosts. Never forward those, or a reflexive candidate's LAN address.
		if fields[7] == "host" && !strings.HasSuffix(fields[4], ".local") {
			return "", refused
		}
		if ip := net.ParseIP(fields[4]); ip != nil && (!ip.IsGlobalUnicast() || ip.IsPrivate()) {
			return "", refused
		}
		for i := 8; i+1 < len(fields); i++ {
			switch fields[i] {
			case "raddr":
				fields[i+1] = "0.0.0.0"
			case "rport":
				fields[i+1] = "0"
			}
		}
	}
	return strings.Join(fields, " "), nil
}

func (s *server) description(in webrtc.SessionDescription, out bool) (webrtc.SessionDescription, error) {
	// Keep Pion-generated descriptions intact for SetLocalDescription.
	// Redaction applies to copies crossing from the native helper into JS.
	if len(in.SDP) > 60000 {
		return in, refused
	}
	var b strings.Builder
	for _, line := range strings.Split(strings.ReplaceAll(in.SDP, "\r\n", "\n"), "\n") {
		if line == "" {
			continue
		}
		if strings.ContainsAny(line, "\r\x00") {
			return in, refused
		}
		if strings.HasPrefix(line, "a=candidate:") {
			cand, err := s.candidate(line[2:], out)
			if err != nil {
				if out {
					continue
				}
				return in, err
			}
			line = "a=" + cand
		} else if out && strings.HasPrefix(line, "c=IN ") {
			line = "c=IN IP4 0.0.0.0"
		}
		b.WriteString(line)
		b.WriteString("\r\n")
	}
	return webrtc.SessionDescription{Type: in.Type, SDP: b.String()}, nil
}
