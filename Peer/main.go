// Barc's process adapter for the Pion peer library. The parent supplies
// stdin and stdout pipes. This helper has no control endpoint on the network.
package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"io"
	"os"
	"sync"
	"sync/atomic"

	"github.com/pion/webrtc/v4"
)

type object = map[string]any

var invalid = errors.New("invalid peer option")
var denied = errors.New("network access disabled")

const messageLimit = 32768

type request struct {
	ID          uint32                    `json:"id"`
	Seq         uint32                    `json:"seq"`
	Action      string                    `json:"action"`
	Handle      int32                     `json:"handle"`
	Servers     []webrtc.ICEServer        `json:"iceServers"`
	Transport   string                    `json:"iceTransportPolicy"`
	Kind        string                    `json:"kind"`
	Direction   string                    `json:"direction"`
	Description webrtc.SessionDescription `json:"description"`
	Candidate   webrtc.ICECandidateInit   `json:"candidate"`
	Restart     bool                      `json:"iceRestart"`
	Label       string                    `json:"label"`
	Channel     webrtc.DataChannelInit    `json:"options"`
	Text        bool                      `json:"text"`
	Data        []byte                    `json:"data"`
	Track       string                    `json:"track"`
	Stream      string                    `json:"stream"`
}

type server struct {
	network bool
	mu      sync.Mutex
	names   *registry
	api     *webrtc.API
	peers   map[uint32]*peer
	output  io.Writer
}
type peer struct {
	server         *server
	id             uint32
	pc             *webrtc.PeerConnection
	stopped        atomic.Bool
	lock           sync.Mutex
	channels       map[int32]*webrtc.DataChannel
	next           int32
	offered, shown webrtc.SessionDescription
	sounds         map[int32]*soundSender
}

