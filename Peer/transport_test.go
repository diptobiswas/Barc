package main

import (
	"bytes"
	"net"
	"strings"
	"testing"

	"github.com/pion/webrtc/v4"
)

func TestRestrictedTransport(t *testing.T) {
	s := &server{names: newRegistry()}
	s.names.hosts[53000] = "issued.local"
	for _, tc := range []struct {
		ip   string
		port int
		ok   bool
	}{
		{"127.0.0.1", 53000, true},
		{"127.0.0.1", 53001, false},
		{"192.0.2.7", 53000, false},
		{"127.0.0.2", 53000, false},
	} {
		if s.names.allowed(&net.UDPAddr{IP: net.ParseIP(tc.ip), Port: tc.port}) != tc.ok {
			t.Fatal(tc)
		}
	}
	candidate := "candidate:1 1 udp 120 127.0.0.1 53000 typ host"
	visible, err := s.candidate(candidate, true)
	if err != nil || strings.Contains(visible, "127.") || !strings.Contains(visible, "issued.local") {
		t.Fatal("address substitution")
	}
	real, err := s.candidate(visible, false)
	if err != nil || real != candidate {
		t.Fatal("candidate did not round trip")
	}
	if _, err = s.candidate(candidate, false); err == nil {
		t.Fatal("raw address accepted")
	}
	if _, err = s.candidate(visible+"\r\na=sendrecv", false); err == nil {
		t.Fatal("included extra SDP fields")
	}
	delete(s.names.hosts, 53000)
	if _, err = s.candidate(visible, false); err == nil {
		t.Fatal("stale name accepted")
	}
}
func TestPublicMetadata(t *testing.T) {
	s := &server{network: true}
	safe, err := s.description(webrtc.SessionDescription{Type: webrtc.SDPTypeOffer, SDP: "v=0\r\nc=IN IP4 192.168.1.5\r\na=candidate:1 1 udp 120 192.168.1.5 53000 typ host\r\n" +
		"a=candidate:2 1 udp 110 example.local 53001 typ host\r\n" +
		"a=candidate:3 1 udp 100 192.0.2.7 53001 typ srflx raddr 10.0.0.1 rport 57222\r\n"}, true)
	if err != nil || strings.Contains(safe.SDP, "192.168.") || strings.Contains(safe.SDP, "10.0.") || strings.Contains(safe.SDP, "57222") ||
		!strings.Contains(safe.SDP, "example.local") || !strings.Contains(safe.SDP, "192.0.2.7") {
		t.Fatal("unsafe or incomplete metadata")
	}
}
func TestRefusesServersAndBadRequests(t *testing.T) {
	input := strings.NewReader(`{"seq":1,"id":1,"action":"open","iceServers":[{"urls":["stun:stun.invalid"]}]}
{"seq":2,"id":1,"action":"open","handle":"invalid"}
{"seq":3,"id":2,"action":"close"}
`)
	var dst bytes.Buffer
	if err := serve(input, &dst, false); err != nil {
		t.Fatal(err)
	}
	for _, kind := range []string{"NotAllowedError", "TypeError", "InvalidAccessError"} {
		if !strings.Contains(dst.String(), kind) {
			t.Fatal(kind)
		}
	}
	if strings.Contains(dst.String(), "stun.invalid") {
		t.Fatal("input echoed")
	}
}
