package main

/*
#include <opus/opus.h>
*/
import "C"
import (
	"encoding/binary"
	"regexp"
	"strings"
	"time"

	"github.com/pion/webrtc/v4"
	"github.com/pion/webrtc/v4/pkg/media"
)

// Opus carries 20 ms of stereo at a time. The document's Blood DSP
// supplies little-endian PCM at 48 kHz. No capture APIs are involved.
const quantum = 960 * 2

var validToken = regexp.MustCompile("^[A-Za-z0-9_./+-]{1,64}$")

type soundSender struct {
	track   *webrtc.TrackLocalStaticSample
	sender  *webrtc.RTPSender
	encoder *C.OpusEncoder
	pending [quantum]C.opus_int16
	used    int
}

func (a *soundSender) dispose() {
	if a.encoder != nil {
		C.opus_encoder_destroy(a.encoder)
		a.encoder = nil
	}
}
func (p *peer) addSource(r request) error {
	if r.Handle <= 0 || len(p.sounds) >= 4 || p.sounds[r.Handle] != nil || len(p.pc.GetTransceivers()) >= 16 ||
		!validToken.MatchString(r.Track) || !validToken.MatchString(r.Stream) {
		return invalid
	}
	track, err := webrtc.NewTrackLocalStaticSample(webrtc.RTPCodecCapability{
		MimeType: webrtc.MimeTypeOpus, ClockRate: 48000, Channels: 2, SDPFmtpLine: "minptime=10;useinbandfec=1",
	}, r.Track, r.Stream)
	if err != nil {
		return err
	}
	var status C.int
	enc := C.opus_encoder_create(48000, 2, C.OPUS_APPLICATION_AUDIO, &status)
	if enc == nil || status != C.OPUS_OK {
		return invalid
	}
	sender, err := p.pc.AddTrack(track)
	if err != nil {
		C.opus_encoder_destroy(enc)
		return err
	}
	if p.sounds == nil {
		p.sounds = make(map[int32]*soundSender)
	}
	p.sounds[r.Handle] = &soundSender{track: track, sender: sender, encoder: enc}
	// Drain receiver feedback for Pion interceptors until RemoveTrack or close.
	go func() {
		buf := make([]byte, 2048)
		for {
			if _, _, err := sender.Read(buf); err != nil {
				return
			}
		}
	}()
	return nil
}
func (p *peer) removeSource(r request) error {
	t := p.sounds[r.Handle]
	if t == nil {
		return invalid
	}
	if err := p.pc.RemoveTrack(t.sender); err != nil {
		return err
	}
	t.dispose()
	delete(p.sounds, r.Handle)
	return nil
}
func (p *peer) pushSamples(r request) error {
	t := p.sounds[r.Handle]
	if t == nil || len(r.Data) > messageLimit || len(r.Data)%4 != 0 {
		return invalid
	}
	if p.pc.ConnectionState() != webrtc.PeerConnectionStateConnected {
		return nil
	}
	for pos := 0; pos < len(r.Data); pos += 2 {
		t.pending[t.used] = C.opus_int16(binary.LittleEndian.Uint16(r.Data[pos:]))
		t.used++
		if t.used < quantum {
			continue
		}
		t.used = 0
		out := make([]byte, 4000)
		n := C.opus_encode(t.encoder, &t.pending[0], 960, (*C.uchar)(&out[0]), C.int(len(out)))
		if n < 1 {
			return invalid
		}
		err := t.track.WriteSample(media.Sample{Data: out[:int(n)], Duration: 20 * time.Millisecond})
		if err != nil {
			return err
		}
	}
	return nil
}
func (p *peer) receiveTrack(track *webrtc.TrackRemote, _ *webrtc.RTPReceiver) {
	if track.Kind() != webrtc.RTPCodecTypeAudio || !strings.EqualFold(track.Codec().MimeType, webrtc.MimeTypeOpus) {
		return
	}
	if len(track.ID()) > 256 || len(track.StreamID()) > 256 {
		return
	}
	var status C.int
	decoder := C.opus_decoder_create(48000, 2, &status)
	if decoder == nil || status != C.OPUS_OK {
		return
	}
	defer C.opus_decoder_destroy(decoder)
	token := uint32(track.SSRC())
	p.event("track", object{"handle": token, "track": track.ID(), "stream": track.StreamID(), "kind": "audio"})
	defer p.event("ended", object{"handle": token})
	pcm := make([]C.opus_int16, 5760*2)
	for !p.stopped.Load() {
		pkt, _, err := track.ReadRTP()
		if err != nil {
			return
		}
		if len(pkt.Payload) == 0 || len(pkt.Payload) > 4096 {
			continue
		}
		n := C.opus_decode(decoder, (*C.uchar)(&pkt.Payload[0]), C.int(len(pkt.Payload)), &pcm[0], 5760, 0)
		if n <= 0 {
			continue
		}
		b := make([]byte, int(n)*4)
		for i := 0; i < int(n)*2; i++ {
			binary.LittleEndian.PutUint16(b[2*i:], uint16(pcm[i]))
		}
		p.event("samples", object{"handle": token, "data": b})
	}
}