func (s *server) emit(obj object) {
	line, err := json.Marshal(obj)
	if err != nil || len(line) > 98304 {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	_, _ = s.output.Write(append(line, '\n'))
}
func (p *peer) event(kind string, value any) {
	if !p.stopped.Load() {
		p.server.emit(object{"id": p.id, "event": kind, "value": value})
	}
}
func (p *peer) close() {
	if p.stopped.CompareAndSwap(false, true) {
		_ = p.pc.Close()
		for _, t := range p.sounds {
			t.dispose()
		}
	}
}
func (s *server) start(r request) error {
	if s.peers[r.ID] != nil || len(s.peers) >= 8 || len(r.Servers) > 8 {
		return invalid
	}
	if !s.network && len(r.Servers) > 0 {
		return denied
	}
	for _, srv := range r.Servers {
		if len(srv.URLs) < 1 || len(srv.URLs) > 8 {
			return invalid
		}
	}
	cfg := webrtc.Configuration{ICEServers: r.Servers}
	if r.Transport == "relay" {
		cfg.ICETransportPolicy = webrtc.ICETransportPolicyRelay
	}
	pc, err := s.api.NewPeerConnection(cfg)
	if err != nil {
		return err
	}
	p := &peer{server: s, id: r.ID, pc: pc, channels: make(map[int32]*webrtc.DataChannel)}
	s.peers[r.ID] = p
	pc.OnConnectionStateChange(func(st webrtc.PeerConnectionState) { p.event("connection", st.String()) })
	pc.OnICEConnectionStateChange(func(st webrtc.ICEConnectionState) { p.event("ice", st.String()) })
	pc.OnSignalingStateChange(func(st webrtc.SignalingState) { p.event("signaling", st.String()) })
	pc.OnICEGatheringStateChange(func(st webrtc.ICEGatheringState) { p.event("gathering", st.String()) })
	pc.OnNegotiationNeeded(func() { p.event("negotiation", nil) })
	pc.OnICECandidate(func(c *webrtc.ICECandidate) {
		if c == nil {
			p.event("candidate", nil)
			return
		}
		v := c.ToJSON()
		visible, err := s.candidate(v.Candidate, true)
		if err != nil {
			return
		}
		v.Candidate = visible
		p.event("candidate", v)
	})
	pc.OnTrack(p.receiveTrack)
	pc.OnDataChannel(func(dc *webrtc.DataChannel) { _ = p.bind(dc, 0) })
	return nil
}

func (p *peer) bind(dc *webrtc.DataChannel, h int32) error {
	incoming := h == 0
	p.lock.Lock()
	if len(p.channels) >= 32 || p.channels[h] != nil || p.stopped.Load() {
		p.lock.Unlock()
		_ = dc.Close()
		return invalid
	}
	if incoming {
		p.next--
		h = p.next
	}
	p.channels[h] = dc
	p.lock.Unlock()
	info := func() object {
		return object{"handle": h, "id": dc.ID(), "label": dc.Label(), "ordered": dc.Ordered(), "negotiated": dc.Negotiated(), "protocol": dc.Protocol(), "maxRetransmits": dc.MaxRetransmits(), "maxPacketLifeTime": dc.MaxPacketLifeTime()}
	}
	if incoming {
		p.event("channel", info())
	}
	dc.OnOpen(func() { p.event("channelopen", info()) })
	dc.OnMessage(func(m webrtc.DataChannelMessage) {
		if len(m.Data) > messageLimit {
			_ = dc.Close()
			return
		}
		p.event("message", object{"handle": h, "text": m.IsString, "data": m.Data})
	})
	dc.OnError(func(e error) { p.event("channelerror", object{"handle": h}) })
	dc.OnClose(func() {
		p.lock.Lock()
		delete(p.channels, h)
		p.lock.Unlock()
		p.event("channelclose", object{"handle": h})
	})
	return nil
}
func (p *peer) transceivers() []object {
	answer := []object{}
	for _, t := range p.pc.GetTransceivers() {
		answer = append(answer, object{"kind": t.Kind().String(), "direction": t.Direction().String(), "mid": t.Mid()})
	}
	return answer
}

func (p *peer) run(r request) (any, error) {
	pc := p.pc
	switch r.Action {
	case "track":
		return nil, p.addSource(r)
	case "removeTrack":
		return nil, p.removeSource(r)
	case "samples":
		return nil, p.pushSamples(r)
	case "transceiver":
		if len(pc.GetTransceivers()) >= 16 {
			return nil, invalid
		}
		kind := webrtc.NewRTPCodecType(r.Kind)
		dir := webrtc.NewRTPTransceiverDirection(r.Direction)
		if (kind != webrtc.RTPCodecTypeAudio && kind != webrtc.RTPCodecTypeVideo) || dir == webrtc.RTPTransceiverDirectionUnknown {
			return nil, invalid
		}
		_, err := pc.AddTransceiverFromKind(kind, webrtc.RTPTransceiverInit{Direction: dir})
		return p.transceivers(), err
	case "offer", "answer":
		var desc webrtc.SessionDescription
		var err error
		if r.Action == "offer" {
			desc, err = pc.CreateOffer(&webrtc.OfferOptions{ICERestart: r.Restart})
		} else {
			desc, err = pc.CreateAnswer(nil)
		}
		if err != nil {
			return nil, err
		}
		safe, err := p.server.description(desc, true)
		if err != nil {
			return nil, err
		}
		p.offered, p.shown = desc, safe
		return safe, nil
	case "local":
		if p.offered.SDP == "" || p.shown.SDP != r.Description.SDP || p.shown.Type != r.Description.Type {
			return nil, invalid
		}
		if err := pc.SetLocalDescription(p.offered); err != nil {
			return nil, err
		}
		p.offered = webrtc.SessionDescription{}
		return object{"state": pc.SignalingState().String(), "transceivers": p.transceivers()}, nil
	case "remote":
		desc, err := p.server.description(r.Description, false)
		if err != nil {
			return nil, err
		}
		if err = pc.SetRemoteDescription(desc); err != nil {
			return nil, err
		}
		return object{"state": pc.SignalingState().String(), "transceivers": p.transceivers()}, nil
	case "candidate":
		value, err := p.server.candidate(r.Candidate.Candidate, false)
		if err != nil {
			return nil, err
		}
		r.Candidate.Candidate = value
		return nil, pc.AddICECandidate(r.Candidate)
	case "channel":
		if r.Handle <= 0 || len(r.Label) > 1024 || r.Channel.Protocol != nil && len(*r.Channel.Protocol) > 1024 {
			return nil, invalid
		}
		dc, err := pc.CreateDataChannel(r.Label, &r.Channel)
		if err != nil {
			return nil, err
		}
		return nil, p.bind(dc, r.Handle)
	case "send", "closeChannel":
		p.lock.Lock()
		dc := p.channels[r.Handle]
		p.lock.Unlock()
		if dc == nil {
			return nil, invalid
		}
		if r.Action == "closeChannel" {
			return nil, dc.Close()
		}
		if len(r.Data) > messageLimit || dc.BufferedAmount() > 1<<20 {
			return nil, invalid
		}
		if r.Text {
			return nil, dc.SendText(string(r.Data))
		}
		return nil, dc.Send(r.Data)
	case "stats":
		stats := []any{}
		for _, stat := range pc.GetStats() {
			switch stat.(type) {
			case webrtc.DataChannelStats, webrtc.PeerConnectionStats, webrtc.InboundRTPStreamStats, webrtc.OutboundRTPStreamStats:
				stats = append(stats, stat)
			}
		}
		return stats, nil
	}
	return nil, invalid
}
func (s *server) run(r request) (any, error) {
	if r.ID == 0 {
		return nil, invalid
	}
	if r.Action == "open" {
		return nil, s.start(r)
	}
	p := s.peers[r.ID]
	if p == nil {
		return nil, invalid
	}
	if r.Action == "close" {
		delete(s.peers, r.ID)
		p.close()
		return nil, nil
	}
	return p.run(r)
}
func (s *server) reply(r request) {
	data, err := s.run(r)
	if r.Seq == 0 {
		return
	}
	response := object{"id": r.ID, "seq": r.Seq, "value": data}
	if err != nil {
		reason := "OperationError"
		if errors.Is(err, denied) || errors.Is(err, refused) {
			reason = "NotAllowedError"
		}
		if errors.Is(err, invalid) {
			reason = "InvalidAccessError"
		}
		response["error"] = reason
	}
	s.emit(response)
}

func serve(in io.Reader, out io.Writer, network bool) error {
	s := &server{network: network, names: newRegistry(), output: out, peers: make(map[uint32]*peer)}
	api, err := apiForDocument(s.names, network)
	if err != nil {
		return err
	}
	s.api = api
	defer func() {
		for _, p := range s.peers {
			p.close()
		}
	}()
	scan := bufio.NewScanner(in)
	scan.Buffer(make([]byte, 8192), 66000)
	for scan.Scan() {
		var r request
		if err = json.Unmarshal(scan.Bytes(), &r); err != nil {
			// The only reflected fields are integer routing tokens. Never include
			// SDP, credentials, host descriptions or raw command text in a failure.
			var address struct{ ID, Seq uint32 }
			if json.Unmarshal(scan.Bytes(), &address) == nil && address.Seq > 0 {
				s.emit(object{"id": address.ID, "seq": address.Seq, "error": "TypeError"})
			}
			continue
		}
		s.reply(r)
	}
	return scan.Err()
}
func main() {
	if len(os.Args) != 2 || (os.Args[1] != "--document" && os.Args[1] != "--network") {
		os.Exit(2)
	}
	if serve(os.Stdin, os.Stdout, os.Args[1] == "--network") != nil {
		os.Exit(1)
	}
}
